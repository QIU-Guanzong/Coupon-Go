"""Search suggestions (three-branch), search history, Places proxy, filters."""
from datetime import datetime, timezone
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, StringConstraints
from sqlalchemy import and_, func, or_, select
from sqlalchemy.orm import Session

from .. import google_places, models
from ..database import get_db
from ..http_etag import json_with_etag
from ..serializers import coupons_out_batch
from ..deps import get_current_user

router = APIRouter()
HISTORY_LIMIT = 20


class SearchHistoryEntry(BaseModel):
    search_value: Annotated[str, StringConstraints(
        strip_whitespace=True, min_length=1, max_length=120, pattern=r"^[^\x00]+$",
    )]


def _now():
    return datetime.now(timezone.utc).replace(tzinfo=None)


from decimal import Decimal
from ..models_packages import Package
from ..qbot_places import expand_place_search_terms


def _fmt_hkd(val) -> str:
    d = Decimal(str(val or 0))
    return str(int(d)) if d == d.to_integral_value() else f"{d:.2f}"


@router.post("/auto-suggestion-new")
def auto_suggestion(keyword: str, db: Session = Depends(get_db)):
    """Unified Search 2.0 (four-branch):
    coupon -> coupon detail; package -> package detail;
    non-coupon + has_branch=1 -> branch detail; otherwise -> shop detail.
    Also expands 35+ HK landmarks/MTR malls (e.g. '海港城' -> '尖沙咀') via qbot_places."""
    kw_low = keyword.strip().lower()
    if not kw_low:
        return {"suggestions": [], "keyword": keyword}
    now = _now()
    place_terms, residual_terms = expand_place_search_terms(keyword)
    out = []

    coupon_clauses = [
        func.lower(models.Coupon.coupon_name).contains(kw_low, autoescape=True),
        func.lower(func.coalesce(models.Coupon.name_en, "")).contains(kw_low, autoescape=True),
    ]
    if place_terms:
        place_shop_match = or_(
            *[
                or_(
                    func.lower(func.coalesce(models.Shop.address, "")).contains(pt, autoescape=True),
                    func.lower(func.coalesce(models.Area.name, "")).contains(pt, autoescape=True),
                    func.lower(func.coalesce(models.Area.name_en, "")).contains(pt, autoescape=True),
                )
                for pt in place_terms
            ]
        )
        if residual_terms:
            res_match = and_(
                *[
                    or_(
                        func.lower(models.Coupon.coupon_name).contains(rt, autoescape=True),
                        func.lower(func.coalesce(models.Coupon.name_en, "")).contains(rt, autoescape=True),
                        func.lower(models.Shop.name).contains(rt, autoescape=True),
                        func.lower(func.coalesce(models.Shop.name_en, "")).contains(rt, autoescape=True),
                    )
                    for rt in residual_terms
                ]
            )
            coupon_clauses.append(and_(place_shop_match, res_match))
        else:
            coupon_clauses.append(place_shop_match)

    coupons = (
        db.query(models.Coupon)
        .join(models.Shop, models.Coupon.shop_id == models.Shop.id)
        .outerjoin(models.Area, models.Shop.area_id == models.Area.id)
        .filter(
            models.Shop.is_approved.is_(True),
            models.Coupon.status == "active",
            models.Coupon.valid_from <= now,
            models.Coupon.valid_to > now,
            or_(*coupon_clauses),
        )
        .order_by(models.Coupon.id)
        .limit(5)
        .all()
    )
    for row in coupons_out_batch(db, coupons):
        out.append({"kind": "coupon", "id": row["id"], "title": row["coupon_name"],
                    "subtitle": "", "has_branch": 0, "offer_decision": row["offer_decision"]})

    pkg_clauses = [
        func.lower(Package.name).contains(kw_low, autoescape=True),
        func.lower(func.coalesce(Package.name_en, "")).contains(kw_low, autoescape=True),
        func.lower(models.Shop.name).contains(kw_low, autoescape=True),
        func.lower(func.coalesce(models.Shop.name_en, "")).contains(kw_low, autoescape=True),
    ]
    if place_terms:
        pkg_place_match = or_(
            *[
                or_(
                    func.lower(func.coalesce(models.Shop.address, "")).contains(pt, autoescape=True),
                    func.lower(func.coalesce(models.Area.name, "")).contains(pt, autoescape=True),
                    func.lower(func.coalesce(models.Area.name_en, "")).contains(pt, autoescape=True),
                )
                for pt in place_terms
            ]
        )
        if residual_terms:
            pkg_res_match = and_(
                *[
                    or_(
                        func.lower(Package.name).contains(rt, autoescape=True),
                        func.lower(func.coalesce(Package.name_en, "")).contains(rt, autoescape=True),
                        func.lower(func.coalesce(Package.items, "")).contains(rt, autoescape=True),
                        func.lower(models.Shop.name).contains(rt, autoescape=True),
                        func.lower(func.coalesce(models.Shop.name_en, "")).contains(rt, autoescape=True),
                    )
                    for rt in residual_terms
                ]
            )
            pkg_clauses.append(and_(pkg_place_match, pkg_res_match))
        else:
            pkg_clauses.append(pkg_place_match)

    packages = (
        db.query(Package, models.Shop)
        .join(models.Shop, Package.shop_id == models.Shop.id)
        .outerjoin(models.Area, models.Shop.area_id == models.Area.id)
        .filter(
            models.Shop.is_approved.is_(True),
            Package.status == "active",
            Package.stock_left > 0,
            Package.valid_from <= now,
            Package.valid_to > now,
            or_(*pkg_clauses),
        )
        .order_by(Package.package_price.asc(), Package.id.asc())
        .limit(5)
        .all()
    )
    for pkg, pkg_shop in packages:
        price_str = _fmt_hkd(pkg.package_price)
        out.append({
            "kind": "package",
            "id": pkg.id,
            "title": pkg.name,
            "title_en": pkg.name_en or "",
            "subtitle": f"HK${price_str} · {pkg_shop.name}",
            "sale_price": str(pkg.package_price),
            "original_price": str(pkg.original_price),
            "person_count": pkg.person_count,
            "shop_name": pkg_shop.name,
            "has_branch": 0,
        })

    shop_terms = [kw_low, *[pt for pt in place_terms if pt != kw_low]]
    shop_clauses = [
        or_(
            func.lower(models.Shop.name).contains(term, autoescape=True),
            func.lower(func.coalesce(models.Shop.name_en, "")).contains(term, autoescape=True),
            func.lower(func.coalesce(models.Shop.address, "")).contains(term, autoescape=True),
            func.lower(func.coalesce(models.Area.name, "")).contains(term, autoescape=True),
            func.lower(func.coalesce(models.Area.name_en, "")).contains(term, autoescape=True),
        )
        for term in shop_terms
    ]
    if place_terms and residual_terms:
        shop_place = or_(*shop_clauses[1:]) if len(shop_clauses) > 1 else shop_clauses[0]
        shop_res = and_(
            *[
                or_(
                    func.lower(models.Shop.name).contains(rt, autoescape=True),
                    func.lower(func.coalesce(models.Shop.name_en, "")).contains(rt, autoescape=True),
                    func.lower(func.coalesce(models.Shop.description, "")).contains(rt, autoescape=True),
                )
                for rt in residual_terms
            ]
        )
        final_shop_filter = or_(shop_clauses[0], and_(shop_place, shop_res))
    else:
        final_shop_filter = or_(*shop_clauses)

    shops = (
        db.query(models.Shop)
        .outerjoin(models.Area, models.Shop.area_id == models.Area.id)
        .filter(
            models.Shop.is_approved.is_(True),
            final_shop_filter,
        )
        .order_by(models.Shop.id)
        .limit(5)
        .all()
    )
    branch_counts = (
        dict(
            db.query(models.Branch.shop_id, func.count(models.Branch.id))
            .filter(models.Branch.shop_id.in_([s.id for s in shops]))
            .group_by(models.Branch.shop_id)
            .all()
        )
        if shops
        else {}
    )
    for s in shops:
        branches = int(branch_counts.get(s.id, 0))
        out.append({"kind": "shop" if branches == 0 else "branch", "id": s.id,
                    "title": s.name, "subtitle": s.address or "",
                    "has_branch": 1 if branches else 0})
    return {"suggestions": out, "keyword": keyword}


@router.get("/get-search-history")
def get_search_history(response: Response, user: models.User = Depends(get_current_user),
                       db: Session = Depends(get_db)):
    response.headers["Cache-Control"] = "no-store"
    rows = (db.query(models.SearchHistory)
            .filter(models.SearchHistory.user_id == user.id)
            .order_by(models.SearchHistory.id.desc()).limit(HISTORY_LIMIT).all())
    return {"history": [{"id": r.id, "search_value": r.search_value,
                         "created_at": r.created_at} for r in rows]}


@router.post("/search-history", status_code=204)
def save_search_history(entry: SearchHistoryEntry,
                        user: models.User = Depends(get_current_user),
                        db: Session = Depends(get_db)):
    # get_current_user serializes authenticated writes for this account.
    history = models.SearchHistory
    user_history = db.query(history).filter_by(user_id=user.id)
    user_history.filter_by(search_value=entry.search_value).delete(synchronize_session=False)
    db.add(history(user_id=user.id, search_value=entry.search_value))
    db.flush()
    latest_ids = (select(history.id).where(history.user_id == user.id)
                  .order_by(history.id.desc()).limit(HISTORY_LIMIT))
    user_history.filter(history.id.not_in(latest_ids)).delete(synchronize_session=False)
    db.commit()


@router.post("/delete-search-history")
def delete_search_history(history_id: int = None,
                          user: models.User = Depends(get_current_user),
                          db: Session = Depends(get_db)):
    q = db.query(models.SearchHistory).filter(
        models.SearchHistory.user_id == user.id)
    if history_id is not None:
        q = q.filter(models.SearchHistory.id == history_id)
    q.delete()
    db.commit()
    return {"message": "已刪除搜尋記錄"}


@router.get("/new-filter-details")
def get_filters(db: Session = Depends(get_db), request: Request = None):
    return json_with_etag(request, {
        "categories": [{"id": c.id, "name": c.name}
                       for c in db.query(models.Category).all()],
        "areas": [{"id": a.id, "name": a.name}
                  for a in db.query(models.Area).all()],
    })


# ---- Google Places proxy (key lives in local .env, see config.py) ----
@router.get("/place/autocomplete/json")
def places_autocomplete(input: str):
    try:
        return google_places.autocomplete(input)
    except google_places.GoogleNotConfigured as e:
        raise HTTPException(status_code=503, detail=str(e))


@router.get("/place/details/json")
def places_details(place_id: str):
    try:
        return google_places.place_details(place_id)
    except google_places.GoogleNotConfigured as e:
        raise HTTPException(status_code=503, detail=str(e))


@router.get("/place/nearbysearch/json")
def places_nearby(lat: float, lng: float, radius: int = 1000, keyword: str = ""):
    try:
        return google_places.nearby_search(lat, lng, radius, keyword)
    except google_places.GoogleNotConfigured as e:
        raise HTTPException(status_code=503, detail=str(e))
