"""Q Point Mall & Stamp Cards endpoints."""
import secrets
from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .. import errors, models, points, points_service
from ..database import get_db
from ..deps import get_current_user, get_optional_user, points_balance, require_role
from ..models_engagement import (
    MallItem, MallOrder, StampCampaign, StampEvent, UserStampCard,
)
from ..shared import issue_wallet_item
from ..timeutil import utcnow

router = APIRouter()


def _mall_item_out(item: MallItem) -> dict:
    return {
        "id": item.id,
        "title": item.title,
        "title_en": item.title_en,
        "subtitle": item.subtitle,
        "category": item.category,
        "points_cost": item.points_cost,
        "stock_total": item.stock_total,
        "stock_left": item.stock_left,
        "badge": item.badge,
        "image": item.image,
        "is_featured": bool(item.is_featured),
        "status": item.status,
        "valid_to": item.valid_to.isoformat() if item.valid_to else None,
    }


@router.get("/points/mall")
def list_mall_items(
    category: str | None = Query(None),
    q: str | None = Query(None),
    sort: str = Query("recommended"),
    user: models.User | None = Depends(get_optional_user),
    db: Session = Depends(get_db),
):
    now = utcnow()
    query = db.query(MallItem).filter(
        MallItem.status == "active",
        MallItem.stock_left > 0,
        (MallItem.valid_to.is_(None) | (MallItem.valid_to > now)),
    )
    if category and category != "all":
        query = query.filter(MallItem.category == category)
    if q and q.strip():
        needle = f"%{q.strip()}%"
        query = query.filter(
            MallItem.title.ilike(needle)
            | MallItem.title_en.ilike(needle)
            | MallItem.subtitle.ilike(needle)
        )

    if sort == "points_asc":
        query = query.order_by(MallItem.points_cost.asc(), MallItem.id.asc())
    elif sort == "points_desc":
        query = query.order_by(MallItem.points_cost.desc(), MallItem.id.asc())
    elif sort == "newest":
        query = query.order_by(MallItem.id.desc())
    elif sort == "ending_soon":
        query = query.order_by(MallItem.valid_to.is_(None), MallItem.valid_to.asc(), MallItem.id.asc())
    else:
        query = query.order_by(MallItem.is_featured.desc(), MallItem.id.asc())

    items = [_mall_item_out(r) for r in query.all()]
    featured = [i for i in items if i["is_featured"]] or items[:3]
    bal = points_balance(db, user.id) if user is not None else None
    return {"balance": bal, "featured": featured, "items": items}


@router.post("/points/mall/{item_id}/redeem")
def redeem_mall_item(
    item_id: int,
    user: models.User = Depends(require_role("customer")),
    db: Session = Depends(get_db),
):
    try:
        balance = points_service.require_spendable_balance(db, user.id)
        item = (
            db.query(MallItem)
            .filter(MallItem.id == item_id)
            .with_for_update()
            .first()
        )
        now = utcnow()
        if item is None or item.status != "active" or (item.valid_to and item.valid_to <= now):
            raise HTTPException(404, "找不到此獎賞或已下架")
        if item.stock_left <= 0:
            raise HTTPException(400, "此獎賞已換罄")
        if balance < item.points_cost:
            raise errors.points_insufficient()

        updated = (
            db.query(MallItem)
            .filter(MallItem.id == item_id, MallItem.stock_left > 0)
            .update(
                {MallItem.stock_left: MallItem.stock_left - 1},
                synchronize_session=False,
            )
        )
        if not updated:
            raise HTTPException(400, "此獎賞已換罄")

        points.spend_points(db, user.id, item.points_cost, "mall_redeem", item.id)
        order = MallOrder(
            user_id=user.id,
            item_id=item.id,
            points_spent=item.points_cost,
            status="redeemed",
            redemption_code=f"QP-{secrets.token_hex(4).upper()}",
        )
        db.add(order)
        db.commit()
        db.refresh(order)
    except Exception:
        db.rollback()
        raise

    return {
        "message": "兌換成功",
        "balance": balance - item.points_cost,
        "order": {
            "id": order.id,
            "item_id": item.id,
            "title": item.title,
            "points_spent": order.points_spent,
            "status": order.status,
            "redemption_code": order.redemption_code,
            "created_at": order.created_at.isoformat(),
        },
    }


@router.get("/points/mall/orders")
def list_mall_orders(
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    rows = (
        db.query(MallOrder, MallItem)
        .join(MallItem, MallItem.id == MallOrder.item_id)
        .filter(MallOrder.user_id == user.id)
        .order_by(MallOrder.id.desc())
        .all()
    )
    return {
        "orders": [
            {
                "id": o.id,
                "item_id": o.item_id,
                "title": item.title,
                "image": item.image,
                "points_spent": o.points_spent,
                "status": o.status,
                "redemption_code": o.redemption_code,
                "created_at": o.created_at.isoformat(),
            }
            for o, item in rows
        ]
    }


def _stamp_card_out(campaign: StampCampaign, shop: models.Shop, card: UserStampCard | None, now) -> dict:
    days_left = max(0, (campaign.valid_to - now).days) if campaign.valid_to > now else 0
    collected = card.stamps_collected if card else 0
    status = card.status if card else "in_progress"
    return {
        "id": card.id if card else campaign.id,
        "campaign_id": campaign.id,
        "shop_id": shop.id,
        "shop_name": shop.name,
        "shop_image": shop.image or "",
        "cover_image": campaign.cover_image or shop.image or "",
        "title": campaign.title,
        "rule_text": campaign.rule_text,
        "target_stamps": campaign.target_stamps,
        "stamps_collected": collected,
        "reward_title": campaign.reward_title,
        "reward_coupon_id": campaign.reward_coupon_id,
        "reward_wallet_item_id": card.reward_wallet_item_id if card else None,
        "status": status,
        "days_left": days_left,
        "valid_to": campaign.valid_to.isoformat(),
    }


@router.get("/stamps/cards")
def list_stamp_cards(
    user: models.User | None = Depends(get_optional_user),
    db: Session = Depends(get_db),
):
    now = utcnow()
    rows = (
        db.query(StampCampaign, models.Shop)
        .join(models.Shop, models.Shop.id == StampCampaign.shop_id)
        .filter(StampCampaign.status == "active", StampCampaign.valid_to > now)
        .order_by(StampCampaign.id.asc())
        .all()
    )
    cards_by_campaign = {}
    if user is not None:
        for c in db.query(UserStampCard).filter(UserStampCard.user_id == user.id).all():
            cards_by_campaign[c.campaign_id] = c

    in_progress = []
    completed = []
    claimed = []
    discover = []
    for campaign, shop in rows:
        card = cards_by_campaign.get(campaign.id)
        dto = _stamp_card_out(campaign, shop, card, now)
        if card and card.status == "claimed":
            claimed.append(dto)
        elif card and card.status == "completed":
            completed.append(dto)
        else:
            in_progress.append(dto)
        discover.append(dto)

    return {
        "in_progress": in_progress,
        "completed": completed,
        "claimed": claimed,
        "discover": discover,
    }


@router.get("/stamps/cards/{campaign_id}")
def stamp_card_detail(
    campaign_id: int,
    user: models.User | None = Depends(get_optional_user),
    db: Session = Depends(get_db),
):
    now = utcnow()
    row = (
        db.query(StampCampaign, models.Shop)
        .join(models.Shop, models.Shop.id == StampCampaign.shop_id)
        .filter(StampCampaign.id == campaign_id)
        .first()
    )
    if row is None:
        raise HTTPException(404, "找不到此印花卡活動")
    campaign, shop = row
    card = (
        db.query(UserStampCard)
        .filter_by(user_id=user.id, campaign_id=campaign.id)
        .first()
        if user is not None
        else None
    )
    events = (
        db.query(StampEvent)
        .filter(StampEvent.card_id == card.id)
        .order_by(StampEvent.id.desc())
        .all()
        if card is not None
        else []
    )
    return {
        "card": _stamp_card_out(campaign, shop, card, now),
        "events": [
            {
                "id": e.id,
                "delta": e.delta,
                "note": e.note,
                "created_at": e.created_at.isoformat(),
            }
            for e in events
        ],
    }


def _get_or_create_card(db: Session, user_id: int, campaign_id: int) -> UserStampCard:
    card = (
        db.query(UserStampCard)
        .filter_by(user_id=user_id, campaign_id=campaign_id)
        .with_for_update()
        .first()
    )
    if card is not None:
        return card
    try:
        with db.begin_nested():
            card = UserStampCard(
                user_id=user_id,
                campaign_id=campaign_id,
                stamps_collected=0,
                status="in_progress",
            )
            db.add(card)
            db.flush()
    except IntegrityError:
        card = (
            db.query(UserStampCard)
            .filter_by(user_id=user_id, campaign_id=campaign_id)
            .with_for_update()
            .one()
        )
    return card


@router.post("/stamps/cards/{campaign_id}/earn")
def earn_stamp(
    campaign_id: int,
    user: models.User = Depends(require_role("customer")),
    db: Session = Depends(get_db),
):
    now = utcnow()
    row = (
        db.query(StampCampaign, models.Shop)
        .join(models.Shop, models.Shop.id == StampCampaign.shop_id)
        .filter(StampCampaign.id == campaign_id, StampCampaign.status == "active")
        .first()
    )
    if row is None or row[0].valid_to <= now:
        raise HTTPException(404, "此印花卡活動已完結或不存在")
    campaign, shop = row
    card = _get_or_create_card(db, user.id, campaign.id)
    if card.status == "claimed":
        raise HTTPException(400, "此印花卡獎賞已換領")
    if card.stamps_collected >= campaign.target_stamps:
        raise HTTPException(400, "印花已集齊，請換領獎賞")

    card.stamps_collected += 1
    card.updated_at = now
    if card.stamps_collected >= campaign.target_stamps:
        card.status = "completed"
    db.add(StampEvent(card_id=card.id, delta=1, note=campaign.rule_text))
    db.commit()
    db.refresh(card)
    return {
        "message": "已獲得 1 個印花",
        "card": _stamp_card_out(campaign, shop, card, now),
    }


@router.post("/stamps/cards/{campaign_id}/claim-reward")
def claim_stamp_reward(
    campaign_id: int,
    user: models.User = Depends(require_role("customer")),
    db: Session = Depends(get_db),
):
    now = utcnow()
    row = (
        db.query(StampCampaign, models.Shop)
        .join(models.Shop, models.Shop.id == StampCampaign.shop_id)
        .filter(StampCampaign.id == campaign_id)
        .first()
    )
    if row is None:
        raise HTTPException(404, "找不到此印花卡活動")
    campaign, shop = row
    card = _get_or_create_card(db, user.id, campaign.id)
    if card.status == "claimed":
        raise HTTPException(400, "獎賞已換領")
    if card.stamps_collected < campaign.target_stamps:
        raise HTTPException(400, "印花數量尚未達標")

    wallet_item_id = None
    if campaign.reward_coupon_id is not None:
        wi = issue_wallet_item(db, user.id, campaign.reward_coupon_id, "stamp")
        wallet_item_id = wi.id
        card.reward_wallet_item_id = wallet_item_id
    card.status = "claimed"
    card.updated_at = now
    db.commit()
    db.refresh(card)
    return {
        "message": "換領成功，已存入 Q Wallet" if wallet_item_id else f"已換領{campaign.reward_title}",
        "wallet_item_id": wallet_item_id,
        "card": _stamp_card_out(campaign, shop, card, now),
    }
