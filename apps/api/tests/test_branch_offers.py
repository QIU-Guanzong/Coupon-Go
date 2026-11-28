from datetime import timedelta

from app import models
from app.timeutil import utcnow
from tests import test_points_exchange

sqlite_api = test_points_exchange.sqlite_api


def test_branch_details_list_only_applicable_public_coupons(sqlite_api):
    client, sessions, (vendor_id, shop_id, _, _) = sqlite_api
    now = utcnow()
    with sessions.begin() as db:
        shop = db.get(models.Shop, shop_id)
        vendor = db.get(models.User, vendor_id)
        other_shop = test_points_exchange.make_shop(db, vendor, name="Other shop")
        hidden_shop = test_points_exchange.make_shop(db, vendor, approved=False)
        central = models.Branch(shop_id=shop.id, name="Central")
        kowloon = models.Branch(shop_id=shop.id, name="Kowloon")
        hidden = models.Branch(shop_id=hidden_shop.id, name="Unpublished")
        db.add_all([central, kowloon, hidden])
        db.flush()

        def coupon(name, owner=shop, **overrides):
            values = {"is_points_exchange": False, **overrides}
            return test_points_exchange.make_reward(db, owner, coupon_name=name, **values).id

        everywhere = coupon("All branches")
        central_only = coupon("Central only", refund_policy="non_refundable",
                              usage_rules='{"time_slots":["12:00–14:30"]}')
        kowloon_only = coupon("Kowloon only")
        coupon("Other shop offer", owner=other_shop)
        coupon("Unpublished shop offer", owner=hidden_shop)
        coupon("Points reward", is_points_exchange=True)
        coupon("Package voucher", kind="package")
        coupon("Expired offer", valid_to=now - timedelta(minutes=1))
        coupon("Future offer", valid_from=now + timedelta(minutes=1))
        coupon("Paused offer", status="paused")
        db.add_all([
            models.CouponBranch(coupon_id=central_only, branch_id=central.id),
            models.CouponBranch(coupon_id=kowloon_only, branch_id=kowloon.id),
        ])
        central_id, kowloon_id, hidden_id = central.id, kowloon.id, hidden.id

    path = "/api/v3/branch-details"
    for branch_id, name, expected in (
        (central_id, "Central", {everywhere, central_only}),
        (kowloon_id, "Kowloon", {everywhere, kowloon_only}),
        (hidden_id, "Unpublished", set()),
    ):
        response = client.get(path, params={"branch_id": branch_id})
        assert response.status_code == 200, response.text
        data = response.json()
        assert data["branch_name"] == name
        assert {row["id"] for row in data["coupons"]} == expected

    assert client.get(path, params={"branch_id": 99999}).status_code == 404

    shared = client.get(f"/api/v3/public-coupons/{central_only}").json()["coupon"]
    assert shared["branches"] == [{"name": "Central"}]
    assert shared["time_slots"] == ["12:00–14:30"]
    assert shared["refund_policy"] == "non_refundable"


def test_region_filter_uses_child_areas_and_rejects_unrecognized_ones(sqlite_api):
    client, sessions, (_, shop_id, _, _) = sqlite_api
    with sessions.begin() as db:
        region = models.Area(name="九龍")
        db.add(region)
        db.flush()
        district = models.Area(name="旺角", parent_id=region.id)
        db.add(district)
        db.flush()
        shop = db.get(models.Shop, shop_id)
        shop.area_id = district.id
        offer = test_points_exchange.make_reward(
            db, shop, coupon_name="旺角優惠", is_points_exchange=False)
        offer_id = offer.id

    path = "/api/v3/get-classification-coupons"
    rows = client.get(path, params={"area": "九龍"}).json()["coupons"]
    assert [(row["id"], row["area_name"]) for row in rows] == [(offer_id, "旺角")]
    assert client.get(path, params={"area": "不存在"}).json()["coupons"] == []
