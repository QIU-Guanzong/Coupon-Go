"""Tests for Q Point Mall & Stamp Cards (Stage 2 engagement)."""
import os
from datetime import datetime, timedelta, timezone

os.environ["COUPON_GO_ENV"] = "dev"
os.environ["SEED_ON_STARTUP"] = "0"

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, inspect
from sqlalchemy.orm import sessionmaker

from app import config, models, security  # noqa: E402
from app.database import Base, get_db  # noqa: E402
from app.deps import add_points  # noqa: E402
from app.main import app  # noqa: E402
from app.seed import seed  # noqa: E402
from app.seed_hk_showcase import seed_hk_showcase  # noqa: E402
from app.seed_showcase import seed_showcase  # noqa: E402


@pytest.fixture()
def client_and_db(tmp_path):
    db_path = tmp_path / "engagement.db"
    engine = create_engine(
        f"sqlite:///{db_path}", connect_args={"check_same_thread": False}
    )
    Base.metadata.create_all(bind=engine)
    SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

    with SessionLocal() as db:
        seed(db)
        seed_showcase(db)
        seed_hk_showcase(db)
        cust = db.query(models.User).filter_by(email="demo@coupon-go.example").one()
        add_points(db, cust.id, 1500, "test_grant")
        db.commit()
        cust_id = cust.id

    def _override_db():
        db = SessionLocal()
        try:
            yield db
        finally:
            db.close()

    prev = app.dependency_overrides.get(get_db)
    app.dependency_overrides[get_db] = _override_db
    try:
        tok = security.create_access_token(str(cust_id), "customer")
        headers = {"Authorization": f"Bearer {tok}"}
        with TestClient(app) as client:
            yield client, headers, SessionLocal
    finally:
        if prev is None:
            app.dependency_overrides.pop(get_db, None)
        else:
            app.dependency_overrides[get_db] = prev
        engine.dispose()


def test_qpoint_mall_browse_search_and_atomic_redeem(client_and_db):
    client, headers, _ = client_and_db

    # Anonymous browse works with null balance
    anon = client.get("/api/v3/points/mall")
    assert anon.status_code == 200
    assert anon.json()["balance"] is None
    assert len(anon.json()["items"]) >= 6

    # Filter & search
    food = client.get("/api/v3/points/mall?category=food&q=奶茶", headers=headers)
    assert food.status_code == 200
    assert food.json()["balance"] >= 1500
    tea_item = food.json()["items"][0]
    assert tea_item["points_cost"] == 1200

    # Reserve the final unit, then retry against the depleted stock.
    from app.models_engagement import MallItem
    with client_and_db[2].begin() as db:
        db.get(MallItem, tea_item["id"]).stock_left = 1
    # Redeem affordable item -> balance & stock decrement, order created
    res = client.post(f"/api/v3/points/mall/{tea_item['id']}/redeem", headers=headers)
    assert res.status_code == 200
    body = res.json()
    assert body["order"]["points_spent"] == 1200
    assert body["order"]["redemption_code"].startswith("QP-")

    retry = client.post(f"/api/v3/points/mall/{tea_item['id']}/redeem", headers=headers)
    assert retry.status_code == 400 and "已換罄" in retry.text
    assert client.get("/api/v3/points/mall", headers=headers).json()["balance"] == body["balance"]

    # Subsequent expensive item fails with insufficient points
    expensive = next(
        i for i in anon.json()["items"] if i["points_cost"] > body["balance"]
    )
    fail = client.post(f"/api/v3/points/mall/{expensive['id']}/redeem", headers=headers)
    assert fail.status_code == 400

    # Orders history lists the redeemed order
    orders = client.get("/api/v3/points/mall/orders", headers=headers)
    assert orders.status_code == 200
    assert len(orders.json()["orders"]) == 1


def test_stamp_cards_earn_and_claim_reward_into_wallet(client_and_db):
    client, headers, _ = client_and_db

    # Anonymous browse shows campaigns
    anon = client.get("/api/v3/stamps/cards")
    assert anon.status_code == 200
    assert len(anon.json()["in_progress"]) >= 3

    # Authenticated user starts at 3/5 on Sakura Sushi card
    listed = client.get("/api/v3/stamps/cards", headers=headers).json()
    card = listed["in_progress"][0]
    cid = card["campaign_id"]
    assert card["target_stamps"] == 5
    assert card["stamps_collected"] == 3

    # Claiming before target fails
    early = client.post(f"/api/v3/stamps/cards/{cid}/claim-reward", headers=headers)
    assert early.status_code == 400

    # Earn 2 more stamps -> completed
    r4 = client.post(f"/api/v3/stamps/cards/{cid}/earn", headers=headers)
    assert r4.status_code == 200 and r4.json()["card"]["stamps_collected"] == 4
    r5 = client.post(f"/api/v3/stamps/cards/{cid}/earn", headers=headers)
    assert r5.status_code == 200 and r5.json()["card"]["status"] == "completed"

    # Detail shows events history
    detail = client.get(f"/api/v3/stamps/cards/{cid}", headers=headers)
    assert detail.status_code == 200
    assert len(detail.json()["events"]) == 5

    # Claim reward -> status=claimed and coupon issued into wallet
    claimed = client.post(f"/api/v3/stamps/cards/{cid}/claim-reward", headers=headers)
    assert claimed.status_code == 200
    assert claimed.json()["card"]["status"] == "claimed"
    assert claimed.json()["wallet_item_id"] is not None

    # Double claim rejected
    again = client.post(f"/api/v3/stamps/cards/{cid}/claim-reward", headers=headers)
    assert again.status_code == 400


def test_alembic_0034_engagement_tables(tmp_path, monkeypatch):
    from alembic import command
    from alembic.config import Config

    api_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    db_file = tmp_path / "mig_0034.db"
    db_url = f"sqlite:///{db_file}"
    monkeypatch.setenv("DATABASE_URL", db_url)
    monkeypatch.setattr(config, "DATABASE_URL", db_url)
    cfg = Config(os.path.join(api_dir, "alembic.ini"))
    cfg.set_main_option("script_location", os.path.join(api_dir, "alembic"))
    cfg.set_main_option("sqlalchemy.url", db_url)

    command.upgrade(cfg, "head")
    eng = create_engine(db_url)
    try:
        tables = set(inspect(eng).get_table_names())
        assert {
            "mall_items",
            "mall_orders",
            "stamp_campaigns",
            "user_stamp_cards",
            "stamp_events",
        } <= tables
    finally:
        eng.dispose()


def test_seed_grants_5869_qpoints_idempotently(tmp_path):
    from app.deps import points_balance
    from app.seed_hk_showcase import seed_engagement_showcase

    db_path = tmp_path / "pts.db"
    engine = create_engine(
        f"sqlite:///{db_path}", connect_args={"check_same_thread": False}
    )
    Base.metadata.create_all(bind=engine)
    SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
    try:
        with SessionLocal() as db:
            seed(db)
            seed_showcase(db)
            seed_hk_showcase(db)
            cust = db.query(models.User).filter_by(email="demo@coupon-go.example").one()
            assert points_balance(db, cust.id) == 5869
            seed_engagement_showcase(db)
            db.commit()
            assert points_balance(db, cust.id) == 5869
    finally:
        engine.dispose()


def test_batch_serializers_match_single_item_output(client_and_db):
    from app.models_packages import Package
    from app.serializers import coupon_out, coupons_out_batch
    from app.serializers_packages import package_out, packages_out_batch

    _, _, SessionLocal = client_and_db
    with SessionLocal() as db:
        pkgs = db.query(Package).order_by(Package.id).all()
        assert len(pkgs) >= 20
        assert packages_out_batch(db, pkgs) == [package_out(db, p) for p in pkgs]

        coupons = db.query(models.Coupon).order_by(models.Coupon.id).limit(25).all()
        assert len(coupons) >= 10
        assert coupons_out_batch(db, coupons, lat=22.28, lng=114.17) == [
            coupon_out(db, c, lat=22.28, lng=114.17) for c in coupons
        ]


def test_shop_details_includes_packages_and_stamp_card(client_and_db):
    client, headers, _ = client_and_db
    listed = client.get("/api/v3/stamps/cards", headers=headers).json()
    first_card = listed["in_progress"][0]
    shop_id = first_card["shop_id"]

    res = client.get(f"/api/v3/shop-details?shop_id={shop_id}", headers=headers)
    assert res.status_code == 200
    body = res.json()
    assert isinstance(body["packages"], list) and len(body["packages"]) >= 1
    assert body["stamp_card"] is not None
    assert body["stamp_card"]["campaign_id"] == first_card["campaign_id"]
    assert body["stamp_card"]["stamps_collected"] == first_card["stamps_collected"]


def test_seed_mvp_demo_persona_populates_realistic_user_state(client_and_db):
    from app.seed_hk_showcase import seed_mvp_demo_persona

    client, headers, SessionLocal = client_and_db
    with SessionLocal() as db:
        seed_mvp_demo_persona(db)
        db.commit()
        # Second call must be idempotent
        seed_mvp_demo_persona(db)
        db.commit()

    fav_shops = client.get("/api/v3/get-collection-shops", headers=headers).json()["shops"]
    fav_coupons = client.get("/api/v3/favorite-coupon-list", headers=headers).json()["coupons"]
    assert len(fav_shops) == 4
    assert len(fav_coupons) == 4

    unused = client.get("/api/v3/get-favorite-coupons-list?status=1", headers=headers).json()["items"]
    used = client.get("/api/v3/get-favorite-coupons-list?status=2", headers=headers).json()["items"]
    assert len(unused) == 4
    assert len(used) == 3
    assert sum(1 for item in used if not item["reviewed"]) == 1
    assert all(item.get("order_wallet_quantity_status") != "needs_review" for item in unused)

    orders = client.get("/api/v3/orders", headers=headers).json()["orders"]
    assert len(orders) == 4
    assert any(o["refund_status"] == "refunded" for o in orders)

    notifs = client.get("/api/v3/get-notification-list", headers=headers).json()["notifications"]
    assert len(notifs) == 4
    assert sum(1 for n in notifs if not n["is_read"]) == 2

    home_data = client.get("/api/v3/home", headers=headers).json()
    assert home_data["unread_notifications"] == 2

    pts = client.get("/api/v3/points", headers=headers).json()
    assert pts["balance"] == 5869
    mall_orders = client.get("/api/v3/points/mall/orders", headers=headers).json()["orders"]
    assert len(mall_orders) == 1


def test_non_coupon_claim_moves_to_claimed_without_wallet_promise(client_and_db):
    from app.models_engagement import StampCampaign
    client, headers, sessions = client_and_db
    url = "/api/v3/stamps/cards"
    card = client.get(url, headers=headers).json()["in_progress"][0]
    cid = card["campaign_id"]
    with sessions.begin() as db:
        db.get(StampCampaign, cid).reward_coupon_id = None
    for _ in range(card["target_stamps"] - card["stamps_collected"]):
        assert client.post(f"{url}/{cid}/earn", headers=headers).status_code == 200
    assert cid in [r["campaign_id"] for r in client.get(url, headers=headers).json()["completed"]]
    result = client.post(f"{url}/{cid}/claim-reward", headers=headers).json()
    assert result["wallet_item_id"] is None and card["reward_title"] in result["message"]
    assert "Wallet" not in result["message"]
    groups = client.get(url, headers=headers).json()
    assert cid in [r["campaign_id"] for r in groups["claimed"]]
    assert cid not in [r["campaign_id"] for r in groups["completed"]]
