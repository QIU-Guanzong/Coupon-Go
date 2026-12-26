"""Merchant dashboard and monthly statements.

Payout balances come exclusively from the Connect ledger; settlement
statements are accounting records and do not authorize a second payout.
"""
import csv
import io
import logging
from datetime import datetime, timedelta, timezone
from decimal import Decimal

from fastapi import HTTPException
from sqlalchemy import extract, func, or_
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from . import config, models
from .models_engagement import StampCampaign
from .models_line_b import Review, ShopRating
from .models_line_f import (
    MerchantCommissionRate, Settlement, SettlementItem,
    SettlementReversal, SettlementTransfer,
)
from .models_packages import Order, Package
from .settlement_basis import settlement_basis, settlement_basis_note
from .settlement_ledger import CENT, cash_totals, lock_shop, lock_statement, redemption_commission_rate

logger = logging.getLogger(__name__)

DEFAULT_COMMISSION_RATE = Decimal("0.10")

def _now():
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _money(value) -> float:
    return float(value) if value is not None else 0.0


def _preload_redemption_context(db: Session, redemptions: list[models.Redemption]):
    """Batch-preload WalletItem (resolving gifted package origins), Coupon, Order, and voucher counts."""
    if not redemptions:
        return {}, {}, {}, {}
    wallet_ids = {r.wallet_item_id for r in redemptions if r.wallet_item_id is not None}
    coupon_ids = {r.coupon_id for r in redemptions if r.coupon_id is not None}
    items_by_id = (
        {
            w.id: w
            for w in db.query(models.WalletItem)
            .filter(models.WalletItem.id.in_(wallet_ids))
            .all()
        }
        if wallet_ids
        else {}
    )
    gift_recip_ids = [
        w.id
        for w in items_by_id.values()
        if getattr(w, "order_id", None) is None and w.source == "gift"
    ]
    if gift_recip_ids:
        gift_links = {
            g.recipient_wallet_item_id: g.sender_wallet_item_id
            for g in db.query(models.CouponGift)
            .filter(models.CouponGift.recipient_wallet_item_id.in_(gift_recip_ids))
            .all()
        }
        if gift_links:
            sender_ids = set(gift_links.values()) - set(items_by_id.keys())
            sender_by_id = {
                nid: items_by_id[nid]
                for nid in gift_links.values()
                if nid in items_by_id
            }
            if sender_ids:
                for sw in (
                    db.query(models.WalletItem)
                    .filter(models.WalletItem.id.in_(sender_ids))
                    .all()
                ):
                    sender_by_id[sw.id] = sw
            for recip_id, sender_id in gift_links.items():
                sw = sender_by_id.get(sender_id)
                if sw is not None and getattr(sw, "order_id", None) is not None:
                    items_by_id[recip_id] = sw
    coupons_by_id = (
        {
            c.id: c
            for c in db.query(models.Coupon)
            .filter(models.Coupon.id.in_(coupon_ids))
            .all()
        }
        if coupon_ids
        else {}
    )
    order_ids = {
        w.order_id for w in items_by_id.values() if getattr(w, "order_id", None) is not None
    }
    orders_by_id = (
        {
            o.id: o
            for o in db.query(Order).filter(Order.id.in_(order_ids)).all()
        }
        if order_ids
        else {}
    )
    order_counts = (
        {
            oid: int(cnt)
            for oid, cnt in db.query(
                models.WalletItem.order_id, func.count(models.WalletItem.id)
            )
            .filter(models.WalletItem.order_id.in_(order_ids))
            .group_by(models.WalletItem.order_id)
            .all()
        }
        if order_ids
        else {}
    )
    return items_by_id, coupons_by_id, orders_by_id, order_counts


def _period_bounds(period: str):
    year, month = int(period[:4]), int(period[5:7])
    start = datetime(year, month, 1)
    if month == 12:
        end = datetime(year + 1, 1, 1)
    else:
        end = datetime(year, month + 1, 1)
    return start, end


def _previous_period(now: datetime = None) -> str:
    now = now or datetime.now(timezone.utc)
    first = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    return (first - timedelta(days=1)).strftime("%Y-%m")


def effective_commission_rate(db: Session, shop_id: int) -> Decimal:
    """The shop's configured rate, else the platform default 10% —
    the same source generate_settlement reads (admin_v2)."""
    row = (db.query(MerchantCommissionRate)
           .filter(MerchantCommissionRate.shop_id == shop_id).first())
    return Decimal(str(row.rate)) if row is not None else DEFAULT_COMMISSION_RATE


def connect_mode() -> str:
    """Describe the configured ledger provider without claiming a live transfer."""
    if not config.connect_enabled().get('enabled'):
        return 'unavailable'
    key = (config.STRIPE_SECRET_KEY or '').strip()
    kind = config.stripe_key_kind(key)
    if kind is not None:
        return kind
    if not key and config.APP_ENV == 'dev':
        return 'simulated'
    return 'unavailable'


def shop_balance(db: Session, shop: models.Shop) -> dict:
    """Connect is the single source of truth for payout balances."""
    from .connect_service import merchant_balance
    from .models_connect import ConnectLedgerEntry
    balance = merchant_balance(db, shop.id)
    uncertain_transfers = (db.query(ConnectLedgerEntry)
                           .filter_by(shop_id=shop.id, kind='transfer', status='transfer_unknown')
                           .all())
    uncertain_reversals = (db.query(ConnectLedgerEntry)
                           .filter_by(shop_id=shop.id, kind='transfer', pending_reversal=True,
                                      note='reversal_result_unknown').count())
    recorded = db.query(ConnectLedgerEntry.redemption_id).filter(
        ConnectLedgerEntry.shop_id == shop.id, ConnectLedgerEntry.kind == "transfer",
        ConnectLedgerEntry.redemption_id.is_not(None))
    candidates = db.query(models.Redemption).filter(
        models.Redemption.shop_id == shop.id, models.Redemption.revoked_at.is_(None),
        ~models.Redemption.id.in_(recorded)).all()
    items_by_id, coupons_by_id, orders_by_id, order_counts = (
        _preload_redemption_context(db, candidates)
    )
    cand_ids = [r.id for r in candidates]
    statements_by_red = {}
    if cand_ids:
        for rid, stmt in (
            db.query(SettlementItem.redemption_id, Settlement)
            .join(Settlement, Settlement.id == SettlementItem.settlement_id)
            .filter(SettlementItem.redemption_id.in_(cand_ids))
            .all()
        ):
            statements_by_red.setdefault(rid, stmt)
    paid_zero_cache: dict[int, bool] = {}
    legacy_count = 0
    for red in candidates:
        item = items_by_id.get(red.wallet_item_id)
        coupon = coupons_by_id.get(red.coupon_id)
        if item is None:
            legacy_count += 1
            continue
        if coupon is None:
            legacy_count += 1
            continue
        if item.order_id is None and (coupon.coupon_type or "").lower() != "price":
            continue
        statement = statements_by_red.get(red.id)
        if statement is not None and statement.status == "paid":
            fully_paid = paid_zero_cache.get(statement.id)
            if fully_paid is None:
                fully_paid = cash_totals(db, statement)[1] == 0
                paid_zero_cache[statement.id] = fully_paid
            if fully_paid:
                continue  # prior manual payment fully recorded
        order = orders_by_id.get(item.order_id) if item.order_id is not None else None
        try:
            basis = settlement_basis(
                db,
                coupon=coupon,
                redemption=red,
                wallet_item=item,
                order=order,
                order_loaded=True,
                order_item_count=order_counts.get(order.id) if order is not None else None,
            )
        except HTTPException:
            legacy_count += 1  # unknown historical allocation needs review
            continue
        if basis is not None and basis > 0:
            legacy_count += 1
    return {
        "shop_id": shop.id, "shop_name": shop.name,
        "connect_mode": connect_mode(),
        "pending_settlement": _money(balance["pending"]),
        "withdrawable": _money(balance["available"]),
        "reserved": _money(balance["processing"]),
        "withdrawn": _money(balance["paid_out"]),
        "commission_rate": float(effective_commission_rate(db, shop.id)),
        "balance_complete": legacy_count == 0,
        "legacy_untracked_redemptions": legacy_count,
        "unknown_transfer_count": len(uncertain_transfers),
        "unknown_transfer_amount": _money(sum((Decimal(str(e.net_amount)) for e in uncertain_transfers), Decimal('0'))),
        "unknown_reversal_count": uncertain_reversals,
    }


def balance_entries(db: Session, shop: models.Shop,
                    page: int = 1, per_page: int = 20) -> dict:
    """Redemption detail with the Connect transfer state, if available."""
    rate = effective_commission_rate(db, shop.id)
    from .models_connect import ConnectLedgerEntry
    transfers = {e.redemption_id: e for e in db.query(ConnectLedgerEntry).filter_by(
        shop_id=shop.id, kind="transfer").all()}
    def transfer_state(redemption_id):
        entry = transfers.get(redemption_id)
        if not entry:
            return "unavailable"
        if entry.pending_reversal:
            return "reversal_unknown" if entry.note == "reversal_result_unknown" else "reversal_pending"
        return entry.status

    rows = []
    settled = (db.query(SettlementItem, Settlement, models.Redemption)
               .join(Settlement, Settlement.id == SettlementItem.settlement_id)
               .join(models.Redemption,
                     models.Redemption.id == SettlementItem.redemption_id)
               .filter(Settlement.shop_id == shop.id)
               .order_by(models.Redemption.scanned_at.desc()).all())
    reversals = {rev.item_id: rev for rev in
                 db.query(SettlementReversal)
                 .join(SettlementItem,
                       SettlementItem.id == SettlementReversal.item_id)
                 .join(Settlement, Settlement.id == SettlementItem.settlement_id)
                 .filter(Settlement.shop_id == shop.id).all()}
    unsettled = (db.query(models.Redemption)
                 .filter(models.Redemption.shop_id == shop.id)
                 .order_by(models.Redemption.scanned_at.desc()).all())
    all_reds = [red for _, _, red in settled] + unsettled
    items_by_id, coupons_by_id, orders_by_id, order_counts = (
        _preload_redemption_context(db, all_reds)
    )
    seen_redemptions = set()
    for item, s, red in settled:
        seen_redemptions.add(red.id)
        rev = reversals.get(item.id)
        state = transfer_state(red.id)
        coupon = coupons_by_id.get(red.coupon_id)
        w_item = items_by_id.get(red.wallet_item_id)
        order = orders_by_id.get(w_item.order_id) if w_item and w_item.order_id is not None else None
        rows.append({
            "redemption_id": red.id, "coupon_id": red.coupon_id,
            "coupon_name": coupon.coupon_name if coupon else "",
            "scanned_at": red.scanned_at,
            "period": red.scanned_at.strftime("%Y-%m"),
            "basis_amount": _money(item.amount),
            "basis_note": settlement_basis_note(
                db, coupon, redemption=red, wallet_item=w_item, order=order, order_loaded=True
            ),
            "commission": _money(item.commission),
            "net_amount": _money(item.amount - item.commission),
            "state": state,
            "settlement_id": s.id,
            "reversed": rev is not None or red.revoked_at is not None,
        })
    for red in unsettled:
        if red.id in seen_redemptions:
            continue
        transfer = transfers.get(red.id)
        if red.revoked_at and transfer is None:
            continue
        coupon = coupons_by_id.get(red.coupon_id)
        w_item = items_by_id.get(red.wallet_item_id)
        order = orders_by_id.get(w_item.order_id) if w_item and w_item.order_id is not None else None
        amount = (
            Decimal(str(transfer.gross_amount))
            if red.revoked_at and transfer
            else settlement_basis(
                db,
                coupon=coupon,
                redemption=red,
                wallet_item=w_item,
                order=order,
                order_loaded=True,
                order_item_count=order_counts.get(order.id) if order is not None else None,
            )
        )
        if amount is None:
            continue
        fee = (Decimal(str(transfer.commission)) if red.revoked_at and transfer
               else (amount * redemption_commission_rate(red, rate)).quantize(CENT))
        rows.append({
            "redemption_id": red.id, "coupon_id": red.coupon_id,
            "coupon_name": coupon.coupon_name if coupon else "",
            "scanned_at": red.scanned_at,
            "period": red.scanned_at.strftime("%Y-%m"),
            "basis_amount": _money(amount),
            "basis_note": settlement_basis_note(
                db, coupon, redemption=red, wallet_item=w_item, order=order, order_loaded=True
            ),
            "commission": _money(fee),
            "net_amount": _money(amount - fee),
            "state": transfer_state(red.id),
            "settlement_id": None,
            "reversed": red.revoked_at is not None,
        })
    rows.sort(key=lambda e: e["scanned_at"] or datetime.min, reverse=True)
    total = len(rows)
    return {
        "total": total,
        "current_page": page,
        "total_pages": max(1, (total + per_page - 1) // per_page),
        "entries": rows[(page - 1) * per_page: page * per_page],
    }


# ---------- dashboard (§2.4) ----------
def _activity():
    return {
        "redemptions": 0, "gross_amount": Decimal("0"), "net_amount": Decimal("0"),
        "estimated_savings": Decimal("0"), "savings_redemptions": 0,
    }


def _record_activity(row, amount, fee, savings):
    row["redemptions"] += 1
    row["gross_amount"] += amount
    row["net_amount"] += amount - fee
    if savings is not None:
        row["estimated_savings"] += savings
        row["savings_redemptions"] += 1


def activity_totals(rows):
    result = _activity()
    for row in rows:
        for key in result:
            result[key] += (Decimal(str(row[key] or 0))
                            if isinstance(result[key], Decimal) else row[key])
    for key in ("gross_amount", "net_amount", "estimated_savings"):
        result[key] = _money(result[key])
    if not result["savings_redemptions"]:
        result["estimated_savings"] = None
    return result


def _offer_savings(coupon, amount, order_id):
    """Estimate from recorded offer terms. No basket price is stored at scan."""
    if coupon.kind != "package" and (order_id is not None or coupon.sale_price):
        # A paid voucher's order amount alone does not capture in-store spend.
        return None
    kind = (coupon.coupon_type or "").strip().lower()
    if kind == "cash":
        return coupon.cash_amount
    if kind != "price" or coupon.regular_price is None:
        return None
    if coupon.kind != "package" and coupon.discount_price is None:
        return None
    return max(Decimal("0"), coupon.regular_price - amount)


def weekly_trend(trend):
    """Group the selected UTC date window into Monday–Sunday buckets."""
    weeks = {}
    for row in trend:
        day = datetime.fromisoformat(row["date"]).date()
        monday = day - timedelta(days=day.weekday())
        weeks.setdefault(monday, []).append(row)
    return [
        {"date": rows[0]["date"], "to": rows[-1]["date"],
         "claims": sum(row["claims"] for row in rows), **activity_totals(rows)}
        for rows in weeks.values()
    ]


def rank_offers(rows):
    return sorted(rows, key=lambda row: (
        -row["redemptions"], -row["claims"], -row["gross_amount"],
        row["shop_id"], row["offer_type"], row["offer_id"],
    ))[:5]


def rank_low_conversion_offers(rows):
    return sorted(
        (row for row in rows if row["claims"] >= 5
         and row["redeemed_claims"] * 5 <= row["claims"]),
        key=lambda row: (
            -(row["claims"] - row["redeemed_claims"]), row["conversion_rate"],
            row["shop_id"], row["offer_type"], row["offer_id"],
        ),
    )[:5]


def shop_dashboard(db: Session, shop: models.Shop, days: int = 30,
                   end: datetime = None) -> dict:
    """UTC activity, settlement-basis revenue and same-window claim conversion."""
    end = end or datetime.now(timezone.utc)
    end_date = (end.astimezone(timezone.utc) if end.tzinfo else end).date()
    start_date = end_date - timedelta(days=days - 1)
    start = datetime.combine(start_date, datetime.min.time())
    stop = datetime.combine(end_date + timedelta(days=1), datetime.min.time())
    rate = effective_commission_rate(db, shop.id)
    coupons = {c.id: c for c in db.query(models.Coupon).filter_by(shop_id=shop.id)}
    branch_rows = {
        branch.id: {"branch_id": branch.id, "branch_name": branch.name, **_activity()}
        for branch in db.query(models.Branch).filter_by(shop_id=shop.id).order_by(models.Branch.id)
    }
    redemptions = (db.query(models.Redemption)
                   .filter(models.Redemption.shop_id == shop.id,
                           models.Redemption.scanned_at >= start,
                           models.Redemption.scanned_at < stop,
                           models.Redemption.revoked_at.is_(None))
                   .order_by(models.Redemption.scanned_at, models.Redemption.id).all())
    by_day = {
        (start_date + timedelta(days=i)).isoformat(): {"claims": 0, **_activity()}
        for i in range(days)
    }
    by_coupon = {}

    def coupon_row(coupon_id):
        return by_coupon.setdefault(coupon_id, {
            "claims": 0, "redeemed_claims": 0, "expired": 0, **_activity(),
        })

    wallet_ids = {r.wallet_item_id for r in redemptions}
    wallets = {}
    gift_origins = {}
    if wallet_ids:
        wallets = {item.id: item for item in db.query(models.WalletItem)
                   .join(models.Coupon, models.Coupon.id == models.WalletItem.coupon_id)
                   .filter(models.Coupon.shop_id == shop.id,
                           models.WalletItem.id.in_(wallet_ids))}
        gift_ids = [item.id for item in wallets.values() if item.source == "gift"]
        if gift_ids:
            gift_origins = dict(
                db.query(models.CouponGift.recipient_wallet_item_id, models.WalletItem)
                .join(models.WalletItem, models.WalletItem.id == models.CouponGift.sender_wallet_item_id)
                .filter(models.CouponGift.recipient_wallet_item_id.in_(gift_ids)).all()
            )

    order_keys = set()
    redeemed_claim_ids = set()
    active_user_ids = set()
    for red in redemptions:
        item = wallets.get(red.wallet_item_id)
        if item is None or item.coupon_id != red.coupon_id:
            continue
        coupon = coupons[red.coupon_id]
        amount = settlement_basis(db, coupon=coupon, redemption=red, wallet_item=item)
        if amount is None:
            continue
        if item.user_id is not None:
            active_user_ids.add(item.user_id)
        order_keys.add(('order', item.order_id) if item.order_id else ('voucher', item.id))
        fee = (amount * redemption_commission_rate(red, rate)).quantize(CENT)
        savings = _offer_savings(coupon, amount, item.order_id)
        branch_id = red.branch_id if red.branch_id in branch_rows else None
        branch = branch_rows.setdefault(
            branch_id, {"branch_id": branch_id, "branch_name": None, **_activity()})
        row = coupon_row(red.coupon_id)
        for bucket in (by_day[red.scanned_at.date().isoformat()], branch, row):
            _record_activity(bucket, amount, fee, savings)
        origin = gift_origins.get(item.id) if item.source == "gift" else item
        if (origin is not None and origin.source != "gift" and origin.coupon_id == item.coupon_id
                and origin.claimed_at and start <= origin.claimed_at < stop
                and origin.claimed_at <= red.scanned_at and origin.id not in redeemed_claim_ids):
            row["redeemed_claims"] += 1
            redeemed_claim_ids.add(origin.id)

    claim_date = func.date(models.WalletItem.claimed_at)
    cohort = (db.query(models.WalletItem)
              .join(models.Coupon, models.Coupon.id == models.WalletItem.coupon_id)
              .filter(models.Coupon.shop_id == shop.id,
                      models.WalletItem.source != "gift",
                      models.WalletItem.claimed_at >= start,
                      models.WalletItem.claimed_at < stop))
    claims = cohort.with_entities(models.WalletItem.coupon_id, claim_date,
                                  func.count(models.WalletItem.id)).group_by(
                                      models.WalletItem.coupon_id, claim_date)
    for coupon_id, day, count in claims:
        coupon_row(coupon_id)["claims"] += count
        by_day[str(day)]["claims"] += count

    expired = (cohort.filter(
        models.WalletItem.status == 3,
        ~db.query(models.CouponGift).filter(
            models.CouponGift.sender_wallet_item_id == models.WalletItem.id,
            models.CouponGift.recipient_wallet_item_id.is_not(None)).exists())
        .with_entities(models.WalletItem.coupon_id, func.count(models.WalletItem.id))
        .group_by(models.WalletItem.coupon_id))
    for coupon_id, count in expired:
        coupon_row(coupon_id)["expired"] = count

    def conversion(row):
        return row["redeemed_claims"] / row["claims"] if row["claims"] else None

    coupon_results = []
    offer_groups = {}
    for coupon_id, row in sorted(by_coupon.items()):
        coupon = coupons[coupon_id]
        result = {**row, **activity_totals([row]), "conversion_rate": conversion(row)}
        coupon_results.append({
            "coupon_id": coupon.id, "coupon_name": coupon.coupon_name, **result,
        })
        # Package edits create a new voucher template for the same offer.
        offer_type = "package" if coupon.package_id is not None else "coupon"
        offer_id = coupon.package_id if offer_type == "package" else coupon.id
        offer_groups.setdefault((offer_type, offer_id), []).append(result)

    package_ids = [offer_id for kind, offer_id in offer_groups if kind == "package"]
    package_names = dict(db.query(Package.id, Package.name).filter(
        Package.shop_id == shop.id, Package.id.in_(package_ids)).all()) if package_ids else {}
    offers = []
    for (kind, offer_id), rows in offer_groups.items():
        offer = {
            "shop_id": shop.id, "shop_name": shop.name, "offer_type": kind,
            "offer_id": offer_id,
            "offer_name": package_names.get(offer_id) if kind == "package"
            else coupons[offer_id].coupon_name,
            "claims": sum(row["claims"] for row in rows),
            "redeemed_claims": sum(row["redeemed_claims"] for row in rows),
            **activity_totals(rows),
        }
        offers.append({**offer, "conversion_rate": conversion(offer)})

    trend = [{"date": day, "claims": row["claims"], **activity_totals([row])}
             for day, row in by_day.items()]
    activity = activity_totals(by_day.values())
    totals = {
        **activity, "redeemed_orders": len(order_keys),
        "commission": _money(sum(row["gross_amount"] - row["net_amount"]
                                for row in by_day.values())),
        "avg_order_value": _money(Decimal(str(activity["gross_amount"])) / len(order_keys))
        if order_keys else 0,
        "claims": sum(row["claims"] for row in coupon_results),
        "redeemed_claims": len(redeemed_claim_ids),
    }
    low_conv = rank_low_conversion_offers(offers)
    diagnostics = _shop_operating_diagnostics(
        db,
        shop_ids=[shop.id],
        stop=stop,
        active_user_ids=active_user_ids,
        totals=totals,
        low_conversion_count=len(low_conv),
    )
    return {
        "shop_id": shop.id, "shop_name": shop.name,
        "period": {"from": start_date.isoformat(), "to": end_date.isoformat(), "days": days},
        "totals": {**totals, "conversion_rate": conversion(totals)},
        "trend": trend, "weekly_trend": weekly_trend(trend),
        "coupons": coupon_results, "top_offers": rank_offers(offers),
        "low_conversion_offers": low_conv,
        "diagnostics": diagnostics,
        "branches": [
            {"branch_id": row["branch_id"], "branch_name": row["branch_name"],
             **activity_totals([row])}
            for row in sorted(branch_rows.values(), key=lambda row: (
                row["branch_id"] is None, -row["redemptions"], row["branch_id"] or 0))
        ],
    }


def build_operating_diagnostics(
    *,
    claims: int,
    redeemed_claims: int,
    redemptions: int,
    redeemed_orders: int,
    avg_order_value: float,
    low_conversion_count: int,
    unique_customers: int,
    repeat_customers: int,
    rating_overall: float | None,
    taste: float | None,
    ambience: float | None,
    service: float | None,
    review_count: int,
    unreplied_reviews: int,
    has_stamp_card: bool,
) -> dict:
    """Zero-compute deterministic rule engine evaluating merchant operating health
    across conversion rate, repeat customer retention, and 3D diner ratings."""
    conv_rate = round(redeemed_claims / claims, 4) if claims > 0 else None
    if claims <= 0:
        conv_status = "no_data"
        conv_score = None
    elif conv_rate >= 0.40:
        conv_status = "strong"
        conv_score = min(100.0, max(70.0, (conv_rate / 0.55) * 100.0))
    elif conv_rate >= 0.25:
        conv_status = "steady"
        conv_score = min(82.0, max(45.0, (conv_rate / 0.55) * 100.0))
    else:
        conv_status = "needs_boost"
        conv_score = max(18.0, (conv_rate / 0.55) * 100.0)

    repeat_rate = (
        round(repeat_customers / unique_customers, 4)
        if unique_customers > 0
        else None
    )
    if unique_customers <= 0:
        repeat_status = "no_data"
        repeat_score = None
    elif repeat_rate >= 0.30:
        repeat_status = "strong"
        repeat_score = min(100.0, (repeat_rate / 0.42) * 100.0 + (6.0 if has_stamp_card else 0.0))
    elif repeat_rate >= 0.15:
        repeat_status = "steady"
        repeat_score = min(84.0, max(48.0, (repeat_rate / 0.42) * 100.0 + (6.0 if has_stamp_card else 0.0)))
    else:
        repeat_status = "needs_boost"
        repeat_score = max(22.0, (repeat_rate / 0.42) * 100.0 + (8.0 if has_stamp_card else 0.0))

    weakest_dim = None
    has_rating = review_count > 0 and rating_overall is not None
    if has_rating:
        sub_dims = [
            (k, float(v))
            for k, v in (("taste", taste), ("ambience", ambience), ("service", service))
            if v is not None
        ]
        if sub_dims:
            min_dim, min_val = min(sub_dims, key=lambda pair: pair[1])
            max_val = max(pair[1] for pair in sub_dims)
            if min_val < 4.4 or (max_val - min_val) >= 0.35:
                weakest_dim = min_dim
        if rating_overall >= 4.5 and unreplied_reviews == 0:
            rating_status = "strong"
        elif rating_overall >= 4.0:
            rating_status = "steady"
        else:
            rating_status = "needs_attention"
        penalty = min(15.0, unreplied_reviews * 3.0)
        rating_score = min(
            100.0, max(18.0, ((float(rating_overall) - 2.5) / 2.5) * 100.0 - penalty)
        )
    else:
        rating_status = "no_data"
        rating_score = None

    weighted_parts = []
    if conv_score is not None:
        weighted_parts.append((conv_score, 0.40))
    if repeat_score is not None:
        weighted_parts.append((repeat_score, 0.30))
    if rating_score is not None:
        weighted_parts.append((rating_score, 0.30))

    if not weighted_parts:
        health_score = None
        health_band = "insufficient_data"
    else:
        total_w = sum(w for _, w in weighted_parts)
        health_score = int(round(sum(s * w for s, w in weighted_parts) / total_w))
        health_band = (
            "excellent"
            if health_score >= 80
            else ("steady" if health_score >= 60 else "attention")
        )

    suggestions = []

    # 1. Conversion prescription
    if (claims > 0 and conv_rate is not None and conv_rate < 0.35) or low_conversion_count > 0:
        pct_text = f"{conv_rate * 100:.1f}%" if conv_rate is not None else "偏低"
        pct_en = f"{conv_rate * 100:.1f}%" if conv_rate is not None else "low"
        low_note_zh = f"（含 {low_conversion_count} 款高領低核優惠）" if low_conversion_count > 0 else ""
        low_note_en = f" ({low_conversion_count} low-conversion offers)" if low_conversion_count > 0 else ""
        suggestions.append({
            "code": "boost_offpeak_conversion",
            "dimension": "conversion",
            "priority": "high",
            "title_zh": "核銷轉化待提振：增設下午茶／尾市快閃券",
            "title_en": "Boost conversion with an off-peak flash deal",
            "detail_zh": f"本期領券核銷率 {pct_text}{low_note_zh}，建議加推 14:30–17:00 免預約快閃折扣券縮短到店猶豫期。",
            "detail_en": f"Cohort conversion is {pct_en}{low_note_en}. Add a walk-in off-peak flash deal to turn claims into store visits.",
            "action_kind": "draft_coupon",
            "action_label_zh": "一鍵開立閒時 75 折閃購券",
            "action_label_en": "Draft 25% off flash voucher",
            "draft_coupon": {
                "coupon_name": "閒時 75 折快閃堂食券",
                "name_en": "Off-Peak 25% Off Flash Coupon",
                "coupon_type": "Discount",
                "percentage": 75,
                "min_spend": 0,
                "per_user_limit": 1,
                "refund_policy": "anytime",
                "additional_terms": "限 14:30–17:00 下午茶及 20:30 後尾市堂食使用，免預約。",
            },
        })
    elif claims < 10:
        suggestions.append({
            "code": "expand_commuter_claims",
            "dimension": "conversion",
            "priority": "medium",
            "title_zh": "擴大派券曝光：上架港鐵商圈迎新滿減券",
            "title_en": "Grow claim pool with a commuter welcome voucher",
            "detail_zh": f"本期累計領券 {claims} 張，建議增設門檻親民的滿減迎新券吸納附近港鐵站及寫字樓新客。",
            "detail_en": f"{claims} claims recorded in this period. Launch an accessible cash voucher for nearby MTR commuters.",
            "action_kind": "draft_coupon",
            "action_label_zh": "一鍵開立滿 HK$120 減 HK$25 迎新券",
            "action_label_en": "Draft Spend HK$120 Save HK$25",
            "draft_coupon": {
                "coupon_name": "迎新滿 HK$120 減 HK$25",
                "name_en": "Welcome Spend HK$120 Save HK$25",
                "coupon_type": "Cash",
                "cash_amount": 25,
                "min_spend": 120,
                "per_user_limit": 1,
                "refund_policy": "anytime",
                "additional_terms": "堂食消費滿 HK$120 立減 HK$25，免預約即領即用。",
            },
        })
    else:
        aov_zh = f"（現時平均客單 HK${avg_order_value:.0f}）" if redeemed_orders > 0 and avg_order_value > 0 else ""
        aov_en = f" (current avg order HK${avg_order_value:.0f})" if redeemed_orders > 0 and avg_order_value > 0 else ""
        suggestions.append({
            "code": "upsell_two_person_bundle",
            "dimension": "conversion",
            "priority": "low",
            "title_zh": "核銷效率理想：加推雙人分享套餐拉升客單",
            "title_en": "Strong conversion: launch a 2-person set to lift basket size",
            "detail_zh": f"本期核銷率達 {conv_rate * 100:.1f}%{aov_zh}，可趁勢推出雙人分享套餐券放大整桌收益。",
            "detail_en": f"Healthy {conv_rate * 100:.1f}% conversion rate{aov_en}. Add a 2-person shareable bundle to grow revenue per table.",
            "action_kind": "packages",
            "action_label_zh": "一鍵複製雙人分享套餐券",
            "action_label_en": "Draft 2-person shareable deal",
            "draft_coupon": {
                "coupon_name": "人氣雙人堂食分享套餐券",
                "name_en": "Signature 2-Person Dine-In Deal",
                "coupon_type": "Price",
                "regular_price": 298,
                "discount_price": 198,
                "min_spend": 0,
                "per_user_limit": 2,
                "refund_policy": "anytime",
                "additional_terms": "適用平日午市及晚市堂食，免收加一服務費。",
            },
        })

    # 2. Repeat-customer retention prescription
    if unique_customers > 0 and repeat_rate is not None and repeat_rate < 0.25:
        stamp_tip_zh = (
            "並配合店內印花卡累積回訪動力"
            if has_stamp_card
            else "或同步開通店舖印花卡鎖定熟客"
        )
        stamp_tip_en = (
            "paired with your active stamp card"
            if has_stamp_card
            else "and consider activating a stamp card"
        )
        suggestions.append({
            "code": "boost_repeat_visits",
            "dimension": "repeat",
            "priority": "high" if not has_stamp_card else "medium",
            "title_zh": "提升熟客回頭率：派發 14 日內次訪回贈券",
            "title_en": "Lift repeat visits with a 14-day bounce-back voucher",
            "detail_zh": f"期內到店客群復購率為 {repeat_rate * 100:.1f}%（{repeat_customers}/{unique_customers} 位），建議派發次訪滿減券{stamp_tip_zh}。",
            "detail_en": f"Repeat customer rate is {repeat_rate * 100:.1f}% ({repeat_customers}/{unique_customers}). Offer a 14-day return voucher {stamp_tip_en}.",
            "action_kind": "draft_coupon",
            "action_label_zh": "一鍵開立熟客回訪減 HK$30 券",
            "action_label_en": "Draft HK$30 repeat-visit voucher",
            "draft_coupon": {
                "coupon_name": "熟客回訪滿 HK$150 減 HK$30",
                "name_en": "Returning Guest Spend HK$150 Save HK$30",
                "coupon_type": "Cash",
                "cash_amount": 30,
                "min_spend": 150,
                "per_user_limit": 2,
                "refund_policy": "anytime",
                "additional_terms": "限到店核銷後 14 日內回訪堂食使用，免預約。",
            },
        })
    elif unique_customers > 0 and repeat_rate is not None:
        suggestions.append({
            "code": "maintain_vip_retention",
            "dimension": "repeat",
            "priority": "low",
            "title_zh": "熟客黏性穩健：以多人聚餐套餐帶動舊客帶新客",
            "title_en": "Healthy loyalty: use group sets for word-of-mouth referrals",
            "detail_zh": f"期內復購客群佔比達 {repeat_rate * 100:.1f}%（{repeat_customers}/{unique_customers} 位），適合上架 2–4 人聚餐套餐鼓勵熟客帶朋友回訪。",
            "detail_en": f"{repeat_rate * 100:.1f}% of visiting diners ({repeat_customers}/{unique_customers}) are repeat guests. Add 2-4 person sets to encourage referrals.",
            "action_kind": "packages",
            "action_label_zh": "前往套餐工作台配置聚餐餐牌",
            "action_label_en": "Open Package Builder",
        })

    # 3. 3D Rating & Review engagement prescription
    dim_labels_zh = {
        "taste": "口味出品（出餐溫度與招牌菜穩定度）",
        "ambience": "環境體驗（卡位整潔與冷氣抽風）",
        "service": "服務效率（掃碼核銷流暢度與斟茶招呼）",
    }
    dim_labels_en = {
        "taste": "taste & dish consistency",
        "ambience": "ambience & seating comfort",
        "service": "service & QR scan speed",
    }
    if not has_rating:
        suggestions.append({
            "code": "seed_verified_reviews",
            "dimension": "rating",
            "priority": "medium",
            "title_zh": "累積真實口碑：引導到店客人完成 10 秒核銷食評",
            "title_en": "Build trust badges with verified post-visit reviews",
            "detail_zh": "目前尚未累積公開評分，店員核銷後可提醒顧客填寫 10 秒評價領取 +15 Q Points，快速點亮店舖星級標籤。",
            "detail_en": "No public ratings yet. Remind diners after QR scan that a 10-second review earns +15 Q Points.",
            "action_kind": "none",
        })
    elif rating_overall < 4.3 or weakest_dim is not None or unreplied_reviews > 0:
        parts_zh = []
        parts_en = []
        if weakest_dim is not None:
            sub_val = {"taste": taste, "ambience": ambience, "service": service}.get(weakest_dim)
            parts_zh.append(f"三維評分中以{dim_labels_zh[weakest_dim]}（{sub_val:.1f} 分）最具提升空間")
            parts_en.append(f"{dim_labels_en[weakest_dim]} ({sub_val:.1f}★) is your weakest dimension")
        else:
            parts_zh.append(f"目前綜合評分 {rating_overall:.1f} 分（共 {review_count} 條食評）")
            parts_en.append(f"Overall rating is {rating_overall:.1f}★ across {review_count} reviews")
        if unreplied_reviews > 0:
            parts_zh.append(f"另有 {unreplied_reviews} 條真實食評待店東回覆，及時致謝可提升新客買券轉化")
            parts_en.append(f"{unreplied_reviews} verified reviews await a merchant reply to boost buyer trust")
        suggestions.append({
            "code": "improve_rating_and_replies",
            "dimension": "rating",
            "priority": "high" if (rating_overall < 4.2 or unreplied_reviews >= 3) else "medium",
            "title_zh": "口碑精細化運營：跟進待回覆食評與體驗短板",
            "title_en": "Reputation focus: reply to reviews and shore up weak spots",
            "detail_zh": "；".join(parts_zh) + "。",
            "detail_en": "; ".join(parts_en) + ".",
            "action_kind": "reviews" if unreplied_reviews > 0 else "none",
            **(
                {
                    "action_label_zh": f"去回覆待處理食評（{unreplied_reviews} 條）",
                    "action_label_en": f"Reply to pending reviews ({unreplied_reviews})",
                }
                if unreplied_reviews > 0
                else {}
            ),
        })
    else:
        suggestions.append({
            "code": "leverage_high_reputation",
            "dimension": "rating",
            "priority": "low",
            "title_zh": "高分口碑護城河：將好評招牌菜置頂至套餐標題",
            "title_en": "High rating moat: spotlight top-rated dishes in package titles",
            "detail_zh": f"綜合評分達 {rating_overall:.1f} 星（{review_count} 條食評全數已跟進），建議於套餐封面及推廣文案突出高評招牌菜。",
            "detail_en": f"Strong {rating_overall:.1f}★ rating ({review_count} reviews, all replied). Highlight signature dishes in package titles and social copy.",
            "action_kind": "packages",
            "action_label_zh": "用港味文案生成器推廣好評套餐",
            "action_label_en": "Promote top sets in Package Studio",
        })

    priority_rank = {"high": 0, "medium": 1, "low": 2}
    suggestions.sort(key=lambda item: (priority_rank.get(item["priority"], 9), item["code"]))

    return {
        "engine": "rule_v1_zero_compute",
        "health_score": health_score,
        "health_band": health_band,
        "dimensions": {
            "conversion": {
                "claims": claims,
                "redeemed_claims": redeemed_claims,
                "redemptions": redemptions,
                "rate": conv_rate,
                "low_conversion_count": low_conversion_count,
                "status": conv_status,
            },
            "repeat": {
                "unique_customers": unique_customers,
                "repeat_customers": repeat_customers,
                "rate": repeat_rate,
                "has_stamp_card": has_stamp_card,
                "status": repeat_status,
            },
            "rating": {
                "overall": round(float(rating_overall), 2) if rating_overall is not None else None,
                "taste": round(float(taste), 2) if taste is not None else None,
                "ambience": round(float(ambience), 2) if ambience is not None else None,
                "service": round(float(service), 2) if service is not None else None,
                "review_count": review_count,
                "unreplied_reviews": unreplied_reviews,
                "weakest_dimension": weakest_dim,
                "status": rating_status,
            },
        },
        "suggestions": suggestions[:3],
    }


def _shop_operating_diagnostics(
    db: Session,
    *,
    shop_ids: list[int],
    stop: datetime,
    active_user_ids: set[int] | None,
    totals: dict,
    low_conversion_count: int,
    start: datetime | None = None,
) -> dict:
    """Query repeat customer cohort, 3D ShopRating, unreplied review count, and
    stamp card availability in batched SQL queries across one or more shops."""
    if not shop_ids:
        return build_operating_diagnostics(
            claims=0,
            redeemed_claims=0,
            redemptions=0,
            redeemed_orders=0,
            avg_order_value=0.0,
            low_conversion_count=0,
            unique_customers=0,
            repeat_customers=0,
            rating_overall=None,
            taste=None,
            ambience=None,
            service=None,
            review_count=0,
            unreplied_reviews=0,
            has_stamp_card=False,
        )

    if active_user_ids is None:
        q = (
            db.query(models.WalletItem.user_id)
            .join(models.Redemption, models.Redemption.wallet_item_id == models.WalletItem.id)
            .outerjoin(Order, Order.id == models.WalletItem.order_id)
            .filter(
                models.Redemption.shop_id.in_(shop_ids),
                models.Redemption.scanned_at < stop,
                models.Redemption.revoked_at.is_(None),
                or_(Order.id.is_(None), Order.refund_status != "refunded"),
            )
        )
        if start is not None:
            q = q.filter(models.Redemption.scanned_at >= start)
        active_user_ids = {uid for (uid,) in q.distinct().all() if uid is not None}

    unique_customers = len(active_user_ids)
    repeat_customers = 0
    if active_user_ids:
        prior_counts = dict(
            db.query(models.WalletItem.user_id, func.count(models.Redemption.id))
            .join(models.Redemption, models.Redemption.wallet_item_id == models.WalletItem.id)
            .outerjoin(Order, Order.id == models.WalletItem.order_id)
            .filter(
                models.Redemption.shop_id.in_(shop_ids),
                models.Redemption.scanned_at < stop,
                models.Redemption.revoked_at.is_(None),
                models.WalletItem.user_id.in_(active_user_ids),
                or_(Order.id.is_(None), Order.refund_status != "refunded"),
            )
            .group_by(models.WalletItem.user_id)
            .all()
        )
        repeat_customers = sum(1 for cnt in prior_counts.values() if cnt >= 2)

    ratings = (
        db.query(ShopRating)
        .filter(ShopRating.shop_id.in_(shop_ids), ShopRating.review_count > 0)
        .all()
    )
    review_count = sum(int(r.review_count or 0) for r in ratings)
    if review_count > 0:
        def _weighted(attr: str):
            vals = [(getattr(r, attr), int(r.review_count or 0)) for r in ratings if getattr(r, attr) is not None]
            denom = sum(w for _, w in vals)
            return sum(float(v) * w for v, w in vals) / denom if denom > 0 else None

        rating_overall = _weighted("overall")
        taste = _weighted("taste")
        ambience = _weighted("ambience")
        service = _weighted("service")
    else:
        rating_overall = taste = ambience = service = None

    unreplied_reviews = (
        db.query(func.count(Review.id))
        .filter(
            Review.shop_id.in_(shop_ids),
            Review.status == "visible",
            or_(Review.reply_text.is_(None), Review.reply_text == ""),
        )
        .scalar()
        or 0
    )
    has_stamp_card = (
        db.query(StampCampaign.id)
        .filter(
            StampCampaign.shop_id.in_(shop_ids),
            StampCampaign.status == "active",
            StampCampaign.valid_to >= stop - timedelta(days=1),
        )
        .first()
        is not None
    )

    return build_operating_diagnostics(
        claims=int(totals.get("claims") or 0),
        redeemed_claims=int(totals.get("redeemed_claims") or 0),
        redemptions=int(totals.get("redemptions") or 0),
        redeemed_orders=int(totals.get("redeemed_orders") or 0),
        avg_order_value=float(totals.get("avg_order_value") or 0.0),
        low_conversion_count=low_conversion_count,
        unique_customers=unique_customers,
        repeat_customers=repeat_customers,
        rating_overall=rating_overall,
        taste=taste,
        ambience=ambience,
        service=service,
        review_count=review_count,
        unreplied_reviews=int(unreplied_reviews),
        has_stamp_card=has_stamp_card,
    )


_WEEKLY_COMPARISON_FIELDS = (
    "claims", "redemptions", "redeemed_claims", "gross_amount", "commission", "net_amount",
)


def shop_weekly_report(db: Session, shop: models.Shop, *, as_of: datetime = None) -> dict:
    """Compare adjacent completed UTC calendar weeks in existing dashboard terms."""
    as_of = as_of or _now()
    if as_of.tzinfo is not None:
        as_of = as_of.astimezone(timezone.utc)
    today = as_of.date()
    current_monday = today - timedelta(days=today.weekday())
    current_end = current_monday - timedelta(days=1)
    previous_end = current_end - timedelta(days=7)

    def period_ending(sunday):
        dashboard = shop_dashboard(db, shop, days=7,
                                   end=datetime.combine(sunday, datetime.min.time()))
        return {"period": dashboard["period"], "totals": dashboard["totals"]}

    current = period_ending(current_end)
    previous = period_ending(previous_end)
    current_totals, previous_totals = current["totals"], previous["totals"]

    def compare(field):
        new = current_totals[field]
        prior = Decimal(str(previous_totals[field]))
        delta = Decimal(str(new)) - prior
        return {"delta": int(delta) if isinstance(new, int) else float(delta),
                "percent": float((delta * 100 / prior).quantize(CENT)) if prior else None}

    def rate(totals):
        return Decimal(totals["redeemed_claims"]) / totals["claims"] if totals["claims"] else None

    cur_rate, prev_rate = rate(current_totals), rate(previous_totals)
    shift = (((cur_rate - prev_rate) * 100).quantize(CENT)
             if cur_rate is not None and prev_rate is not None else None)
    return {
        "shop_id": shop.id, "shop_name": shop.name, "currency": "HKD", "timezone": "UTC",
        "current": current, "previous": previous,
        "changes": {**{field: compare(field) for field in _WEEKLY_COMPARISON_FIELDS},
                    "conversion_percentage_points": float(shift) if shift is not None else None},
    }


# ---------- settlement generation (shared core, §2.3) ----------
def generate_settlement_for_shop(db: Session, shop: models.Shop,
                                 period: str, actor_id=None,
                                 commission_rate=None):
    """The one generation implementation, shared by the admin manual
    endpoint (POST /admin/settlements/generate) and the monthly
    scheduler sweep. Same checks, same basis, same 409 on duplicates.

    Returns (settlement, [(redemption, amount), ...]). Commits.
    Raises HTTPException(400) on a rate mismatch, (409) when the
    settlement already exists (including a concurrent insert racing
    past the pre-check).
    """
    lock_shop(db, shop.id)
    rate = effective_commission_rate(db, shop.id)
    if (commission_rate is not None
            and Decimal(str(commission_rate)) != rate):
        raise HTTPException(
            status_code=400,
            detail="传入的佣金率与生效费率不一致（生效费率 %s）" % rate)
    existing = (db.query(Settlement)
                .filter(Settlement.shop_id == shop.id,
                        Settlement.period == period).first())
    if existing is not None:
        raise HTTPException(status_code=409, detail="此商户此結算週期已有結算單")
    start, end = _period_bounds(period)
    redemptions = (db.query(models.Redemption)
                   .filter(models.Redemption.shop_id == shop.id,
                           models.Redemption.scanned_at >= start,
                           models.Redemption.scanned_at < end,
                           models.Redemption.revoked_at.is_(None),
                           ~models.Redemption.id.in_(db.query(SettlementItem.redemption_id)))
                   .order_by(models.Redemption.id).all())
    items_by_id, coupons_by_id, orders_by_id, order_counts = (
        _preload_redemption_context(db, redemptions)
    )
    gross = Decimal("0")
    items = []
    for r in redemptions:
        coupon = coupons_by_id.get(r.coupon_id)
        w_item = items_by_id.get(r.wallet_item_id)
        order = orders_by_id.get(w_item.order_id) if w_item and w_item.order_id is not None else None
        amount = settlement_basis(
            db,
            coupon,
            redemption=r,
            wallet_item=w_item,
            order=order,
            order_loaded=True,
            order_item_count=order_counts.get(order.id) if order is not None else None,
        )
        if amount is None:
            continue  # refunded order: never settles
        gross += amount
        items.append((r, amount))
    commission = sum(((amount * redemption_commission_rate(r, rate)).quantize(CENT)
                      for r, amount in items), Decimal("0"))
    net = gross - commission
    settlement = Settlement(
        shop_id=shop.id, period=period, period_start=start,
        period_end=end, redemption_count=len(items), gross_amount=gross,
        commission_rate=rate, commission=commission, net_amount=net,
        status="pending", generated_by=actor_id)
    db.add(settlement)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise HTTPException(
            status_code=409,
            detail="此商户此結算週期已有結算單（重複生成衝突），請查詢已有結算單")
    for r, amount in items:
        db.add(SettlementItem(
            settlement_id=settlement.id, redemption_id=r.id,
            coupon_id=r.coupon_id, amount=amount,
            commission=(amount * redemption_commission_rate(r, rate)).quantize(CENT)))
    if actor_id is not None:
        from .models_line_b import AdminAuditLog
        configured = (db.query(MerchantCommissionRate)
                      .filter(MerchantCommissionRate.shop_id == shop.id)
                      .first())
        db.add(AdminAuditLog(admin_id=actor_id, action="settlement.generate",
                             target_type="settlement", target_id=settlement.id,
                             detail=f"shop_id={shop.id}; period={period}; "
                             f"redemptions={len(items)}; gross={gross}; rate={rate}"
                             + ("; 无商户费率配置，使用默认 10%"
                                if configured is None else "; 使用商户配置费率")))
    db.commit()
    db.refresh(settlement)
    return settlement, items


def sweep_monthly_settlements(db: Session, period: str = None) -> dict:
    """Generate `period` (default: last month, UTC) settlements for
    every shop with redemptions in that period. One bad shop never
    blocks the rest; a second run is a no-op (409 -> skipped).

    This is the sweep the monthly-settlements scheduler job runs; the
    admin manual endpoint stays as the backfill path.
    """
    period = period or _previous_period()
    start, end = _period_bounds(period)
    shop_ids = [s for (s,) in
                db.query(models.Redemption.shop_id)
                .filter(models.Redemption.scanned_at >= start,
                        models.Redemption.scanned_at < end,
                        models.Redemption.revoked_at.is_(None))
                .distinct().order_by(models.Redemption.shop_id).all()]
    generated = skipped = failed = 0
    failures = []
    for shop_id in shop_ids:
        shop = db.get(models.Shop, shop_id)
        if shop is None:
            continue
        try:
            generate_settlement_for_shop(db, shop, period, actor_id=None)
            generated += 1
        except HTTPException as e:
            db.rollback()
            if (e.status_code == 409 and db.query(Settlement.id)
                    .filter_by(shop_id=shop_id, period=period).first()):
                skipped += 1
            else:
                failed += 1
                failures.append({"shop_id": shop_id, "error": e.detail})
                logger.exception("monthly settlement failed shop=%s "
                                 "period=%s", shop_id, period)
        except Exception:
            db.rollback()
            failed += 1
            failures.append({"shop_id": shop_id, "error": "job failed; see server log"})
            logger.exception("monthly settlement failed shop=%s period=%s",
                             shop_id, period)
    return {"period": period, "generated": generated, "skipped": skipped,
            "failed": failed, "failures": failures}


def catch_up_monthly_settlements(db: Session) -> dict:
    """Retry every missing closed-month statement after downtime or failure."""
    now = _now()
    cutoff = datetime(now.year, now.month, 1)
    periods = (db.query(models.Redemption.shop_id,
                        extract('year', models.Redemption.scanned_at),
                        extract('month', models.Redemption.scanned_at))
               .outerjoin(models.WalletItem, models.WalletItem.id == models.Redemption.wallet_item_id)
               .outerjoin(Order, Order.id == models.WalletItem.order_id)
               .filter(models.Redemption.scanned_at < cutoff,
                       models.Redemption.revoked_at.is_(None),
                       or_(Order.id.is_(None), Order.refund_status != 'refunded'),
                       ~models.Redemption.id.in_(db.query(SettlementItem.redemption_id)))
               .distinct().all())
    existing = set(db.query(Settlement.shop_id, Settlement.period).all())
    blocked = sorted({(shop_id, f'{int(year):04d}-{int(month):02d}')
                      for shop_id, year, month in periods
                      if (shop_id, f'{int(year):04d}-{int(month):02d}') in existing})
    if blocked:
        logger.warning('Monthly catch-up found %d existing periods with unmatched redemptions: %s',
                       len(blocked), blocked)
    missing = sorted({(shop_id, f'{int(year):04d}-{int(month):02d}')
                      for shop_id, year, month in periods
                      if (shop_id, f'{int(year):04d}-{int(month):02d}') not in existing})
    results_by_period = {}
    for shop_id, period in missing:
        result = results_by_period.setdefault(period, {
            'period': period, 'generated': 0, 'skipped': 0, 'failed': 0, 'failures': []})
        shop = db.get(models.Shop, shop_id)
        if shop is None:
            result['failed'] += 1
            result['failures'].append({'shop_id': shop_id, 'error': 'shop not found'})
            continue
        try:
            generate_settlement_for_shop(db, shop, period)
            result['generated'] += 1
        except HTTPException as exc:
            db.rollback()
            if (exc.status_code == 409 and db.query(Settlement.id)
                    .filter_by(shop_id=shop_id, period=period).first()):
                result['skipped'] += 1
            else:
                result['failed'] += 1
                result['failures'].append({'shop_id': shop_id, 'error': exc.detail})
                logger.exception('monthly catch-up failed shop=%s period=%s', shop_id, period)
        except Exception:
            db.rollback()
            result['failed'] += 1
            result['failures'].append({'shop_id': shop_id, 'error': 'job failed; see server log'})
            logger.exception('monthly catch-up failed shop=%s period=%s', shop_id, period)
    results = list(results_by_period.values())
    return {"periods": results,
            "blocked_existing_periods": [{"shop_id": shop_id, "period": period}
                                         for shop_id, period in blocked],
            "generated": sum(result['generated'] for result in results),
            "skipped": sum(result['skipped'] for result in results),
            "failed": sum(result['failed'] for result in results)}


# ---------- CSV export ----------
def settlements_csv(rows) -> "PlainTextResponse":
    """Settlement-list CSV (same ?format=csv pattern as the redemption
    export). `rows` are _settlement_out dicts."""
    from fastapi.responses import PlainTextResponse
    from .shared import sanitize_csv_cell
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["id", "shop_id", "shop_name", "period", "redemption_count",
                "gross_amount", "commission", "net_amount",
                "transferred_net", "outstanding_net", "status"])
    for s in rows:
        w.writerow([sanitize_csv_cell(v) for v in (
                    s["id"], s["shop_id"], s["shop_name"], s["period"],
                    s["redemption_count"], s["gross_amount"], s["commission"],
                    s["net_amount"], s["transferred_net"],
                    s["outstanding_net"], s["status"])])
    return PlainTextResponse(buf.getvalue(), media_type="text/csv; charset=utf-8")


def settlement_items_csv(settlement_id: int, period: str, items) -> "PlainTextResponse":
    """Per-line CSV for one settlement (basis_note included, §2.5)."""
    from fastapi.responses import PlainTextResponse
    from .shared import sanitize_csv_cell
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["settlement_id", "period", "redemption_id", "coupon_id",
                "coupon_name", "amount", "commission", "basis_note"])
    for item in items:
        w.writerow([sanitize_csv_cell(v) for v in (
                    settlement_id, period, item["redemption_id"],
                    item["coupon_id"], item.get("coupon_name", ""),
                    item["amount"], item["commission"],
                    item.get("basis_note", ""))])
    return PlainTextResponse(buf.getvalue(), media_type="text/csv; charset=utf-8")
