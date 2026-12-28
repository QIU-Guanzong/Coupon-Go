"""Merchant weekly WhatsApp digest builder, external pusher & idempotent scheduler job."""
from __future__ import annotations

import logging
import re
from datetime import datetime, timezone
from decimal import Decimal
from urllib.parse import quote

import httpx
from sqlalchemy.orm import Session

from . import config, merchant_finance as mf, models

logger = logging.getLogger(__name__)


def _clean_hk_phone(raw: str | None) -> str:
    digits = re.sub(r"\D+", "", raw or "")
    if len(digits) == 8:
        return "852" + digits
    if 10 <= len(digits) <= 15:
        return digits
    return ""


def _fmt_hkd(val) -> str:
    if val is None:
        return "—"
    return f"HK${Decimal(str(val)):,.2f}"


def _fmt_rate(val, claims) -> str:
    if val is None or not claims:
        return "—"
    return f"{Decimal(str(val)) * 100:.1f}%"


def _fmt_delta(delta_obj, *, money: bool = False) -> str:
    if not isinstance(delta_obj, dict):
        return ""
    pct = delta_obj.get("percent")
    if pct is not None:
        sign = "+" if pct >= 0 else ""
        return f"（較上週 {sign}{pct:.1f}%）"
    delta = delta_obj.get("delta")
    if delta is None or delta == 0:
        return ""
    sign = "+" if delta > 0 else ""
    if money:
        return f"（較上週 {sign}HK${Decimal(str(delta)):,.2f}）"
    return f"（較上週 {sign}{delta}）"


def format_shop_whatsapp_digest(
    shop: models.Shop,
    report: dict,
    *,
    lang: str = "zh-Hant",
) -> dict:
    current = report.get("current") or {}
    period = current.get("period") or {}
    totals = current.get("totals") or {}
    changes = report.get("changes") or {}

    period_str = f"{period.get('from', '—')} – {period.get('to', '—')} (UTC)"
    claims = totals.get("claims", 0)
    redemptions = totals.get("redemptions", 0)
    conv = _fmt_rate(totals.get("conversion_rate"), claims)
    net = _fmt_hkd(totals.get("net_amount"))
    gross = _fmt_hkd(totals.get("gross_amount"))

    if lang == "en":
        text = "\n".join(
            [
                f"Coupon!Go Weekly Digest — {shop.name}",
                f"Period: {period_str}",
                f"Claims: {claims} · Redemptions: {redemptions} · Conversion: {conv}",
                f"Gross sales: {gross} · Net settlement: {net}",
            ]
        )
    else:
        net_delta = _fmt_delta(changes.get("net_amount"), money=True)
        text = "\n".join(
            [
                f"Coupon!Go 掌櫃每週經營簡報｜{shop.name}",
                f"統計週期：{period_str}",
                f"領券：{claims} · 核銷：{redemptions} · 核銷率：{conv}",
                f"總成交額：{gross} · 結算淨額：{net}{net_delta}",
            ]
        )

    phone = _clean_hk_phone(getattr(shop, "phone", None))
    wa_base = f"https://wa.me/{phone}" if phone else "https://wa.me/"
    whatsapp_url = f"{wa_base}?text={quote(text)}"
    return {
        "shop_id": shop.id,
        "shop_name": shop.name,
        "period": period,
        "recipient_phone": phone,
        "text": text,
        "whatsapp_url": whatsapp_url,
    }


def deliver_digest_external(shop: models.Shop, digest_payload: dict) -> dict:
    """Push a formatted digest via WhatsApp Cloud API or configured webhook."""
    token = (config.WHATSAPP_CLOUD_API_TOKEN or "").strip()
    phone_id = (config.WHATSAPP_PHONE_NUMBER_ID or "").strip()
    recipient = digest_payload.get("recipient_phone") or ""
    if token and phone_id and recipient:
        url = f"https://graph.facebook.com/{config.WHATSAPP_API_VERSION}/{phone_id}/messages"
        res = httpx.post(
            url,
            headers={"Authorization": f"Bearer {token}"},
            json={
                "messaging_product": "whatsapp",
                "to": recipient,
                "type": "text",
                "text": {"body": digest_payload["text"]},
            },
            timeout=10,
        )
        res.raise_for_status()
        return {"delivered": True, "channel": "whatsapp_cloud"}

    webhook_url = (config.MERCHANT_DIGEST_WEBHOOK_URL or "").strip()
    if webhook_url:
        res = httpx.post(
            webhook_url,
            json={
                "shop_id": shop.id,
                "shop_name": shop.name,
                "recipient_phone": recipient,
                "text": digest_payload["text"],
                "whatsapp_url": digest_payload["whatsapp_url"],
            },
            timeout=10,
        )
        res.raise_for_status()
        return {"delivered": True, "channel": "webhook"}

    return {"delivered": False, "channel": "none"}


def run_merchant_weekly_digests(db: Session, *, now: datetime | None = None) -> dict:
    """Idempotently generate weekly merchant digests and notify shop owners."""
    ts = now or datetime.now(timezone.utc)
    iso = ts.isocalendar()
    iso_tag = f"[週報 {iso.year}-W{iso.week:02d}]"

    shops = (
        db.query(models.Shop)
        .filter(models.Shop.is_approved.is_(True), models.Shop.vendor_id.is_not(None))
        .order_by(models.Shop.id)
        .all()
    )

    processed = 0
    notified = 0
    external_sent = 0
    skipped = 0
    failed = 0

    for shop in shops:
        processed += 1
        title_prefix = f"{iso_tag} {shop.name}"
        try:
            exists = (
                db.query(models.Notification.id)
                .filter(
                    models.Notification.user_id == shop.vendor_id,
                    models.Notification.title.like(f"{title_prefix}%"),
                )
                .first()
            )
            if exists is not None:
                skipped += 1
                continue
            report = mf.shop_weekly_report(db, shop)
            digest = format_shop_whatsapp_digest(shop, report)
            if config.MERCHANT_WEEKLY_DIGEST_PUSH_ENABLED:
                push = deliver_digest_external(shop, digest)
                if push.get("delivered"):
                    external_sent += 1
            db.add(
                models.Notification(
                    user_id=shop.vendor_id,
                    title=f"{title_prefix} 經營週報",
                    body=digest["text"],
                    notification_type="merchant_weekly_digest",
                    target_shop_id=shop.id,
                )
            )
            db.commit()
            notified += 1
        except Exception:
            db.rollback()
            failed += 1
            logger.exception("Failed generating weekly digest for shop_id=%s", shop.id)

    return {
        "processed": processed,
        "notified": notified,
        "external_sent": external_sent,
        "skipped": skipped,
        "failed": failed,
    }
