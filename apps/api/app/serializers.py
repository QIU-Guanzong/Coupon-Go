"""Shared model -> dict serializers (keeps routers thin)."""
import json
from decimal import Decimal

from sqlalchemy import func
from sqlalchemy.orm import Session, joinedload

from . import models
from .cashback_service import dinein_offer_eligible
from .coupon_gifts import wallet_gift_flags
from .offer_decision import coupon_decision
from .geo import haversine_km
from .models_line_b import ShopRating


def _json_value(text, default):
    """Parse a JSON text column; return default on empty/bad input."""
    if not text:
        return default
    try:
        parsed = json.loads(text)
    except (ValueError, TypeError):
        return default
    return parsed


def _json_list(text):
    parsed = _json_value(text, [])
    return parsed if isinstance(parsed, list) else []


def _coupon_time_slots_from_rules(rules: dict) -> list[str]:
    slots = rules.get("time_slots")
    if not isinstance(slots, list):
        return []
    return [slot for slot in slots if isinstance(slot, str) and slot.strip()]


def coupon_time_slots(coupon: models.Coupon) -> list[str]:
    rules = _json_value(coupon.usage_rules, {})
    return _coupon_time_slots_from_rules(rules) if isinstance(rules, dict) else []


def coupon_branch_ids(db: Session, coupon_id: int) -> list:
    """Branch ids a coupon is restricted to (dianping §1.2).

    Empty = usable at every branch of the coupon's shop."""
    rows = (db.query(models.CouponBranch)
            .filter(models.CouponBranch.coupon_id == coupon_id)
            .order_by(models.CouponBranch.branch_id).all())
    return [r.branch_id for r in rows]


def _branch_summary(b: models.Branch) -> dict:
    return {
        "id": b.id,
        "branch_id": b.id,
        "shop_id": b.shop_id,
        "name": b.name,
        "branch_name": b.name,
        "address": b.address or "",
        "phone": b.phone or "",
        "latitude": float(b.latitude) if b.latitude is not None else None,
        "longitude": float(b.longitude) if b.longitude is not None else None,
    }


def coupon_branches_out(db: Session, coupon_id: int, branch_ids: list | None = None) -> list:
    ids = coupon_branch_ids(db, coupon_id) if branch_ids is None else branch_ids
    if not ids:
        return []
    branches = (db.query(models.Branch)
                .filter(models.Branch.id.in_(ids))
                .order_by(models.Branch.id).all())
    return [_branch_summary(b) for b in branches]


def _coupon_shops(db: Session):
    return db.query(models.Shop, models.Area.name).outerjoin(
        models.Area, models.Area.id == models.Shop.area_id)


def home_coupons_out(db: Session, coupons, *, lat=None, lng=None):
    if not coupons:
        return {}
    shops = {shop.id: (shop, area) for shop, area in _coupon_shops(db).filter(
        models.Shop.id.in_({c.shop_id for c in coupons.values()}))}
    vendors = dict(db.query(models.User.id, models.User.name).filter(
        models.User.id.in_({c.vendor_id for c in coupons.values()})).all())
    branch_ids, branches = {}, {}
    for link, branch in (db.query(models.CouponBranch, models.Branch)
                         .outerjoin(models.Branch, models.Branch.id == models.CouponBranch.branch_id)
                         .filter(models.CouponBranch.coupon_id.in_(coupons))
                         .order_by(models.CouponBranch.branch_id)):
        branch_ids.setdefault(link.coupon_id, []).append(link.branch_id)
        if branch is not None:
            branches.setdefault(link.coupon_id, []).append(_branch_summary(branch))
    pkg_ids = {c.package_id for c in coupons.values() if c.kind == "package" and c.package_id}
    packages = {p.id: p for p in db.query(models.Package).filter(models.Package.id.in_(pkg_ids))} if pkg_ids else {}
    return {
        cid: coupon_out(db, coupon, lat=lat, lng=lng, related=(
            *shops.get(coupon.shop_id, (None, None)), vendors.get(coupon.vendor_id, ""),
            branch_ids.get(cid, []), branches.get(cid, []), packages.get(coupon.package_id),
        ))
        for cid, coupon in coupons.items()
    }


def coupon_out(db: Session, c: models.Coupon, user_id=None,
               lat: float | None = None, lng: float | None = None, *, related=None):
    if related is None:
        shop, area_name = (_coupon_shops(db).filter(models.Shop.id == c.shop_id)
                           .first() or (None, None))
        vendor = db.get(models.User, c.vendor_id)
        b_ids = coupon_branch_ids(db, c.id)
        related = (shop, area_name, vendor.name if vendor else "",
                   b_ids, coupon_branches_out(db, c.id, branch_ids=b_ids),
                   db.get(models.Package, c.package_id) if c.kind == "package" and c.package_id else None)
    shop, area_name, vendor_name, branch_ids, branches, package = related
    branches = [b for b in branches if b["shop_id"] == c.shop_id]
    fav = False
    if user_id:
        fav = (
            db.query(models.Favorite)
            .filter(models.Favorite.user_id == user_id,
                    models.Favorite.coupon_id == c.id)
            .first()
            is not None
        )
    # Gap 10: straight-line distance from the caller's location to the
    # coupon's shop; None when no location was sent or the shop has no
    # coordinates (the client hides the distance row then).
    distance_km = None
    if lat is not None and lng is not None:
        if shop is not None and shop.latitude is not None and shop.longitude is not None:
            distance_km = round(haversine_km(
                lat, lng, float(shop.latitude),
                float(shop.longitude)), 2)
    return {
        "id": c.id,
        "coupon_id": c.id,
        "package_id": c.package_id if c.kind == "package" else None,
        "shop_id": c.shop_id,
        "vendor_name": vendor_name,
        "shop_name": shop.name if shop else "",
        "area_name": area_name or "",
        "coupon_name": c.coupon_name,
        "name_en": c.name_en,
        "coupon_type": c.coupon_type,
        "cash_amount": float(c.cash_amount) if c.cash_amount is not None else None,
        "percentage": float(c.percentage) if c.percentage is not None else None,
        "gift": c.gift or "",
        "discount_price": float(c.discount_price) if c.discount_price is not None else None,
        "regular_price": float(c.regular_price) if c.regular_price is not None else None,
        # §3.1 calibre (P1-A compatible): sale_price > 0 = paid coupon.
        "sale_price": float(c.sale_price) if getattr(c, "sale_price", None) is not None else None,
        "is_paid": bool(getattr(c, "sale_price", None) or 0) > 0,
        "cashback_eligible": bool(
            shop and shop.is_approved and c.kind == "coupon" and not c.is_points_exchange
            and c.status == "active"
            and dinein_offer_eligible(c.sale_price if (c.sale_price or 0) > 0 else c.discount_price)),
        "refund_policy": c.refund_policy or "anytime",
        # §3.4: max claims per user; None (legacy row) = 1.
        "per_user_limit": c.per_user_limit if getattr(c, "per_user_limit", None) else 1,
        "min_spend": float(c.min_spend or 0),
        "image": c.image or "",
        "valid_from": c.valid_from,
        "valid_to": c.valid_to,
        "remaining": c.remaining,
        "total": c.total,
        "downloads": c.downloads,
        "used_count": c.used_count,
        "status": c.status,
        "additional_terms": c.additional_terms or "",
        **(lambda rules_dict: {
            "time_slots": _coupon_time_slots_from_rules(rules_dict),
            "offer_decision": coupon_decision(
                c, package, branch_ids, [b["id"] for b in branches], parsed_rules=rules_dict
            ),
            "usage_rules": rules_dict,
        })(_parsed if isinstance((_parsed := _json_value(c.usage_rules, {})), dict) else {}),
        "is_coupon_favorite": fav,
        "distance_km": distance_km,
        # Dianping §1.2: branches this coupon is valid at; [] = all
        # branches of the shop.
        "branch_ids": branch_ids,
        "branches": branches,
    }


def coupons_out_batch(db: Session, coupons: list[models.Coupon], user_id=None,
                      lat: float | None = None, lng: float | None = None) -> list[dict]:
    if not coupons:
        return []
    by_id = home_coupons_out(db, {c.id: c for c in coupons}, lat=lat, lng=lng)
    if user_id:
        fav_ids = {
            cid for (cid,) in (
                db.query(models.Favorite.coupon_id)
                .filter(models.Favorite.user_id == user_id,
                        models.Favorite.coupon_id.in_(list(by_id)))
                .all()
            )
        }
        for cid, row in by_id.items():
            row["is_coupon_favorite"] = cid in fav_ids
    return [by_id[c.id] for c in coupons]


def shop_out(db: Session, s: models.Shop, user_id=None, *, related=None, rating_override=None, fav_override=None):
    rating = rating_override
    if related is None:
        vendor = db.get(models.User, s.vendor_id)
        cat = db.get(models.Category, s.category_id) if s.category_id else None
        area = db.get(models.Area, s.area_id) if s.area_id else None
        related = (vendor.name if vendor else "", cat.name if cat else "",
                   area.name if area else "",
                   db.query(models.Branch).filter(models.Branch.shop_id == s.id).count())
        rating = db.get(ShopRating, s.id)
    vendor_name, category_name, area_name, branches = related
    if fav_override is not None:
        fav = fav_override
    elif user_id:
        fav = (
            db.query(models.Favorite)
            .filter(models.Favorite.user_id == user_id,
                    models.Favorite.shop_id == s.id)
            .first()
            is not None
        )
    else:
        fav = False
    return {
        "id": s.id,
        "shop_id": s.id,
        "vendor_name": vendor_name or "",
        "shop_name": s.name,
        "name_en": s.name_en,
        "category_id": s.category_id,
        "category_name": category_name or "",
        "area_name": area_name or "",
        "address": s.address or "",
        "phone": s.phone or "",
        "description": s.description or "",
        "image": s.image or "",
        "latitude": float(s.latitude) if s.latitude is not None else None,
        "longitude": float(s.longitude) if s.longitude is not None else None,
        "branch_count": branches,
        "rating": rating.overall if rating else None,
        "taste_rating": rating.taste if rating else None,
        "ambience_rating": rating.ambience if rating else None,
        "service_rating": rating.service if rating else None,
        "review_count": rating.review_count if rating else 0,
        "is_shop_favorite": fav,
        "is_approved": bool(s.is_approved),
        # Dianping §1.4: merchant-maintained shop profile fields.
        "business_hours": _json_value(s.business_hours, {}),
        "gallery": _json_list(s.gallery),
        "announcement": s.announcement or "",
    }


def shops_out_batch(db: Session, shops: list[models.Shop], user_id=None) -> list[dict]:
    """Batch serializer eliminating 6×N per-shop queries."""
    if not shops:
        return []
    shop_ids = [s.id for s in shops]
    vendor_ids = {s.vendor_id for s in shops if s.vendor_id}
    cat_ids = {s.category_id for s in shops if s.category_id}
    area_ids = {s.area_id for s in shops if s.area_id}
    vendors = dict(db.query(models.User.id, models.User.name).filter(
        models.User.id.in_(vendor_ids)).all()) if vendor_ids else {}
    cats = dict(db.query(models.Category.id, models.Category.name).filter(
        models.Category.id.in_(cat_ids)).all()) if cat_ids else {}
    areas = dict(db.query(models.Area.id, models.Area.name).filter(
        models.Area.id.in_(area_ids)).all()) if area_ids else {}
    branch_counts = dict(
        db.query(models.Branch.shop_id, func.count(models.Branch.id))
        .filter(models.Branch.shop_id.in_(shop_ids))
        .group_by(models.Branch.shop_id)
        .all()
    )
    ratings = {
        r.shop_id: r
        for r in db.query(ShopRating).filter(ShopRating.shop_id.in_(shop_ids)).all()
    }
    fav_ids = (
        {
            sid for (sid,) in (
                db.query(models.Favorite.shop_id)
                .filter(models.Favorite.user_id == user_id,
                        models.Favorite.shop_id.in_(shop_ids))
                .all()
            )
        }
        if user_id
        else set()
    )
    return [
        shop_out(
            db,
            s,
            related=(
                vendors.get(s.vendor_id, ""),
                cats.get(s.category_id, "") if s.category_id else "",
                areas.get(s.area_id, "") if s.area_id else "",
                branch_counts.get(s.id, 0),
            ),
            rating_override=ratings.get(s.id),
            fav_override=(s.id in fav_ids),
        )
        for s in shops
    ]


def wallet_item_summary(w: models.WalletItem, c: models.Coupon | None, shop_name: str):
    """Wallet fields needed to present a coupon and display its receipt."""
    return {
        "id": w.id,
        "coupon_id": w.coupon_id,
        "shop_id": c.shop_id if c else None,
        "coupon_name": c.coupon_name if c else "",
        "shop_name": shop_name,
        "coupon_type": c.coupon_type if c else "",
        "status": w.status,
        "reviewed": w.reviewed,
        "valid_to": c.valid_to if c else None,
    }


def _wallet_out_resolved(db: Session, w: models.WalletItem, c: models.Coupon | None,
                         shop: models.Shop | None, order: models.Order | None,
                         order_items: list[models.WalletItem], gift=None, *,
                         payments=None, active_receipts=None, has_history=None):
    if order:
        from .serializers_packages import order_wallet_refundable
        from .order_allocation import wallet_order_consistent
        order_refundable = order_wallet_refundable(db, order, order_items, payments, active_receipts=active_receipts)
        order_wallet_status = "ok" if wallet_order_consistent(order, order_items) else "needs_review"
    else:
        order_refundable = False
        order_wallet_status = "needs_review" if w.order_id or w.source == "purchase" else "ok"
    return {
        **wallet_item_summary(w, c, shop.name if shop else ""),
        **wallet_gift_flags(
            db,
            w,
            c,
            shop,
            gift,
            has_history=has_history,
            order=order,
            order_items=order_items,
        ),
        "quantity": (order.quantity or 1) if order and len(order_items) == 1 else 1,
        "order_quantity": (order.quantity or 1) if order else None,
        "order_paid_amount": (float(order.paid_amount) if order and order.payment_status == "paid" and order.paid_amount is not None else None),
        "order_refundable": order_refundable,
        "order_wallet_quantity_status": order_wallet_status,
        "refund_status": order.refund_status if order else "none",
        "code": w.code or "",
        "qr_expires_at": w.qr_expires_at,
        "claimed_at": w.claimed_at,
        "used_at": w.used_at,
        "discount_price": float(c.discount_price) if c and c.discount_price is not None else None,
        "regular_price": float(c.regular_price) if c and c.regular_price is not None else None,
        # P1-A: the price paid for this voucher (None for free claims).
        "sale_price": float(c.sale_price) if c and getattr(c, "sale_price", None) is not None else None,
        "is_paid": bool(c and (getattr(c, "sale_price", None) or 0)) > 0,
        # line C: package vouchers ride the same wallet states
        "source": w.source or "claim",
        "order_id": order.id if order else None,
        "is_package": bool(c and c.kind == "package"),
        "refund_policy": c.refund_policy if c else "anytime",
    }


def wallet_out(db: Session, w: models.WalletItem, gift=None):
    c = db.query(models.Coupon).filter(models.Coupon.id == w.coupon_id).first()
    shop = db.query(models.Shop).filter(models.Shop.id == c.shop_id).first() if c else None
    order = (db.query(models.Order).filter_by(id=w.order_id, user_id=w.user_id).first()
             if w.order_id else None)
    items = (db.query(models.WalletItem).filter_by(order_id=order.id).all() if order else [])
    return _wallet_out_resolved(db, w, c, shop, order, items, gift=gift)


def wallets_out_batch(db: Session, items: list[models.WalletItem],
                      gifts: dict[int, models.CouponGift] | None = None) -> list[dict]:
    """Batch serializer for wallet lists, eliminating per-item Coupon/Shop/Order N+1."""
    if not items:
        return []
    gifts = gifts or {}
    coupon_ids = {w.coupon_id for w in items if w.coupon_id}
    coupons = {
        c.id: c
        for c in db.query(models.Coupon).filter(models.Coupon.id.in_(coupon_ids)).all()
    } if coupon_ids else {}
    shop_ids = {c.shop_id for c in coupons.values() if c.shop_id}
    shops = {
        s.id: s
        for s in db.query(models.Shop).filter(models.Shop.id.in_(shop_ids)).all()
    } if shop_ids else {}
    order_ids = {w.order_id for w in items if w.order_id}
    orders = {
        o.id: o
        for o in db.query(models.Order).filter(models.Order.id.in_(order_ids)).all()
    } if order_ids else {}
    siblings_by_order: dict[int, list[models.WalletItem]] = {}
    payments_by_order: dict[int, list[models.Payment]] = {}
    wallet_ids = {w.id for w in items}
    if order_ids:
        for row in db.query(models.WalletItem).options(joinedload(models.WalletItem.coupon)).filter(
                models.WalletItem.order_id.in_(order_ids)):
            siblings_by_order.setdefault(row.order_id, []).append(row)
            wallet_ids.add(row.id)
        for payment in db.query(models.Payment).filter(models.Payment.order_id.in_(order_ids)).order_by(models.Payment.id):
            payments_by_order.setdefault(payment.order_id, []).append(payment)
    history_ids, active_ids = set(), set()
    for wallet_id, revoked in db.query(models.Redemption.wallet_item_id, models.Redemption.revoked_at).filter(
            models.Redemption.wallet_item_id.in_(wallet_ids)):
        history_ids.add(wallet_id)
        if revoked is None:
            active_ids.add(wallet_id)
    out = []
    for w in items:
        c = coupons.get(w.coupon_id)
        shop = shops.get(c.shop_id) if c else None
        order = orders.get(w.order_id) if w.order_id else None
        if order and order.user_id != w.user_id:
            order = None
        siblings = siblings_by_order.get(order.id, []) if order else []
        out.append(_wallet_out_resolved(db, w, c, shop, order, siblings, gift=gifts.get(w.id),
                    payments=payments_by_order.get(w.order_id, []), has_history=w.id in history_ids,
                    active_receipts=any(row.id in active_ids for row in siblings)))
    return out


def amount_text(c: models.Coupon) -> str:
    if c.coupon_type == "Cash" and c.cash_amount is not None:
        return f"減 ${c.cash_amount:g}"
    if c.coupon_type == "Discount" and c.percentage is not None:
        # percentage is the percentage of the regular price: 85% = 8.5 折.
        discount = (Decimal(str(c.percentage)) / 10).normalize()
        return f"{format(discount, 'f')} 折"
    if c.coupon_type == "Gift":
        return f"送{c.gift}"
    if c.coupon_type == "Price" and c.discount_price is not None:
        return f"${c.discount_price:g}"
    return c.coupon_name
