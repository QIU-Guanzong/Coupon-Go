"""Q Wallet, points, records, reviews."""
from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from sqlalchemy import and_, case, func, or_, select
from sqlalchemy.orm import Session, aliased

from .. import config, errors, models, points, points_service, schemas
from ..database import get_db
from ..deps import get_current_user, points_balance, require_role
from ..models_cashback import WithdrawalEvent
from ..serializers import wallets_out_batch
from ..shared import issue_wallet_item
from ..timeutil import utcnow
from .packages import sweep_expired_packages
from .coupons import _refresh_expiry, expire_ordinary_wallet_items

router = APIRouter()

# M10: POINTS_EXCHANGE_COST moved to app.config (single source of truth,
# env-configurable); wallet reads config.POINTS_EXCHANGE_COST below.


@router.get("/get-favorite-coupons-list")
def get_wallet(page: int = Query(1, ge=1),
               page_size: int = Query(20, ge=1, le=100),
               status: int = Query(None),
               sortby: str = Query("expiry"),
               user: models.User = Depends(get_current_user),
               db: Session = Depends(get_db)):
    sweep_expired_packages(db, user_id=user.id)
    now = utcnow()
    expire_ordinary_wallet_items(db, user.id, now)
    w, c, o = models.WalletItem, models.Coupon, models.Order
    sibling = aliased(w)
    sibling_count = select(func.count(sibling.id)).where(
        sibling.order_id == o.id).correlate(o).scalar_subquery()
    mixed_order = select(sibling.id).where(
        sibling.order_id == o.id, or_(sibling.user_id != w.user_id,
        sibling.coupon_id != w.coupon_id, sibling.source != "purchase")
    ).correlate(o, w).exists()
    consistent = and_(o.payment_status == "paid", o.refund_status.in_(("none", "rejected")), o.quantity > 0,
        or_(sibling_count == 1, sibling_count == o.quantity), ~mixed_order,
        or_(and_(o.order_type == "coupon", c.kind != "package", o.package_id.is_(None), o.coupon_id == c.id),
            and_(o.order_type == "package", c.kind == "package", o.coupon_id.is_(None), o.package_id == c.package_id,
                 or_(o.package_coupon_id.is_(None), o.package_coupon_id == c.id))))
    state = case(
        (o.refund_status == "requested", "refund_pending"),
        (o.refund_status == "refunded", "refunded"),
        (w.status == 2, "used"), (w.status == 3, "expired"),
        (or_(w.status != 1, c.id.is_(None), models.Shop.id.is_(None), c.valid_to.is_(None),
             c.valid_from.is_(None), w.refund_hold_previous_status.is_not(None),
             and_(w.order_id.is_not(None), w.source != "purchase"), and_(w.source == "purchase",
             or_(o.id.is_(None), consistent.is_not(True)))), "needs_review"),
        (c.valid_to <= now, "expired"), (c.valid_from > now, "not_started"),
        (or_(c.status.in_(("active", "sold_out")), and_(or_(w.source == "purchase", and_(w.source == "gift", c.kind == "package")),
             c.status.in_(("paused", "scheduled", "pending_review", "draft")))), "ready"),
        else_="needs_review")
    query = (db.query(w, state.label("presentation_state"))
             .outerjoin(c, c.id == w.coupon_id).outerjoin(models.Shop, models.Shop.id == c.shop_id)
             .outerjoin(o, and_(o.id == w.order_id, o.user_id == w.user_id))
             .filter(w.user_id == user.id))
    if status in (1, 2, 3):
        query = query.filter(w.status == status)
    # Start of the HK day 15 days from today (exclusive).
    cutoff = (now + timedelta(hours=8)).replace(hour=0, minute=0, second=0, microsecond=0
               ) + timedelta(days=15, hours=-8)
    total, expiring = query.with_entities(func.count(w.id), func.count(case(
        (and_(state == "ready", c.valid_to < cutoff), 1)))).one()
    ordering = [case((state == "ready", 0), else_=1), c.valid_to.asc().nullslast()] if sortby == "expiry" else [w.claimed_at]
    rows = query.order_by(*ordering, w.id).offset((page - 1) * page_size).limit(page_size).all()
    items = [item for item, _ in rows]
    gifts = {gift.sender_wallet_item_id: gift for gift in db.query(models.CouponGift)
             .filter(models.CouponGift.sender_wallet_item_id.in_([w.id for w in items])).all()} if items else {}
    payload = wallets_out_batch(db, items, gifts)
    for dto, (_, presentation) in zip(payload, rows):
        dto["presentation_state"] = presentation
    return {"current_page": page, "total_pages": max(1, (total + page_size - 1) // page_size),
            "total": total, "expiring_count": expiring, "items": payload}


@router.get("/wallet/revision")
def wallet_revision(user: models.User = Depends(get_current_user), db: Session = Depends(get_db)):
    counts = db.query(func.count(models.Redemption.id), func.count(models.Redemption.revoked_at)).join(
        models.WalletItem, models.WalletItem.id == models.Redemption.wallet_item_id
    ).filter(models.WalletItem.user_id == user.id).one()
    changes = db.query(WithdrawalEvent).filter_by(user_id=user.id).count()
    purchases = db.query(models.WalletItem).filter_by(user_id=user.id, source="purchase")
    refunds = db.query(models.Refund).filter_by(user_id=user.id)
    order_counts = (purchases.count(), purchases.filter_by(status=3).count(),
                    refunds.count(), refunds.filter_by(status="requested").count(),
                    refunds.filter_by(status="rejected").count(),
                    refunds.filter_by(status="refunded").count())
    suffix = ":p" + ":".join(map(str, order_counts)) if any(order_counts) else ""
    sent = db.query(models.CouponGift).join(
        models.WalletItem, models.WalletItem.id == models.CouponGift.sender_wallet_item_id
    ).filter(models.WalletItem.user_id == user.id,
             models.CouponGift.recipient_wallet_item_id.is_not(None)).count()
    received = db.query(models.WalletItem).filter_by(user_id=user.id, source="gift").count()
    gifts = f":g{sent}:{received}" if sent or received else ""
    reviewed = db.query(models.WalletItem).filter_by(user_id=user.id, reviewed=True).count()
    return {"revision": f"{counts[0]}:{counts[1]}" + (f":{changes}" if changes else "") + suffix + gifts + f":r{reviewed}"}


@router.get("/wallet/items/{item_id}/status")
def wallet_item_status(item_id: int, redemption_id: int | None = None, user: models.User = Depends(get_current_user),
                       db: Session = Depends(get_db)):
    item = db.query(models.WalletItem).filter_by(id=item_id, user_id=user.id).first()
    if item is None:
        raise errors.coupon_not_found()
    _refresh_expiry(db, item)
    receipts = db.query(models.Redemption).filter_by(wallet_item_id=item.id)
    receipt = (receipts.filter_by(id=redemption_id).first() if redemption_id is not None
               else receipts.order_by(models.Redemption.id.desc()).first())
    if redemption_id is not None and receipt is None:
        raise errors.redemption_not_found()
    return {"id": item.id, "status": item.status, "reviewed": item.reviewed,
            "has_code": bool(item.code), "redemption_id": receipt.id if receipt else None,
            "revoked": receipt is not None and receipt.revoked_at is not None}


@router.get("/get-user-record-list")
def get_records(user: models.User = Depends(get_current_user),
                db: Session = Depends(get_db)):
    r, c, shop = models.Redemption, models.Coupon, models.Shop
    rows = (db.query(r, c.coupon_name, shop.name)
            .join(models.WalletItem, r.wallet_item_id == models.WalletItem.id)
            .outerjoin(c, and_(c.id == r.coupon_id, c.shop_id == r.shop_id))
            .outerjoin(shop, shop.id == r.shop_id)
            .filter(models.WalletItem.user_id == user.id)
            .order_by(r.scanned_at.desc(), r.id.desc()))
    return {"records": [{"id": row.id, "coupon_name": coupon_name or "", "shop_name": shop_name or "",
                         "scanned_at": row.scanned_at, "revoked_at": row.revoked_at,
                         "revoked": row.revoked_at is not None} for row, coupon_name, shop_name in rows]}


@router.get("/points", response_model=schemas.PointsOut)
def get_points(user: models.User = Depends(get_current_user),
               db: Session = Depends(get_db)):
    txs = (db.query(models.PointTransaction)
           .filter(models.PointTransaction.user_id == user.id)
           .order_by(models.PointTransaction.id.desc()).limit(50).all())
    return {"balance": points_balance(db, user.id),
            "expiring_soon": points_service.expiring_soon_points(db, user.id),
            "expiring_soon_days": config.POINTS_EXPIRE_SOON_DAYS,
            "transactions": [{"id": t.id, "delta": t.delta, "reason": t.reason,
                              "created_at": t.created_at.isoformat(),
                              "ref_id": t.ref_id if t.reason == "exchange" else None,
                              "expires_at": t.expires_at.isoformat() if t.expires_at else None} for t in txs]}


@router.post("/review")
def review(wallet_item_id: int, rating: int = Query(5, ge=1, le=5),
           comment: str = Query(""),
           user: models.User = Depends(get_current_user),
           db: Session = Depends(get_db)):
    item = db.query(models.WalletItem).filter(
        models.WalletItem.id == wallet_item_id,
        models.WalletItem.user_id == user.id).first()
    if item is None:
        raise errors.coupon_not_found()
    if item.status != 2:
        raise errors.review_not_redeemed()
    if item.reviewed:
        raise errors.review_already_done()
    if not db.query(models.WalletItem).filter_by(id=item.id, status=2, reviewed=False).update(
            {"reviewed": True}, synchronize_session=False):
        raise errors.bad_request("優惠券狀態已更新，請返回錢包")
    points.award_review_points(db, user.id, item.id)
    db.commit()
    return {"message": f"評價成功，+{config.POINTS_REVIEW} 分",
            "balance": points_balance(db, user.id)}


# A single predicate serves the customer listing and the atomic stock reservation.
# Ordinary claim/purchase routes keep their existing, separate policies.
def _already_acquired(user_id):
    return (select(models.WalletItem.id)
            .where(models.WalletItem.user_id == user_id,
                   models.WalletItem.coupon_id == models.Coupon.id)
            .correlate(models.Coupon).exists())


def _exchange_eligibility(user_id, now):
    coupon = models.Coupon
    approved_shop = (select(models.Shop.id)
                     .where(models.Shop.id == coupon.shop_id,
                            models.Shop.is_approved.is_(True))
                     .correlate(coupon).exists())
    return (coupon.kind == "coupon", coupon.is_points_exchange.is_(True),
            (coupon.sale_price.is_(None) | (coupon.sale_price == 0)),
            coupon.status == "active", coupon.remaining > 0,
            coupon.valid_from <= now, coupon.valid_to > now,
            approved_shop, ~_already_acquired(user_id))


@router.get("/points/exchange-options")
def get_exchange_options(response: Response,
                         user: models.User = Depends(require_role("customer")),
                         db: Session = Depends(get_db)):
    rows = (db.query(models.Coupon.id, models.Coupon.coupon_name,
                     models.Shop.name.label("shop_name"))
            .join(models.Shop, models.Shop.id == models.Coupon.shop_id)
            .filter(*_exchange_eligibility(user.id, utcnow()))
            .order_by(models.Coupon.id).limit(100))
    response.headers["Cache-Control"] = "no-store"
    return {"cost": config.POINTS_EXCHANGE_COST,
            "coupons": [{"id": cid, "coupon_name": name, "shop_name": shop}
                        for cid, name, shop in rows]}


@router.post("/points/exchange")
def exchange_points(coupon_id: int = Query(..., ge=1, le=2_147_483_647),
                    user: models.User = Depends(require_role("customer")),
                    db: Session = Depends(get_db)):
    coupon = models.Coupon
    cost = config.POINTS_EXCHANGE_COST
    try:
        # Points transfers/refunds/sweeps serialize on the same account lock.
        # Acquire it before touching coupon inventory, even in direct callers.
        user_id = user.id
        balance = points_service.require_spendable_balance(db, user_id)
        if balance < cost:
            raise errors.points_insufficient()
        reserved = (db.query(coupon)
                    .filter(coupon.id == coupon_id,
                            *_exchange_eligibility(user_id, utcnow()))
                    .update({coupon.remaining: coupon.remaining - 1,
                             coupon.downloads: func.coalesce(coupon.downloads, 0) + 1,
                             coupon.status: case((coupon.remaining == 1, "sold_out"),
                                                 else_=coupon.status)},
                            synchronize_session=False))
        if not reserved:
            listing = db.get(coupon, coupon_id)
            if listing is None or not listing.is_points_exchange:
                raise errors.points_coupon_not_found()
            if db.query(models.WalletItem.id).filter_by(
                    user_id=user_id, coupon_id=coupon_id).first():
                raise errors.points_coupon_already_exchanged()
            if listing.sale_price not in (None, 0):
                raise errors.bad_request("付費券請購買，不可用積分兌換")
            raise errors.points_coupon_unavailable()
        item = issue_wallet_item(db, user_id, coupon_id, "exchange")
        points.spend_points(db, user_id, cost, "exchange", coupon_id)
        item_id = item.id
        db.commit()
    except Exception:
        db.rollback()
        raise
    return {"message": "兌換成功，已存入 Q Wallet",
            "balance": balance - cost, "wallet_item_id": item_id}


def _owned_wallet_item_bundle(db: Session, item_id: int, user_id: int):
    item = db.query(models.WalletItem).filter_by(id=item_id, user_id=user_id).first()
    if item is None:
        raise errors.coupon_not_found()
    coupon = db.get(models.Coupon, item.coupon_id)
    if coupon is None:
        raise errors.coupon_not_found()
    shop = db.get(models.Shop, coupon.shop_id)
    return item, coupon, shop


@router.get("/wallet/items/{item_id}/pass-meta")
def wallet_item_pass_meta(
    item_id: int,
    response: Response,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    from .. import pkpass_service

    item, coupon, shop = _owned_wallet_item_bundle(db, item_id, user.id)
    ready, _missing = pkpass_service.pkpass_signing_ready()
    pass_json = pkpass_service.build_pass_payload(db, item, coupon, shop)
    response.headers["Cache-Control"] = "no-store"
    return {
        "wallet_item_id": item.id,
        "pkpass_signed_ready": ready,
        "calendar_ics_ready": True,
        "locations_count": len(pass_json.get("locations", [])),
        "pass_preview": pass_json,
    }


@router.get("/wallet/items/{item_id}/pkpass")
def wallet_item_pkpass(
    item_id: int,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    import subprocess
    from .. import pkpass_service

    item, coupon, shop = _owned_wallet_item_bundle(db, item_id, user.id)
    ready, _missing = pkpass_service.pkpass_signing_ready()
    if not ready:
        raise HTTPException(
            status_code=503,
            detail="Apple Wallet 簽名證書尚未配置，請使用到期日曆提醒",
        )
    try:
        data, _signed = pkpass_service.build_pkpass_bytes(db, item, coupon, shop)
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        raise HTTPException(
            status_code=503,
            detail="Apple Wallet 票證簽名暫時不可用，請使用到期日曆提醒",
        ) from exc
    return Response(
        content=data,
        media_type="application/vnd.apple.pkpass",
        headers={
            "Content-Disposition": f'attachment; filename="coupongo-{item.id}.pkpass"',
            "Cache-Control": "no-store",
        },
    )


@router.get("/wallet/items/{item_id}/calendar.ics")
def wallet_item_calendar_ics(
    item_id: int,
    user: models.User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    from .. import pkpass_service

    item, coupon, shop = _owned_wallet_item_bundle(db, item_id, user.id)
    branches = pkpass_service.applicable_branches(db, coupon, shop)
    ics_text = pkpass_service.build_calendar_ics(item, coupon, shop, branches)
    return Response(
        content=ics_text,
        media_type="text/calendar; charset=utf-8",
        headers={
            "Content-Disposition": f'attachment; filename="coupongo-reminder-{item.id}.ics"',
            "Cache-Control": "no-store",
        },
    )
