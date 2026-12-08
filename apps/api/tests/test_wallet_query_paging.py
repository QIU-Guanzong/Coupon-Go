from datetime import timedelta

from app import models
from app.timeutil import utcnow
from tests.test_points_exchange import auth, make_reward, sqlite_api  # noqa: F401


def test_expiry_pages_sort_all_candidates_and_only_expire_owned_unused(sqlite_api):
    client, sessions, (_, shop_id, owner, other) = sqlite_api
    now = utcnow()
    with sessions.begin() as db:
        shop = db.get(models.Shop, shop_id)
        active = make_reward(db, shop, valid_to=now + timedelta(days=3))
        future = make_reward(db, shop, valid_from=now + timedelta(hours=1),
                             valid_to=now + timedelta(days=1))
        expired = make_reward(db, shop, valid_to=now)
        owned_ids = []
        def issue(user, coupon, status=1):
            item = models.WalletItem(user_id=user, coupon_id=coupon.id, status=status,
                                     code="123456", qr_expires_at=now)
            db.add(item)
            db.flush()
            return item.id
        waiting = issue(owner, future)
        for _ in range(21):
            owned_ids.append(issue(owner, active))
        cleared = issue(owner, expired)
        used = issue(owner, expired, 2)
        untouched = issue(other, expired)
    url = "/api/v3/get-favorite-coupons-list"
    def page(number):
        response = client.get(url, headers=auth(owner), params={"page": number, "status": 1})
        assert response.status_code == 200, response.text
        return response.json()
    first, last = page(1), page(2)
    assert first["total"] == 22 and first["expiring_count"] == 21 and first["total_pages"] == 2
    assert [w["id"] for w in first["items"] + last["items"]] == owned_ids + [waiting]
    assert last["items"][-1]["presentation_state"] == "not_started"
    with sessions() as db:
        row = db.get(models.WalletItem, cleared)
        assert (row.status, row.code, row.qr_expires_at) == (3, "", None)
        assert db.get(models.WalletItem, used).status == 2
        assert db.get(models.WalletItem, untouched).status == 1
        assert db.get(models.WalletItem, untouched).code == "123456"


def test_wallet_select_count_does_not_grow_for_gift_eligible_rows(sqlite_api):
    from sqlalchemy import event
    client, sessions, (_, shop_id, owner, _) = sqlite_api
    with sessions.begin() as db:
        coupon = make_reward(db, db.get(models.Shop, shop_id), is_points_exchange=False)
        db.add_all([models.WalletItem(user_id=owner, coupon_id=coupon.id) for _ in range(50)])
        engine = db.get_bind()
    def query_count(size):
        statements = []
        def capture(conn, cursor, statement, *args):
            if statement.lstrip().upper().startswith("SELECT"):
                statements.append(statement)
        event.listen(engine, "before_cursor_execute", capture)
        try:
            data = client.get("/api/v3/get-favorite-coupons-list", headers=auth(owner),
                              params={"status": 1, "page_size": size}).json()
            assert len(data["items"]) == size and all(w["gift_eligible"] for w in data["items"])
            return len(statements)
        finally:
            event.remove(engine, "before_cursor_execute", capture)
    assert query_count(1) == query_count(50)


def test_wallet_distinguishes_refund_and_inconsistent_purchase_states(sqlite_api):
    client, sessions, (_, shop_id, owner, other) = sqlite_api
    with sessions.begin() as db:
        coupon = make_reward(db, db.get(models.Shop, shop_id))
        expected = {}
        for holder, refund, state in [(owner, "requested", "refund_pending"),
                                      (owner, "refunded", "refunded"),
                                      (other, "none", "needs_review")]:
            order = models.Order(user_id=holder, amount=100, order_type="coupon",
                                 coupon_id=coupon.id, refund_status=refund)
            db.add(order)
            db.flush()
            item = models.WalletItem(user_id=owner, coupon_id=coupon.id, source="purchase",
                                     order_id=order.id)
            db.add(item)
            db.flush()
            expected[item.id] = state
    rows = client.get("/api/v3/get-favorite-coupons-list", params={"status": 1},
                      headers=auth(owner)).json()["items"]
    assert {r["id"]: r["presentation_state"] for r in rows} == expected
    mismatch, = [r for r in rows if r["presentation_state"] == "needs_review"]
    from app.serializers import wallet_out
    with sessions() as db:
        single = wallet_out(db, db.get(models.WalletItem, mismatch["id"]))
    for dto in (single, mismatch):
        assert dto["order_id"] is None and dto["order_paid_amount"] is None and dto["order_quantity"] is None
        assert dto["order_wallet_quantity_status"] == "needs_review"


def test_expiry_preserves_redemption_committed_after_wallet_read(sqlite_api):
    from app.routers.coupons import _refresh_expiry, expire_ordinary_wallet_items

    _, sessions, (_, shop_id, owner, _) = sqlite_api
    now = utcnow()
    with sessions.begin() as db:
        coupon = make_reward(db, db.get(models.Shop, shop_id), valid_to=now)
        item = models.WalletItem(user_id=owner, coupon_id=coupon.id, status=1)
        db.add(item)
        db.flush()
        item_id = item.id
    with sessions() as reader:
        stale = reader.get(models.WalletItem, item_id)
        assert stale.status == 1 and stale.coupon.valid_to <= now
        with sessions.begin() as cashier:
            cashier.get(models.WalletItem, item_id).status = 2
        _refresh_expiry(reader, stale)
        assert stale.status == 2
        expire_ordinary_wallet_items(reader, owner, now)
        assert reader.get(models.WalletItem, item_id).status == 2
