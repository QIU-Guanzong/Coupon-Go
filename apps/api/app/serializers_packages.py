"""Serializers for line C (packages / orders / payments / refunds)."""
import json

from fastapi import HTTPException
from sqlalchemy import and_, func
from sqlalchemy.orm import Session

from . import config, models
from .cashback_service import dinein_offer_eligible
from .offer_decision import package_decision
from .package_templates import current_package_coupon
from .order_allocation import wallet_order_consistent
from .models_line_b import Review, ReviewHelpfulVote, ShopRating
from .models_line_f import Settlement, SettlementItem, SettlementReversal
from .models_packages import LatePaymentRefund, Order, Package, Payment, Refund
from .serializers import _json_list, _json_value, coupon_branch_ids

REFUND_POLICY_TEXT = {
    "anytime": "未使用隨時退，過期自動退",
    "expiry_only": "僅過期自動退，過期前不設手動退款",
    "non_refundable": "特價券，不設退款",
}


def _parse_json(raw, default):
    try:
        value = json.loads(raw) if raw else default
        return value if value is not None else default
    except (ValueError, TypeError):
        return default


def _branch_out(b) -> dict:
    # Same shape as home.shop_details / get-nearest-branchs.
    return {
        "id": b.id,
        "branch_id": b.id,
        "shop_id": b.shop_id,
        "branch_name": b.name,
        "address": b.address or "",
        "phone": b.phone or "",
        "latitude": float(b.latitude) if getattr(b, "latitude", None) is not None else None,
        "longitude": float(b.longitude) if getattr(b, "longitude", None) is not None else None,
    }


def _shop_rating_distribution(db: Session, shop_id: int) -> dict[str, int]:
    dist = {"1": 0, "2": 0, "3": 0, "4": 0, "5": 0}
    rows = (
        db.query(Review.overall)
        .filter(Review.shop_id == shop_id, Review.status == "visible")
        .all()
    )
    for (overall,) in rows:
        star = max(1, min(5, round(overall)))
        dist[str(star)] += 1
    return dist


def _shop_popular_tags(db: Session, shop_id: int, limit: int = 8) -> list[dict]:
    rows = (
        db.query(Review.tags)
        .filter(Review.shop_id == shop_id, Review.status == "visible")
        .all()
    )
    counts: dict[str, int] = {}
    for (raw,) in rows:
        parsed = _parse_json(raw, [])
        if not isinstance(parsed, list):
            continue
        seen: set[str] = set()
        for t in parsed:
            tag = str(t or "").strip()
            if tag and tag not in seen:
                seen.add(tag)
                counts[tag] = counts.get(tag, 0) + 1
    ranked = sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))[:limit]
    return [{"tag": k, "count": v} for k, v in ranked]


def _review_enrichment(db: Session, review_ids: list[int], user_id: int | None = None):
    if not review_ids:
        return {}, set(), {}
    from datetime import timedelta, timezone

    counts = dict(
        db.query(ReviewHelpfulVote.review_id, func.count(ReviewHelpfulVote.id))
        .filter(ReviewHelpfulVote.review_id.in_(review_ids))
        .group_by(ReviewHelpfulVote.review_id)
        .all()
    )
    helped = (
        {
            rid
            for (rid,) in db.query(ReviewHelpfulVote.review_id)
            .filter(
                ReviewHelpfulVote.review_id.in_(review_ids),
                ReviewHelpfulVote.user_id == user_id,
            )
            .all()
        }
        if user_id is not None
        else set()
    )
    redemption, coupon = models.Redemption, models.Coupon
    label_rows = (
        db.query(Review.id, redemption.scanned_at, coupon.coupon_name)
        .join(
            redemption,
            and_(
                redemption.id == Review.redemption_id,
                redemption.shop_id == Review.shop_id,
                redemption.wallet_item_id == Review.wallet_item_id,
            ),
        )
        .outerjoin(
            coupon,
            and_(
                coupon.id == redemption.coupon_id,
                coupon.shop_id == redemption.shop_id,
            ),
        )
        .filter(Review.id.in_(review_ids), redemption.revoked_at.is_(None))
        .all()
    )
    hkt = timezone(timedelta(hours=8), "HKT")
    labels = {}
    for rid, scanned_at, cname in label_rows:
        day_str = None
        if scanned_at is not None:
            dt = (
                scanned_at.replace(tzinfo=timezone.utc)
                if scanned_at.tzinfo is None
                else scanned_at
            )
            day_str = dt.astimezone(hkt).date().isoformat()
        labels[rid] = {
            "verified_use": True,
            "coupon_name": (cname or "").strip() or None,
            "redeemed_on": day_str,
        }
    return counts, helped, labels


def _review_out(
    db: Session,
    r: Review,
    *,
    user_name: str | None = None,
    helpful_count: int = 0,
    helped_by_me: bool = False,
    label: dict | None = None,
) -> dict:
    if user_name is None:
        user = db.query(models.User).filter(models.User.id == r.user_id).first()
        user_name = user.name if user else ""
    meta = label or {"verified_use": False, "coupon_name": None, "redeemed_on": None}
    return {
        "id": r.id,
        "user_id": r.user_id,
        "user_name": user_name,
        "shop_id": r.shop_id,
        "redemption_id": r.redemption_id,
        "wallet_item_id": r.wallet_item_id,
        "taste": r.taste,
        "ambience": r.ambience,
        "service": r.service,
        "overall": r.overall,
        "content": r.content or "",
        "images": r.images_list,
        "tags": r.tags_list,
        "points_given": r.points_given,
        "counts_toward_rating": r.counts_toward_rating,
        "helpful_count": helpful_count,
        "helped_by_me": helped_by_me,
        "status": r.status,
        "reply_text": r.reply_text or "",
        "replied_at": r.replied_at,
        "created_at": r.created_at,
        **meta,
    }


def _package_gallery(p: Package, coupon: models.Coupon | None, shop: models.Shop | None) -> list[str]:
    images: list[str] = []
    extra = _parse_json(getattr(p, "images", None), [])
    extra_imgs = [s for s in extra if isinstance(s, str)] if isinstance(extra, list) else []
    for src in (
        coupon.image if coupon else "",
        *extra_imgs,
        shop.image if shop else "",
    ):
        if src and src not in images:
            images.append(src)
    return images


def purchase_allowance(db, package, user_id):
    rules = _parse_json(package.usage_rules, {})
    try:
        limit = int(rules["per_user_limit"])
    except (KeyError, TypeError, ValueError):
        return None, package.stock_left
    reserved = 0
    if user_id is not None:
        reserved = db.query(func.coalesce(func.sum(Order.quantity), 0)).filter(
            Order.user_id == user_id,
            Order.package_id == package.id,
            Order.payment_status.in_(("pending", "paid")),
            Order.refund_status != "refunded",
        ).scalar()
    return limit, max(0, min(package.stock_left, limit - reserved))


def package_out(db: Session, p: Package, user_id: int | None = None) -> dict:
    shop = db.query(models.Shop).filter(models.Shop.id == p.shop_id).first()
    area_name = ""
    cat_name = ""
    if shop is not None:
        if shop.area_id:
            area_obj = db.get(models.Area, shop.area_id)
            area_name = area_obj.name if area_obj else ""
        if shop.category_id:
            cat_obj = db.get(models.Category, shop.category_id)
            cat_name = cat_obj.name if cat_obj else ""
    original = float(p.original_price or 0)
    price = float(p.package_price or 0)
    save = max(0.0, original - price)
    rules = _parse_json(p.usage_rules, {})
    if not isinstance(rules, dict):
        rules = {}
    coupon = current_package_coupon(db, p.id)
    images = _package_gallery(p, coupon, shop)
    branches = db.query(models.Branch).filter(models.Branch.shop_id == p.shop_id)
    assigned = coupon_branch_ids(db, coupon.id) if coupon else None
    if assigned:
        branches = branches.filter(models.Branch.id.in_(assigned))
    branches = branches.order_by(models.Branch.id).all()
    rating_row = db.query(ShopRating).filter(ShopRating.shop_id == p.shop_id).first()
    rating = None
    if rating_row is not None:
        rating = {
            "shop_id": rating_row.shop_id,
            "overall": rating_row.overall,
            "taste": rating_row.taste,
            "ambience": rating_row.ambience,
            "service": rating_row.service,
            "review_count": rating_row.review_count,
            "rating_distribution": _shop_rating_distribution(db, p.shop_id),
            "popular_tags": _shop_popular_tags(db, p.shop_id),
            "updated_at": rating_row.updated_at,
        }
    latest = (
        db.query(Review)
        .filter(Review.shop_id == p.shop_id, Review.status == "visible")
        .order_by(Review.created_at.desc(), Review.id.desc())
        .limit(5)
        .all()
    )
    rev_ids = [r.id for r in latest]
    rev_names = (
        dict(
            db.query(models.User.id, models.User.name)
            .filter(models.User.id.in_({r.user_id for r in latest if r.user_id}))
            .all()
        )
        if latest
        else {}
    )
    h_counts, h_mine, r_labels = _review_enrichment(db, rev_ids, user_id)
    per_user_limit, limit_remaining = purchase_allowance(db, p, user_id)
    sold = db.query(func.coalesce(func.sum(Order.quantity), 0)).filter(
        Order.package_id == p.id,
        Order.payment_status == "paid",
        Order.refund_status != "refunded",
    ).scalar()
    time_slots = rules.get("time_slots") or []
    if not isinstance(time_slots, list):
        time_slots = []
    time_slots = [str(t) for t in time_slots]
    stackable = rules.get("stackable")
    return {
        "id": p.id,
        "package_id": p.id,
        "shop_id": p.shop_id,
        "shop_name": shop.name if shop else "",
        "shop_address": (shop.address or "") if shop else "",
        "shop_phone": (shop.phone or "") if shop else "",
        "shop_area": area_name,
        "shop_category": cat_name,
        "shop_image": (shop.image or "") if shop else "",
        "shop_business_hours": _json_value(shop.business_hours, {}) if shop else {},
        "shop_announcement": (shop.announcement or "") if shop else "",
        "shop_gallery": _json_list(shop.gallery) if shop else [],
        "name": p.name,
        "name_en": p.name_en or "",
        "items": _parse_json(p.items, []),
        "person_count": p.person_count,
        "original_price": original,
        "package_price": price,
        "cashback_eligible": bool(
            shop
            and shop.is_approved
            and coupon
            and p.status == "active"
            and dinein_offer_eligible(p.package_price)
        ),
        "save_amount": round(save, 2),
        "save_percent": round(save / original * 100, 1) if original else 0,
        "valid_from": p.valid_from,
        "valid_to": p.valid_to,
        "usage_rules": rules,
        "offer_decision": package_decision(p, assigned, [b.id for b in branches]),
        "stock_total": p.stock_total,
        "stock_left": p.stock_left,
        "sold_count": int(sold),
        "refund_policy": p.refund_policy,
        "refund_policy_text": REFUND_POLICY_TEXT.get(p.refund_policy, ""),
        "status": p.status,
        "images": images,
        "branches": [_branch_out(b) for b in branches],
        "rating": rating,
        "latest_reviews": [
            _review_out(
                db,
                r,
                user_name=rev_names.get(r.user_id, ""),
                helpful_count=h_counts.get(r.id, 0),
                helped_by_me=(r.id in h_mine),
                label=r_labels.get(r.id),
            )
            for r in latest
        ],
        "limit_remaining": limit_remaining,
        "time_slots": time_slots,
        "stackable": stackable,
        "per_user_limit": per_user_limit,
    }


def packages_out_batch(
    db: Session, packages: list[Package], user_id: int | None = None
) -> list[dict]:
    """Batch version of package_out: ~8 SQL queries instead of ~12*N."""
    if not packages:
        return []
    pkg_ids = [p.id for p in packages]
    shop_ids = {p.shop_id for p in packages if p.shop_id is not None}

    shops_by_id = (
        {
            s.id: s
            for s in db.query(models.Shop).filter(models.Shop.id.in_(shop_ids)).all()
        }
        if shop_ids
        else {}
    )
    area_ids = {s.area_id for s in shops_by_id.values() if s.area_id}
    cat_ids = {s.category_id for s in shops_by_id.values() if s.category_id}
    areas_by_id = (
        dict(db.query(models.Area.id, models.Area.name).filter(models.Area.id.in_(area_ids)).all())
        if area_ids
        else {}
    )
    cats_by_id = (
        dict(db.query(models.Category.id, models.Category.name).filter(models.Category.id.in_(cat_ids)).all())
        if cat_ids
        else {}
    )

    coupons_by_pkg: dict[int, list[models.Coupon]] = {pid: [] for pid in pkg_ids}
    for c in (
        db.query(models.Coupon)
        .filter(models.Coupon.package_id.in_(pkg_ids), models.Coupon.kind == "package")
        .order_by(models.Coupon.id)
        .all()
    ):
        coupons_by_pkg[c.package_id].append(c)

    resolved_coupons: dict[int, models.Coupon | None] = {}
    coupon_ids = []
    for p in packages:
        rows = coupons_by_pkg.get(p.id, [])
        current = [row for row in rows if row.is_package_template is True]
        if len(current) == 1:
            if current[0].shop_id != p.shop_id:
                raise HTTPException(409, "套餐券商戶資料需要人工核對")
            resolved_coupons[p.id] = current[0]
            coupon_ids.append(current[0].id)
        elif len(current) > 1:
            raise HTTPException(409, "套餐券模板需要人工核對")
        else:
            legacy = [row for row in rows if row.is_package_template is None]
            if len(legacy) == 1:
                if legacy[0].shop_id != p.shop_id:
                    raise HTTPException(409, "歷史套餐券商戶資料需要人工核對")
                resolved_coupons[p.id] = legacy[0]
                coupon_ids.append(legacy[0].id)
            elif len(legacy) > 1:
                raise HTTPException(409, "歷史套餐券模板需要人工核對")
            else:
                resolved_coupons[p.id] = None

    cb_by_coupon: dict[int, set[int]] = {}
    if coupon_ids:
        for cid, bid in (
            db.query(models.CouponBranch.coupon_id, models.CouponBranch.branch_id)
            .filter(models.CouponBranch.coupon_id.in_(coupon_ids))
            .all()
        ):
            cb_by_coupon.setdefault(cid, set()).add(bid)

    branches_by_shop: dict[int, list] = {}
    if shop_ids:
        for b in (
            db.query(models.Branch)
            .filter(models.Branch.shop_id.in_(shop_ids))
            .order_by(models.Branch.id)
            .all()
        ):
            branches_by_shop.setdefault(b.shop_id, []).append(b)

    all_visible_reviews: dict[int, list[Review]] = {}
    reviews_by_shop: dict[int, list[Review]] = {}
    reviewer_ids: set[int] = set()
    sampled_review_ids: list[int] = []
    if shop_ids:
        for rev in (
            db.query(Review)
            .filter(Review.shop_id.in_(shop_ids), Review.status == "visible")
            .order_by(Review.created_at.desc(), Review.id.desc())
            .all()
        ):
            all_visible_reviews.setdefault(rev.shop_id, []).append(rev)
            bucket = reviews_by_shop.setdefault(rev.shop_id, [])
            if len(bucket) < 5:
                bucket.append(rev)
                sampled_review_ids.append(rev.id)
                if rev.user_id is not None:
                    reviewer_ids.add(rev.user_id)

    ratings_by_shop = {}
    if shop_ids:
        for r in db.query(ShopRating).filter(ShopRating.shop_id.in_(shop_ids)).all():
            vis = all_visible_reviews.get(r.shop_id, [])
            dist = {"1": 0, "2": 0, "3": 0, "4": 0, "5": 0}
            tag_counts: dict[str, int] = {}
            for rv in vis:
                dist[str(max(1, min(5, round(rv.overall))))] += 1
                seen_t: set[str] = set()
                for t in rv.tags_list:
                    ts = str(t or "").strip()
                    if ts and ts not in seen_t:
                        seen_t.add(ts)
                        tag_counts[ts] = tag_counts.get(ts, 0) + 1
            pop_tags = [
                {"tag": k, "count": v}
                for k, v in sorted(tag_counts.items(), key=lambda kv: (-kv[1], kv[0]))[:8]
            ]
            ratings_by_shop[r.shop_id] = {
                "shop_id": r.shop_id,
                "overall": r.overall,
                "taste": r.taste,
                "ambience": r.ambience,
                "service": r.service,
                "review_count": r.review_count,
                "rating_distribution": dist,
                "popular_tags": pop_tags,
                "updated_at": r.updated_at,
            }

    reviewers_by_id = (
        {
            uid: (uname or "")
            for uid, uname in db.query(models.User.id, models.User.name)
            .filter(models.User.id.in_(reviewer_ids))
            .all()
        }
        if reviewer_ids
        else {}
    )
    h_counts, h_mine, r_labels = _review_enrichment(db, sampled_review_ids, user_id)

    sold_by_pkg = {
        pid: int(total or 0)
        for pid, total in (
            db.query(Order.package_id, func.coalesce(func.sum(Order.quantity), 0))
            .filter(
                Order.package_id.in_(pkg_ids),
                Order.payment_status == "paid",
                Order.refund_status != "refunded",
            )
            .group_by(Order.package_id)
            .all()
        )
    }

    reserved_by_pkg: dict[int, int] = {}
    if user_id is not None:
        reserved_by_pkg = {
            pid: int(total or 0)
            for pid, total in (
                db.query(Order.package_id, func.coalesce(func.sum(Order.quantity), 0))
                .filter(
                    Order.user_id == user_id,
                    Order.package_id.in_(pkg_ids),
                    Order.payment_status.in_(("pending", "paid")),
                    Order.refund_status != "refunded",
                )
                .group_by(Order.package_id)
                .all()
            )
        }

    out = []
    for p in packages:
        shop = shops_by_id.get(p.shop_id)
        original = float(p.original_price or 0)
        price = float(p.package_price or 0)
        save = max(0.0, original - price)
        rules = _parse_json(p.usage_rules, {})
        if not isinstance(rules, dict):
            rules = {}
        coupon = resolved_coupons.get(p.id)
        images = _package_gallery(p, coupon, shop)
        shop_branches = branches_by_shop.get(p.shop_id, [])
        assigned = cb_by_coupon.get(coupon.id, set()) if coupon else None
        branches = [b for b in shop_branches if b.id in assigned] if assigned else shop_branches
        try:
            per_user_limit = int(rules["per_user_limit"])
            reserved = reserved_by_pkg.get(p.id, 0) if user_id is not None else 0
            limit_remaining = max(0, min(p.stock_left, per_user_limit - reserved))
        except (KeyError, TypeError, ValueError):
            per_user_limit = None
            limit_remaining = p.stock_left
        time_slots = rules.get("time_slots") or []
        if not isinstance(time_slots, list):
            time_slots = []
        time_slots = [str(t) for t in time_slots]
        stackable = rules.get("stackable")
        latest = reviews_by_shop.get(p.shop_id, [])
        out.append(
            {
                "id": p.id,
                "package_id": p.id,
                "shop_id": p.shop_id,
                "shop_name": shop.name if shop else "",
                "shop_address": (shop.address or "") if shop else "",
                "shop_phone": (shop.phone or "") if shop else "",
                "shop_area": areas_by_id.get(shop.area_id, "") if shop and shop.area_id else "",
                "shop_category": cats_by_id.get(shop.category_id, "") if shop and shop.category_id else "",
                "shop_image": (shop.image or "") if shop else "",
                "shop_business_hours": _json_value(shop.business_hours, {}) if shop else {},
                "shop_announcement": (shop.announcement or "") if shop else "",
                "shop_gallery": _json_list(shop.gallery) if shop else [],
                "name": p.name,
                "name_en": p.name_en or "",
                "items": _parse_json(p.items, []),
                "person_count": p.person_count,
                "original_price": original,
                "package_price": price,
                "cashback_eligible": bool(
                    shop
                    and shop.is_approved
                    and coupon
                    and p.status == "active"
                    and dinein_offer_eligible(p.package_price)
                ),
                "save_amount": round(save, 2),
                "save_percent": round(save / original * 100, 1) if original else 0,
                "valid_from": p.valid_from,
                "valid_to": p.valid_to,
                "usage_rules": rules,
                "offer_decision": package_decision(p, assigned, [b.id for b in branches]),
                "stock_total": p.stock_total,
                "stock_left": p.stock_left,
                "sold_count": sold_by_pkg.get(p.id, 0),
                "refund_policy": p.refund_policy,
                "refund_policy_text": REFUND_POLICY_TEXT.get(p.refund_policy, ""),
                "status": p.status,
                "images": images,
                "branches": [_branch_out(b) for b in branches],
                "rating": ratings_by_shop.get(p.shop_id),
                "latest_reviews": [
                    _review_out(
                        db,
                        r,
                        user_name=reviewers_by_id.get(r.user_id, ""),
                        helpful_count=h_counts.get(r.id, 0),
                        helped_by_me=(r.id in h_mine),
                        label=r_labels.get(r.id),
                    )
                    for r in latest
                ],
                "limit_remaining": limit_remaining,
                "time_slots": time_slots,
                "stackable": stackable,
                "per_user_limit": per_user_limit,
            }
        )
    return out


def payment_out(pay: Payment) -> dict:
    ref = pay.gateway_ref or ""
    if ref.startswith("pi_test_"):
        ref = ""
    return {
        "id": pay.id,
        "order_id": pay.order_id,
        "gateway": pay.gateway,
        "gateway_ref": ref,
        "method": pay.method or "",
        "amount": float(pay.amount or 0),
        "currency": pay.currency or "HKD",
        "status": pay.status,
        "failure_message": pay.failure_message or "",
        "created_at": pay.created_at,
    }


def order_wallet_refundable(db: Session, order: Order, items=None, payments=None, *, active_receipts=None) -> bool:
    if order.payment_status != "paid" or order.refund_status not in ("none", "rejected"):
        return False
    if items is None:
        items = db.query(models.WalletItem).filter_by(order_id=order.id).all()
    if not wallet_order_consistent(order, items):
        return False
    if any(i.status != 1 or i.used_at is not None or
                        i.refund_hold_previous_status is not None for i in items):
        return False
    if any(((db.get(models.Coupon, i.coupon_id).refund_policy or "anytime")
            if db.get(models.Coupon, i.coupon_id) else "anytime") != "anytime" for i in items):
        return False
    if active_receipts is None:
        active_receipts = db.query(models.Redemption.id).filter(
            models.Redemption.wallet_item_id.in_([i.id for i in items]),
            models.Redemption.revoked_at.is_(None)).first()
    if active_receipts:
        return False
    if payments is None:
        payments = db.query(Payment).filter_by(order_id=order.id).order_by(Payment.id).all()
    succeeded = next((p for p in reversed(payments) if p.status == "succeeded"), None)
    return bool(succeeded and succeeded.gateway_ref and succeeded.amount == order.paid_amount
                and (succeeded.currency or "").upper() == "HKD")


def order_out(db: Session, o: Order) -> dict:
    pkg = None
    if o.package_id:
        pkg = db.query(Package).filter(Package.id == o.package_id).first()
    shop = None
    if pkg:
        shop = db.query(models.Shop).filter(models.Shop.id == pkg.shop_id).first()
    coupon = None
    if getattr(o, "coupon_id", None):
        coupon = db.query(models.Coupon).filter(
            models.Coupon.id == o.coupon_id).first()
        if coupon is not None and shop is None:
            shop = db.query(models.Shop).filter(
                models.Shop.id == coupon.shop_id).first()
    wallet_items = (db.query(models.WalletItem).filter_by(order_id=o.id)
                    .order_by(models.WalletItem.id).all()) if o.id else []
    wallet_item = wallet_items[0] if wallet_items else None
    wallet_item_id = wallet_item.id if wallet_item else None
    latest_refund = (db.query(Refund).filter(Refund.order_id == o.id)
                     .order_by(Refund.id.desc()).first())
    payments = (db.query(Payment).filter(Payment.order_id == o.id)
                .order_by(Payment.id).all())
    late_refunds = (db.query(LatePaymentRefund).filter_by(order_id=o.id)
                    .order_by(LatePaymentRefund.id).all())
    order_no = f"CG-{o.id:08d}" if o.id else ""
    refund_amount = float(db.query(
        func.coalesce(func.sum(Refund.amount), 0))
        .filter(Refund.order_id == o.id,
                Refund.status == "refunded").scalar() or 0)
    voucher_redeemed = any(i.status == 2 or i.used_at is not None for i in wallet_items)
    if wallet_items and not voucher_redeemed:
        voucher_redeemed = bool(db.query(models.Redemption.id).filter(
            models.Redemption.wallet_item_id.in_([i.id for i in wallet_items]),
            models.Redemption.revoked_at.is_(None)).first())
    refundable = order_wallet_refundable(db, o, wallet_items, payments)
    fee, net, settlement_status = o.commission_amount, o.net_amount, o.settlement_status
    if wallet_item and o.settlement_status != "void":
        line = (db.query(models.Redemption.revoked_at, SettlementItem, SettlementReversal, Settlement.status)
                .select_from(models.Redemption)
                .outerjoin(SettlementItem, SettlementItem.redemption_id == models.Redemption.id)
                .outerjoin(Settlement, Settlement.id == SettlementItem.settlement_id)
                .outerjoin(SettlementReversal, SettlementReversal.item_id == SettlementItem.id)
                .filter(models.Redemption.wallet_item_id == wallet_item.id)
                .order_by(models.Redemption.id.desc()).first())
        if line:
            revoked_at, sale, reversal, status = line
            if sale is not None:
                settlement_status = status
                fee = sale.commission + (reversal.commission if reversal else 0)
                net = sale.amount + (reversal.amount if reversal else 0) - fee
            if reversal or (revoked_at and sale is None):
                settlement_status = "reversed"
                if sale is None:
                    fee = net = 0
    settlement_amount_complete = True
    if len(wallet_items) > 1 and o.settlement_status != "void":
        from decimal import Decimal
        row_states = []
        fee, net = Decimal("0"), Decimal("0")
        for item in wallet_items:
            line = (db.query(models.Redemption.revoked_at, SettlementItem, SettlementReversal, Settlement.status)
                    .select_from(models.Redemption)
                    .outerjoin(SettlementItem, SettlementItem.redemption_id == models.Redemption.id)
                    .outerjoin(Settlement, Settlement.id == SettlementItem.settlement_id)
                    .outerjoin(SettlementReversal, SettlementReversal.item_id == SettlementItem.id)
                    .filter(models.Redemption.wallet_item_id == item.id)
                    .order_by(models.Redemption.id.desc()).first())
            if not line:
                row_states.append("unsettled")
                settlement_amount_complete = False
                continue
            revoked_at, sale, reversal, status = line
            if sale is None:
                row_states.append("reversed" if revoked_at else "unsettled")
                settlement_amount_complete = False
                continue
            line_fee = sale.commission + (reversal.commission if reversal else 0)
            fee += line_fee
            net += sale.amount + (reversal.amount if reversal else 0) - line_fee
            row_states.append("reversed" if reversal or revoked_at else status)
        settlement_status = row_states[0] if len(set(row_states)) == 1 else "partial"
    return {
        "id": o.id,
        "order_id": o.id,
        "order_no": order_no,
        "demo_payment": bool(config.APP_ENV == "dev" and not config.STRIPE_SECRET_KEY and payments
                             and (payments[-1].gateway_ref or "").startswith("pi_test_")),
        "user_id": o.user_id,
        "order_type": o.order_type,
        "package_id": o.package_id,
        "coupon_id": getattr(o, "coupon_id", None),
        "coupon_name": coupon.coupon_name if coupon else "",
        "quantity": o.quantity or 1,
        "package_name": (wallet_item.coupon.coupon_name if wallet_item and wallet_item.coupon
                         else db.get(models.Coupon, o.package_coupon_id).coupon_name
                         if o.package_coupon_id and db.get(models.Coupon, o.package_coupon_id)
                         else pkg.name if pkg else ""),
        "shop_name": shop.name if shop else "",
        "amount": float(o.amount or 0),
        "paid_amount": float(o.paid_amount or 0),
        "payment_method": o.payment_method or "",
        "payment_status": o.payment_status,
        "refund_status": o.refund_status,
        "late_payment_refunds": [{"amount": float(r.amount), "currency": r.currency,
                                  "status": r.status} for r in late_refunds],
        "latest_refund_reason": latest_refund.reason if latest_refund else "",
        "wallet_status": wallet_item.status if wallet_item else None,
        "refund_amount": refund_amount,
        "refundable": refundable,
        "voucher_redeemed": voucher_redeemed,
        "settlement_status": settlement_status,
        "settlement_amount_complete": settlement_amount_complete,
        "commission_amount": float(fee or 0),
        "net_amount": float(net or 0),
        "wallet_item_id": wallet_item_id,
        "wallet_item_ids": [i.id for i in wallet_items],
        "wallet_quantity_status": "ok" if not wallet_items or wallet_order_consistent(o, wallet_items) else "needs_review",
        "order_wallet_quantity_status": "ok" if not wallet_items or wallet_order_consistent(o, wallet_items) else "needs_review",
        "created_at": o.created_at,
        "paid_at": o.paid_at,
        "payments": [payment_out(p) for p in payments],
    }


def orders_out_batch(db: Session, orders: list[Order]) -> list[dict]:
    """Batch version of order_out: ~8 SQL queries regardless of order count,
    preserving 100% field-for-field parity with order_out(db, o)."""
    if not orders:
        return []
    from decimal import Decimal

    order_ids = [o.id for o in orders if o.id]
    pkg_ids = {o.package_id for o in orders if o.package_id}
    direct_coupon_ids = {
        cid for o in orders if (cid := getattr(o, "coupon_id", None))
    }
    pkg_coupon_ids = {o.package_coupon_id for o in orders if o.package_coupon_id}

    pkgs_by_id = (
        {p.id: p for p in db.query(Package).filter(Package.id.in_(pkg_ids)).all()}
        if pkg_ids
        else {}
    )

    wallet_by_order: dict[int, list[models.WalletItem]] = {}
    if order_ids:
        for wi in (
            db.query(models.WalletItem)
            .filter(models.WalletItem.order_id.in_(order_ids))
            .order_by(models.WalletItem.id)
            .all()
        ):
            wallet_by_order.setdefault(wi.order_id, []).append(wi)

    wallet_coupon_ids = {
        wi.coupon_id
        for items in wallet_by_order.values()
        for wi in items
        if wi.coupon_id
    }
    all_coupon_ids = direct_coupon_ids | pkg_coupon_ids | wallet_coupon_ids
    coupons_by_id = (
        {
            c.id: c
            for c in db.query(models.Coupon)
            .filter(models.Coupon.id.in_(all_coupon_ids))
            .all()
        }
        if all_coupon_ids
        else {}
    )

    shop_ids = {
        p.shop_id for p in pkgs_by_id.values() if p.shop_id
    } | {
        coupons_by_id[cid].shop_id
        for cid in direct_coupon_ids
        if cid in coupons_by_id and coupons_by_id[cid].shop_id
    }
    shops_by_id = (
        {
            s.id: s
            for s in db.query(models.Shop).filter(models.Shop.id.in_(shop_ids)).all()
        }
        if shop_ids
        else {}
    )

    payments_by_order: dict[int, list[Payment]] = {}
    if order_ids:
        for pay in (
            db.query(Payment)
            .filter(Payment.order_id.in_(order_ids))
            .order_by(Payment.id)
            .all()
        ):
            payments_by_order.setdefault(pay.order_id, []).append(pay)

    latest_refund_by_order: dict[int, Refund] = {}
    refunded_sum_by_order: dict[int, Decimal] = {}
    if order_ids:
        for rf in (
            db.query(Refund)
            .filter(Refund.order_id.in_(order_ids))
            .order_by(Refund.id.desc())
            .all()
        ):
            latest_refund_by_order.setdefault(rf.order_id, rf)
            if rf.status == "refunded":
                refunded_sum_by_order[rf.order_id] = (
                    refunded_sum_by_order.get(rf.order_id, Decimal("0"))
                    + Decimal(str(rf.amount or 0))
                )

    late_by_order: dict[int, list[LatePaymentRefund]] = {}
    if order_ids:
        for lr in (
            db.query(LatePaymentRefund)
            .filter(LatePaymentRefund.order_id.in_(order_ids))
            .order_by(LatePaymentRefund.id)
            .all()
        ):
            late_by_order.setdefault(lr.order_id, []).append(lr)

    all_wi_ids = [
        wi.id for items in wallet_by_order.values() for wi in items if wi.id
    ]
    active_receipt_wi_ids: set[int] = set()
    latest_line_by_wi: dict[int, tuple] = {}
    if all_wi_ids:
        for wi_id, revoked_at, sale, reversal, st in (
            db.query(
                models.Redemption.wallet_item_id,
                models.Redemption.revoked_at,
                SettlementItem,
                SettlementReversal,
                Settlement.status,
            )
            .select_from(models.Redemption)
            .outerjoin(
                SettlementItem,
                SettlementItem.redemption_id == models.Redemption.id,
            )
            .outerjoin(Settlement, Settlement.id == SettlementItem.settlement_id)
            .outerjoin(
                SettlementReversal,
                SettlementReversal.item_id == SettlementItem.id,
            )
            .filter(models.Redemption.wallet_item_id.in_(all_wi_ids))
            .order_by(models.Redemption.id.desc())
            .all()
        ):
            if revoked_at is None:
                active_receipt_wi_ids.add(wi_id)
            latest_line_by_wi.setdefault(wi_id, (revoked_at, sale, reversal, st))

    is_demo_env = bool(config.APP_ENV == "dev" and not config.STRIPE_SECRET_KEY)
    out: list[dict] = []
    for o in orders:
        pkg = pkgs_by_id.get(o.package_id) if o.package_id else None
        shop = shops_by_id.get(pkg.shop_id) if pkg and pkg.shop_id else None
        direct_cid = getattr(o, "coupon_id", None)
        coupon = coupons_by_id.get(direct_cid) if direct_cid else None
        if coupon is not None and shop is None and coupon.shop_id:
            shop = shops_by_id.get(coupon.shop_id)

        wallet_items = wallet_by_order.get(o.id, []) if o.id else []
        wallet_item = wallet_items[0] if wallet_items else None
        wallet_item_id = wallet_item.id if wallet_item else None
        latest_refund = latest_refund_by_order.get(o.id)
        payments = payments_by_order.get(o.id, [])
        late_refunds = late_by_order.get(o.id, [])
        order_no = f"CG-{o.id:08d}" if o.id else ""
        refund_amount = float(refunded_sum_by_order.get(o.id, Decimal("0")))

        voucher_redeemed = any(
            i.status == 2 or i.used_at is not None for i in wallet_items
        )
        if wallet_items and not voucher_redeemed:
            voucher_redeemed = any(
                i.id in active_receipt_wi_ids for i in wallet_items
            )

        consistent = not wallet_items or wallet_order_consistent(o, wallet_items)
        refundable = False
        if (
            o.payment_status == "paid"
            and o.refund_status in ("none", "rejected")
            and wallet_order_consistent(o, wallet_items)
            and not any(
                i.status != 1
                or i.used_at is not None
                or i.refund_hold_previous_status is not None
                for i in wallet_items
            )
            and not any(
                (
                    (coupons_by_id[i.coupon_id].refund_policy or "anytime")
                    if i.coupon_id in coupons_by_id
                    else "anytime"
                )
                != "anytime"
                for i in wallet_items
            )
            and not any(i.id in active_receipt_wi_ids for i in wallet_items)
        ):
            succeeded = next(
                (p for p in reversed(payments) if p.status == "succeeded"), None
            )
            refundable = bool(
                succeeded
                and succeeded.gateway_ref
                and succeeded.amount == o.paid_amount
                and (succeeded.currency or "").upper() == "HKD"
            )

        fee, net, settlement_status = (
            o.commission_amount,
            o.net_amount,
            o.settlement_status,
        )
        if wallet_item and o.settlement_status != "void":
            line = latest_line_by_wi.get(wallet_item.id)
            if line:
                revoked_at, sale, reversal, status = line
                if sale is not None:
                    settlement_status = status
                    fee = sale.commission + (reversal.commission if reversal else 0)
                    net = (
                        sale.amount
                        + (reversal.amount if reversal else 0)
                        - fee
                    )
                if reversal or (revoked_at and sale is None):
                    settlement_status = "reversed"
                    if sale is None:
                        fee = net = 0

        settlement_amount_complete = True
        if len(wallet_items) > 1 and o.settlement_status != "void":
            row_states = []
            fee, net = Decimal("0"), Decimal("0")
            for item in wallet_items:
                line = latest_line_by_wi.get(item.id)
                if not line:
                    row_states.append("unsettled")
                    settlement_amount_complete = False
                    continue
                revoked_at, sale, reversal, status = line
                if sale is None:
                    row_states.append("reversed" if revoked_at else "unsettled")
                    settlement_amount_complete = False
                    continue
                line_fee = sale.commission + (reversal.commission if reversal else 0)
                fee += line_fee
                net += (
                    sale.amount
                    + (reversal.amount if reversal else 0)
                    - line_fee
                )
                row_states.append("reversed" if reversal or revoked_at else status)
            settlement_status = (
                row_states[0] if len(set(row_states)) == 1 else "partial"
            )

        wi_coupon = (
            coupons_by_id.get(wallet_item.coupon_id)
            if wallet_item and wallet_item.coupon_id
            else None
        )
        pkg_coupon = (
            coupons_by_id.get(o.package_coupon_id) if o.package_coupon_id else None
        )
        qty_status = "ok" if consistent else "needs_review"
        out.append(
            {
                "id": o.id,
                "order_id": o.id,
                "order_no": order_no,
                "demo_payment": bool(
                    is_demo_env
                    and payments
                    and (payments[-1].gateway_ref or "").startswith("pi_test_")
                ),
                "user_id": o.user_id,
                "order_type": o.order_type,
                "package_id": o.package_id,
                "coupon_id": direct_cid,
                "coupon_name": coupon.coupon_name if coupon else "",
                "quantity": o.quantity or 1,
                "package_name": (
                    wi_coupon.coupon_name
                    if wi_coupon
                    else pkg_coupon.coupon_name
                    if pkg_coupon
                    else pkg.name
                    if pkg
                    else ""
                ),
                "shop_name": shop.name if shop else "",
                "amount": float(o.amount or 0),
                "paid_amount": float(o.paid_amount or 0),
                "payment_method": o.payment_method or "",
                "payment_status": o.payment_status,
                "refund_status": o.refund_status,
                "late_payment_refunds": [
                    {
                        "amount": float(r.amount),
                        "currency": r.currency,
                        "status": r.status,
                    }
                    for r in late_refunds
                ],
                "latest_refund_reason": (
                    latest_refund.reason if latest_refund else ""
                ),
                "wallet_status": wallet_item.status if wallet_item else None,
                "refund_amount": refund_amount,
                "refundable": refundable,
                "voucher_redeemed": voucher_redeemed,
                "settlement_status": settlement_status,
                "settlement_amount_complete": settlement_amount_complete,
                "commission_amount": float(fee or 0),
                "net_amount": float(net or 0),
                "wallet_item_id": wallet_item_id,
                "wallet_item_ids": [i.id for i in wallet_items],
                "wallet_quantity_status": qty_status,
                "order_wallet_quantity_status": qty_status,
                "created_at": o.created_at,
                "paid_at": o.paid_at,
                "payments": [payment_out(p) for p in payments],
            }
        )
    return out


def refund_out(r: Refund) -> dict:
    return {
        "id": r.id,
        "refund_id": r.id,
        "order_id": r.order_id,
        "amount": float(r.amount or 0),
        "status": r.status,
        "gateway_ref": "" if (r.gateway_ref or "").startswith("request-") else r.gateway_ref or "",
        "expected_arrival": "如涉及實際付款，退款將退回原付款方式；到賬時間視支付機構而定" if r.status == "refunded" else "",
        "created_at": r.created_at,
    }
