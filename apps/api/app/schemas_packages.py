"""Pydantic schemas for line C (套餐 2A) — packages / orders / payments.

Paths follow docs/FEATURE_RESEARCH_20261116.md §12 (套餐）.
"""
from datetime import datetime
import re
from typing import List, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator
from .timeutil import naive_utc

_BUILTIN_PACKAGE_IMAGE_RE = re.compile(r"^assets/images/mvp-[a-z0-9-]+\.jpg$")


def _validate_catalog_images(value: Optional[List[str]]) -> Optional[List[str]]:
    if value is None:
        return None
    if len(value) > 6:
        raise ValueError("套餐封面最多可選 6 張")
    cleaned: List[str] = []
    for item in value:
        path = (item or "").strip()
        if not _BUILTIN_PACKAGE_IMAGE_RE.fullmatch(path):
            raise ValueError("套餐封面僅支援內建認證圖庫素材")
        if path not in cleaned:
            cleaned.append(path)
    return cleaned


class PackageItemIn(BaseModel):
    name: str = Field(min_length=1)
    qty: int = Field(default=1, ge=1)

    @field_validator("name")
    @classmethod
    def _name_not_blank(cls, v: str) -> str:
        # §3.6: a set-meal item must name something; blank rows are
        # a merchant typo, not an item.
        if not v.strip():
            raise ValueError("菜品名稱不可為空")
        return v.strip()


class UsageRulesIn(BaseModel):
    weekday_only: bool = False
    holiday: bool = True
    need_booking: bool = False
    includes: List[str] = []
    excludes: List[str] = []
    # Gap 10: vendor-supplied detail fields, stored in the same
    # usage_rules JSON (no new column). Absent = unknown / no slots.
    time_slots: List[str] = []
    stackable: Optional[bool] = None
    per_user_limit: Optional[int] = Field(default=None, ge=1)


class PackageUpdateIn(BaseModel):
    """Merchant edit of a package (§3.2). Same state machine as
    CouponUpdateIn: editing an active / paused / scheduled package
    sends it back to pending_review; draft / rejected -> draft;
    pending_review stays pending_review. stock_total may not drop
    below the units already sold."""
    name: Optional[str] = None
    name_en: Optional[str] = None
    items: Optional[List[PackageItemIn]] = None
    person_count: Optional[int] = Field(default=None, ge=1)
    original_price: Optional[float] = Field(default=None, gt=0)
    package_price: Optional[float] = Field(default=None, gt=0)
    valid_from: Optional[datetime] = None
    valid_to: Optional[datetime] = None
    usage_rules: Optional[UsageRulesIn] = None
    stock_total: Optional[int] = Field(default=None, ge=0)
    refund_policy: Optional[str] = None
    images: Optional[List[str]] = None

    @field_validator('valid_from', 'valid_to')
    @classmethod
    def _utc_dates(cls, value):
        return naive_utc(value)

    @field_validator('images')
    @classmethod
    def _safe_images(cls, value):
        return _validate_catalog_images(value)


class PackageCreateIn(BaseModel):
    """Vendor/admin creates a package product (套餐商品）. The coupon
    template (kind='package') is auto-created by the endpoint."""
    shop_id: int
    name: str
    name_en: str = ""
    items: List[PackageItemIn] = []
    person_count: int = Field(default=2, ge=1)
    original_price: float = Field(gt=0)
    package_price: float = Field(gt=0)
    valid_from: datetime
    valid_to: datetime
    usage_rules: UsageRulesIn = UsageRulesIn()
    stock_total: int = Field(default=0, ge=0)
    refund_policy: str = "anytime"  # anytime | expiry_only | non_refundable
    images: Optional[List[str]] = None

    @field_validator('valid_from', 'valid_to')
    @classmethod
    def _utc_dates(cls, value):
        return naive_utc(value)

    @field_validator('images')
    @classmethod
    def _safe_images(cls, value):
        return _validate_catalog_images(value)


class PackageOut(BaseModel):
    id: int
    package_id: int
    shop_id: int
    shop_name: str = ""
    name: str
    name_en: str = ""
    items: List[dict] = []
    person_count: int
    original_price: float
    package_price: float
    save_amount: float = 0
    save_percent: float = 0
    valid_from: datetime
    valid_to: datetime
    usage_rules: dict = {}
    stock_total: int
    stock_left: int
    sold_count: int = 0
    refund_policy: str
    refund_policy_text: str = ""
    status: str
    # Gap 10: detail top-ups (see serializers_packages.package_out).
    images: List[str] = []
    branches: List[dict] = []
    rating: Optional[dict] = None
    latest_reviews: List[dict] = []
    limit_remaining: Optional[int] = None
    time_slots: List[str] = []
    stackable: Optional[bool] = None
    per_user_limit: Optional[int] = None

    model_config = ConfigDict(from_attributes=True)


class PurchaseIn(BaseModel):
    payment_method: str = "fps"  # fps | card
    client_ref: str = ""  # 客户端幂等键：同一键重复下单返回原订单
    # Gap 7: optional purchase quantity (default 1). Scales the total
    # price and the stock reservation; the Flutter client already sends
    # this (api_client.purchasePackage, quantity > 1).
    quantity: int = Field(default=1, ge=1)


class PaymentOut(BaseModel):
    id: int
    order_id: int
    gateway: str
    gateway_ref: str
    method: str
    amount: float
    currency: str
    status: str
    failure_message: str = ""
    created_at: datetime

    model_config = ConfigDict(from_attributes=True)


class OrderOut(BaseModel):
    id: int
    order_id: int
    user_id: int
    order_type: str
    package_id: Optional[int] = None
    coupon_id: Optional[int] = None  # P1-A: paid-coupon orders only
    coupon_name: str = ""  # P1-A: paid-coupon orders only
    package_name: str = ""
    shop_name: str = ""
    amount: float
    paid_amount: float
    payment_method: str = ""
    payment_status: str
    refund_status: str
    settlement_status: str
    commission_amount: float = 0
    net_amount: float = 0
    wallet_item_id: Optional[int] = None
    created_at: datetime
    paid_at: Optional[datetime] = None
    payments: List[PaymentOut] = []
    # Gap 10: order top-ups (see serializers_packages.order_out).
    order_no: str = ""
    refund_amount: float = 0
    refundable: bool = False
    voucher_redeemed: bool = False
    wallet_status: Optional[int] = None
    latest_refund_reason: str = ""

    model_config = ConfigDict(from_attributes=True)


class PurchaseOut(BaseModel):
    """Purchase response: order + the payment attempt the App must
    complete (Stripe test mode: client_secret + method)."""
    order: OrderOut
    payment: PaymentOut
    client_secret: str = ""
    gateway: str = "stripe"
    message: str = ""


class ConfirmPaymentIn(BaseModel):
    """Payment result supplied by the client. FIX-1: trusted only in
    dev without a Stripe key; with a key the gateway is queried and
    this outcome is ignored; outside dev without a key it is rejected."""
    payment_id: Optional[int] = None
    outcome: str  # succeeded | failed | timeout
    failure_message: str = ""


class StripeTestConfirmIn(BaseModel):
    payment_id: int


class RetryPaymentIn(BaseModel):
    payment_method: Optional[str] = None  # fps | card; default: original


class RefundIn(BaseModel):
    reason: str = Field(default="", max_length=255)


class RefundOut(BaseModel):
    id: int
    refund_id: int
    order_id: int
    amount: float
    status: str
    gateway_ref: str = ""
    expected_arrival: str = ""
    created_at: datetime

    model_config = ConfigDict(from_attributes=True)


class WebhookIn(BaseModel):
    """Minimal Stripe test-mode webhook payload."""
    type: str
    data: dict = {}
