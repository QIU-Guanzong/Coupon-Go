"""RFC 9110 conditional ETag / 304 Not Modified helper for public metadata endpoints."""
from __future__ import annotations

import hashlib
import json
from typing import Any

from fastapi import Request, Response
from fastapi.responses import JSONResponse


def compute_etag(payload: Any) -> str:
    """Deterministic strong ETag formatted as '\"cg-<20hex>\"'."""
    canonical = json.dumps(
        payload,
        ensure_ascii=False,
        sort_keys=True,
        separators=(",", ":"),
        default=str,
    ).encode("utf-8")
    digest = hashlib.sha256(canonical).hexdigest()[:20]
    return f'"cg-{digest}"'


def _strip_weak_prefix(tag: str) -> str:
    t = tag.strip()
    if len(t) >= 2 and t[0] in ("W", "w") and t[1] == "/":
        return t[2:].strip()
    return t


def etag_matches(if_none_match: str | None, current_etag: str) -> bool:
    """RFC 9110 Section 13.1.2 weak comparison for GET/HEAD If-None-Match."""
    if not if_none_match:
        return False
    current = _strip_weak_prefix(current_etag)
    for raw in if_none_match.split(","):
        candidate = raw.strip()
        if not candidate:
            continue
        if candidate == "*":
            return True
        if _strip_weak_prefix(candidate) == current:
            return True
    return False


def json_with_etag(
    request: Request | None,
    payload: Any,
    *,
    max_age: int = 60,
) -> Any:
    """Return raw payload for direct Python callers (e.g. public_api.py),
    304 Not Modified when If-None-Match matches, or 200 JSONResponse with ETag."""
    if not isinstance(request, Request):
        return payload
    etag = compute_etag(payload)
    headers = {
        "ETag": etag,
        "Cache-Control": f"public, max-age={max_age}",
    }
    if etag_matches(request.headers.get("if-none-match"), etag):
        return Response(status_code=304, headers=headers)
    return JSONResponse(content=payload, status_code=200, headers=headers)
