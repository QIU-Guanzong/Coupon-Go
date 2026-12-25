"""Search suggestions (three-branch), search history, Places proxy, filters."""
from datetime import datetime, timezone
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Response
from pydantic import BaseModel, StringConstraints
from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from .. import google_places, models
from ..database import get_db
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


@router.post("/auto-suggestion-new")
def auto_suggestion(keyword: str, db: Session = Depends(get_db)):
    """Three-branch suggestion (from REVERSE.md §2):
    coupon -> coupon detail; non-coupon + has_branch=1 -> branch detail;
    otherwise -> shop detail."""
    kw_low = keyword.strip().lower()
    if not kw_low:
        return {"suggestions": [], "keyword": keyword}
    out = []
    coupons = (
        db.query(models.Coupon)
        .join(models.Shop, models.Coupon.shop_id == models.Shop.id)
        .filter(
            models.Shop.is_approved.is_(True),
            models.Coupon.status == "active",
            models.Coupon.valid_from <= _now(),
            models.Coupon.valid_to > _now(),
            or_(
                func.lower(models.Coupon.coupon_name).contains(kw_low, autoescape=True),
                func.lower(func.coalesce(models.Coupon.name_en, "")).contains(kw_low, autoescape=True),
            ),
        )
        .order_by(models.Coupon.id)
        .limit(5)
        .all()
    )
    for row in coupons_out_batch(db, coupons):
        out.append({"kind": "coupon", "id": row["id"], "title": row["coupon_name"],
                    "subtitle": "", "has_branch": 0, "offer_decision": row["offer_decision"]})
    shops = (
        db.query(models.Shop)
        .outerjoin(models.Area, models.Shop.area_id == models.Area.id)
        .filter(
            models.Shop.is_approved.is_(True),
            or_(
                func.lower(models.Shop.name).contains(kw_low, autoescape=True),
                func.lower(func.coalesce(models.Shop.name_en, "")).contains(kw_low, autoescape=True),
                func.lower(func.coalesce(models.Shop.address, "")).contains(kw_low, autoescape=True),
                func.lower(func.coalesce(models.Area.name, "")).contains(kw_low, autoescape=True),
                func.lower(func.coalesce(models.Area.name_en, "")).contains(kw_low, autoescape=True),
            ),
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
def get_filters(db: Session = Depends(get_db)):
    return {
        "categories": [{"id": c.id, "name": c.name}
                       for c in db.query(models.Category).all()],
        "areas": [{"id": a.id, "name": a.name}
                  for a in db.query(models.Area).all()],
    }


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
