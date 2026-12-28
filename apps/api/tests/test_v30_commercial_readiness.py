"""V30 commercialization readiness tests covering all four tracks:
1. PostgreSQL pooling configuration helper & readiness probe
2. Stripe Connect HK dual-mode (stripe_test / stripe_live / FPS toggle)
3. Apple Wallet (.pkpass) payload, unsigned preview ZIP & RFC 5545 .ics reminder
4. Merchant WhatsApp weekly digest API, idempotent scheduler job & permissions
"""
import io
import zipfile
from datetime import datetime, timezone

import pytest

from app import config, connect_service, merchant_finance as mf, models, pkpass_service, scheduler
from app.commercial_readiness import collect_readiness
from app.whatsapp_digest import run_merchant_weekly_digests
from tests.test_api import TestingSession, _admin_headers, _register_and_login, _vendor_headers, client  # noqa: F401


def test_stripe_hk_dual_mode_and_fps_matrix(client, monkeypatch):
    # Default dev with live key refuses live key
    monkeypatch.setattr(config, "APP_ENV", "dev")
    monkeypatch.setattr(config, "STRIPE_ALLOW_LIVE_KEYS", False)
    monkeypatch.setattr(config, "STRIPE_FPS_ENABLED", False)
    monkeypatch.setattr(config, "STRIPE_CONNECT_ENABLED_RAW", "1")
    monkeypatch.setattr(config, "STRIPE_SECRET_KEY", "sk_live_blocked")
    monkeypatch.setattr(config, "STRIPE_PUBLISHABLE_KEY", "pk_live_blocked")
    monkeypatch.setattr(config, "STRIPE_WEBHOOK_SECRET", "whsec_live")
    assert config.stripe_key_kind("sk_live_blocked") is None
    assert client.get("/api/v3/payment-options").json() == {
        "mode": "unavailable",
        "card": False,
        "fps": False,
    }
    assert connect_service.connect_mode() == "unavailable"
    assert mf.connect_mode() == "unavailable"

    # Even in dev with STRIPE_ALLOW_LIVE_KEYS=True, live key stays blocked
    monkeypatch.setattr(config, "STRIPE_ALLOW_LIVE_KEYS", True)
    assert config.stripe_live_allowed() is False
    assert config.stripe_key_kind("sk_live_blocked") is None

    # In production with explicit unlock + all 3 live keys -> stripe_live
    monkeypatch.setattr(config, "APP_ENV", "production")
    assert config.stripe_live_allowed() is True
    assert config.stripe_key_kind("sk_live_ok") == "stripe_live"
    assert client.get("/api/v3/payment-options").json() == {
        "mode": "stripe_live",
        "card": True,
        "fps": False,
    }
    assert connect_service.connect_mode() == "stripe_live"
    assert mf.connect_mode() == "stripe_live"

    # Unlocking FPS exposes fps=True cleanly
    monkeypatch.setattr(config, "STRIPE_FPS_ENABLED", True)
    assert client.get("/api/v3/payment-options").json() == {
        "mode": "stripe_live",
        "card": True,
        "fps": True,
    }


def test_wallet_pass_meta_pkpass_and_calendar_ics(client):
    h = _register_and_login(client, "pkpass-owner@example.com")
    other = _register_and_login(client, "pkpass-other@example.com")
    claimed = client.post("/api/v3/new-favorite-coupon", params={"coupon_id": 2}, headers=h)
    assert claimed.status_code == 200, claimed.text
    wid = claimed.json()["wallet_item_id"]

    # Mint a live 6-digit QR code to confirm it NEVER leaks into static pass barcode
    qr = client.post("/api/v3/store-scaned-qr-values", params={"wallet_item_id": wid}, headers=h)
    assert qr.status_code == 200
    live_code = qr.json()["code"]

    # Other user cannot inspect pass metadata
    assert client.get(f"/api/v3/wallet/items/{wid}/pass-meta", headers=other).status_code == 404

    meta_res = client.get(f"/api/v3/wallet/items/{wid}/pass-meta", headers=h)
    assert meta_res.status_code == 200, meta_res.text
    assert meta_res.headers.get("Cache-Control") == "no-store"
    meta = meta_res.json()
    assert meta["wallet_item_id"] == wid
    assert meta["calendar_ics_ready"] is True
    assert meta["pkpass_signed_ready"] is False
    preview = meta["pass_preview"]
    assert preview["logoText"] == "Coupon!Go HK"
    assert preview["barcode"]["message"] == f"coupongo://wallet/item/{wid}"
    assert live_code not in str(preview)
    assert meta["locations_count"] == len(preview["locations"])

    # Unsigned certs -> HTTP 503 on /pkpass
    pkpass_res = client.get(f"/api/v3/wallet/items/{wid}/pkpass", headers=h)
    assert pkpass_res.status_code == 503

    # Unsigned builder still creates valid PassKit ZIP layout
    with TestingSession() as db:
        item = db.get(models.WalletItem, wid)
        coupon = db.get(models.Coupon, item.coupon_id)
        shop = db.get(models.Shop, coupon.shop_id)
        raw_zip, signed = pkpass_service.build_pkpass_bytes(
            db, item, coupon, shop, allow_unsigned=True
        )
    assert signed is False
    with zipfile.ZipFile(io.BytesIO(raw_zip)) as zf:
        assert {"pass.json", "manifest.json", "icon.png", "icon@2x.png", "icon@3x.png"}.issubset(
            set(zf.namelist())
        )

    # RFC 5545 calendar reminder
    ics_res = client.get(f"/api/v3/wallet/items/{wid}/calendar.ics", headers=h)
    assert ics_res.status_code == 200
    assert "text/calendar" in ics_res.headers.get("content-type", "")
    assert ics_res.headers.get("Cache-Control") == "no-store"
    assert "BEGIN:VCALENDAR" in ics_res.text
    assert "BEGIN:VALARM" in ics_res.text
    assert "END:VCALENDAR" in ics_res.text


def test_whatsapp_weekly_digest_api_and_idempotent_job(client, monkeypatch):
    from app import whatsapp_digest

    assert "merchant-weekly-digest" in scheduler.JOB_NAMES
    assert len(set(scheduler.ADVISORY_LOCK_KEYS.values())) == len(scheduler.ADVISORY_LOCK_KEYS)

    customer = _register_and_login(client, "digest-deny@example.com")
    vendor = _vendor_headers(client)

    res = client.get("/api/v3/merchant/weekly-digest", headers=vendor)
    assert res.status_code == 200, res.text
    assert res.headers.get("Cache-Control") == "no-store"
    body = res.json()
    assert body["count"] >= 1
    assert body["total_shops"] >= body["count"]
    assert body["digests"][0]["whatsapp_url"].startswith("https://wa.me/")
    assert "Coupon!Go" in body["digests"][0]["text"]

    # Customer cannot view another merchant's shop digest
    assert client.get("/api/v3/merchant/weekly-digest", params={"shop_id": 1}, headers=customer).status_code == 403

    # If external push is enabled and fails transiently, no premature Notification is committed so retry succeeds!
    fixed_now = datetime(2026, 12, 28, 1, 0, tzinfo=timezone.utc)
    monkeypatch.setattr(config, "MERCHANT_WEEKLY_DIGEST_PUSH_ENABLED", True)

    def _boom(_shop, _payload):
        raise RuntimeError("transient webhook timeout")

    monkeypatch.setattr(whatsapp_digest, "deliver_digest_external", _boom)
    with TestingSession() as db:
        failed_run = run_merchant_weekly_digests(db, now=fixed_now)
    assert failed_run["notified"] == 0 and failed_run["failed"] == failed_run["processed"]

    monkeypatch.setattr(config, "MERCHANT_WEEKLY_DIGEST_PUSH_ENABLED", False)
    with TestingSession() as db:
        first = run_merchant_weekly_digests(db, now=fixed_now)
        second = run_merchant_weekly_digests(db, now=fixed_now)
    assert first["notified"] >= 1 and first["failed"] == 0
    assert second["notified"] == 0 and second["skipped"] == first["processed"]


def test_admin_commercial_readiness_endpoint_and_secret_safety(client, monkeypatch):
    monkeypatch.setattr(config, "STRIPE_SECRET_KEY", "sk_test_super_secret_value")
    monkeypatch.setattr(config, "WHATSAPP_CLOUD_API_TOKEN", "wa_secret_token_xyz")
    vendor = _vendor_headers(client)
    admin = _admin_headers(client)

    assert client.get("/api/v3/admin/commercial-readiness", headers=vendor).status_code == 403

    res = client.get("/api/v3/admin/commercial-readiness", headers=admin)
    assert res.status_code == 200, res.text
    assert res.headers.get("Cache-Control") == "no-store"
    text = res.text
    assert "sk_test_super_secret_value" not in text
    assert "wa_secret_token_xyz" not in text
    payload = res.json()
    assert set(payload.keys()) == {
        "database",
        "stripe_hk",
        "apple_wallet_pkpass",
        "whatsapp_weekly_digest",
    }
    assert payload["apple_wallet_pkpass"]["calendar_ics_ready"] is True
    assert payload["whatsapp_weekly_digest"]["scheduler_job_registered"] is True
    assert collect_readiness()["database"]["dialect"] in ("sqlite", "postgresql")
