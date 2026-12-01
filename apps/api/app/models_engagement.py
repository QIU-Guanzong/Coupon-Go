"""Q Point Mall & Stamp Card models (Stage 2 engagement)."""
from sqlalchemy import (
    Boolean, CheckConstraint, Column, DateTime, ForeignKey, Integer, String,
    UniqueConstraint,
)

from .database import Base
from .timeutil import utcnow as _now


class MallItem(Base):
    """Redeemable reward in the Q Point Mall."""
    __tablename__ = "mall_items"
    __table_args__ = (
        CheckConstraint("points_cost > 0", name="ck_mall_items_cost_pos"),
        CheckConstraint("stock_left >= 0", name="ck_mall_items_stock_nonneg"),
    )

    id = Column(Integer, primary_key=True)
    title = Column(String(120), nullable=False)
    title_en = Column(String(120), default="", nullable=False)
    subtitle = Column(String(160), default="", nullable=False)
    # food | digital | home | voucher | auto
    category = Column(String(30), default="food", nullable=False)
    points_cost = Column(Integer, nullable=False)
    stock_total = Column(Integer, default=100, nullable=False)
    stock_left = Column(Integer, default=100, nullable=False)
    badge = Column(String(30), default="", nullable=False)
    image = Column(String(300), default="", nullable=False)
    is_featured = Column(Boolean, default=False, nullable=False)
    # active | paused | sold_out
    status = Column(String(20), default="active", nullable=False)
    valid_to = Column(DateTime, nullable=True)
    created_at = Column(DateTime, default=_now, nullable=False)


class MallOrder(Base):
    """One redeemed reward order in the Q Point Mall."""
    __tablename__ = "mall_orders"

    id = Column(Integer, primary_key=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    item_id = Column(Integer, ForeignKey("mall_items.id"), nullable=False)
    points_spent = Column(Integer, nullable=False)
    status = Column(String(20), default="redeemed", nullable=False)
    redemption_code = Column(String(64), unique=True, nullable=False)
    created_at = Column(DateTime, default=_now, nullable=False)


class StampCampaign(Base):
    """Merchant-scoped stamp card campaign."""
    __tablename__ = "stamp_campaigns"
    __table_args__ = (
        CheckConstraint("target_stamps > 0", name="ck_stamp_campaigns_target_pos"),
    )

    id = Column(Integer, primary_key=True)
    shop_id = Column(Integer, ForeignKey("shops.id"), nullable=False, index=True)
    title = Column(String(120), nullable=False)
    rule_text = Column(String(200), nullable=False)
    target_stamps = Column(Integer, default=5, nullable=False)
    reward_title = Column(String(120), nullable=False)
    reward_coupon_id = Column(Integer, ForeignKey("coupons.id"), nullable=True)
    cover_image = Column(String(300), default="", nullable=False)
    valid_to = Column(DateTime, nullable=False)
    # active | paused
    status = Column(String(20), default="active", nullable=False)
    created_at = Column(DateTime, default=_now, nullable=False)


class UserStampCard(Base):
    """Per-user progress on a StampCampaign."""
    __tablename__ = "user_stamp_cards"
    __table_args__ = (
        UniqueConstraint("user_id", "campaign_id", name="uq_user_stamp_card"),
        CheckConstraint("stamps_collected >= 0", name="ck_user_stamp_nonneg"),
    )

    id = Column(Integer, primary_key=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    campaign_id = Column(Integer, ForeignKey("stamp_campaigns.id"), nullable=False)
    stamps_collected = Column(Integer, default=0, nullable=False)
    # in_progress | completed | claimed
    status = Column(String(20), default="in_progress", nullable=False)
    reward_wallet_item_id = Column(Integer, ForeignKey("wallet_items.id"), nullable=True)
    updated_at = Column(DateTime, default=_now, nullable=False)
    created_at = Column(DateTime, default=_now, nullable=False)


class StampEvent(Base):
    """Stamp earning ledger entry."""
    __tablename__ = "stamp_events"

    id = Column(Integer, primary_key=True)
    card_id = Column(Integer, ForeignKey("user_stamp_cards.id"), nullable=False, index=True)
    delta = Column(Integer, default=1, nullable=False)
    note = Column(String(200), default="", nullable=False)
    created_at = Column(DateTime, default=_now, nullable=False)
