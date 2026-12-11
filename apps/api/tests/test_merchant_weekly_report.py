"""Actual dashboard reconciliation and route authorization in isolated SQLite."""

from datetime import datetime
from decimal import Decimal

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from app import merchant_finance as mf, models as m, security
from app.database import Base, get_db
from app.main import app
from app.models_line_f import Settlement, ShopMember
from app.models_packages import Order


@pytest.fixture
def weekly(tmp_path, monkeypatch):
    engine = create_engine(f"sqlite:///{tmp_path}/weekly.db",
                           connect_args={"check_same_thread": False})
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine)
    parse = datetime.fromisoformat
    with sessions.begin() as db:
        roles = {"owner": "vendor", "other": "vendor", "buyer": "customer",
                 "admin": "admin", "staff": "merchant-admin", "pending": "merchant-admin",
                 "cashier": "merchant-admin"}
        users = {name: m.User(email=f"{name}@example.test", password_hash="unused", role=role)
                 for name, role in roles.items()}
        db.add_all(users.values())
        db.flush()
        a = m.Shop(vendor_id=users["owner"].id, name="Shop A", is_approved=True)
        b = m.Shop(vendor_id=users["other"].id, name="Shop B", is_approved=True)
        db.add_all([a, b])
        db.flush()
        for user, role, status in (("staff", "finance", "active"), ("pending", "finance", "pending"),
                                   ("cashier", "cashier", "active")):
            db.add(ShopMember(shop_id=a.id, user_id=users[user].id, role=role, status=status))

        def voucher(shop, claim, scan, amount, rate="0.10", *, refunded=False,
                    revoked=False, free=False):
            coupon = m.Coupon(shop_id=shop.id, vendor_id=shop.vendor_id, coupon_name="PRIVATE_COUPON",
                              coupon_type="Gift" if free else "Price", valid_from=parse("2026-10-01"),
                              valid_to=parse("2026-12-01"))
            db.add(coupon)
            db.flush()
            order = None
            if refunded:
                order = Order(user_id=users["buyer"].id, order_type="coupon", coupon_id=coupon.id,
                              amount=amount, paid_amount=amount, payment_status="paid",
                              refund_status="refunded")
                db.add(order)
                db.flush()
            item = m.WalletItem(user_id=users["buyer"].id, coupon_id=coupon.id,
                                claimed_at=parse(claim), order_id=order.id if order else None)
            db.add(item)
            db.flush()
            db.add(m.Redemption(wallet_item_id=item.id, coupon_id=coupon.id, shop_id=shop.id,
                                scanned_by_vendor_id=shop.vendor_id, scanned_at=parse(scan),
                                face_value=amount, commission_rate_snapshot=Decimal(rate),
                                revoked_at=parse(scan) if revoked else None))

        voucher(a, "2026-10-27T10:00:00", "2026-10-29T10:00:00", 80)
        voucher(a, "2026-11-01T23:59:59", "2026-11-02T00:00:00", 60)
        voucher(a, "2026-11-02T00:00:00", "2026-11-04T09:00:00", 100, ".05")
        voucher(a, "2026-11-07T10:00:00", "2026-11-08T23:59:59", 0, free=True)
        voucher(a, "2026-11-03T10:00:00", "2026-11-05T10:00:00", 90, refunded=True)
        voucher(a, "2026-11-06T10:00:00", "2026-11-08T10:00:00", 120, revoked=True)
        voucher(a, "2026-11-09T00:00:00", "2026-11-09T00:00:00", 500)
        voucher(b, "2026-10-24T23:59:59", "2026-11-02T00:00:00", 40)
        shop_ids = (a.id, b.id)
        headers = {name: {"Authorization": "Bearer " + security.create_access_token(str(u.id), u.role)}
                   for name, u in users.items()}

    def db_override():
        with sessions() as db:
            yield db

    monkeypatch.setitem(app.dependency_overrides, get_db, db_override)
    monkeypatch.setattr(mf, "_now", lambda: parse("2026-11-09T00:00:00+00:00"))
    try:
        yield TestClient(app, raise_server_exceptions=False), headers, shop_ids, sessions
    finally:
        engine.dispose()


def endpoint(shop_id):
    return f"/api/v3/merchant/shops/{shop_id}/weekly-report"


@pytest.mark.parametrize('period', ['0000-01', '9999-12', '2026-00', '2026-13'])
@pytest.mark.parametrize('path', ['/api/v3/admin/settlements/generate',
                                  '/api/v3/admin/reconciliation/run'])
def test_invalid_statement_period_is_rejected(weekly, path, period):
    client, headers, (shop_id, _), _ = weekly
    response = client.post(path, headers=headers['admin'],
                           json={'shop_id': shop_id, 'period': period})
    assert response.status_code == 422, response.text


@pytest.mark.parametrize('reason', [None, 42, [], {}, '', '   ', 'x' * 501])
def test_invalid_merchant_dispute_reason_does_not_change_statement(weekly, reason):
    client, headers, (shop_id, _), sessions = weekly
    with sessions.begin() as db:
        statement = Settlement(shop_id=shop_id, period='2026-09',
                               period_start=datetime(2026, 9, 1),
                               period_end=datetime(2026, 10, 1))
        db.add(statement)
        db.flush()
        statement_id = statement.id
    response = client.post(f'/api/v3/merchant/settlements/{statement_id}/dispute',
                           headers=headers['owner'], json={'reason': reason})
    assert response.status_code == 422, response.text
    with sessions() as db:
        assert db.get(Settlement, statement_id).status == 'pending'


def test_empty_dashboard_and_invalid_ranges(weekly):
    client, headers, (shop_id, _), _ = weekly
    for path in ('/api/v3/merchant/dashboard', f'/api/v3/merchant/shops/{shop_id}/dashboard'):
        for days in (0, -1, 91):
            assert client.get(path, headers=headers['owner'], params={'days': days}).status_code == 422
    result = client.get('/api/v3/merchant/dashboard', headers=headers['buyer'], params={'days': 7})
    assert result.status_code == 200
    assert result.json()['shops'] == []
    assert result.json()['totals']['redeemed_orders'] == 0
    assert result.json()['totals']['conversion_rate'] is None
    balance = client.get('/api/v3/merchant/balance', headers=headers['buyer'])
    assert balance.status_code == 200
    assert balance.json()['shops'] == []
    assert balance.json()['withdrawable'] == 0


def test_weekly_matches_both_dashboard_windows_and_exposes_only_totals(weekly):
    client, headers, (a, _), sessions = weekly
    response = client.get(endpoint(a), headers=headers["owner"])
    assert response.status_code == 200, response.text
    assert response.headers["cache-control"] == "no-store"
    report = response.json()
    assert set(report) == {"shop_id", "shop_name", "currency", "timezone", "current",
                           "previous", "changes", "summary_available", "summary_revision"}
    assert report["summary_available"] is False and report["summary_revision"] is None
    assert report["shop_id"] == a
    assert report["currency"] == "HKD" and report["timezone"] == "UTC"
    assert report["previous"]["period"] == {"from": "2026-10-26", "to": "2026-11-01", "days": 7}
    assert report["current"]["period"] == {"from": "2026-11-02", "to": "2026-11-08", "days": 7}
    fields = ("claims", "redemptions", "redeemed_claims", "gross_amount", "commission", "net_amount")
    previous, current = report["previous"]["totals"], report["current"]["totals"]
    assert tuple(previous[n] for n in fields) == (2, 1, 1, 80, 8, 72)
    assert tuple(current[n] for n in fields) == (4, 3, 2, 160, 11, 149)
    assert previous["conversion_rate"] == current["conversion_rate"] == .5
    assert report["changes"]["redemptions"] == {"delta": 2, "percent": 200}
    assert report["changes"]["commission"] == {"delta": 3, "percent": 37.5}
    assert report["changes"]["conversion_percentage_points"] == 0
    assert "PRIVATE_COUPON" not in response.text and "@example.test" not in response.text

    with sessions() as db:
        for key in ("current", "previous"):
            period = report[key]["period"]
            expected = mf.shop_dashboard(db, db.get(m.Shop, a), days=7,
                                         end=datetime.fromisoformat(period["to"]))
            assert report[key] == {"period": expected["period"], "totals": expected["totals"]}
        # A report does not create a settlement, mutate claims, or record redemptions.
        assert db.query(Settlement).count() == 0
        assert db.query(m.WalletItem).count() == db.query(m.Redemption).count() == 8


def test_zero_denominator_and_baseline_remain_null_and_counts_stay_shop_local(weekly):
    client, headers, (_, b), _ = weekly
    response = client.get(endpoint(b), headers=headers["other"])
    assert response.status_code == 200, response.text
    result = response.json()
    assert result["current"]["totals"]["redemptions"] == 1
    assert result["current"]["totals"]["claims"] == result["current"]["totals"]["redeemed_claims"] == 0
    assert result["current"]["totals"]["net_amount"] == 36
    assert result["current"]["totals"]["conversion_rate"] is None
    assert result["previous"]["totals"]["conversion_rate"] is None
    assert result["changes"]["redemptions"] == {"delta": 1, "percent": None}
    assert result["changes"]["claims"] == {"delta": 0, "percent": None}
    assert result["changes"]["conversion_percentage_points"] is None


@pytest.mark.parametrize("role,status", [
    ("owner", 200), ("admin", 200), ("staff", 200), ("other", 403), ("buyer", 403),
    ("pending", 403), ("cashier", 403), (None, 401),
])
def test_weekly_uses_existing_single_shop_dashboard_scope(weekly, role, status):
    client, headers, (a, _), _ = weekly
    h = headers[role] if role else {}
    assert client.get(endpoint(a), headers=h).status_code == status
    assert client.get(f"/api/v3/merchant/shops/{a}/dashboard", headers=h).status_code == status
    if role == "admin":
        assert client.get(endpoint(99999), headers=h).status_code == 404


@pytest.mark.parametrize("as_of,current_to", [
    ("2026-11-08T23:59:59+00:00", "2026-11-01"),
    ("2026-11-09T07:59:59+08:00", "2026-11-01"),
    ("2026-11-09T00:00:00+00:00", "2026-11-08"),
    ("2026-11-09T08:00:00+08:00", "2026-11-08"),
    ("2026-11-15T15:00:00+00:00", "2026-11-08"),
])
def test_completed_week_switches_at_utc_monday_not_local_monday(weekly, as_of, current_to):
    _, _, (a, _), sessions = weekly
    with sessions() as db:
        report = mf.shop_weekly_report(db, db.get(m.Shop, a), as_of=datetime.fromisoformat(as_of))
    assert report["current"]["period"]["to"] == current_to
    start = datetime.fromisoformat(report["current"]["period"]["from"])
    previous_end = datetime.fromisoformat(report["previous"]["period"]["to"])
    assert (start - previous_end).days == 1


def test_dashboard_trend_sums_visible_shops_without_refunds_or_revocations(weekly, monkeypatch):
    from app.routers import merchant_stats

    class FixedDatetime(datetime):
        @classmethod
        def now(cls, tz=None):
            return cls.fromisoformat("2026-11-08T23:45:00+00:00")

    monkeypatch.setattr(merchant_stats, "datetime", FixedDatetime)
    client, headers, _, _ = weekly
    for role, count, gross, net in (("owner", 3, 160, 149), ("admin", 4, 200, 185)):
        response = client.get("/api/v3/merchant/dashboard", params={"days": 7}, headers=headers[role])
        assert response.status_code == 200, response.text
        report = response.json()
        assert len(report["trend"]) == 7
        assert report["trend"][0]["date"] == report["period"]["from"] == "2026-11-02"
        assert report["trend"][-1]["date"] == report["period"]["to"] == "2026-11-08"
        for metric, expected in [("redemptions", count), ("gross_amount", gross), ("net_amount", net)]:
            assert report["totals"][metric] == sum(day[metric] for day in report["trend"]) == expected
        assert report["trend"][3]["gross_amount"] == 0  # refunded
        assert report["trend"][-1]["redemptions"] == 1  # free accepted; revoked excluded


def test_offer_conversion_excludes_redemption_of_earlier_claim(weekly, monkeypatch):
    from app.routers import merchant_stats

    class FixedDatetime(datetime):
        @classmethod
        def now(cls, tz=None):
            return cls.fromisoformat("2026-11-08T23:45:00+00:00")

    monkeypatch.setattr(merchant_stats, "datetime", FixedDatetime)
    monkeypatch.setattr(mf, "datetime", FixedDatetime)
    client, headers, (shop_id, _), sessions = weekly
    with sessions.begin() as db:
        old = db.query(m.Redemption).filter_by(
            shop_id=shop_id, scanned_at=datetime.fromisoformat("2026-11-02T00:00:00")).one()
        current = db.query(m.Redemption).filter_by(
            shop_id=shop_id, scanned_at=datetime.fromisoformat("2026-11-04T09:00:00")).one()
        db.get(m.WalletItem, old.wallet_item_id).coupon_id = current.coupon_id
        old.coupon_id = current.coupon_id
        coupon_id = current.coupon_id
        wallet = db.get(m.WalletItem, current.wallet_item_id)
        db.add_all([
            m.WalletItem(user_id=wallet.user_id, coupon_id=coupon_id,
                         claimed_at=wallet.claimed_at)
            for _ in range(4)
        ])
        shop = db.get(m.Shop, shop_id)
        package = m.Package(
            shop_id=shop.id, name="Package across templates", original_price=200,
            package_price=120, valid_from=datetime(2026, 11, 1),
            valid_to=datetime(2027, 1, 1), stock_total=10, stock_left=4,
        )
        db.add(package)
        db.flush()
        package_id = package.id
        for _ in range(2):
            template = m.Coupon(
                shop_id=shop.id, vendor_id=shop.vendor_id, coupon_name="Package voucher",
                kind="package", package_id=package_id,
                valid_from=package.valid_from, valid_to=package.valid_to,
            )
            db.add(template)
            db.flush()
            db.add_all([
                m.WalletItem(user_id=wallet.user_id, coupon_id=template.id,
                             claimed_at=wallet.claimed_at, source="purchase")
                for _ in range(3)
            ])

    for path in (f"/api/v3/merchant/shops/{shop_id}/dashboard", "/api/v3/merchant/dashboard"):
        response = client.get(path, params={"days": 7}, headers=headers["owner"])
        assert response.status_code == 200, response.text
        offer = next(row for row in response.json()["top_offers"] if row["offer_id"] == coupon_id)
        assert (offer["claims"], offer["redemptions"], offer["redeemed_claims"],
                offer["conversion_rate"]) == (5, 2, 1, 0.2)
        flagged = response.json()["low_conversion_offers"]
        assert [(r["offer_type"], r["offer_id"], r["claims"], r["redeemed_claims"])
                for r in flagged] == [("package", package_id, 6, 0), ("coupon", coupon_id, 5, 1)]
        assert all(r["can_manage"] for r in flagged)
        staff = client.get(path, params={"days": 7}, headers=headers["staff"]).json()
        assert len(staff["low_conversion_offers"]) == 2
        assert all(not r["can_manage"] for r in staff["low_conversion_offers"])
    other = client.get("/api/v3/merchant/dashboard", params={"days": 7}, headers=headers["other"])
    assert other.json()["low_conversion_offers"] == []


def test_report_funnel_trend_top_offers_and_branches(weekly, monkeypatch):
    from app.routers import merchant_stats

    class FixedDatetime(datetime):
        @classmethod
        def now(cls, tz=None):
            return cls.fromisoformat("2026-11-08T23:45:00+00:00")

    monkeypatch.setattr(merchant_stats, "datetime", FixedDatetime)
    monkeypatch.setattr(mf, "datetime", FixedDatetime)
    client, headers, (a, b), sessions = weekly
    with sessions.begin() as db:
        busy = m.Branch(shop_id=a, name="Central")
        quiet = m.Branch(shop_id=a, name="Kowloon")
        other = m.Branch(shop_id=b, name="Other merchant branch")
        db.add_all([busy, quiet, other])
        db.flush()
        busy_id, quiet_id = busy.id, quiet.id
        first = db.query(m.Redemption).filter_by(shop_id=a,
            scanned_at=datetime.fromisoformat("2026-11-02T00:00:00")).one()
        first.branch_id = busy.id
        coupon = db.get(m.Coupon, first.coupon_id)
        coupon.coupon_name = "Dinner offer"
        coupon.discount_price = 60
        coupon.regular_price = 100
        second = db.query(m.Redemption).filter_by(shop_id=a,
            scanned_at=datetime.fromisoformat("2026-11-04T09:00:00")).one()
        second.branch_id = busy.id
        db.query(m.Redemption).filter_by(shop_id=a,
            scanned_at=datetime.fromisoformat("2026-11-08T23:59:59")).one().branch_id = other.id

    path = f"/api/v3/merchant/shops/{a}/dashboard"
    response = client.get(path, params={"days": 9}, headers=headers["staff"])
    assert response.status_code == 200, response.text
    assert response.headers["cache-control"] == "no-store"
    report = response.json()
    totals = report["totals"]
    assert totals["claims"] == 5 and totals["redeemed_claims"] == 3
    assert totals["conversion_rate"] == .6
    assert totals["redemptions"] == 3 and totals["gross_amount"] == 160
    assert totals["estimated_savings"] == 40 and totals["savings_redemptions"] == 1
    assert sum(d["claims"] for d in report["trend"]) == totals["claims"]
    first_week, second_week = report["weekly_trend"]
    assert (first_week["date"], first_week["to"], first_week["claims"]) == (
        "2026-10-31", "2026-11-01", 1)
    assert first_week["estimated_savings"] is None
    assert (second_week["date"], second_week["to"], second_week["claims"]) == (
        "2026-11-02", "2026-11-08", 4)
    assert second_week["estimated_savings"] == 40
    assert [(r["branch_id"], r["redemptions"], r["net_amount"]) for r in report["branches"]] == [
        (busy_id, 2, 149), (quiet_id, 0, 0), (None, 1, 0),
    ]
    assert "Other merchant branch" not in response.text
    assert report["top_offers"][1]["offer_name"] == "Dinner offer"
    assert report["top_offers"][1]["estimated_savings"] == 40
    assert client.get(path, headers=headers["other"]).status_code == 403

    overall = client.get("/api/v3/merchant/dashboard", params={"days": 9},
                         headers=headers["staff"]).json()
    for key in ("totals", "trend", "weekly_trend", "top_offers", "diagnostics"):
        assert overall[key] == report[key]


def test_zero_compute_operating_diagnostics_covers_conversion_repeat_and_rating(weekly, monkeypatch):
    from app.models_engagement import StampCampaign
    from app.models_line_b import Review, ShopRating
    from app.routers import merchant_stats

    class FixedDatetime(datetime):
        @classmethod
        def now(cls, tz=None):
            return cls.fromisoformat("2026-11-08T23:45:00+00:00")

    monkeypatch.setattr(merchant_stats, "datetime", FixedDatetime)
    monkeypatch.setattr(mf, "datetime", FixedDatetime)
    client, headers, (a, _), sessions = weekly

    with sessions.begin() as db:
        # Shop A already has multiple valid redemptions by buyer (< 2026-11-09),
        # so buyer qualifies as a repeat customer. Add a 3D ShopRating + 1 unreplied Review + StampCampaign.
        red = (
            db.query(m.Redemption)
            .filter_by(shop_id=a, scanned_at=datetime.fromisoformat("2026-11-04T09:00:00"))
            .one()
        )
        db.add(ShopRating(
            shop_id=a,
            overall=4.33,
            taste=4.8,
            ambience=4.2,
            service=4.0,
            review_count=3,
        ))
        db.add(Review(
            user_id=db.get(m.WalletItem, red.wallet_item_id).user_id,
            shop_id=a,
            redemption_id=red.id,
            wallet_item_id=red.wallet_item_id,
            taste=5,
            ambience=4,
            service=4,
            overall=4.33,
            content="出品好食但午市掃碼稍慢",
            status="visible",
            reply_text="",
        ))
        db.add(StampCampaign(
            shop_id=a,
            title="Shop A 印花卡",
            rule_text="滿 $80 獲 1 印花",
            target_stamps=5,
            reward_title="減 $25",
            valid_to=datetime(2026, 12, 31),
            status="active",
        ))

    resp = client.get(f"/api/v3/merchant/shops/{a}/dashboard", params={"days": 7}, headers=headers["owner"])
    assert resp.status_code == 200, resp.text
    diag = resp.json()["diagnostics"]
    assert diag["engine"] == "rule_v1_zero_compute"
    assert isinstance(diag["health_score"], int) and 0 <= diag["health_score"] <= 100
    assert diag["dimensions"]["conversion"]["rate"] == 0.5
    assert diag["dimensions"]["repeat"]["unique_customers"] == 1
    assert diag["dimensions"]["repeat"]["repeat_customers"] == 1
    assert diag["dimensions"]["repeat"]["rate"] == 1.0
    assert diag["dimensions"]["repeat"]["has_stamp_card"] is True
    assert diag["dimensions"]["rating"]["overall"] == 4.33
    assert diag["dimensions"]["rating"]["weakest_dimension"] == "service"
    assert diag["dimensions"]["rating"]["unreplied_reviews"] == 1
    codes = {s["code"] for s in diag["suggestions"]}
    assert "improve_rating_and_replies" in codes
    assert "PRIVATE_COUPON" not in resp.text or all(
        "PRIVATE_COUPON" not in (s.get("detail_zh", "") + s.get("title_zh", ""))
        for s in diag["suggestions"]
    )
