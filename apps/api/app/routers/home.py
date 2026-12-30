"""Discovery routes: home, banners, classification, lists, shop/coupon details.

Endpoint names mirror the originals (REVERSE_SUPPLEMENT.md §4.1), including
the original misspellings: `recomandation-coupons`, `get-used-merchents-shop`,
`get-postion-shops`, `get-nearest-branchs`.
"""
import math

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response

from ..http_etag import json_with_etag
from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from .. import config, models
from ..branch_catalog import (coupon_applies_to_branch, live_coupons, live_packages,
                              package_applies_to_branch)
from ..database import get_db
from ..deps import get_current_user, get_optional_user
from ..models_engagement import StampCampaign, UserStampCard
from ..serializers import (coupon_branches_out, coupon_out, coupon_time_slots,
                           coupons_out_batch, home_coupons_out, shop_out,
                           shops_out_batch, wallet_item_summary)
from ..serializers_packages import packages_out_batch
from ..timeutil import utcnow as _now
from .engagement import _stamp_card_out
from .nearby import published_shops
from .reviews import _rating_distribution, popular_shop_tags, recent_shop_reviews

router = APIRouter()


def _active_coupons(db: Session):
    # §3.3: only live coupons — active AND inside their validity
    # window. Scheduled (approved, valid_from in the future) and
    # legacy active-but-early rows never appear on public lists.
    return live_coupons(db, _now())


def _optional_user(db: Session, authorization: str = None):
    return None


@router.get("/home")
def get_home(lat: float = Query(None), lng: float = Query(None),
             user: models.User | None = Depends(get_optional_user),
             db: Session = Depends(get_db)):
    active = _active_coupons(db)
    popular = active.order_by(models.Coupon.downloads.desc()).limit(10).all()
    week = active.order_by(models.Coupon.id.desc()).limit(10).all()
    recommended = active.order_by(models.Coupon.id).limit(10).all()
    limited = active.filter(models.Coupon.is_limited_time.is_(True)).all()
    rendered_shops = published_shops(db, limit=10)
    rendered_coupons = home_coupons_out(
        db, {coupon.id: coupon for coupon in (*popular, *week, *recommended, *limited)},
        lat=lat, lng=lng,
    )
    unread_notifications = (
        db.query(models.Notification.id)
        .filter(
            models.Notification.user_id == user.id,
            models.Notification.is_read.is_(False),
        )
        .count()
        if user is not None
        else 0
    )
    return {
        "unread_notifications": unread_notifications,
        "banners": [
            {"image": "assets/images/v4_hero_dimsum.jpg", "title": "全新優惠券平台",
             "subtitle": "Coupon GO!"},
            {"image": "assets/images/v4_hero_hotpot.jpg", "title": "新客戶首月免費",
             "subtitle": "訂閱計劃"},
        ],
        "categories": [
            {"id": c.id, "name": c.name, "name_en": c.name_en, "icon": c.icon}
            for c in db.query(models.Category).filter(models.Category.is_active.is_(True))
                    .order_by(models.Category.id)
        ],
        "popular_coupons": [rendered_coupons[c.id] for c in popular],
        "week_coupons": [rendered_coupons[c.id] for c in week],
        "most_grab": [rendered_coupons[c.id] for c in popular],
        "recommended": [rendered_coupons[c.id] for c in recommended],
        "limited_time_coupons": [rendered_coupons[c.id] for c in limited],
        "popular_merchants": rendered_shops,
        "frequently_used_shops": rendered_shops[:6],
        "new_shops": rendered_shops[:6],
    }


@router.get("/advertisement-banners")
def get_banners(db: Session = Depends(get_db), request: Request = None):
    # The only endpoint confirmed guest-callable in the original app.
    return json_with_etag(request, {"banners": [
        {"image": "assets/images/v4_hero_dimsum.jpg", "title": "全新優惠券平台"},
        {"image": "assets/images/v4_hero_hotpot.jpg", "title": "新客戶首月免費"},
    ]})


@router.get("/get-classification-coupons")
def get_classification(category_id: int = None, area: str = None,
                       db: Session = Depends(get_db)):
    q = _active_coupons(db)
    if category_id:
        q = q.filter(models.Coupon.category_id == category_id)
    if area:
        region_ids = select(models.Area.id).where(models.Area.name == area)
        shop_ids = select(models.Shop.id).join(models.Area, models.Shop.area_id == models.Area.id).where(
            or_(models.Area.id.in_(region_ids), models.Area.parent_id.in_(region_ids))
        )
        q = q.filter(models.Coupon.shop_id.in_(shop_ids))
    return {"coupons": coupons_out_batch(db, q.all())}


@router.get("/get-limited-time-coupons")
def get_limited_time(db: Session = Depends(get_db)):
    q = _active_coupons(db).filter(models.Coupon.is_limited_time.is_(True))
    return {"coupons": coupons_out_batch(db, q.all())}


@router.get("/get-most-people-grab")
def get_most_grab(db: Session = Depends(get_db)):
    q = _active_coupons(db).order_by(models.Coupon.downloads.desc())
    return {"coupons": coupons_out_batch(db, q.all())}


@router.get("/recomandation-coupons")
def get_recommended(db: Session = Depends(get_db)):
    q = _active_coupons(db).order_by(models.Coupon.id)
    return {"coupons": coupons_out_batch(db, q.all())}


@router.get("/get-used-merchents-shop")
def get_frequently_used(db: Session = Depends(get_db)):
    shops = db.query(models.Shop).filter(models.Shop.is_approved.is_(True)).all()
    return {"shops": shops_out_batch(db, shops)}


@router.get("/get-postion-shops")
def get_position_shops(lat: float = Query(None), lng: float = Query(None),
                       db: Session = Depends(get_db)):
    shops = db.query(models.Shop).filter(models.Shop.is_approved.is_(True)).all()
    rendered = shops_out_batch(db, shops)
    out = []
    for s, d in zip(shops, rendered, strict=True):
        if lat is not None and lng is not None and s.latitude and s.longitude:
            d["nearest_shop_distance"] = round(_haversine(
                lat, lng, float(s.latitude), float(s.longitude)), 2)
        else:
            d["nearest_shop_distance"] = None
        out.append(d)
    out.sort(key=lambda x: (x["nearest_shop_distance"] is None,
                            x["nearest_shop_distance"] or 0))
    return {"shops": out}


def _haversine(lat1, lng1, lat2, lng2):
    r = 6371.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlmb = math.radians(lng2 - lng1)
    a = math.sin(dphi / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dlmb / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


@router.get("/get-area-list")
def get_areas(db: Session = Depends(get_db), request: Request = None):
    return json_with_etag(request, {"areas": [
        {"id": a.id, "name": a.name, "name_en": a.name_en}
        for a in db.query(models.Area).all()
    ]})


@router.get("/get-hong-kong-list")
def get_hong_kong(db: Session = Depends(get_db)):
    return _area_shops(db, "香港")


@router.get("/get-kowloon-list")
def get_kowloon(db: Session = Depends(get_db)):
    return _area_shops(db, "九龍")


@router.get("/get-new-territories-list")
def get_new_territories(db: Session = Depends(get_db)):
    return _area_shops(db, "新界")


def _area_shops(db: Session, name: str):
    area = db.query(models.Area).filter(models.Area.name == name).first()
    if not area:
        return {"shops": []}
    shops = db.query(models.Shop).filter(models.Shop.area_id == area.id).all()
    return {"area": name, "shops": shops_out_batch(db, shops)}


@router.get("/get-category-list")
def get_categories(db: Session = Depends(get_db), request: Request = None):
    return json_with_etag(request, {"categories": [
        {"id": c.id, "name": c.name, "name_en": c.name_en, "icon": c.icon}
        for c in db.query(models.Category).all()
    ]})


@router.get("/shop-details")
def shop_details(shop_id: int,
                 user: models.User | None = Depends(get_optional_user),
                 db: Session = Depends(get_db)):
    shop = db.query(models.Shop).filter(models.Shop.id == shop_id).first()
    if shop is None:
        raise HTTPException(status_code=404, detail="找不到此商店")
    now = _now()
    branches = db.query(models.Branch).filter(models.Branch.shop_id == shop.id).all()
    coupons = _active_coupons(db).filter(models.Coupon.shop_id == shop.id).all()
    pkgs = (
        live_packages(db, now)
        .filter(models.Package.shop_id == shop.id)
        .order_by(models.Package.id.desc())
        .all()
        if shop.is_approved
        else []
    )
    stamp_card_dto = None
    if shop.is_approved:
        campaign = (
            db.query(StampCampaign)
            .filter(
                StampCampaign.shop_id == shop.id,
                StampCampaign.status == "active",
                StampCampaign.valid_to > now,
            )
            .order_by(StampCampaign.id.asc())
            .first()
        )
        if campaign is not None:
            card = (
                db.query(UserStampCard)
                .filter_by(user_id=user.id, campaign_id=campaign.id)
                .first()
                if user is not None
                else None
            )
            stamp_card_dto = _stamp_card_out(campaign, shop, card, now)
    return {
        "shop": shop_out(db, shop, user.id if user is not None else None),
        "branches": [{"id": b.id, "branch_id": b.id, "shop_id": b.shop_id,
                      "branch_name": b.name, "address": b.address or "",
                      "phone": b.phone or ""} for b in branches],
        "coupons": coupons_out_batch(db, coupons, user_id=user.id if user is not None else None),
        "packages": packages_out_batch(
            db,
            pkgs,
            user_id=user.id if user is not None else None,
            include_reviews=False,
        ),
        "stamp_card": stamp_card_dto,
        "rating_distribution": _rating_distribution(db, shop.id) if shop.is_approved else {},
        "popular_tags": popular_shop_tags(db, shop.id) if shop.is_approved else [],
        "latest_reviews": recent_shop_reviews(db, shop.id) if shop.is_approved else [],
    }


@router.get("/branch-details")
def branch_details(branch_id: int, db: Session = Depends(get_db)):
    branch = db.get(models.Branch, branch_id)
    if branch is None:
        raise HTTPException(status_code=404, detail="找不到此分店")
    shop = db.get(models.Shop, branch.shop_id)
    coupons, packages = [], []
    if shop is not None and shop.is_approved:
        now = _now()
        coupons = (live_coupons(db, now)
                   .filter(models.Coupon.shop_id == shop.id, models.Coupon.kind == "coupon",
                           models.Coupon.remaining > 0,
                           coupon_applies_to_branch(models.Coupon.id, branch.id))
                   .order_by(models.Coupon.id.desc()).all())
        packages = (live_packages(db, now)
                    .filter(models.Package.shop_id == shop.id,
                            package_applies_to_branch(branch.id))
                    .order_by(models.Package.id.desc()).all())
    return {"id": branch.id, "branch_id": branch.id, "shop_id": branch.shop_id,
            "branch_name": branch.name, "address": branch.address or "",
            "phone": branch.phone or "", "latitude": branch.latitude, "longitude": branch.longitude,
            "coupons": coupons_out_batch(db, coupons),
            "packages": packages_out_batch(db, packages, include_reviews=False)}


@router.get("/get-nearest-branchs")
def get_branches(shop_id: int, db: Session = Depends(get_db)):
    branches = db.query(models.Branch).filter(models.Branch.shop_id == shop_id).all()
    return {"branches": [{"id": b.id, "branch_id": b.id, "shop_id": b.shop_id,
                          "branch_name": b.name, "address": b.address or "",
                          "phone": b.phone or ""} for b in branches]}


@router.get("/coupon-details-new")
def coupon_details(coupon_id: int, response: Response, db: Session = Depends(get_db),
                   user: models.User | None = Depends(get_optional_user)):
    c = db.query(models.Coupon).filter(models.Coupon.id == coupon_id).first()
    if c is None:
        raise HTTPException(status_code=404, detail="找不到此優惠券")
    shop = db.query(models.Shop).filter(models.Shop.id == c.shop_id).first()
    uid = user.id if user is not None else None
    now = _now()
    if user is not None:
        response.headers["Cache-Control"] = "no-store"
    wallet = (db.query(models.WalletItem).filter_by(user_id=user.id, coupon_id=c.id)
              if user is not None else None)
    presentation = {}
    item = None
    if (c.kind == "coupon" and c.package_id is None
            and not c.is_points_exchange and (c.sale_price or 0) <= 0):
        if (wallet is not None and user.role == "customer" and c.status in ("active", "sold_out")
                and c.valid_from <= now < c.valid_to):
            item = (wallet.filter(models.WalletItem.status == 1,
                                  models.WalletItem.source.in_(("claim", "gift")))
                    .order_by(models.WalletItem.id.desc()).first())
        presentation["presentable_wallet_item"] = (
            wallet_item_summary(item, c, shop.name if shop else "") if item else None)
    claimed = item is not None or (
        wallet is not None and wallet.with_entities(models.WalletItem.id).first() is not None)
    shop_branches = []
    more_coupons = []
    shop_packages = []
    stamp_card_dto = None
    latest_reviews = []
    if shop is not None and shop.is_approved:
        branches = (
            db.query(models.Branch)
            .filter(models.Branch.shop_id == shop.id)
            .order_by(models.Branch.id)
            .all()
        )
        shop_branches = [
            {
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
            for b in branches
        ]
        other_coupons = (
            _active_coupons(db)
            .filter(models.Coupon.shop_id == shop.id, models.Coupon.id != c.id)
            .order_by(models.Coupon.downloads.desc(), models.Coupon.id.desc())
            .limit(4)
            .all()
        )
        more_coupons = coupons_out_batch(db, other_coupons, user_id=uid)
        pkgs = (
            live_packages(db, now)
            .filter(models.Package.shop_id == shop.id)
            .order_by(models.Package.id.desc())
            .limit(3)
            .all()
        )
        shop_packages = packages_out_batch(db, pkgs, include_reviews=False)
        campaign = (
            db.query(StampCampaign)
            .filter(
                StampCampaign.shop_id == shop.id,
                StampCampaign.status == "active",
                StampCampaign.valid_to > now,
            )
            .order_by(StampCampaign.id.asc())
            .first()
        )
        if campaign is not None:
            card = (
                db.query(UserStampCard)
                .filter_by(user_id=user.id, campaign_id=campaign.id)
                .first()
                if user is not None
                else None
            )
            stamp_card_dto = _stamp_card_out(campaign, shop, card, now)
        latest_reviews = recent_shop_reviews(db, shop.id, limit=4)
    return {
        "is_claimed": claimed,
        "coupon": coupon_out(db, c, user_id=uid),
        "shop": shop_out(db, shop, user_id=uid) if shop else None,
        "shop_branches": shop_branches,
        "stamp_card": stamp_card_dto,
        "more_coupons": more_coupons,
        "shop_packages": shop_packages,
        "rating_distribution": _rating_distribution(db, shop.id) if (shop is not None and shop.is_approved) else {},
        "popular_tags": popular_shop_tags(db, shop.id) if (shop is not None and shop.is_approved) else [],
        "latest_reviews": latest_reviews,
        **presentation,
    }


def public_coupon_summary(db: Session, coupon_id: int) -> dict | None:
    """Read only the customer-facing fields of a published coupon."""
    now = _now()
    row = (db.query(models.Coupon, models.Shop.name)
           .join(models.Shop, models.Shop.id == models.Coupon.shop_id)
           .filter(models.Coupon.id == coupon_id,
                   models.Shop.is_approved.is_(True),
                   models.Coupon.kind == "coupon", models.Coupon.package_id.is_(None),
                   models.Coupon.is_points_exchange.is_(False),
                   models.Coupon.valid_from <= now,
                   models.Coupon.status.in_(("active", "sold_out", "expired")))
           .first())
    if row is None:
        return None
    coupon, shop_name = row
    status = coupon.status
    if coupon.valid_to <= now:
        status = "expired"
    elif status == "active" and coupon.remaining <= 0:
        status = "sold_out"
    return {"coupon": {
        "coupon_id": coupon.id, "coupon_name": coupon.coupon_name, "shop_name": shop_name,
        "coupon_type": coupon.coupon_type, "cash_amount": coupon.cash_amount,
        "percentage": coupon.percentage, "gift": coupon.gift,
        "discount_price": coupon.discount_price, "regular_price": coupon.regular_price,
        "sale_price": coupon.sale_price, "min_spend": coupon.min_spend,
        "refund_policy": coupon.refund_policy,
        "time_slots": coupon_time_slots(coupon),
        "branches": [{"name": branch["name"]} for branch in coupon_branches_out(db, coupon.id)],
        "image": coupon.image, "valid_to": coupon.valid_to, "status": status,
        "remaining": coupon.remaining, "total": coupon.total,
        "additional_terms": coupon.additional_terms,
    }}


@router.get("/public-coupons/{coupon_id}")
def get_public_coupon(coupon_id: int, response: Response, db: Session = Depends(get_db)):
    payload = public_coupon_summary(db, coupon_id) if 0 < coupon_id <= 2_147_483_647 else None
    if payload is None:
        raise HTTPException(404, "此優惠券連結暫不可用", headers={"Cache-Control": "no-store"})
    response.headers["Cache-Control"] = "no-store"
    return payload


def public_package_summary(db: Session, package_id: int) -> dict | None:
    """Read only the customer-facing fields of a published package."""
    import json
    from datetime import timezone
    from ..models_packages import Package

    now = _now()
    row = (
        db.query(Package, models.Shop, models.Area.name)
        .join(models.Shop, models.Shop.id == Package.shop_id)
        .outerjoin(models.Area, models.Area.id == models.Shop.area_id)
        .filter(
            Package.id == package_id,
            models.Shop.is_approved.is_(True),
            Package.valid_from <= now,
            Package.status.in_(("active", "sold_out", "expired")),
        )
        .first()
    )
    if row is None:
        return None
    pkg, shop, area_name = row
    status = pkg.status
    if pkg.valid_to is not None and pkg.valid_to <= now:
        status = "expired"
    elif status == "active" and (pkg.stock_left or 0) <= 0:
        status = "sold_out"

    try:
        raw_items = json.loads(pkg.items) if pkg.items else []
    except (TypeError, ValueError):
        raw_items = []
    clean_items = []
    if isinstance(raw_items, list):
        for entry in raw_items:
            if not isinstance(entry, dict) or not isinstance(entry.get("name"), str):
                continue
            qty = entry.get("qty", entry.get("quantity", 1))
            if type(qty) is not int or qty <= 0:
                qty = 1
            item_out = {"name": entry["name"], "qty": qty}
            for opt in ("category", "price"):
                if opt in entry and entry[opt] is not None:
                    item_out[opt] = entry[opt]
            clean_items.append(item_out)

    try:
        raw_rules = json.loads(pkg.usage_rules) if pkg.usage_rules else {}
    except (TypeError, ValueError):
        raw_rules = {}
    clean_rules = {}
    if isinstance(raw_rules, dict):
        for key in ("need_booking", "stackable", "weekday_only", "holiday"):
            if type(raw_rules.get(key)) is bool:
                clean_rules[key] = raw_rules[key]
        for key in ("time_slots", "includes", "excludes"):
            val = raw_rules.get(key)
            if isinstance(val, list) and all(isinstance(x, str) for x in val):
                clean_rules[key] = val

    branches = (
        db.query(models.Branch)
        .filter(models.Branch.shop_id == shop.id)
        .order_by(models.Branch.id)
        .all()
    )
    clean_branches = [
        {"branch_name": b.name, "address": b.address or ""} for b in branches
    ]
    return {
        "package": {
            "id": pkg.id,
            "name": pkg.name,
            "name_en": pkg.name_en or "",
            "shop_id": shop.id,
            "shop_name": shop.name,
            "shop_area": area_name or "",
            "package_price": float(pkg.package_price),
            "original_price": float(pkg.original_price),
            "person_count": int(pkg.person_count or 1),
            "status": status,
            "stock_left": 0 if status != "active" else int(pkg.stock_left or 0),
            "valid_from": (
                pkg.valid_from.replace(tzinfo=timezone.utc).isoformat()
                if pkg.valid_from
                else None
            ),
            "valid_to": (
                pkg.valid_to.replace(tzinfo=timezone.utc).isoformat()
                if pkg.valid_to
                else None
            ),
            "refund_policy": pkg.refund_policy,
            "usage_rules": clean_rules,
            "items": clean_items,
            "branches": clean_branches,
        }
    }


@router.get("/public-packages/{package_id}")
def get_public_package(package_id: int, response: Response, db: Session = Depends(get_db)):
    payload = public_package_summary(db, package_id) if 0 < package_id <= 2_147_483_647 else None
    if payload is None:
        raise HTTPException(404, "此套餐連結暫不可用", headers={"Cache-Control": "no-store"})
    response.headers["Cache-Control"] = "no-store"
    return payload


def public_shop_summary(db: Session, shop_id: int) -> dict | None:
    """Read only customer-facing fields of an approved public shop (no vendor/account IDs)."""
    from ..models_packages import Package
    from ..serializers_packages import packages_out_batch

    shop = (
        db.query(models.Shop)
        .filter(models.Shop.id == shop_id, models.Shop.is_approved.is_(True))
        .first()
    )
    if shop is None:
        return None
    raw_shop = shop_out(db, shop, None)
    clean_shop = {
        k: v
        for k, v in raw_shop.items()
        if k not in ("vendor_id", "vendor_name", "user_id", "is_shop_favorite")
    }
    branches = (
        db.query(models.Branch)
        .filter(models.Branch.shop_id == shop_id)
        .order_by(models.Branch.id)
        .all()
    )
    now = _now()
    coupons = (
        _active_coupons(db)
        .filter(models.Coupon.shop_id == shop_id)
        .order_by(models.Coupon.id)
        .all()
    )
    pkgs = (
        db.query(Package)
        .filter(
            Package.shop_id == shop_id,
            Package.status == "active",
            Package.valid_from <= now,
            Package.valid_to > now,
        )
        .order_by(Package.id.desc())
        .all()
    )
    clean_coupons = [
        {
            k: v
            for k, v in c.items()
            if k not in ("vendor_id", "vendor_name", "user_id", "is_coupon_favorite")
        }
        for c in coupons_out_batch(db, coupons, user_id=None)
    ]
    clean_packages = [
        {k: v for k, v in p.items() if k not in ("vendor_id", "user_id")}
        for p in packages_out_batch(db, pkgs, user_id=None)
    ]
    return {
        "shop": clean_shop,
        "branches": [
            {
                "id": b.id,
                "branch_id": b.id,
                "shop_id": b.shop_id,
                "branch_name": b.name,
                "address": b.address or "",
                "phone": b.phone or "",
            }
            for b in branches
        ],
        "coupons": clean_coupons,
        "packages": clean_packages,
    }


@router.get("/public-shops/{shop_id}")
def get_public_shop(shop_id: int, response: Response, db: Session = Depends(get_db)):
    payload = public_shop_summary(db, shop_id) if 0 < shop_id <= 2_147_483_647 else None
    if payload is None:
        raise HTTPException(404, "此商舖連結暫不可用", headers={"Cache-Control": "no-store"})
    response.headers["Cache-Control"] = "no-store"
    return payload


@router.get("/get-collection-shops")
def get_collection_shops(user: models.User = Depends(get_current_user),
                         db: Session = Depends(get_db)):
    favs = db.query(models.Favorite).filter(
        models.Favorite.user_id == user.id,
        models.Favorite.shop_id.isnot(None)).all()
    shop_ids = [f.shop_id for f in favs if f.shop_id is not None]
    if not shop_ids:
        return {"shops": []}
    by_id = {s.id: s for s in db.query(models.Shop).filter(models.Shop.id.in_(shop_ids)).all()}
    ordered = [by_id[sid] for sid in shop_ids if sid in by_id]
    return {"shops": shops_out_batch(db, ordered, user_id=user.id)}


@router.get("/favorite-coupon-list")
def get_favorite_coupons(user: models.User = Depends(get_current_user),
                         db: Session = Depends(get_db)):
    favs = db.query(models.Favorite).filter(
        models.Favorite.user_id == user.id,
        models.Favorite.coupon_id.isnot(None)).all()
    coupon_ids = [f.coupon_id for f in favs if f.coupon_id is not None]
    if not coupon_ids:
        return {"coupons": []}
    by_id = {c.id: c for c in db.query(models.Coupon).filter(models.Coupon.id.in_(coupon_ids)).all()}
    ordered = [by_id[cid] for cid in coupon_ids if cid in by_id]
    return {"coupons": coupons_out_batch(db, ordered, user_id=user.id)}


@router.post("/favorite-shop")
def favorite_shop(shop_id: int, user: models.User = Depends(get_current_user),
                  db: Session = Depends(get_db)):
    fav = db.query(models.Favorite).filter(
        models.Favorite.user_id == user.id,
        models.Favorite.shop_id == shop_id).first()
    if fav:
        db.delete(fav)
        db.commit()
        return {"is_shop_favorite": False}
    db.add(models.Favorite(user_id=user.id, shop_id=shop_id))
    db.commit()
    return {"is_shop_favorite": True}


@router.post("/favorite-coupon-all")
def favorite_coupon(coupon_id: int, user: models.User = Depends(get_current_user),
                    db: Session = Depends(get_db)):
    fav = db.query(models.Favorite).filter(
        models.Favorite.user_id == user.id,
        models.Favorite.coupon_id == coupon_id).first()
    if fav:
        db.delete(fav)
        db.commit()
        return {"is_coupon_favorite": False}
    db.add(models.Favorite(user_id=user.id, coupon_id=coupon_id))
    db.commit()
    return {"is_coupon_favorite": True}


@router.get("/get-subscription-categories-list")
def get_sub_categories(db: Session = Depends(get_db), request: Request = None):
    return json_with_etag(request, {"categories": [
        {"id": c.id, "name": c.name} for c in db.query(models.Category).all()]})


@router.get("/get-subscription-plan-list")
def get_plans(db: Session = Depends(get_db), request: Request = None):
    plans = db.query(models.SubscriptionPlan).filter(
        models.SubscriptionPlan.is_active.is_(True)).all()
    return json_with_etag(request, {"plans": [
        {"id": p.id, "name": p.name, "monthly_fee": float(p.monthly_fee),
         "coupon_limit": p.coupon_limit, "description": p.description or ""}
        for p in plans]})


@router.get("/app-config")
def app_config(request: Request = None):
    """Public display rules only; never serialize the config module or env."""
    return json_with_etag(request, {
        "points_claim": config.POINTS_CLAIM,
        "points_redeem": config.POINTS_REDEEM,
        "points_review": config.POINTS_REVIEW,
        # P1-C: paid voucher redeem rate and grant validity.
        "points_per_hkd": config.POINTS_PER_HKD,
        "points_expire_months": config.POINTS_EXPIRE_MONTHS,
        "qr_ttl_seconds": config.QR_TTL_SECONDS,
        "cashback_unlock_days": config.CASHBACK_DINEIN_UNLOCK_DAYS,
        # M10: cashback_enabled follows the CASHBACK_ENABLED switch;
        # points_exchange_cost is the single-source 9-points voucher
        # cost; open_login is field-only for now (no behaviour change).
        "cashback_enabled": config.CASHBACK_ENABLED,
        "points_exchange_cost": config.POINTS_EXCHANGE_COST,
        "open_login": config.OPEN_LOGIN,
    })
