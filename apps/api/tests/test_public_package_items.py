"""Tests for generic public package sharing endpoint (V31)."""
from datetime import timedelta

from app.models_packages import Package
from app.timeutil import utcnow
from tests.test_packages import TestingSession, _create_package, client  # noqa: F401


def test_public_package_active_sold_out_expired_and_privacy(client):
    pkg = _create_package(client, name="公開分享海膽套餐", price=288, original=388)
    pid = pkg["id"]

    res = client.get(f"/api/v3/public-packages/{pid}")
    assert res.status_code == 200, res.text
    assert res.headers.get("Cache-Control") == "no-store"
    body = res.json()["package"]
    assert body["id"] == pid
    assert body["name"] == "公開分享海膽套餐"
    assert body["package_price"] == 288.0
    assert body["status"] == "active"
    assert "vendor_id" not in body
    assert "user_id" not in body

    # Sold out remains viewable with status=sold_out
    with TestingSession() as db:
        row = db.get(Package, pid)
        row.stock_left = 0
        db.commit()
    sold = client.get(f"/api/v3/public-packages/{pid}")
    assert sold.status_code == 200
    assert sold.json()["package"]["status"] == "sold_out"
    assert sold.json()["package"]["stock_left"] == 0

    # Expired remains viewable with status=expired
    with TestingSession() as db:
        row = db.get(Package, pid)
        row.stock_left = 5
        row.valid_to = utcnow() - timedelta(days=1)
        row.valid_from = utcnow() - timedelta(days=10)
        db.commit()
    exp = client.get(f"/api/v3/public-packages/{pid}")
    assert exp.status_code == 200
    assert exp.json()["package"]["status"] == "expired"

    # Draft / paused / unlisted / out-of-range return 404
    for hidden_status in ("draft", "paused", "unlisted", "pending_review"):
        with TestingSession() as db:
            row = db.get(Package, pid)
            row.status = hidden_status
            row.valid_to = utcnow() + timedelta(days=10)
            db.commit()
        assert client.get(f"/api/v3/public-packages/{pid}").status_code == 404

    for bad_id in (0, -5, 2_147_483_648):
        assert client.get(f"/api/v3/public-packages/{bad_id}").status_code == 404
