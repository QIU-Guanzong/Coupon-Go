"""Transfer eligibility and signed, one-time links for issued coupons & paid packages."""

import hashlib
import hmac
import re
import secrets

from sqlalchemy.orm import Session

from . import config, models
from .models_packages import Order
from .order_allocation import wallet_order_consistent
from .timeutil import utcnow


_TOKEN_FORMAT = re.compile(r"([A-Za-z0-9_-]{32})\.([0-9a-f]{64})")
_PURCHASED_GIFT_COUPON_STATUSES = (
    "active",
    "sold_out",
    "paused",
    "pending_review",
    "scheduled",
    "draft",
)


def _signature(nonce: str) -> str:
    return hmac.new(config.SECRET_KEY.encode(), f"coupon-gift:{nonce}".encode(),
                    hashlib.sha256).hexdigest()


def new_nonce() -> str:
    return secrets.token_urlsafe(24)


def token_for(nonce: str) -> str:
    return f"{nonce}.{_signature(nonce)}"


def token_nonce(token: str) -> str | None:
    parts = _TOKEN_FORMAT.fullmatch(token)
    if parts and hmac.compare_digest(parts[2], _signature(parts[1])):
        return parts[1]
    return None


def link_ready(gift: models.CouponGift, now) -> bool:
    return bool(gift and gift.recipient_wallet_item_id is None and
                gift.cancelled_at is None and gift.expires_at > now)


def gift_origin_wallet_item(
    db: Session, item: models.WalletItem | None
) -> models.WalletItem | None:
    """Return the sender's original WalletItem for a gifted voucher, if any."""
    if item is None or item.source != "gift" or not item.id:
        return None
    gift = (
        db.query(models.CouponGift)
        .filter_by(recipient_wallet_item_id=item.id)
        .first()
    )
    if gift is None:
        return None
    return db.get(models.WalletItem, gift.sender_wallet_item_id)


def can_gift(
    db: Session,
    item: models.WalletItem,
    coupon: models.Coupon,
    shop: models.Shop,
    now,
    *,
    has_history=None,
    order: Order | None = None,
    order_items: list[models.WalletItem] | None = None,
) -> bool:
    if not (
        item is not None
        and item.status == 1
        and item.used_at is None
        and item.refund_hold_previous_status is None
        and coupon is not None
        and shop is not None
        and shop.is_approved
    ):
        return False

    is_free_claim = (
        item.source == "claim"
        and item.order_id is None
        and coupon.kind == "coupon"
        and coupon.package_id is None
        and coupon.sale_price in (None, 0)
        and not coupon.is_points_exchange
        and coupon.status == "active"
        and coupon.valid_from <= now < coupon.valid_to
    )
    is_paid_package = False
    if (
        not is_free_claim
        and item.source == "purchase"
        and item.order_id is not None
        and coupon.kind == "package"
        and coupon.package_id is not None
        and coupon.status in _PURCHASED_GIFT_COUPON_STATUSES
        and coupon.valid_from <= now < coupon.valid_to
    ):
        resolved_order = order if order is not None else db.get(Order, item.order_id)
        if (
            resolved_order is not None
            and resolved_order.user_id == item.user_id
            and resolved_order.order_type == "package"
            and resolved_order.package_id == coupon.package_id
            and resolved_order.payment_status == "paid"
            and resolved_order.refund_status in ("none", "rejected")
            and resolved_order.settlement_status != "void"
        ):
            siblings = (
                order_items
                if order_items is not None
                else db.query(models.WalletItem)
                .filter_by(order_id=resolved_order.id)
                .order_by(models.WalletItem.id)
                .all()
            )
            is_paid_package = wallet_order_consistent(resolved_order, siblings) and (
                len(siblings) == (resolved_order.quantity or 1)
                or (
                    len(siblings) == 1
                    and (resolved_order.quantity or 1) > 1
                    and resolved_order.wallet_allocation_fingerprint is None
                )
            )

    if not (is_free_claim or is_paid_package):
        return False

    # A revoked redemption can put the voucher back in the unused state.
    # Keep all past usage and financial history with that customer.
    if has_history is not None:
        return not has_history
    return db.query(models.Redemption.id).filter_by(wallet_item_id=item.id).first() is None


def wallet_gift_flags(
    db,
    item,
    coupon,
    shop,
    gift,
    *,
    has_history=None,
    order=None,
    order_items=None,
) -> dict:
    now = utcnow()
    eligible = can_gift(
        db,
        item,
        coupon,
        shop,
        now,
        has_history=has_history,
        order=order,
        order_items=order_items,
    )
    return {
        "gift_eligible": eligible,
        "gift_status": ("sent" if gift and gift.recipient_wallet_item_id is not None
                        else "pending" if eligible and link_ready(gift, now) else None),
    }
