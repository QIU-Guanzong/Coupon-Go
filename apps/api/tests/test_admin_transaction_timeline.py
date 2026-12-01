"""Regression tests for GET /api/v3/admin/transactions/timeline (11-30 plan Task 5)."""
import os
from datetime import datetime, timedelta, timezone
from decimal import Decimal

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

os.environ["COUPON_GO_ENV"] = "dev"
os.environ["SEED_ON_STARTUP"] = "0"

from app import models, security  # noqa: E402
from app.database import Base, get_db  # noqa: E402
from app.main import app  # noqa: E402
from app.models_packages import Order, Package, Payment, Refund  # noqa: E402


@pytest.fixture()
def timeline_client(tmp_path):
    db_path = tmp_path / "timeline.db"
    engine = create_engine(
        f"sqlite:///{db_path}", connect_args={"check_same_thread": False}
    )
    Base.metadata.create_all(bind=engine)
    SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

    def _override_db():
        db = SessionLocal()
        try:
            yield db
        finally:
            db.close()

    prev = app.dependency_overrides.get(get_db)
    app.dependency_overrides[get_db] = _override_db
    try:
        with TestClient(app) as client:
            yield client, SessionLocal
    finally:
        if prev is None:
            app.dependency_overrides.pop(get_db, None)
        else:
            app.dependency_overrides[get_db] = prev
        engine.dispose()


def _mk_user(db, email: str, role: str) -> models.User:
    u = models.User(
        email=email,
        password_hash=security.hash_password("TimelinePass123!"),
        name=role,
        role=role,
        is_active=True,
    )
    db.add(u)
    db.flush()
    return u


def _hdr(user: models.User) -> dict:
    tok = security.create_access_token(
        str(user.id), user.role, token_version=int(user.token_version or 1)
    )
    return {"Authorization": f"Bearer {tok}"}


def test_admin_transaction_timeline_lookup_and_permissions(timeline_client):
    client, SessionLocal = timeline_client
    db = SessionLocal()
    try:
        cust = _mk_user(db, "cust-tl@example.com", "customer")
        vendor = _mk_user(db, "vendor-tl@example.com", "vendor")
        support = _mk_user(db, "support-tl@example.com", "support")
        finance = _mk_user(db, "finance-tl@example.com", "finance")

        shop = models.Shop(
            vendor_id=vendor.id, name="灣仔茶室", name_en="Wan Chai Tea",
            is_approved=True,
        )
        db.add(shop)
        db.flush()
        now = datetime.now(timezone.utc).replace(tzinfo=None)
        coupon = models.Coupon(
            shop_id=shop.id, vendor_id=vendor.id, coupon_name="雙人午市餐",
            kind="package", status="active", remaining=10,
            valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=30),
        )
        db.add(coupon)
        db.flush()
        pkg = Package(
            shop_id=shop.id, name="雙人午市套餐",
            original_price=Decimal("260.00"), package_price=Decimal("198.00"),
            stock_total=10, stock_left=9, status="active",
            valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=30),
        )
        db.add(pkg)
        db.flush()
        order = Order(
            user_id=cust.id, order_type="package", package_id=pkg.id,
            quantity=1, amount=Decimal("198.00"), paid_amount=Decimal("198.00"),
            payment_method="card", payment_status="paid", refund_status="refunded",
        )
        db.add(order)
        db.flush()
        pay = Payment(
            order_id=order.id, gateway="stripe", gateway_ref="pi_test_tl_001",
            method="card", amount=Decimal("198.00"), status="succeeded",
        )
        wi = models.WalletItem(
            user_id=cust.id, coupon_id=coupon.id, order_id=order.id,
            source="purchase", status=2,
        )
        db.add_all([pay, wi])
        db.flush()
        red = models.Redemption(
            wallet_item_id=wi.id, coupon_id=coupon.id, shop_id=shop.id,
            scanned_by_vendor_id=vendor.id,
        )
        ref = Refund(
            order_id=order.id, user_id=cust.id, amount=Decimal("198.00"),
            reason="customer_requested", status="refunded",
            gateway_ref="re_test_tl_001",
        )
        db.add_all([red, ref])
        db.commit()

        ids = (order.id, wi.id, red.id)
        hdrs = (_hdr(cust), _hdr(vendor), _hdr(support), _hdr(finance))
    finally:
        db.close()

    order_id, wi_id, red_id = ids
    cust_h, vendor_h, support_h, finance_h = hdrs

    # Customer & vendor are forbidden
    assert client.get(f"/api/v3/admin/transactions/timeline?order_id={order_id}", headers=cust_h).status_code == 403
    assert client.get(f"/api/v3/admin/transactions/timeline?order_id={order_id}", headers=vendor_h).status_code == 403
    # Missing query parameter -> 400
    assert client.get("/api/v3/admin/transactions/timeline", headers=support_h).status_code == 400

    # Support can look up by gateway_ref; Finance can look up by redemption_id
    r_sup = client.get("/api/v3/admin/transactions/timeline?gateway_ref=pi_test_tl_001", headers=support_h)
    assert r_sup.status_code == 200
    data = r_sup.json()
    assert data["summary"]["order_id"] == order_id
    assert data["summary"]["voucher_ids"] == [wi_id]
    assert data["summary"]["redemption_ids"] == [red_id]
    event_types = {e["type"] for e in data["events"]}
    assert {"order.created", "payment.attempt", "voucher.issued", "voucher.redeemed", "order.refund"} <= event_types

    r_fin = client.get(f"/api/v3/admin/transactions/timeline?redemption_id={red_id}", headers=finance_h)
    assert r_fin.status_code == 200
    assert r_fin.json()["summary"]["order_id"] == order_id
