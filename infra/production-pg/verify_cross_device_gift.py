"""Cross-device gift hand-off verifier using two independent HTTP sessions.

Supports any running multi-user environment (e.g. shared PostgreSQL QA at
http://127.0.0.1:18762 or production staging). Device A claims a giftable free
coupon and mints a 24h transfer token; Device B previews and accepts it on a
separate client session, confirming wallet ownership moves cleanly.
"""
import argparse
import os
import secrets
import sys
from contextlib import ExitStack
from uuid import uuid4

import httpx


def _req(client: httpx.Client, method: str, path: str, expected: int = 200, **kw):
    res = client.request(method, f"/api/v3{path}", **kw)
    if res.status_code != expected:
        body = res.text[:240]
        raise RuntimeError(f"{method} {path} -> HTTP {res.status_code}: {body}")
    return res.json()


def _register_and_login(client: httpx.Client, email: str, name: str) -> None:
    password = secrets.token_urlsafe(18)
    reg = _req(
        client,
        "POST",
        "/new-register",
        expected=200,
        json={"email": email, "password": password, "name": name},
    )
    token = reg.get("access_token")
    if not token:
        otp_res = client.get("/api/v3/_dev/otp", params={"email": email})
        if otp_res.status_code == 200:
            code = otp_res.json().get("code")
            if code:
                otp_verify = _req(
                    client,
                    "POST",
                    "/new-verify-otp",
                    json={"email": email, "code": code, "purpose": "register"},
                )
                token = otp_verify.get("access_token")
        if not token:
            login = _req(client, "POST", "/login", json={"email": email, "password": password})
            token = login["access_token"]
    client.headers["Authorization"] = f"Bearer {token}"


def _login_existing(client: httpx.Client, email: str, password: str) -> None:
    login = _req(client, "POST", "/login", json={"email": email, "password": password})
    client.headers["Authorization"] = f"Bearer {login['access_token']}"


def _find_giftable_coupon(client: httpx.Client, coupon_id: int | None) -> int:
    if coupon_id is not None:
        return coupon_id
    rows = _req(client, "GET", "/get-classification-coupons").get("coupons", [])
    for c in rows:
        if (
            c.get("kind", "coupon") == "coupon"
            and (c.get("remaining") or 0) > 0
            and (c.get("sale_price") or 0) <= 0
            and not c.get("is_points_exchange")
        ):
            return int(c["id"])
    raise RuntimeError("No free giftable coupon with remaining stock found.")


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify cross-device wallet gift flow.")
    parser.add_argument("--base-url", default="http://127.0.0.1:18762")
    parser.add_argument("--coupon-id", type=int, default=None)
    parser.add_argument("--sender-email", default="")
    parser.add_argument("--sender-password", default="")
    parser.add_argument("--recipient-email", default="")
    parser.add_argument("--recipient-password", default="")
    args = parser.parse_args()

    run_id = uuid4().hex[:8]
    with ExitStack() as stack:
        dev_a = stack.enter_context(httpx.Client(base_url=args.base_url, timeout=15))
        dev_b = stack.enter_context(httpx.Client(base_url=args.base_url, timeout=15))

        if args.sender_email and args.sender_password:
            _login_existing(dev_a, args.sender_email, args.sender_password)
        else:
            _register_and_login(dev_a, f"gift-a-{run_id}@example.com", "Device A Sender")

        if args.recipient_email and args.recipient_password:
            _login_existing(dev_b, args.recipient_email, args.recipient_password)
        else:
            _register_and_login(dev_b, f"gift-b-{run_id}@example.com", "Device B Recipient")

        cid = _find_giftable_coupon(dev_a, args.coupon_id)
        claimed = _req(dev_a, "POST", "/new-favorite-coupon", params={"coupon_id": cid})
        sender_item_id = int(claimed["wallet_item_id"])

        gift = _req(dev_a, "POST", f"/wallet/items/{sender_item_id}/gift")
        token = gift["token"]

        preview = _req(dev_b, "POST", "/wallet/gifts/preview", json={"token": token})
        assert preview.get("coupon_name") and preview.get("shop_name"), (
            f"Unexpected preview payload: {preview}"
        )

        accepted = _req(dev_b, "POST", "/wallet/gifts/accept", json={"token": token})
        recipient_item_id = int(accepted["wallet_item_id"])

        wallet_b = _req(dev_b, "GET", "/get-favorite-coupons-list", params={"status": 1})["items"]
        hit_b = next((w for w in wallet_b if int(w["id"]) == recipient_item_id), None)
        assert hit_b is not None, "Accepted gift missing from Device B wallet"
        assert hit_b.get("source") == "gift", f"Unexpected source: {hit_b.get('source')}"

        wallet_a = _req(dev_a, "GET", "/get-favorite-coupons-list", params={"status": 1})["items"]
        assert all(int(w["id"]) != sender_item_id for w in wallet_a), (
            "Transferred item still active in Device A wallet"
        )

        print(
            f"CROSS_DEVICE_GIFT_OK base_url={args.base_url} coupon_id={cid} "
            f"sender_item={sender_item_id} recipient_item={recipient_item_id}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
