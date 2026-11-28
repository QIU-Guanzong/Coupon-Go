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


def test_nearby_ranks_actual_branches_and_filters_their_available_offers(sqlite_api):
    client, sessions, (vendor_id, shop_id, _, _) = sqlite_api
    now = utcnow()
    with sessions.begin() as db:
        shop = db.get(models.Shop, shop_id)
        # The merchant pin is outside the radius. Three of its branches
        # are nearby, and one nearby branch has no available offer.
        shop.latitude, shop.longitude = 22.6, 114.2
        center = models.Branch(shop_id=shop.id, name="Nearest", latitude=22.281, longitude=114.16)
        coupon_branch = models.Branch(shop_id=shop.id, name="Coupon", latitude=22.285, longitude=114.16)
        package_branch = models.Branch(shop_id=shop.id, name="Package", latitude=22.29, longitude=114.16)
        far = models.Branch(shop_id=shop.id, name="Far", latitude=22.5, longitude=114.16)
        fallback = test_points_exchange.make_shop(db, db.get(models.User, vendor_id), name="Fallback")
        fallback.latitude, fallback.longitude = 22.295, 114.16
        db.add_all([center, coupon_branch, package_branch, far])
        db.flush()
        package = models.Package(shop_id=shop.id, name="Set meal", original_price=120,
                                 package_price=80, status="active", stock_total=5, stock_left=5,
                                 valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=1))
        db.add(package)
        db.add(models.Package(shop_id=shop.id, name="Legacy listing without a voucher",
                              original_price=55, package_price=50, status="active",
                              stock_total=1, stock_left=1, valid_from=package.valid_from,
                              valid_to=package.valid_to))
        db.flush()
        make = test_points_exchange.make_reward
        coupon = make(db, shop, is_points_exchange=False)
        sold = make(db, shop, remaining=0, is_points_exchange=False)
        old = make(db, shop, kind="package", package_id=package.id, is_package_template=False)
        current = make(db, shop, kind="package", package_id=package.id, is_package_template=True)
        db.add_all([
            models.CouponBranch(coupon_id=coupon.id, branch_id=coupon_branch.id),
            models.CouponBranch(coupon_id=sold.id, branch_id=center.id),
            models.CouponBranch(coupon_id=old.id, branch_id=center.id),
            models.CouponBranch(coupon_id=current.id, branch_id=package_branch.id),
        ])
        center_id, coupon_branch_id, package_branch_id = center.id, coupon_branch.id, package_branch.id
        coupon_id, package_id = coupon.id, package.id

    path = "/api/v3/nearby-shops"
    params = {"lat": 22.28, "lng": 114.16, "radius_km": 2, "by_branch": "true"}
    result = client.get(path, params=params)
    assert result.status_code == 200, result.text
    rows = result.json()["shops"]
    assert [row["branch"]["branch_id"] for row in rows[:3]] == [
        center_id, coupon_branch_id, package_branch_id]
    assert rows[0]["distance_km"] == 0.11
    assert rows[0]["branch_count"] == 4
    assert rows[3]["shop_name"] == "Fallback" and "branch" not in rows[3]
    assert [(row["has_coupons"], row["has_packages"]) for row in rows] == [
        (False, False), (True, False), (False, True), (False, False)]
    filtered = client.get(path, params={**params, "offers_only": "true"})
    assert filtered.status_code == 200, filtered.text
    assert [row["branch"]["branch_id"] for row in filtered.json()["shops"]] == [
        coupon_branch_id, package_branch_id]

    for bid, coupons, packages in [(center_id, [], []), (coupon_branch_id, [coupon_id], []),
                                   (package_branch_id, [], [package_id])]:
        result = client.get("/api/v3/branch-details", params={"branch_id": bid})
        assert result.status_code == 200, result.text
        assert [row["id"] for row in result.json()["coupons"]] == coupons
        assert [row["id"] for row in result.json()["packages"]] == packages
