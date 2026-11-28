"""Reconcile one paid package voucher through checkout, redemption and reversal."""

from datetime import datetime, timedelta, timezone

from app import config, merchant_finance, models, timeutil
from app.models_line_f import ShopMember
from tests.test_points_exchange import auth, make_user, sqlite_api  # noqa: F401


def test_branch_package_redemption_reconciles_and_reverses(sqlite_api, monkeypatch):
    client, sessions, (owner, shop_id, buyer, _) = sqlite_api
    sunday = datetime(2026, 11, 8, 23, 55, tzinfo=timezone.utc)

    class SaleClock(datetime):
        @classmethod
        def now(cls, tz=None):
            return sunday.astimezone(tz) if tz else sunday.replace(tzinfo=None)

    monkeypatch.setattr(timeutil, "datetime", SaleClock)
    monkeypatch.setattr(merchant_finance, "datetime", SaleClock)
    # View the completed UTC week while the operational clock is still in the revoke window.
    monkeypatch.setattr(merchant_finance, "_now", lambda: sunday + timedelta(minutes=5))
    monkeypatch.setattr(config, "APP_ENV", "dev")
    monkeypatch.setattr(config, "STRIPE_SECRET_KEY", "")
    monkeypatch.setattr(config, "STRIPE_CONNECT_ENABLED_RAW", "1")
    monkeypatch.setattr(config, "PACKAGE_REVIEW_REQUIRED", False)

    with sessions.begin() as db:
        cashier = make_user(db, "cashier", role="merchant-admin")
        coworker = make_user(db, "coworker", role="merchant-admin")
        central = models.Branch(shop_id=shop_id, name="Central")
        kowloon = models.Branch(shop_id=shop_id, name="Kowloon")
        db.add_all([central, kowloon])
        db.add_all(ShopMember(shop_id=shop_id, user_id=user.id, role="cashier", status="active")
                   for user in (cashier, coworker))
        db.flush()
        branch_id, other_branch_id = central.id, kowloon.id
        cashier_headers, coworker_headers = (auth(user.id, user.role) for user in (cashier, coworker))

    merchant_headers, buyer_headers = auth(owner, "vendor"), auth(buyer)
    base = "/api/v3"
    shop_path = f"/merchant/shops/{shop_id}"

    def api(method, path, headers, *, status=200, **kwargs):
        response = client.request(method, base + path, headers=headers, **kwargs)
        assert response.status_code == status, response.text
        return response.json()

    created = api("POST", "/packages", merchant_headers, status=201, json={
        "shop_id": shop_id, "name": "Dinner for two",
        "original_price": 180, "package_price": 123.45, "stock_total": 1,
        "valid_from": (sunday - timedelta(days=1)).isoformat(),
        "valid_to": (sunday + timedelta(days=7)).isoformat(),
    })
    package_id, coupon_id = created["package"]["id"], created["coupon_id"]
    assignment = api("POST", "/assign-branches", merchant_headers, json={
        "coupon_id": coupon_id, "branch_ids": [branch_id],
    })
    assert assignment["assigned_branch_ids"] == [branch_id]
    assert [p["id"] for p in api("GET", "/branch-details", buyer_headers,
                                 params={"branch_id": branch_id})["packages"]] == [package_id]
    assert api("GET", "/branch-details", buyer_headers,
               params={"branch_id": other_branch_id})["packages"] == []

    purchase = api("POST", f"/packages/{package_id}/purchase", buyer_headers,
                   json={"payment_method": "card", "quantity": 1})
    order = purchase["order"]
    assert order["payment_status"] == "pending"
    assert order["wallet_item_ids"] == []

    order_path = f"/orders/{order['id']}"
    api("POST", f"{order_path}/demo-payment", buyer_headers)
    paid = api("GET", order_path, buyer_headers)["order"]
    assert paid["payment_status"] == "paid"
    assert paid["paid_amount"] == 123.45
    wallet_id = paid["wallet_item_id"]
    assert type(wallet_id) is int and paid["wallet_item_ids"] == [wallet_id]
    assert paid["wallet_status"] == 1 and paid["voucher_redeemed"] is False

    present_path = "/store-scaned-qr-values"
    present_params = {"wallet_item_id": wallet_id}
    presented = api("POST", present_path, buyer_headers, params=present_params)
    assert presented["wallet_item_id"] == wallet_id
    code = presented["code"]

    scan_path = "/new-scan-coupon"
    prepare_path = f"{scan_path}/prepare"
    choose_branch = api("POST", prepare_path, cashier_headers, json={"code": code})
    assert choose_branch["branch_selection_required"] is True
    assert choose_branch["can_redeem"] is False
    assert [b["id"] for b in choose_branch["allowed_branches"]] == [branch_id]
    wrong_branch = api("POST", prepare_path, cashier_headers,
                       json={"code": code, "branch_id": other_branch_id})
    assert wrong_branch["can_redeem"] is False and wrong_branch["prepare_token"] is None
    prepared = api("POST", prepare_path, cashier_headers,
                   json={"code": code, "branch_id": branch_id})
    assert prepared["can_redeem"] is True
    assert prepared["wallet_item_id"] == wallet_id and prepared["package_quantity"] == 1

    confirmation = {
        "code": code, "branch_id": branch_id, "prepare_token": prepared["prepare_token"],
        "idempotency_key": "paid-package-branch-redemption",
    }
    confirmed = api("POST", scan_path, cashier_headers, json=confirmation)
    redemption_id = confirmed["redemption_id"]
    assert confirmed["duplicate"] is False
    duplicate = api("POST", scan_path, cashier_headers, json=confirmation)
    assert duplicate["duplicate"] is True
    assert duplicate["redemption_id"] == redemption_id

    status_path = f"/wallet/items/{wallet_id}/status"
    receipt_params = {"redemption_id": redemption_id}
    receipt = api("GET", status_path, buyer_headers)
    assert receipt["redemption_id"] == redemption_id and receipt["status"] == 2
    assert receipt["revoked"] is False and receipt["has_code"] is False
    assert api("GET", order_path, buyer_headers)["order"]["voucher_redeemed"] is True

    gross, fee, net = 123.45, 12.34, 111.11

    def assert_reconciled(*, revoked):
        count = 0 if revoked else 1
        state = "reversed" if revoked else "pending"
        ledger = api("GET", "/merchant/connect/ledger", merchant_headers, params={"shop_id": shop_id})
        assert ledger["total"] == 1
        entry, = ledger["entries"]
        assert entry["redemption_id"] == redemption_id and entry["kind"] == "transfer"
        assert entry["status"] == state
        assert (entry["gross_amount"], entry["commission"], entry["net_amount"]) == (gross, fee, net)

        entries = api("GET", f"{shop_path}/balance/entries", merchant_headers)
        line, = entries["entries"]
        assert line["redemption_id"] == redemption_id and line["coupon_id"] == coupon_id
        assert line["state"] == state and line["reversed"] is revoked
        assert (line["basis_amount"], line["commission"], line["net_amount"]) == (gross, fee, net)

        dashboard = api("GET", f"{shop_path}/dashboard", merchant_headers, params={"days": 7})
        branch_totals = {
            row["branch_id"]: (row["redemptions"], row["gross_amount"], row["net_amount"])
            for row in dashboard["branches"]
        }
        assert branch_totals == {
            branch_id: (count, gross * count, net * count),
            other_branch_id: (0, 0, 0),
        }
        weekly = api("GET", f"{shop_path}/weekly-report", merchant_headers)
        assert weekly["current"]["period"] == {"from": "2026-11-02", "to": "2026-11-08", "days": 7}
        totals = weekly["current"]["totals"]
        assert totals == dashboard["totals"]
        assert totals["claims"] == 1
        assert totals["redemptions"] == totals["redeemed_claims"] == totals["redeemed_orders"] == count
        assert (totals["gross_amount"], totals["commission"], totals["net_amount"]) == (
            gross * count, fee * count, net * count,
        )
        balance = api("GET", f"{shop_path}/balance", merchant_headers)
        assert balance["balance_complete"] is True
        assert balance["pending_settlement"] == totals["net_amount"]
        assert balance["withdrawable"] == balance["reserved"] == balance["withdrawn"] == 0
        return entry["id"]

    ledger_id = assert_reconciled(revoked=False)
    revoke_path = f"/redemptions/{redemption_id}/revoke"
    denied = api("POST", revoke_path, coworker_headers, status=403)
    assert denied["code"] == "forbidden"
    reversed_sale = api("POST", revoke_path, cashier_headers,
                        params={"acknowledge_existing": True})
    assert reversed_sale["redemption_id"] == redemption_id and reversed_sale["wallet_status"] == 1

    restored = api("GET", status_path, buyer_headers, params=receipt_params)
    assert restored["redemption_id"] == redemption_id and restored["status"] == 1
    assert restored["revoked"] is True and restored["has_code"] is False
    restored_order = api("GET", order_path, buyer_headers)["order"]
    assert restored_order["payment_status"] == "paid" and restored_order["refund_status"] == "none"
    assert restored_order["wallet_item_id"] == wallet_id and restored_order["voucher_redeemed"] is False
    assert assert_reconciled(revoked=True) == ledger_id
    assert api("POST", prepare_path, cashier_headers, json={"code": code})["can_redeem"] is False
    assert api("POST", present_path, buyer_headers, params=present_params)["wallet_item_id"] == wallet_id
