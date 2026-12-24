"""Published merchant discovery and map links."""
from datetime import datetime, timezone
from math import cos, radians

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import and_, func, or_
from sqlalchemy.orm import Session

from .. import models
from ..branch_catalog import (coupon_applies_to_branch, live_coupons, live_packages,
                              package_applies_to_branch)
from ..database import get_db
from ..geo import (google_maps_directions_url, google_maps_search_url,
                   haversine_km)
from ..models_line_b import ShopRating
from ..serializers import shop_out

router = APIRouter()
DEFAULT_RADIUS_KM = 10.0
MAX_RADIUS_KM = 50.0
SORTS = ("distance", "rating", "newest")


def published_shops(db, *, center=None, radius_km=DEFAULT_RADIUS_KM,
                    area_terms=(), category_terms=(), shop_terms=(), offer=None,
                    sort="distance", limit=None, category_id=None, after_id=0,
                    by_branch=False):
    """Filter and fetch catalogue metadata together, then rank using exact distance."""
    shop, area, cat = models.Shop, models.Area, models.Category
    voucher, package, branch = models.Coupon, models.Package, models.Branch
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    coupons = live_coupons(db, now).filter(
        voucher.shop_id == shop.id, voucher.remaining > 0, voucher.kind == "coupon")
    packages = live_packages(db, now).filter(package.shop_id == shop.id)
    if by_branch:
        coupons = coupons.filter(or_(branch.id.is_(None),
                                    coupon_applies_to_branch(voucher.id, branch.id)))
        packages = packages.filter(package_applies_to_branch(branch.id, allow_merchant_pin=True))
    active_coupons, active_packages = coupons.exists(), packages.exists()
    branches = (db.query(func.count(branch.id)).filter(branch.shop_id == shop.id)
                .correlate(shop).scalar_subquery())
    rows = (db.query(shop, models.User.name, cat.name, area.name, branches,
                     ShopRating, active_coupons, active_packages)
            .outerjoin(models.User, models.User.id == shop.vendor_id)
            .outerjoin(cat, cat.id == shop.category_id)
            .outerjoin(area, area.id == shop.area_id)
            .outerjoin(ShopRating, ShopRating.shop_id == shop.id)
            .filter(shop.is_approved.is_(True)))
    lat_col, lng_col = shop.latitude, shop.longitude
    if by_branch:
        # A merchant pin is a fallback only when it has no geocoded branch.
        rows = rows.outerjoin(branch, and_(branch.shop_id == shop.id,
                                           branch.latitude.is_not(None),
                                           branch.longitude.is_not(None))).add_columns(branch)
        lat_col = func.coalesce(branch.latitude, shop.latitude)
        lng_col = func.coalesce(branch.longitude, shop.longitude)
    if center is not None:
        lat, lng = center
        # Conservative bounding box before exact Haversine filtering. At the
        # poles or date line, latitude alone remains a safe pre-filter.
        delta_lat = radius_km / 110
        rows = rows.filter(lat_col.between(lat - delta_lat, lat + delta_lat),
                           lng_col.is_not(None))
        extreme_lat = abs(lat) + delta_lat
        if extreme_lat < 89:
            delta_lng = delta_lat / cos(radians(extreme_lat))
            if -180 < lng - delta_lng <= lng + delta_lng < 180:
                rows = rows.filter(lng_col.between(lng - delta_lng, lng + delta_lng))
    if category_id is not None:
        rows = rows.filter(shop.category_id == category_id, cat.is_active.is_(True))
    if after_id:
        rows = rows.filter(shop.id > after_id)
    if area_terms:
        parent_names = db.query(area.id).filter(or_(
            area.name.in_(area_terms), func.lower(area.name_en).in_(area_terms)))
        rows = rows.filter(or_(area.id.in_(parent_names),
                               area.parent_id.in_(parent_names)))
    if category_terms:
        rows = rows.filter(and_(cat.is_active.is_(True), or_(
            cat.name.in_(category_terms), func.lower(cat.name_en).in_(category_terms))))
    if shop_terms:
        rows = rows.filter(or_(*(func.lower(column).contains(term, autoescape=True)
                               for term in shop_terms
                               for column in (shop.name, shop.name_en, shop.description))))
    if offer == "package":
        rows = rows.filter(active_packages)
    elif offer == "coupon":
        rows = rows.filter(active_coupons)
    elif offer == "any":
        rows = rows.filter(or_(active_coupons, active_packages))

    if center is None:
        rows = rows.order_by(shop.id)
        if limit is not None:
            rows = rows.limit(limit)
    matches = []
    for item, vendor, category, district, count, rating_row, coupons, packages, *locations in rows:
        location = locations[0] if locations else None
        pin = location or item
        distance = None
        if center is not None:
            distance = haversine_km(*center, float(pin.latitude), float(pin.longitude))
            if distance > radius_km:
                continue
        overall = rating_row.overall if rating_row is not None else None
        matches.append((item, (vendor, category, district, count), overall, rating_row,
                        coupons, packages, location, distance))
    if center is not None:
        matches.sort(key=lambda row: (row[-1], row[0].id, row[-2].id if row[-2] else 0))
    if sort == "rating":
        matches.sort(key=lambda row: (row[2] is None, -(row[2] or 0)))
    elif sort == "newest":
        matches.sort(key=lambda row: row[0].created_at or datetime.min, reverse=True)

    out = []
    for item, related, _overall, rating_row, coupons, packages, location, distance in matches[:limit]:
        result = shop_out(db, item, related=related, rating_override=rating_row)
        result.update(distance_km=round(distance, 2) if distance is not None else None,
                      has_coupons=bool(coupons), has_packages=bool(packages),
                      created_at=item.created_at.isoformat() if item.created_at else None)
        if location is not None:
            result["branch"] = {"branch_id": location.id, "branch_name": location.name,
                                "address": location.address or "",
                                "latitude": float(location.latitude),
                                "longitude": float(location.longitude)}
        pin = location or item
        if pin.latitude is not None and pin.longitude is not None:
            lat, lng = float(pin.latitude), float(pin.longitude)
            result.update(google_maps_url=google_maps_search_url(lat, lng),
                          directions_url=google_maps_directions_url(lat, lng))
        out.append(result)
    return out


@router.get("/discover/shops")
def discover_shops(category_id: int = Query(..., gt=0), after_id: int = Query(0, ge=0),
                   db: Session = Depends(get_db)):
    category = db.get(models.Category, category_id)
    if category is None or not category.is_active:
        raise HTTPException(status_code=404, detail="找不到此商戶分類")
    shops = published_shops(db, category_id=category_id, after_id=after_id, limit=25)
    return {"category": {"name": category.name, "name_en": category.name_en},
            "shops": shops[:24], "next_after_id": shops[23]["id"] if len(shops) > 24 else None}


@router.get("/nearby-shops")
def nearby_shops(lat: float = Query(None), lng: float = Query(None),
                 radius_km: float = Query(DEFAULT_RADIUS_KM, gt=0, le=MAX_RADIUS_KM),
                 sort: str = Query("distance"), by_branch: bool = Query(False),
                 offers_only: bool = Query(False), db: Session = Depends(get_db)):
    if lat is None or lng is None:
        raise HTTPException(status_code=400, detail="需要定位（lat/lng）才能列出附近商户")
    if sort not in SORTS:
        raise HTTPException(status_code=400, detail="sort 只支援 distance / rating / newest")
    if not (-90 <= lat <= 90 and -180 <= lng <= 180):
        raise HTTPException(status_code=400, detail="經緯度超出範圍")
    shops = published_shops(db, center=(lat, lng), radius_km=radius_km, sort=sort,
                            by_branch=by_branch, offer="any" if offers_only else None)
    return {"center": {"lat": lat, "lng": lng}, "radius_km": radius_km,
            "sort": sort, "total": len(shops), "shops": shops}


@router.get("/shops/{shop_id}/map")
def shop_map(shop_id: int, db: Session = Depends(get_db)):
    shop = db.get(models.Shop, shop_id)
    if shop is None or not shop.is_approved:
        raise HTTPException(status_code=404, detail="找不到此商店")
    lat = float(shop.latitude) if shop.latitude is not None else None
    lng = float(shop.longitude) if shop.longitude is not None else None
    with_coordinates = lat is not None and lng is not None
    return {"shop_id": shop.id, "shop_name": shop.name, "address": shop.address or "",
            "latitude": lat, "longitude": lng,
            "google_maps_url": (google_maps_search_url(lat, lng) if with_coordinates
                                else google_maps_search_url(shop.address or shop.name)),
            "directions_url": google_maps_directions_url(lat, lng) if with_coordinates else None}
