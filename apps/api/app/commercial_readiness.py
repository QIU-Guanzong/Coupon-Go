"""Commercial readiness probe for Coupon!Go (V30).

Reports boolean readiness flags and missing environment variable names across
all four commercialization tracks without ever exposing secret values.
"""
import json

from . import config, connect_service, pkpass_service, scheduler
from .database import engine
from .routers.packages import _payment_mode


def collect_readiness(db=None) -> dict:
    dialect = engine.dialect.name
    pkpass_ready, pkpass_missing = pkpass_service.pkpass_signing_ready()
    payment_mode = _payment_mode()
    connect_mode = connect_service.connect_mode()
    wa_cloud_ready = bool(
        (config.WHATSAPP_CLOUD_API_TOKEN or "").strip()
        and (config.WHATSAPP_PHONE_NUMBER_ID or "").strip()
    )
    wa_webhook_ready = bool((config.MERCHANT_DIGEST_WEBHOOK_URL or "").strip())
    return {
        "database": {
            "dialect": dialect,
            "pool_pre_ping_enabled": dialect != "sqlite",
            "production_ready": dialect == "postgresql",
        },
        "stripe_hk": {
            "payment_mode": payment_mode,
            "connect_mode": connect_mode,
            "fps_enabled": bool(config.STRIPE_FPS_ENABLED),
            "live_unlocked": bool(config.stripe_live_allowed()),
            "webhook_configured": bool((config.STRIPE_WEBHOOK_SECRET or "").strip()),
            "onboarding_urls_configured": bool(
                (config.STRIPE_CONNECT_RETURN_URL or "").strip()
                and (config.STRIPE_CONNECT_REFRESH_URL or "").strip()
            ),
        },
        "apple_wallet_pkpass": {
            "signing_ready": pkpass_ready,
            "calendar_ics_ready": True,
            "missing_env": pkpass_missing,
        },
        "whatsapp_weekly_digest": {
            "push_enabled": bool(config.MERCHANT_WEEKLY_DIGEST_PUSH_ENABLED),
            "cloud_api_configured": wa_cloud_ready,
            "webhook_configured": wa_webhook_ready,
            "scheduler_job_registered": "merchant-weekly-digest" in scheduler.JOB_NAMES,
        },
    }


def main() -> int:
    print(json.dumps(collect_readiness(), ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
