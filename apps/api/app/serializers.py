"""Shared model -> dict serializers (keeps routers thin)."""
import json
from decimal import Decimal

from sqlalchemy.orm import Session

from . import models
from .cashback_service import dinein_offer_eligible
from .coupon_gifts import wallet_gift_flags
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


def coupon_time_slots(coupon: models.Coupon) -> list[str]:
    rules = _json_value(coupon.usage_rules, {})
    slots = rules.get("time_slots") if isinstance(rules, dict) else None
    if not isinstance(slots, list):
        return []
    return [slot for slot in slots if isinstance(slot, str) and slot.strip()]


def coupon_branch_ids(db: Session, coupon_id: int) -> list:
    """Branch ids a coupon is restricted to (dianping §1.2).

    Empty = usable at every branch of the coupon's shop."""
    rows = (db.query(models.CouponBranch)
            .filter(models.CouponBranch.coupon_id == coupon_id)
            .order_by(models.CouponBranch.branch_id).all())
    return [r.branch_id for r in rows]


def coupon_branches_out(db: Session, coupon_id: int, branch_ids: list | None = None) -> list:
    ids = coupon_branch_ids(db, coupon_id) if branch_ids is None else branch_ids
    if not ids:
        return []
    branches = (db.query(models.Branch)
                .filter(models.Branch.id.in_(ids))
                .order_by(models.Branch.id).all())
    return [{"id": b.id, "branch_id": b.id, "name": b.name} for b in branches]


def _build_coupon_dict(
    c: models.Coupon,
    shop,
    area_name: str | None,
    vendor_name: str,
    fav: bool,
    b_ids: list,
    b_out: list,
    lat: float | None = None,
    lng: float | None = None,
) -> dict:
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
        "time_slots": coupon_time_slots(c),
        "is_coupon_favorite": fav,
        "distance_km": distance_km,
        # Dianping §1.2: branches this coupon is valid at; [] = all
        # branches of the shop.
        "branch_ids": b_ids,
        "branches": b_out,
    }


def coupon_out(db: Session, c: models.Coupon, user_id=None,
               lat: float | None = None, lng: float | None = None):
    shop, area_name = (
        db.query(models.Shop, models.Area.name)
        .outerjoin(models.Area, models.Area.id == models.Shop.area_id)
        .filter(models.Shop.id == c.shop_id).first() or (None, None)
    )
    vendor = db.query(models.User).filter(models.User.id == c.vendor_id).first()
    fav = False
    if user_id:
        fav = (
            db.query(models.Favorite)
            .filter(models.Favorite.user_id == user_id,
                    models.Favorite.coupon_id == c.id)
            .first()
            is not None
        )
    b_ids = coupon_branch_ids(db, c.id)
    b_out = coupon_branches_out(db, c.id, branch_ids=b_ids)
    return _build_coupon_dict(
        c, shop, area_name, vendor.name if vendor else "", fav, b_ids, b_out,
        lat=lat, lng=lng,
    )


def coupons_out_batch(db: Session, coupons: list[models.Coupon], user_id=None,
                      lat: float | None = None, lng: float | None = None) -> list[dict]:
    if not coupons:
        return []
    shop_ids = {c.shop_id for c in coupons if c.shop_id is not None}
    vendor_ids = {c.vendor_id for c in coupons if c.vendor_id is not None}
    coupon_ids = [c.id for c in coupons]

    shops_by_id: dict[int, tuple] = {}
    if shop_ids:
        for shop, area_name in (
            db.query(models.Shop, models.Area.name)
            .outerjoin(models.Area, models.Area.id == models.Shop.area_id)
            .filter(models.Shop.id.in_(shop_ids))
            .all()
        ):
            shops_by_id[shop.id] = (shop, area_name)

    vendors_by_id: dict[int, str] = {}
    if vendor_ids:
        for uid, uname in (
            db.query(models.User.id, models.User.name)
            .filter(models.User.id.in_(vendor_ids))
            .all()
        ):
            vendors_by_id[uid] = uname or ""

    fav_ids: set[int] = set()
    if user_id:
        fav_ids = {
            cid for (cid,) in (
                db.query(models.Favorite.coupon_id)
                .filter(models.Favorite.user_id == user_id,
                        models.Favorite.coupon_id.in_(coupon_ids))
                .all()
            )
        }

    cb_map: dict[int, list[int]] = {cid: [] for cid in coupon_ids}
    all_branch_ids: set[int] = set()
    for cid, bid in (
        db.query(models.CouponBranch.coupon_id, models.CouponBranch.branch_id)
        .filter(models.CouponBranch.coupon_id.in_(coupon_ids))
        .order_by(models.CouponBranch.branch_id)
        .all()
    ):
        cb_map[cid].append(bid)
        all_branch_ids.add(bid)

    branches_by_id: dict[int, dict] = {}
    if all_branch_ids:
        for b in (
            db.query(models.Branch)
            .filter(models.Branch.id.in_(all_branch_ids))
            .order_by(models.Branch.id)
            .all()
        ):
            branches_by_id[b.id] = {"id": b.id, "branch_id": b.id, "name": b.name}

    out = []
    for c in coupons:
        shop, area_name = shops_by_id.get(c.shop_id, (None, None))
        b_ids = cb_map.get(c.id, [])
        b_out = [branches_by_id[bid] for bid in b_ids if bid in branches_by_id]
        out.append(_build_coupon_dict(
            c, shop, area_name, vendors_by_id.get(c.vendor_id, ""),
            c.id in fav_ids, b_ids, b_out, lat=lat, lng=lng,
        ))
    return out


def shop_out(db: Session, s: models.Shop, user_id=None, *, related=None):
    rating = None
    if related is None:
        vendor = db.get(models.User, s.vendor_id)
        cat = db.get(models.Category, s.category_id) if s.category_id else None
        area = db.get(models.Area, s.area_id) if s.area_id else None
        related = (vendor.name if vendor else "", cat.name if cat else "",
                   area.name if area else "",
                   db.query(models.Branch).filter(models.Branch.shop_id == s.id).count())
        rating = db.get(ShopRating, s.id)
    vendor_name, category_name, area_name, branches = related
    fav = False
    if user_id:
        fav = (
            db.query(models.Favorite)
            .filter(models.Favorite.user_id == user_id,
                    models.Favorite.shop_id == s.id)
            .first()
            is not None
        )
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
        "review_count": rating.review_count if rating else 0,
        "is_shop_favorite": fav,
        "is_approved": bool(s.is_approved),
        # Dianping §1.4: merchant-maintained shop profile fields.
        "business_hours": _json_value(s.business_hours, {}),
        "gallery": _json_list(s.gallery),
        "announcement": s.announcement or "",
    }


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


def wallet_out(db: Session, w: models.WalletItem, gift=None):
    c = db.query(models.Coupon).filter(models.Coupon.id == w.coupon_id).first()
    shop = db.query(models.Shop).filter(models.Shop.id == c.shop_id).first() if c else None
    order = db.get(models.Order, w.order_id) if w.order_id else None
    items = (db.query(models.WalletItem).filter_by(order_id=order.id).all() if order else [])
    if order:
        from .serializers_packages import order_wallet_refundable
        from .order_allocation import wallet_order_consistent
        order_refundable = order_wallet_refundable(db, order, items)
        order_wallet_status = "ok" if wallet_order_consistent(order, items) else "needs_review"
    else:
        order_refundable = False
        order_wallet_status = "ok"
    return {
        **wallet_item_summary(w, c, shop.name if shop else ""),
        **wallet_gift_flags(db, w, c, shop, gift),
        "quantity": (order.quantity or 1) if order and len(items) == 1 else 1,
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
        "order_id": w.order_id,
        "is_package": bool(c and c.kind == "package"),
        "refund_policy": c.refund_policy if c else "anytime",
    }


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
