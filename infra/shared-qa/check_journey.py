"""Run the simulated buyer, cashier and finance journey over three HTTP sessions."""
import argparse
from contextlib import ExitStack
from datetime import datetime, timezone
from decimal import Decimal
import os
from uuid import uuid4

import httpx

from seed_accounts import ACCOUNTS


def request(client, method, path, expected=200, **options):
    response = client.request(method, f"/api/v3{path}", **options)
    if response.status_code != expected:
        payload = response.json() if response.headers.get("content-type", "").startswith("application/json") else {}
        detail = payload.get("detail") or payload.get("code") or "unexpected response"
        raise RuntimeError(f"{method} {path}: HTTP {response.status_code}, {detail}")
    return response.json()


def sign_in(client, account):
    email, role = ACCOUNTS[account]
    login = request(client, "POST", "/login",
                    json={"email": email, "password": os.environ[f"QA_{account}_PASSWORD"]})
    assert login["role"] == role and not login.get("consent_required")
    client.headers["Authorization"] = f"Bearer {login['access_token']}"
    return login["user_id"]


def amount(value):
    return Decimal(str(value)).quantize(Decimal("0.01"))


def check(base_url, package_id):
    with ExitStack() as sessions:
        buyer, cashier, finance = [sessions.enter_context(
            httpx.Client(base_url=base_url, timeout=15, trust_env=False)) for _ in range(3)]
        assert request(buyer, "GET", "/payment-options")["mode"] == "demo"
        actors = {sign_in(buyer, "CUSTOMER"), sign_in(cashier, "CASHIER"),
                  sign_in(finance, "FINANCE")}
        assert len(actors) == 3

        def package():
            return request(buyer, "GET", "/package-details",
                           params={"package_id": package_id})["package"]

        offer = package()
        stock = offer["stock_left"]
        points = request(buyer, "GET", "/points")["balance"]
        run = uuid4().hex
        order = request(buyer, "POST", f"/packages/{package_id}/purchase",
                        json={"quantity": 1, "payment_method": "card", "client_ref": run})["order"]
        order_id = order["id"]
        order_path = f"/orders/{order_id}"
        paid = request(buyer, "POST", f"{order_path}/demo-payment")["order"]
        assert paid["payment_status"] == "paid" and package()["stock_left"] == stock - 1
        gross = amount(paid["paid_amount"])
        assert gross == amount(offer["package_price"])
        assert request(finance, "GET", f"/admin{order_path}")["order"]["id"] == order_id
        request(buyer, "GET", f"/admin{order_path}", expected=403)

        item_id = paid["wallet_item_id"]
        qr = request(buyer, "POST", "/store-scaned-qr-values",
                     params={"wallet_item_id": item_id})["code"]
        prepared = request(cashier, "POST", "/new-scan-coupon/prepare", json={"code": qr})
        assert prepared["can_redeem"] and prepared["wallet_item_id"] == item_id
        scan_body = {"code": qr, "prepare_token": prepared["prepare_token"], "idempotency_key": run}
        scan = request(cashier, "POST", "/new-scan-coupon", json=scan_body)
        redemption_id = scan["redemption_id"]
        replay = request(cashier, "POST", "/new-scan-coupon", json=scan_body)
        assert replay["duplicate"] and replay["redemption_id"] == redemption_id
        assert request(buyer, "GET", order_path)["order"]["wallet_status"] == 2
        assert request(buyer, "GET", "/points")["balance"] > points

        def cashback():
            transactions = request(buyer, "GET", "/cashback/transactions")["transactions"]
            return [row for row in transactions if row["redemption_id"] == redemption_id]

        earned, = cashback()
        assert earned["status"] == "pending" and amount(earned["earned_amount"]) > 0
        shop_id = scan["shop_id"]
        # Settlement currently uses UTC month boundaries, as does scan-time posting.
        period = datetime.fromisoformat(scan["scanned_at"]).astimezone(timezone.utc).strftime("%Y-%m")
        settlements = request(finance, "GET", "/admin/settlements",
                              params={"shop_id": shop_id, "page_size": 100})["settlements"]
        statement = next((row for row in settlements if row["period"] == period), None)
        if statement is None:
            statement = request(finance, "POST", "/admin/settlements/generate", expected=201,
                                json={"shop_id": shop_id, "period": period})["settlement"]
        statement_id = statement["id"]
        request(cashier, "GET", f"/admin/settlements/{statement_id}", expected=403)

        def settlement():
            return request(finance, "GET", f"/admin/settlements/{statement_id}")["settlement"]

        before = settlement()
        line, = [row for row in before["items"] if row["redemption_id"] == redemption_id]
        commission = amount(line["commission"])
        assert amount(line["amount"]) == gross and commission > 0 and line["reversal"] is None
        revoke_path = f"/redemptions/{redemption_id}/revoke"
        request(cashier, "POST", revoke_path)
        request(cashier, "POST", revoke_path, params={"acknowledge_existing": "true"})
        assert request(buyer, "GET", order_path)["order"]["wallet_status"] == 1
        assert request(buyer, "GET", "/points")["balance"] == points
        voided, = cashback()
        assert voided["status"] == "void" and voided["id"] == earned["id"]

        refund = request(buyer, "POST", f"{order_path}/refund", json={})["refund"]
        assert refund["status"] == "refunded" and package()["stock_left"] == stock
        refunded = request(buyer, "GET", order_path)["order"]
        assert refunded["wallet_status"] == 3 and refunded["refund_status"] == "refunded"
        assert request(finance, "GET", f"/admin{order_path}")["order"]["refund_status"] == "refunded"
        after = settlement()
        line, = [row for row in after["items"] if row["redemption_id"] == redemption_id]
        assert amount(line["reversal"]["amount"]) == -gross
        assert amount(line["reversal"]["commission"]) == -commission
        assert amount(before["gross_amount"]) - amount(after["gross_amount"]) == gross
        assert amount(before["commission"]) - amount(after["commission"]) == commission
        assert amount(before["net_amount"]) - amount(after["net_amount"]) == gross - commission
        assert before["redemption_count"] - after["redemption_count"] == 1
        print(f"order={order_id} voucher={item_id} redemption={redemption_id} settlement={statement_id} "
              f"gross={gross} commission={commission} merchant_net={gross - commission} "
              f"refund=confirmed stock={stock} points={points} cashback=void")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=18762, help="localhost or the local SSH forwarding port")
    parser.add_argument("--package-id", type=int, default=1)
    arguments = parser.parse_args()
    check(f"http://127.0.0.1:{arguments.port}", arguments.package_id)
