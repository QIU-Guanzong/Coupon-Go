"""Q Wallet gift links and atomic coupon & paid-package voucher hand-off."""

from datetime import timedelta, timezone

from fastapi import APIRouter, Depends, Response
from pydantic import BaseModel, SecretStr
from sqlalchemy.orm import Session

from .. import coupon_gifts, errors, models
from ..database import get_db
from ..deps import require_role
from ..models_packages import Order
from ..notify import notify
from ..order_allocation import ensure_order_allocations
from ..shared import issue_wallet_item
from ..timeutil import utcnow


router = APIRouter(prefix="/wallet")
customer = require_role("customer")
link_lifetime = timedelta(hours=24)


class GiftLinkIn(BaseModel):
    token: SecretStr


def _wallet_item(db, item_id, *, user_id=None, lock=False):
    query = db.query(models.WalletItem).filter_by(id=item_id)
    if user_id is not None:
        query = query.filter_by(user_id=user_id)
    # Customer write auth already acquires SQLite's writer lock.
    if lock:
        query = query.with_for_update(key_share=True)
    return query.populate_existing().first()


def _unavailable():
    return errors.ApiError(404, "gift_unavailable", "轉贈連結無效、已失效或已被領取")


def _gift_and_item(db, token, *, lock=False):
    nonce = coupon_gifts.token_nonce(token.get_secret_value())
    gift = db.query(models.CouponGift).filter_by(nonce=nonce).first() if nonce else None
    if gift is None:
        raise _unavailable()
    item = _wallet_item(db, gift.sender_wallet_item_id, lock=lock)
    if lock:
        db.refresh(gift)
    # A sender may have replaced an expired/cancelled link while we waited.
    if item is None or gift.nonce != nonce:
        raise _unavailable()
    return gift, item


def _recipient_item_id(db, gift, user_id):
    if gift.recipient_wallet_item_id is None:
        return None
    return db.query(models.WalletItem.id).filter_by(
        id=gift.recipient_wallet_item_id, user_id=user_id).scalar()


def _coupon_and_shop(db, item):
    coupon = db.get(models.Coupon, item.coupon_id)
    shop = db.get(models.Shop, coupon.shop_id) if coupon else None
    return coupon, shop


def _available_gift(db, gift, item, user_id, now):
    if item.user_id == user_id:
        raise errors.ApiError(409, "gift_self", "不能領取自己轉贈的優惠券")
    coupon, shop = _coupon_and_shop(db, item)
    if not (coupon_gifts.link_ready(gift, now)
            and coupon_gifts.can_gift(db, item, coupon, shop, now)):
        raise _unavailable()
    return coupon, shop


@router.post("/items/{item_id}/gift")
def create_gift(item_id: int, response: Response,
                user: models.User = Depends(customer), db: Session = Depends(get_db)):
    probe = _wallet_item(db, item_id, user_id=user.id, lock=False)
    if probe is None:
        raise errors.coupon_not_found()
    now = utcnow()
    probe_coupon, probe_shop = _coupon_and_shop(db, probe)
    if not coupon_gifts.can_gift(db, probe, probe_coupon, probe_shop, now):
        msg = "這張套餐券不能轉贈" if probe_coupon and probe_coupon.kind == "package" else "這張優惠券不能轉贈"
        raise errors.ApiError(409, "gift_not_eligible", msg)
    if probe.source == "purchase" and probe.order_id is not None:
        # Lock Order -> WalletItem siblings in deterministic order. If this is a
        # multi-set package order still stored as 1 unredeemed WalletItem, split
        # it into per-unit WalletItems before freezing cent allocations so the
        # buyer can gift 1 set and keep or gift the remaining sets independently.
        ord_row = (
            db.query(Order)
            .filter_by(id=probe.order_id)
            .with_for_update()
            .populate_existing()
            .first()
        )
        siblings = (
            db.query(models.WalletItem)
            .filter_by(order_id=probe.order_id)
            .order_by(models.WalletItem.id)
            .with_for_update()
            .populate_existing()
            .all()
        )
        item = next((w for w in siblings if w.id == item_id and w.user_id == user.id), None)
        if item is None:
            raise errors.coupon_not_found()
        coupon, shop = _coupon_and_shop(db, item)
        if not coupon_gifts.can_gift(
            db, item, coupon, shop, now, order=ord_row, order_items=siblings
        ):
            msg = "這張套餐券不能轉贈" if coupon and coupon.kind == "package" else "這張優惠券不能轉贈"
            raise errors.ApiError(409, "gift_not_eligible", msg)
        if (
            ord_row is not None
            and (ord_row.quantity or 1) > 1
            and len(siblings) == 1
            and ord_row.wallet_allocation_fingerprint is None
        ):
            for _ in range((ord_row.quantity or 1) - 1):
                db.add(
                    models.WalletItem(
                        user_id=item.user_id,
                        coupon_id=item.coupon_id,
                        order_id=ord_row.id,
                        source="purchase",
                        status=1,
                        claimed_at=item.claimed_at,
                    )
                )
            db.flush()
        ensure_order_allocations(db, probe.order_id)
    else:
        item = _wallet_item(db, item_id, user_id=user.id, lock=True)
        if item is None:
            raise errors.coupon_not_found()
        coupon, shop = _coupon_and_shop(db, item)
        if not coupon_gifts.can_gift(db, item, coupon, shop, now):
            msg = "這張套餐券不能轉贈" if coupon and coupon.kind == "package" else "這張優惠券不能轉贈"
            raise errors.ApiError(409, "gift_not_eligible", msg)
    gift = db.get(models.CouponGift, item.id)
    if gift is None:
        gift = models.CouponGift(sender_wallet_item_id=item.id)
        db.add(gift)
    if gift.expires_at is None or not coupon_gifts.link_ready(gift, now):
        gift.nonce = coupon_gifts.new_nonce()
        gift.expires_at = min(now + link_lifetime, coupon.valid_to)
        gift.cancelled_at = None
    result = {"token": coupon_gifts.token_for(gift.nonce),
              "expires_at": min(gift.expires_at, coupon.valid_to).replace(tzinfo=timezone.utc)}
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return result


@router.delete("/items/{item_id}/gift", status_code=204)
def cancel_gift(item_id: int, user: models.User = Depends(customer),
                db: Session = Depends(get_db)):
    item = _wallet_item(db, item_id, user_id=user.id, lock=True)
    if item is None:
        raise errors.coupon_not_found()
    gift = db.get(models.CouponGift, item.id)
    if gift and gift.recipient_wallet_item_id is not None:
        raise errors.ApiError(409, "gift_already_claimed", "好友已領取，無法取消轉贈")
    if gift and gift.cancelled_at is None:
        gift.cancelled_at = utcnow()
    db.commit()
    return Response(status_code=204, headers={"Cache-Control": "no-store"})


@router.post("/gifts/preview")
def preview_gift(body: GiftLinkIn, response: Response,
                 user: models.User = Depends(customer), db: Session = Depends(get_db)):
    gift, item = _gift_and_item(db, body.token)
    received_id = _recipient_item_id(db, gift, user.id)
    if received_id is not None:
        coupon, shop = _coupon_and_shop(db, item)
    else:
        coupon, shop = _available_gift(db, gift, item, user.id, utcnow())
    response.headers["Cache-Control"] = "no-store"
    payload = {
        "coupon_name": coupon.coupon_name,
        "shop_name": shop.name,
        "expires_at": min(gift.expires_at, coupon.valid_to).replace(tzinfo=timezone.utc),
        **({"wallet_item_id": received_id} if received_id is not None else {}),
    }
    if coupon.kind == "package":
        payload["is_package"] = True
        payload["person_count"] = coupon.person_count or 1
    return payload


@router.post("/gifts/accept")
def accept_gift(body: GiftLinkIn, response: Response,
                user: models.User = Depends(customer), db: Session = Depends(get_db)):
    # Auth locks the recipient account before checking its claim limit.
    # For paid package orders, lock Order -> sender WalletItem and freeze allocations first.
    probe_gift, probe_item = _gift_and_item(db, body.token, lock=False)
    received_id = _recipient_item_id(db, probe_gift, user.id)
    allocations = None
    if received_id is None and probe_item.source == "purchase" and probe_item.order_id is not None:
        allocations = ensure_order_allocations(db, probe_item.order_id)
    gift, item = _gift_and_item(db, body.token, lock=True)
    received_id = _recipient_item_id(db, gift, user.id)
    if received_id is None:
        coupon, _ = _available_gift(db, gift, item, user.id, utcnow())
        if coupon.kind != "package":
            received_count = db.query(models.WalletItem).filter_by(
                user_id=user.id, coupon_id=item.coupon_id).count()
            if received_count >= (coupon.per_user_limit or 1):
                raise errors.coupon_already_claimed()
        item.status = 3
        item.code = ""
        item.qr_expires_at = None
        received = issue_wallet_item(db, user.id, item.coupon_id, "gift")
        # The voucher keeps its original acquisition cohort in merchant reports.
        received.claimed_at = item.claimed_at
        if allocations is not None and item.id in allocations:
            received.settlement_allocated_amount = allocations[item.id]
        received_id = gift.recipient_wallet_item_id = received.id
        if coupon.kind == "package":
            notify(
                db,
                item.user_id,
                "好友已領取您的轉贈套餐券",
                f"您轉贈的「{coupon.coupon_name}」已被好友成功領取。",
                notification_type="gift_claimed",
                target_coupon_id=coupon.id,
                target_shop_id=coupon.shop_id,
            )
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return {"wallet_item_id": received_id}
