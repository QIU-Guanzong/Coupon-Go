"""Run with Python 3.10 and requirements.lock from any working directory."""
import json
import os
from datetime import datetime as real_datetime, timezone
from pathlib import Path
import secrets
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
API = HERE.parents[1] / "apps" / "api"
if not (API / "app" / "main.py").exists():
    raise SystemExit("Cannot find apps/api in this checkout")
sys.path[:0] = [str(HERE), str(API)]

temp = TemporaryDirectory(prefix="coupon-public-test-")
directory = Path(temp.name)
database = directory / "catalog.db"
uploads = directory / "uploads"
env = dict(os.environ, APP_ENV="dev", SCHEDULER_ENABLED="0",
           DATABASE_URL="sqlite:///" + str(database),
           PREVIEW_SEED_PATH=str(database), UPLOAD_DIR=str(uploads),
           PYTHONPATH=str(API))
env.pop("COUPON_WEB_DIR", None)
subprocess.run([sys.executable, str(HERE / "seed_catalog.py")],
               env=env, check=True, stdout=subprocess.DEVNULL)
with sqlite3.connect(database) as db:
    db.execute("UPDATE bargain_campaigns SET expires_at='2020-01-01' WHERE id=1")
    db.commit()

os.environ.update(APP_ENV="production", SECRET_KEY=secrets.token_urlsafe(32),
                  STRIPE_WEBHOOK_SECRET=secrets.token_urlsafe(32),
                  SCHEDULER_ENABLED="0", SEED_ON_STARTUP="0",
                  DATABASE_URL="sqlite:///file:" + str(database) + "?mode=ro&uri=true",
                  UPLOAD_DIR=str(uploads))
os.environ.pop("COUPON_WEB_DIR", None)

from fastapi.testclient import TestClient
from sqlalchemy import text
from app.database import engine
from public_api import app, _qbot_slots, _reserve_qbot_budget


class PublicPreviewTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.client = TestClient(app)
        cls.client.__enter__()

    @classmethod
    def tearDownClass(cls):
        cls.client.__exit__(None, None, None)
        engine.dispose()
        temp.cleanup()

    def test_catalogue_routes_and_search(self):
        for path in ("/api/v3/home", "/api/v3/packages",
                     "/api/v3/package-details?package_id=1",
                     "/api/v3/shop-details?shop_id=1",
                     "/api/v3/coupon-details-new?coupon_id=1",
                     "/api/v3/new-filter-details",
                     "/api/v3/get-classification-coupons",
                     "/api/v3/nearby-shops?lat=22.28&lng=114.17",
                     "/api/v3/shops/1/map", "/api/v3/shops/1/reviews",
                     "/api/v3/shops/1/rating", "/api/v3/bargain-campaigns",
                     "/api/v3/points/mall", "/api/v3/stamps/cards",
                     "/api/v3/banners", "/api/v3/announcements"):
            with self.subTest(path=path):
                r = self.client.get(path, headers={
                    "Authorization": "Bearer invalid", "Cookie": "session=invalid"})
                self.assertEqual(r.status_code, 200)
        self.assertEqual(self.client.post(
            "/api/v3/auto-suggestion-new", params={"keyword": "壽司"}).status_code, 200)
        self.assertEqual(self.client.post(
            "/api/v3/auto-suggestion-new", params={"keyword": "x" * 101}).status_code, 403)

    def test_sensitive_and_mutating_routes_are_denied(self):
        cases = (("POST", "/api/v3/login"), ("POST", "/api/v3/new-register"),
                 ("GET", "/api/v3/_dev/otp?email=x"), ("GET", "/api/v3/admin/orders"),
                 ("POST", "/api/v3/orders/1/demo-payment"), ("POST", "/api/v3/orders/1/refund"),
                 ("POST", "/api/v3/new-favorite-coupon"), ("GET", "/api/v3/bargain-sessions/1"),
                 ("GET", "/api/v3/get-profile"), ("GET", "/docs"),
                 ("GET", "/openapi.json"), ("GET", "/uploads/file"))
        for method, path in cases:
            with self.subTest(method=method, path=path):
                self.assertEqual(self.client.request(method, path).status_code, 403)

    def test_voucher_share_resolves_without_account_access(self):
        route = "/api/v3/public-coupons/1"
        shared = self.client.get(route, headers={
            "Authorization": "Bearer ignored", "Cookie": "session=ignored",
        })
        self.assertEqual(shared.status_code, 200, shared.text)
        self.assertIn("coupon_name", shared.json()["coupon"])
        self.assertNotIn("wallet_item_id", shared.json()["coupon"])
        self.assertIn("no-store", shared.headers["cache-control"])
        pkg_route = "/api/v3/public-packages/1"
        pkg_shared = self.client.get(pkg_route, headers={
            "Authorization": "Bearer ignored", "Cookie": "session=ignored",
        })
        self.assertEqual(pkg_shared.status_code, 200, pkg_shared.text)
        self.assertIn("name", pkg_shared.json()["package"])
        self.assertNotIn("vendor_id", pkg_shared.json()["package"])
        self.assertIn("no-store", pkg_shared.headers["cache-control"])
        for method, path in (("POST", route), ("GET", route + "?account=1"),
                             ("GET", route + "/accept"), ("HEAD", route),
                             ("POST", pkg_route), ("GET", pkg_route + "?account=1"),
                             ("POST", "/api/v3/wallet/gifts/preview"),
                             ("POST", "/api/v3/wallet/gifts/accept")):
            with self.subTest(method=method, path=path):
                self.assertEqual(self.client.request(method, path).status_code, 403)

    def test_public_app_config_only_exposes_five_display_fields(self):
        from app.routers.home import app_config
        actual = self.client.get("/api/v3/app-config")
        self.assertEqual(actual.status_code, 200)
        self.assertIn("etag", actual.headers)
        self.assertIn("max-age=300", actual.headers.get("cache-control", ""))
        not_mod = self.client.get(
            "/api/v3/app-config",
            headers={"If-None-Match": actual.headers["etag"]},
        )
        self.assertEqual(not_mod.status_code, 304)
        public_fields = {
            "points_claim", "points_redeem", "points_review",
            "qr_ttl_seconds", "cashback_unlock_days",
        }
        self.assertEqual(set(actual.json()), public_fields)
        internal_config = app_config()
        self.assertEqual(actual.json(), {key: internal_config[key] for key in public_fields})
        expected = {
            "points_claim": 10, "points_redeem": 20, "points_review": 15,
            "qr_ttl_seconds": 900, "cashback_unlock_days": 90,
        }
        # The public gateway must remain safe if the internal endpoint later
        # acquires more fields; no credentials are sent to that endpoint.
        with patch("public_api.app_config", return_value={**expected, "secret": "not-public"}):
            response = self.client.get("/api/v3/app-config", headers={
                "Authorization": "Bearer invalid", "Cookie": "session=invalid"})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), expected)

        cases = (
            ("GET", "/api/v3/app-config?private=1"),
            ("POST", "/api/v3/app-config"),
            ("PUT", "/api/v3/app-config"),
            ("DELETE", "/api/v3/app-config"),
            ("GET", "/api/v3/app-config/"),
            ("GET", "/api/v3/app-config-extra"),
            ("POST", "/api/v3/login"),
            ("POST", "/api/v3/new-register"),
            ("POST", "/api/v3/new-verify-otp"),
            ("POST", "/api/v3/new-claim-coupon"),
            ("POST", "/api/v3/orders"),
            ("POST", "/api/v3/orders/1/demo-payment"),
            ("POST", "/api/v3/orders/1/refund"),
            ("GET", "/api/v3/orders"),
            ("GET", "/api/v3/get-profile"),
            ("GET", "/api/v3/admin/orders"),
            ("POST", "/api/v3/admin/settlements/generate"),
            ("GET", "/docs"),
            ("GET", "/openapi.json"),
        )
        for method, path in cases:
            with self.subTest(method=method, path=path):
                self.assertEqual(self.client.request(method, path).status_code, 403)

    def test_expired_campaign_does_not_write(self):
        campaigns = self.client.get("/api/v3/bargain-campaigns").json()["campaigns"]
        self.assertEqual(next(c for c in campaigns if c["id"] == 1)["status"], "expired")
        with sqlite3.connect(database) as db:
            self.assertEqual(db.execute(
                "SELECT status FROM bargain_campaigns WHERE id=1").fetchone()[0], "active")

    def test_sqlite_rejects_writes(self):
        with self.assertRaises(Exception):
            with engine.begin() as conn:
                conn.execute(text("UPDATE bargain_campaigns SET name='changed' WHERE id=1"))

    def test_qbot_public_only_bounded_and_separate_from_accounts(self):
        from app.routers import qbot
        quota = directory / "qbot-quota.sqlite"
        payload = {"message": "找一張餐飲券", "language": "zh-Hant", "history": []}
        os.environ.update(PUBLIC_QBOT_ENABLED="1", PUBLIC_QBOT_QUOTA_DB=str(quota),
                          DEEPSEEK_API_KEY="synthetic-test-key")
        class ProviderResponse:
            def raise_for_status(self):
                pass
            def json(self):
                return {"choices": [{"message": {"content": "這是示例優惠。"}}]}
        def provider(_url, **kwargs):
            instructions = kwargs["json"]["messages"][0]["content"]
            self.assertIn("都是示例", instructions)
            self.assertIn("分攤的實付港元", instructions)
            self.assertIn("可模擬領券、購買、積分及核銷", instructions)
            self.assertIn("模擬付款不會扣款", instructions)
            self.assertIn("Q Wallet 的未使用券", instructions)
            self.assertIn("積分不能兌現或提取", instructions)
            catalog = json.loads(kwargs["json"]["messages"][1]["content"])["public_offers"]
            package = next(item for item in catalog if item["type"] == "package")
            for field in ["price_hkd", "person_count", "per_person_hkd", "refund_policy"]:
                self.assertIn(field, package)
            self.assertNotIn("synthetic-test-key", str(kwargs["json"]))
            return ProviderResponse()
        with patch.object(qbot.qbot_providers.httpx, "post", side_effect=provider) as send:
            result = self.client.post("/api/v3/qbot/chat", json=payload,
                                      headers={"Authorization": "Bearer fake", "Cookie": "session=fake"})
            self.assertEqual(result.status_code, 200, result.text)
            self.assertEqual(result.json(), {"answer": "這是示例優惠。", "points_balance": None, "offers": []})
            self.assertEqual(send.call_count, 1)
            self.assertEqual(self.client.post("/api/v3/qbot/chat", json={"message": "x" * 1201}).status_code, 422)
            self.assertEqual(self.client.post("/api/v3/qbot/chat", content=b"x" * 40001,
                                             headers={"content-type": "application/json"}).status_code, 413)
            self.assertEqual(self.client.post("/api/v3/qbot/chat", content="hello").status_code, 415)
            self.assertEqual(self.client.post("/api/v3/qbot/chat?message=private", json=payload).status_code, 400)
            with sqlite3.connect(quota) as db:
                self.assertEqual(db.execute("SELECT count(*) FROM budgets").fetchone()[0], 2)
                db.execute("UPDATE budgets SET used=200 WHERE period LIKE 'day:%'")
            self.assertEqual(self.client.post("/api/v3/qbot/chat", json=payload).status_code, 429)
            self.assertEqual(send.call_count, 1)
            os.environ["PUBLIC_QBOT_QUOTA_DB"] = str(directory / "missing" / "budget.sqlite")
            self.assertEqual(self.client.post("/api/v3/qbot/chat", json=payload).status_code, 429)
            self.assertEqual(send.call_count, 1)
        self.assertNotIn("找一張餐飲券".encode(), quota.read_bytes())
        os.environ["PUBLIC_QBOT_ENABLED"] = "0"
        self.assertEqual(self.client.post("/api/v3/qbot/chat", json=payload).status_code, 503)

    def test_refund_help_does_not_attach_catalogue_cards(self):
        from app.routers import qbot

        detail = self.client.get("/api/v3/package-details", params={"package_id": 1}).json()
        name = detail["package"]["name"]
        env = dict(PUBLIC_QBOT_ENABLED="1", PUBLIC_QBOT_QUOTA_DB=str(directory / "refund.sqlite"),
                   DEEPSEEK_API_KEY="synthetic-test-key")
        with patch.dict(os.environ, env), patch.object(qbot.qbot_providers.httpx, "post") as provider:
            provider.return_value.json.return_value = {"choices": [{"message": {"content": name}}]}
            support = self.client.post("/api/v3/qbot/chat", json={
                "message": "店員已撤銷核銷，但券仲未過期。我喺邊度撳退款？",
            })
            self.assertEqual(support.status_code, 200, support.text)
            self.assertEqual(support.json()["offers"], [])
            context = json.loads(provider.call_args.kwargs["json"]["messages"][1]["content"])
            self.assertEqual(context["public_offers"], [])

            shopping = self.client.post("/api/v3/qbot/chat", json={"message": "推薦可以退款的套餐"})
            self.assertEqual(shopping.status_code, 200, shopping.text)
            context = json.loads(provider.call_args.kwargs["json"]["messages"][1]["content"])
            self.assertTrue(context["public_offers"])

    def test_guest_compares_packages_against_detail_without_calling_provider(self):
        from decimal import Decimal
        from app.routers import qbot

        env = dict(PUBLIC_QBOT_ENABLED="1", PUBLIC_QBOT_QUOTA_DB=str(directory / "compare.sqlite"),
                   DEEPSEEK_API_KEY="synthetic-test-key")
        with patch.dict(os.environ, env), patch.object(qbot.qbot_providers.httpx, "post") as provider:
            for question, lang, marker in [
                ("比较 2 人套餐，总预算 HK$298", "zh-Hant", "示例套餐"),
                ("Compare packages for 2, total budget HK$298", "en", "demo packages"),
            ]:
                result = self.client.post("/api/v3/qbot/chat", json={"message": question, "language": lang})
                self.assertEqual(result.status_code, 200, result.text)
                data = result.json()
                self.assertIn(marker, data["answer"])
                self.assertIsNone(data["points_balance"])
                prices = []
                self.assertTrue(1 <= len(data["offers"]) <= 3)
                for offer in data["offers"]:
                    self.assertEqual(offer["type"], "package")
                    detail = self.client.get("/api/v3/package-details", params={"package_id": offer["id"]}).json()
                    pkg = detail["package"]
                    self.assertEqual(pkg["person_count"], 2)
                    price = Decimal(str(pkg["package_price"]))
                    self.assertLessEqual(price, 298)
                    self.assertIn(f"HK${price:.2f}", data["answer"])
                    self.assertIn(offer["name"], data["answer"])
                    prices.append(price)
                self.assertEqual(prices, sorted(prices))
            empty = self.client.post("/api/v3/qbot/chat", json={"message": "比較2人套餐，總預算HK$0"})
            self.assertEqual(empty.json()["offers"], [])
            self.assertIn("沒有符合這些條件", empty.json()["answer"])
            self.assertEqual(empty.json()["result_kind"], "package")
            provider.assert_not_called()

    def test_qbot_concurrency_guard(self):
        os.environ.update(PUBLIC_QBOT_ENABLED="1", PUBLIC_QBOT_QUOTA_DB=str(directory / "concurrency.sqlite"))
        for _ in range(3):
            self.assertTrue(_qbot_slots.acquire(blocking=False))
        try:
            self.assertEqual(self.client.post("/api/v3/qbot/chat", json={"message": "你好"}).status_code, 429)
        finally:
            for _ in range(3):
                _qbot_slots.release()

    def test_qbot_budget_samples_time_under_lock_and_preserves_future_periods(self):
        quota = directory / "midnight-quota.sqlite"
        os.environ["PUBLIC_QBOT_QUOTA_DB"] = str(quota)
        with sqlite3.connect(quota) as db:
            db.execute("CREATE TABLE budgets (period TEXT PRIMARY KEY, used INTEGER NOT NULL)")
            db.execute("INSERT INTO budgets VALUES ('day:2026-11-21', 200)")
            db.execute("INSERT INTO budgets VALUES ('minute:2026-11-21T00:00', 20)")

        class CheckedTime:
            @staticmethod
            def now(_timezone):
                # A second writer must be unable to acquire the lock before
                # the period is sampled, even when the request was queued.
                with sqlite3.connect(quota, timeout=0) as other:
                    with self.assertRaises(sqlite3.OperationalError):
                        other.execute("BEGIN IMMEDIATE")
                return real_datetime(2026, 11, 20, 23, 59, tzinfo=timezone.utc)

        with patch("public_api.datetime", CheckedTime):
            self.assertTrue(_reserve_qbot_budget())
        with sqlite3.connect(quota) as db:
            rows = dict(db.execute("SELECT period, used FROM budgets"))
        self.assertEqual(rows['day:2026-11-20'], 1)
        self.assertEqual(rows['day:2026-11-21'], 200)
        self.assertEqual(rows['minute:2026-11-21T00:00'], 20)

    def test_bargain_campaigns_etag_304_and_public_shop_projection(self):
        import time
        r1 = self.client.get("/api/v3/bargain-campaigns", headers={"Accept-Encoding": "gzip"})
        self.assertEqual(r1.status_code, 200)
        etag = r1.headers.get("etag")
        self.assertTrue(etag and etag.startswith('W/"'))
        vary_tokens = [v.strip().lower() for v in (r1.headers.get("vary") or "").split(",") if v.strip()]
        self.assertLessEqual(vary_tokens.count("accept-encoding"), 1)
        time.sleep(1.1)
        r304 = self.client.get("/api/v3/bargain-campaigns", headers={"If-None-Match": etag})
        self.assertEqual(r304.status_code, 304)
        self.assertEqual(r304.content, b"")

        shop_res = self.client.get("/api/v3/public-shops/1")
        self.assertEqual(shop_res.status_code, 200)
        shop_payload = shop_res.json()
        self.assertIn("shop", shop_payload)
        self.assertNotIn("vendor_id", shop_payload["shop"])
        self.assertNotIn("vendor_name", shop_payload["shop"])

    def test_v46_static_discovery_metadata_endpoints_emit_conditional_etag_304(self):
        for route in (
            "/api/v3/get-area-list",
            "/api/v3/get-category-list",
            "/api/v3/new-filter-details",
            "/api/v3/advertisement-banners",
        ):
            with self.subTest(route=route):
                r200 = self.client.get(route)
                self.assertEqual(r200.status_code, 200)
                etag = r200.headers.get("etag")
                self.assertTrue(etag and etag.startswith('W/"'))
                self.assertIn("max-age=60", r200.headers.get("cache-control", ""))
                # Both weak W/"..." and strong "..." If-None-Match match per RFC 9110
                r304_weak = self.client.get(route, headers={"If-None-Match": etag})
                self.assertEqual(r304_weak.status_code, 304)
                self.assertEqual(r304_weak.content, b"")
                strong_tag = etag[2:]
                r304_strong = self.client.get(route, headers={"If-None-Match": strong_tag})
                self.assertEqual(r304_strong.status_code, 304)

    def test_v59_seed_catalog_extends_active_demo_horizon_to_365_days(self):
        pkgs = self.client.get("/api/v3/packages").json().get("packages", [])
        self.assertGreater(len(pkgs), 10)
        now_utc = real_datetime.now(timezone.utc).replace(tzinfo=None)
        min_days = min(
            (real_datetime.fromisoformat(str(p["valid_to"]).replace("Z", "+00:00")).replace(tzinfo=None) - now_utc).days
            for p in pkgs
            if p.get("status") == "active" and p.get("valid_to")
        )
        self.assertGreaterEqual(min_days, 360)


if __name__ == "__main__":
    unittest.main()
