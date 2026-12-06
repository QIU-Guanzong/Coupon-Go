from sqlalchemy import event

from app import models
from tests.test_points_exchange import make_reward, make_shop, make_user, sqlite_api  # noqa: F401


def test_home_batches_coupon_metadata_and_preserves_branch_and_distance(sqlite_api):
    client, sessions, (vendor_id, shop_id, _, _) = sqlite_api
    with sessions.begin() as db:
        shop = db.get(models.Shop, shop_id)
        db.get(models.User, vendor_id).name = "First merchant"
        area = models.Area(name="Central")
        db.add(area)
        db.flush()
        shop.area_id = area.id
        shop.latitude, shop.longitude = 22.28, 114.16
        branches = [models.Branch(shop_id=shop_id, name=name) for name in ("A", "B")]
        db.add_all(branches)
        db.flush()
        coupon = make_reward(db, shop, is_points_exchange=False, is_limited_time=True)
        coupon_id = coupon.id
        db.add_all([models.CouponBranch(coupon_id=coupon_id, branch_id=b.id) for b in reversed(branches)])
        expected_branches = [
            dict(
                id=b.id,
                branch_id=b.id,
                shop_id=shop_id,
                name=b.name,
                branch_name=b.name,
                address="",
                phone="",
                latitude=None,
                longitude=None,
            )
            for b in branches
        ]

    selects = []

    def record(conn, cursor, statement, params, context, executemany):
        if statement.lstrip().upper().startswith("SELECT"):
            selects.append(statement)

    engine = sessions.kw["bind"]
    event.listen(engine, "before_cursor_execute", record)
    try:
        first = client.get("/api/v3/home")
        assert first.status_code == 200, first.text
        assert first.json()["limited_time_coupons"][0]["distance_km"] is None
        query_count = len(selects)

        with sessions.begin() as db:
            for index in range(12):
                vendor = make_user(db, f"vendor-{index}", role="vendor")
                shop = make_shop(db, vendor, name=f"Shop {index}")
                make_reward(db, shop, is_points_exchange=False, is_limited_time=True)
        selects.clear()
        expanded = client.get("/api/v3/home", params={"lat": 22.28, "lng": 114.16})
        assert expanded.status_code == 200, expanded.text
        assert len(selects) == query_count
        feed = expanded.json()
        rows = {row["id"]: row for row in feed["limited_time_coupons"]}
        assert len(rows) == 13
        row = rows[coupon_id]
        assert row["vendor_name"] == "First merchant"
        assert row["area_name"] == "Central"
        assert row["distance_km"] == 0
        assert row["branch_ids"] == [b["id"] for b in expected_branches]
        assert row["branches"] == expected_branches
        assert row in feed["recommended"]
    finally:
        event.remove(engine, "before_cursor_execute", record)
