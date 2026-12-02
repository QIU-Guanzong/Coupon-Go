from datetime import timedelta

from app import models
from app.timeutil import utcnow
from tests.test_points_exchange import auth, make_reward, sqlite_api  # noqa: F401


def test_coupon_details_support_owner_only_direct_redemption(sqlite_api):
    client, sessions, (vendor, shop, owner, other) = sqlite_api
    with sessions.begin() as db:
        coupon_id = make_reward(
            db, db.get(models.Shop, shop), is_points_exchange=False,
            per_user_limit=2, total=2, remaining=2,
        ).id
    params = {"coupon_id": coupon_id}
    owner_headers = auth(owner)
    vendor_headers = auth(vendor, "vendor")

    def details(headers=None):
        response = client.get("/api/v3/coupon-details-new", params=params, headers=headers)
        assert response.status_code == 200, response.text
        assert response.headers["cache-control"] == "no-store"
        return response.json()

    def claim():
        response = client.post("/api/v3/new-favorite-coupon", params=params, headers=owner_headers)
        assert response.status_code == 200, response.text
        payload = response.json()
        summary = payload["wallet_item"]
        assert summary["id"] == payload["wallet_item_id"]
        assert summary["coupon_id"] == coupon_id
        assert summary["status"] == 1
        assert {"code", "qr_expires_at"}.isdisjoint(summary)
        return summary

    first = claim()
    latest = claim()
    with sessions.begin() as db:
        db.get(models.Coupon, coupon_id).status = "sold_out"
    owned = details(owner_headers)
    assert owned["coupon"]["remaining"] == 0
    assert owned["is_claimed"] is True
    assert owned["presentable_wallet_item"] == latest
    for headers in (None, auth(other), vendor_headers):
        unowned = details(headers)
        assert unowned["is_claimed"] is False
        assert unowned["presentable_wallet_item"] is None
    unavailable = client.post("/api/v3/new-favorite-coupon", params=params, headers=auth(other))
    assert unavailable.status_code == 400
    assert unavailable.json()["code"] == "coupon_sold_out"

    issue_url = "/api/v3/store-scaned-qr-values"
    issue_params = {"wallet_item_id": latest["id"]}
    assert client.post(issue_url, params=issue_params, headers=auth(other)).status_code == 404
    issued = client.post(issue_url, params=issue_params, headers=owner_headers)
    assert issued.status_code == 200, issued.text
    assert details(owner_headers)["presentable_wallet_item"] == latest
    code = issued.json()["code"]

    prepared = client.post("/api/v3/new-scan-coupon/prepare", json={"code": code},
                           headers=vendor_headers)
    assert prepared.status_code == 200, prepared.text
    prepare = prepared.json()
    assert prepare["can_redeem"] is True
    assert prepare["wallet_item_id"] == latest["id"]
    used = client.post("/api/v3/new-scan-coupon", json={
        "code": code, "prepare_token": prepare["prepare_token"],
        "idempotency_key": "direct-present-redemption",
    }, headers=vendor_headers)
    assert used.status_code == 200, used.text
    assert details(owner_headers)["presentable_wallet_item"] == first

    with sessions.begin() as db:
        db.get(models.Coupon, coupon_id).status = "active"
    gift = client.post(f"/api/v3/wallet/items/{first['id']}/gift", headers=owner_headers)
    assert gift.status_code == 200, gift.text
    accepted = client.post("/api/v3/wallet/gifts/accept",
                           json={"token": gift.json()["token"]}, headers=auth(other))
    assert accepted.status_code == 200, accepted.text
    assert details(owner_headers)["presentable_wallet_item"] is None
    received = details(auth(other))["presentable_wallet_item"]
    assert received["id"] == accepted.json()["wallet_item_id"]

    with sessions.begin() as db:
        db.get(models.Coupon, coupon_id).valid_to = utcnow() - timedelta(seconds=1)
    expired = details(auth(other))
    assert expired["is_claimed"] is True
    assert expired["presentable_wallet_item"] is None
