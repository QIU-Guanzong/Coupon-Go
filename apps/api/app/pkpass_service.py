"""Apple Wallet (.pkpass) PassKit v1 builder & RFC 5545 calendar reminder (.ics).

Security note:
- Never embeds the short-lived 6-digit redemption code (`item.code`) inside a
  static pass barcode; the pass barcode links safely to `coupongo://wallet/item/<id>`
  so users open the live rotating防偽 code at the counter.
- `.pkpass` archive downloads require Pass Type ID + WWDR signing certs; if
  certificates are absent, unsigned previews are only allowed for inspection
  (`allow_unsigned=True`) and the HTTP `/pkpass` endpoint returns 503.
"""
from __future__ import annotations

import hashlib
import io
import json
import os
import shutil
import struct
import subprocess
import tempfile
import zipfile
import zlib
from datetime import datetime, timedelta, timezone
from pathlib import Path

from sqlalchemy.orm import Session

from . import config, models

_MAX_PASS_LOCATIONS = 10
_LOGO_CANDIDATE = Path(__file__).resolve().parents[2] / "mobile" / "assets" / "images" / "logo.png"


def _solid_png(width: int, height: int, rgb: tuple[int, int, int]) -> bytes:
    """Generate a minimal valid RGB PNG without external image libraries."""
    raw = b"".join(b"\x00" + bytes(rgb) * width for _ in range(height))

    def _chunk(tag: bytes, payload: bytes) -> bytes:
        crc = zlib.crc32(tag + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _chunk(b"IHDR", ihdr)
        + _chunk(b"IDAT", zlib.compress(raw, level=9))
        + _chunk(b"IEND", b"")
    )


def _icon_bytes() -> bytes:
    try:
        if _LOGO_CANDIDATE.is_file():
            return _LOGO_CANDIDATE.read_bytes()
    except OSError:
        pass
    # Cinnabar red (#C82832) square fallback icon.
    return _solid_png(58, 58, (200, 40, 50))


def _openssl_executable() -> str | None:
    found = shutil.which("openssl")
    if found:
        return found
    fallback = Path("/usr/bin/openssl")
    return str(fallback) if fallback.is_file() else None


def pkpass_signing_ready() -> tuple[bool, list[str]]:
    missing: list[str] = []
    if not (config.PKPASS_PASS_TYPE_ID or "").strip():
        missing.append("PKPASS_PASS_TYPE_ID")
    if not (config.PKPASS_TEAM_ID or "").strip():
        missing.append("PKPASS_TEAM_ID")
    for env_name, raw_path in (
        ("PKPASS_CERT_PATH", config.PKPASS_CERT_PATH),
        ("PKPASS_KEY_PATH", config.PKPASS_KEY_PATH),
        ("PKPASS_WWDR_CERT_PATH", config.PKPASS_WWDR_CERT_PATH),
    ):
        path = (raw_path or "").strip()
        if not path or not Path(path).is_file():
            missing.append(env_name)
    if _openssl_executable() is None:
        missing.append("OPENSSL_BIN")
    return (len(missing) == 0, missing)


def applicable_branches(db: Session, coupon: models.Coupon, shop: models.Shop | None) -> list[models.Branch]:
    if shop is None:
        return []
    mapped_ids = [
        row[0]
        for row in db.query(models.CouponBranch.branch_id)
        .filter(models.CouponBranch.coupon_id == coupon.id)
        .all()
    ]
    query = db.query(models.Branch).filter(models.Branch.shop_id == shop.id)
    if mapped_ids:
        query = query.filter(models.Branch.id.in_(mapped_ids))
    return query.order_by(models.Branch.id).all()


def _utc_iso(dt: datetime | None) -> str | None:
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    else:
        dt = dt.astimezone(timezone.utc)
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def _hkt_date_str(dt: datetime | None) -> str:
    if dt is None:
        return "—"
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    hkt = dt.astimezone(timezone(timedelta(hours=8)))
    return hkt.strftime("%Y-%m-%d")


def build_pass_payload(
    db: Session,
    item: models.WalletItem,
    coupon: models.Coupon,
    shop: models.Shop | None,
) -> dict:
    shop_name = shop.name if shop is not None else "Coupon!Go 合作商戶"
    branches = applicable_branches(db, coupon, shop)
    locations: list[dict] = []
    for branch in branches:
        if branch.latitude is None or branch.longitude is None:
            continue
        locations.append(
            {
                "latitude": float(branch.latitude),
                "longitude": float(branch.longitude),
                "relevantText": f"附近可用：{shop_name} · {coupon.coupon_name}",
            }
        )
        if len(locations) >= _MAX_PASS_LOCATIONS:
            break
    if not locations and shop is not None and shop.latitude is not None and shop.longitude is not None:
        locations.append(
            {
                "latitude": float(shop.latitude),
                "longitude": float(shop.longitude),
                "relevantText": f"附近可用：{shop_name} · {coupon.coupon_name}",
            }
        )

    barcode_message = f"coupongo://wallet/item/{item.id}"
    valid_to_iso = _utc_iso(coupon.valid_to)
    valid_to_hkt = _hkt_date_str(coupon.valid_to)
    terms = (coupon.additional_terms or coupon.description or "到店請點開 Coupon!Go 出示動態防偽核銷碼。").strip()
    back_fields = [
        {
            "key": "redeem_hint",
            "label": "核銷說明",
            "value": "為保障帳戶安全，此票根不包含 15 分鐘動態核銷碼。到店結帳前請點開 Coupon!Go App 出示動態 QR 碼或六位驗證碼。",
        },
        {
            "key": "terms",
            "label": "使用條款",
            "value": terms,
        },
    ]
    if branches:
        branch_lines = [
            f"{b.name} — {b.address}" if b.address else b.name for b in branches[:10]
        ]
        back_fields.append(
            {
                "key": "branches",
                "label": "適用分店",
                "value": "\n".join(branch_lines),
            }
        )

    pass_type = (config.PKPASS_PASS_TYPE_ID or "").strip() or "pass.hk.coupongo.voucher"
    team_id = (config.PKPASS_TEAM_ID or "").strip() or "COUPONGOHK"
    payload: dict = {
        "formatVersion": 1,
        "passTypeIdentifier": pass_type,
        "teamIdentifier": team_id,
        "serialNumber": f"cg-wallet-{item.id}",
        "organizationName": (config.PKPASS_ORG_NAME or "Coupon!Go HK").strip(),
        "logoText": (config.PKPASS_ORG_NAME or "Coupon!Go").strip(),
        "description": coupon.coupon_name,
        "backgroundColor": "rgb(200, 40, 50)",
        "foregroundColor": "rgb(250, 247, 242)",
        "labelColor": "rgb(246, 227, 180)",
        "voided": item.status != 1,
        "barcode": {
            "format": "PKBarcodeFormatQR",
            "message": barcode_message,
            "messageEncoding": "iso-8859-1",
            "altText": f"Coupon!Go #{item.id}",
        },
        "barcodes": [
            {
                "format": "PKBarcodeFormatQR",
                "message": barcode_message,
                "messageEncoding": "iso-8859-1",
                "altText": f"Coupon!Go #{item.id}",
            }
        ],
        "locations": locations,
        "coupon": {
            "primaryFields": [
                {"key": "offer", "label": "COUPON!GO 優惠", "value": coupon.coupon_name}
            ],
            "secondaryFields": [
                {"key": "shop", "label": "商戶", "value": shop_name},
                {"key": "expiry", "label": "有效期至", "value": valid_to_hkt},
            ],
            "auxiliaryFields": [
                {
                    "key": "branches_count",
                    "label": "適用分店",
                    "value": f"{len(branches)} 間" if branches else "全店適用",
                },
                {
                    "key": "kind",
                    "label": "禮遇類型",
                    "value": "套餐券" if coupon.kind == "package" else "優惠券",
                },
            ],
            "backFields": back_fields,
        },
    }
    if valid_to_iso is not None:
        payload["expirationDate"] = valid_to_iso
    return payload


def build_pkpass_bytes(
    db: Session,
    item: models.WalletItem,
    coupon: models.Coupon,
    shop: models.Shop | None,
    *,
    allow_unsigned: bool = False,
) -> tuple[bytes, bool]:
    """Return `(pkpass_zip_bytes, signed)`."""
    ready, _missing = pkpass_signing_ready()
    if not ready and not allow_unsigned:
        raise ValueError("pkpass_signing_not_configured")

    payload = build_pass_payload(db, item, coupon, shop)
    pass_bytes = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    icon = _icon_bytes()
    files: dict[str, bytes] = {
        "pass.json": pass_bytes,
        "icon.png": icon,
        "icon@2x.png": icon,
        "icon@3x.png": icon,
    }
    manifest = {name: hashlib.sha1(data).hexdigest() for name, data in files.items()}
    manifest_bytes = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode("utf-8")
    files["manifest.json"] = manifest_bytes

    signed = False
    if ready:
        openssl_bin = _openssl_executable()
        if openssl_bin is None:
            raise ValueError("pkpass_openssl_missing")
        with tempfile.TemporaryDirectory() as tmp:
            manifest_path = Path(tmp) / "manifest.json"
            sig_path = Path(tmp) / "signature"
            manifest_path.write_bytes(manifest_bytes)
            cmd = [
                openssl_bin,
                "smime",
                "-binary",
                "-sign",
                "-certfile",
                config.PKPASS_WWDR_CERT_PATH.strip(),
                "-signer",
                config.PKPASS_CERT_PATH.strip(),
                "-inkey",
                config.PKPASS_KEY_PATH.strip(),
                "-in",
                str(manifest_path),
                "-out",
                str(sig_path),
                "-outform",
                "DER",
            ]
            env = os.environ.copy()
            if (config.PKPASS_KEY_PASSWORD or ""):
                cmd.extend(["-passin", "env:PKPASS_PASS"])
                env["PKPASS_PASS"] = config.PKPASS_KEY_PASSWORD
            subprocess.run(cmd, check=True, env=env, capture_output=True, timeout=15)
            files["signature"] = sig_path.read_bytes()
            signed = True

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, mode="w", compression=zipfile.ZIP_DEFLATED) as zf:
        for name, data in files.items():
            zf.writestr(name, data)
    return buf.getvalue(), signed


def _ics_escape(value: str) -> str:
    return (
        value.replace("\\", "\\\\")
        .replace("\r\n", "\\n")
        .replace("\n", "\\n")
        .replace(",", "\\,")
        .replace(";", "\\;")
    )


def build_calendar_ics(
    item: models.WalletItem,
    coupon: models.Coupon,
    shop: models.Shop | None,
    branches: list[models.Branch],
) -> str:
    """Build an RFC 5545 VCALENDAR reminder for 12:00-13:00 HKT on expiry day."""
    now_utc = datetime.now(timezone.utc)
    valid_to = coupon.valid_to
    if valid_to is None:
        valid_to = now_utc + timedelta(days=7)
    elif valid_to.tzinfo is None:
        valid_to = valid_to.replace(tzinfo=timezone.utc)
    else:
        valid_to = valid_to.astimezone(timezone.utc)

    hkt_expiry = valid_to.astimezone(timezone(timedelta(hours=8)))
    event_start_hkt = hkt_expiry.replace(hour=12, minute=0, second=0, microsecond=0)
    event_start_utc = event_start_hkt.astimezone(timezone.utc)
    event_end_utc = event_start_utc + timedelta(hours=1)

    shop_name = shop.name if shop is not None else "Coupon!Go 合作商戶"
    location = ""
    for branch in branches:
        if branch.address:
            location = f"{shop_name} {branch.name} — {branch.address}"
            break
    if not location and shop is not None and shop.address:
        location = f"{shop_name} — {shop.address}"
    elif not location:
        location = shop_name

    summary = f"[到期提醒] {shop_name} — {coupon.coupon_name}"
    description = (
        f"您的 Coupon!Go 優惠「{coupon.coupon_name}」將於 "
        f"{hkt_expiry.strftime('%Y-%m-%d %H:%M')} (HKT) 到期。\n"
        f"到店結帳前請打開 Coupon!Go App 出示動態防偽核銷碼。"
    )
    lines = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//Coupon!Go HK//Wallet Reminder//ZH",
        "CALSCALE:GREGORIAN",
        "METHOD:PUBLISH",
        "BEGIN:VEVENT",
        f"UID:coupongo-wallet-{item.id}@coupongo.hk",
        f"DTSTAMP:{now_utc.strftime('%Y%m%dT%H%M%SZ')}",
        f"DTSTART:{event_start_utc.strftime('%Y%m%dT%H%M%SZ')}",
        f"DTEND:{event_end_utc.strftime('%Y%m%dT%H%M%SZ')}",
        f"SUMMARY:{_ics_escape(summary)}",
        f"DESCRIPTION:{_ics_escape(description)}",
        f"LOCATION:{_ics_escape(location)}",
        "BEGIN:VALARM",
        "TRIGGER:-PT24H",
        "ACTION:DISPLAY",
        f"DESCRIPTION:{_ics_escape(summary)}",
        "END:VALARM",
        "END:VEVENT",
        "END:VCALENDAR",
        "",
    ]
    return "\r\n".join(lines)
