"""Admin v1 (F4 v1, report §12: /api/v3/admin/*).

v1 scope (task contract):
- Merchant onboarding review: submit -> approve / reject (reject needs
  a reason; a rejected applicant resubmits as a NEW application).
- Read-only dashboard: merchants / coupons / redemptions / users.
- Single role: admin only. Role splitting (auditor / support, vendor
  staff roles) and write operations (settlements, banners, user/role
  management) are F line (admin v2) — v1 intentionally has no POST/PUT
  on dashboard resources, only the application review decision.
- Every application review is written to admin_audit_logs.

NOT in v1 (do not add here): orders (no orders table until the package
line lands), settlements, banners/CMS, invoice handling, role changes.
"""
import hashlib
import json
import re

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import func, text
from sqlalchemy.orm import Session

from .. import config, models, schemas_line_b
from ..database import get_db
from ..merchant_shop import bind_approved_shop
from ..deps import get_current_user, require_role
from ..models_line_b import AdminAuditLog, MerchantApplication, Review
from ..notify import notify
from ..permissions_line_f import ALL_ROLES
from ..serializers import coupon_out, coupons_out_batch, shop_out, shops_out_batch
from ..shared import audit_log as _log, csv_response, paginate

router = APIRouter()
admin_only = require_role("admin")


from ..timeutil import utcnow as _now


_HK_DISTRICT_KEYWORDS = (
    "中環", "上環", "西環", "堅尼地城", "西營盤", "灣仔", "銅鑼灣", "天后", "北角", "鰂魚涌", "太古", "柴灣", "香港仔",
    "尖沙咀", "佐敦", "油麻地", "旺角", "太子", "深水埗", "長沙灣", "荔枝角", "紅磡", "土瓜灣", "九龍城", "黃大仙", "九龍灣", "觀塘",
    "沙田", "大圍", "馬鞍山", "大埔", "粉嶺", "上水", "荃灣", "葵芳", "青衣", "屯門", "元朗", "天水圍", "將軍澳", "東涌",
)


def _detect_hk_district(address: str, shop_name: str = "") -> str:
    haystack = f"{address or ''} {shop_name or ''}"
    for kw in _HK_DISTRICT_KEYWORDS:
        if kw in haystack:
            return kw
    return ""


def _is_valid_hk_phone(raw: str) -> bool:
    digits = re.sub(r"\D", "", raw or "")
    if digits.startswith("852") and len(digits) == 11:
        digits = digits[3:]
    return bool(re.fullmatch(r"[2-9]\d{7}", digits))


def _file_meta_dict(f) -> dict | None:
    if f is None:
        return None
    return {
        "id": f.id, "original_filename": f.original_filename or "",
        "size_bytes": f.size_bytes or 0, "sha256": f.sha256 or "",
        "created_at": f.created_at.isoformat() if f.created_at else None,
    }


def _file_meta(db: Session, file_id):
    """Metadata for one merchant file id (no URL — downloads need a
    signed link from POST /merchant-files/{id}/download-link)."""
    if not file_id:
        return None
    from ..models_line_b import MerchantFile
    f = db.query(MerchantFile).filter(MerchantFile.id == file_id).first()
    return _file_meta_dict(f)


def _build_application_precheck(
    a: MerchantApplication,
    *,
    docs: dict,
    shop_photo_files: list,
    connect,
    current_contract_id: int | None,
    signed_current_contract: bool,
) -> dict:
    """Zero-compute CTO 2.0 merchant onboarding pre-audit diagnostics."""
    clean_br = re.sub(r"[\s-]", "", a.br_number or "")
    br_present = bool(clean_br)
    br_format_valid = bool(re.fullmatch(r"\d{8}", clean_br)) if br_present else False
    hk_phone_valid = _is_valid_hk_phone(a.phone or "")
    detected_district = _detect_hk_district(a.address or "", a.shop_name or "")
    docs_uploaded_count = sum([
        1 if docs.get("br") is not None else 0,
        1 if docs.get("ci") is not None else 0,
        1 if docs.get("director_id") is not None else 0,
        1 if shop_photo_files else 0,
    ])
    if connect is not None:
        connect_ready = bool(
            connect.charges_enabled and connect.payouts_enabled and connect.transfers_enabled
        )
    elif config.APP_ENV == "dev":
        connect_ready = bool(
            (a.stripe_account_id or "").strip()
            and a.stripe_charges_enabled
            and a.stripe_payouts_enabled
        )
    else:
        connect_ready = False
    contract_ready = bool(current_contract_id is not None and signed_current_contract)
    score = 20  # shop_name present
    if hk_phone_valid:
        score += 10
    if (a.address or "").strip():
        score += 10
    if br_format_valid:
        score += 10
    score += min(20, docs_uploaded_count * 5)
    if contract_ready:
        score += 15
    if connect_ready:
        score += 15
    blockers: list[str] = []
    if not contract_ready:
        blockers.append("待簽署當前版本合作合約")
    if not connect_ready:
        blockers.append("待完成收款帳戶開戶核驗")
    return {
        "readiness_score": min(100, score),
        "ready_to_approve": bool(contract_ready and connect_ready),
        "br_present": br_present,
        "br_format_valid": br_format_valid,
        "hk_phone_valid": hk_phone_valid,
        "detected_district": detected_district,
        "docs_uploaded_count": docs_uploaded_count,
        "current_contract_signed": contract_ready,
        "connect_ready": connect_ready,
        "blockers": blockers,
    }


def _applications_out_batch(db: Session, apps: list[MerchantApplication]) -> list[dict]:
    """Batch serializer for merchant applications (~6 SQL queries regardless of count)."""
    if not apps:
        return []
    from ..models_line_b import (
        MerchantContractSignature,
        MerchantContractVersion,
        MerchantFile,
    )
    from ..models_connect import ApplicationConnectAccount

    app_ids = [a.id for a in apps if a.id]
    user_ids = {a.user_id for a in apps if a.user_id}
    version_ids = {a.contract_version_id for a in apps if a.contract_version_id}
    file_ids: set[int] = set()
    for a in apps:
        for fid in (a.br_file_id, a.ci_file_id, a.director_id_file_id):
            if fid:
                file_ids.add(fid)
        for fid in a.shop_photo_file_ids_list:
            if fid:
                file_ids.add(fid)

    users_by_id = (
        dict(db.query(models.User.id, models.User.email).filter(models.User.id.in_(user_ids)).all())
        if user_ids
        else {}
    )
    connect_by_app = (
        {
            c.application_id: c
            for c in db.query(ApplicationConnectAccount)
            .filter(ApplicationConnectAccount.application_id.in_(app_ids))
            .all()
        }
        if app_ids
        else {}
    )
    current_contract = (
        db.query(MerchantContractVersion)
        .filter(MerchantContractVersion.is_current == True)  # noqa: E712
        .first()
    )
    current_contract_id = current_contract.id if current_contract else None
    if current_contract_id:
        version_ids.add(current_contract_id)
    versions_by_id = (
        {
            v.id: v
            for v in db.query(MerchantContractVersion)
            .filter(MerchantContractVersion.id.in_(version_ids))
            .all()
        }
        if version_ids
        else {}
    )
    latest_sig_by_app: dict[int, MerchantContractSignature] = {}
    signed_current_apps: set[int] = set()
    if app_ids:
        for sig in (
            db.query(MerchantContractSignature)
            .filter(MerchantContractSignature.application_id.in_(app_ids))
            .order_by(
                MerchantContractSignature.signed_at.desc(),
                MerchantContractSignature.id.desc(),
            )
            .all()
        ):
            latest_sig_by_app.setdefault(sig.application_id, sig)
            if current_contract_id and sig.contract_version_id == current_contract_id:
                signed_current_apps.add(sig.application_id)

    files_by_id = (
        {
            f.id: f
            for f in db.query(MerchantFile).filter(MerchantFile.id.in_(file_ids)).all()
        }
        if file_ids
        else {}
    )

    out: list[dict] = []
    for a in apps:
        connect = connect_by_app.get(a.id)
        contract = None
        if a.contract_version_id:
            v = versions_by_id.get(a.contract_version_id)
            sig = latest_sig_by_app.get(a.id)
            contract = {
                "version": v.version if v else "",
                "signed_at": a.contract_signed_at.isoformat()
                if a.contract_signed_at else None,
                "signed_ip": a.contract_signed_ip or "",
                "pdf_file_id": sig.pdf_file_id if sig else None,
            }
        docs = {
            "br": _file_meta_dict(files_by_id.get(a.br_file_id)) if a.br_file_id else None,
            "ci": _file_meta_dict(files_by_id.get(a.ci_file_id)) if a.ci_file_id else None,
            "director_id": _file_meta_dict(files_by_id.get(a.director_id_file_id))
            if a.director_id_file_id else None,
        }
        shop_photo_files = [
            m
            for m in (_file_meta_dict(files_by_id.get(fid)) for fid in a.shop_photo_file_ids_list)
            if m is not None
        ]
        out.append({
            "id": a.id, "user_id": a.user_id,
            "applicant_email": users_by_id.get(a.user_id) or "",
            "shop_name": a.shop_name, "approved_shop_id": a.approved_shop_id,
            "contact_name": a.contact_name or "",
            "phone": a.phone or "", "address": a.address or "",
            "business_license": a.business_license or "",
            "id_card": a.id_card or "",
            "shop_photos": a.shop_photos_list,
            "industry_license": a.industry_license or "",
            # P1-D Hong Kong fields
            "br_number": a.br_number or "",
            "documents": docs,
            "shop_photo_files": shop_photo_files,
            "stripe_account_id": a.stripe_account_id or "",
            "stripe_charges_enabled": bool(a.stripe_charges_enabled),
            "stripe_payouts_enabled": bool(a.stripe_payouts_enabled),
            "stripe_transfers_enabled": bool(connect.transfers_enabled) if connect else False,
            "stripe_status_source": ("simulated" if connect.simulated else "stripe_test") if connect else (
                ("simulated" if config.APP_ENV == "dev" else "unverified")
                if a.stripe_account_id else "not_started"),
            "contract": contract,
            "ai_precheck": _build_application_precheck(
                a,
                docs=docs,
                shop_photo_files=shop_photo_files,
                connect=connect,
                current_contract_id=current_contract_id,
                signed_current_contract=(a.id in signed_current_apps),
            ),
            "status": a.status, "reject_reason": a.reject_reason or "",
            "reviewed_by": a.reviewed_by, "reviewed_at": a.reviewed_at,
            "created_at": a.created_at,
        })
    return out


def _application_out(db: Session, a: MerchantApplication) -> dict:
    return _applications_out_batch(db, [a])[0]


# ---------- merchant onboarding ----------
def _resolve_application_file(db: Session, user: models.User, file_id: int,
                              expected_kind: str):
    """Validate one file reference on a new application: the file must
    exist, belong to the applicant, be of the expected kind, and be
    unattached (the application does not exist yet, so a file already
    attached to another application cannot be claimed here)."""
    from ..models_line_b import MerchantFile
    f = db.query(MerchantFile).filter(MerchantFile.id == file_id).first()
    if f is None:
        raise HTTPException(status_code=400, detail="找不到指定的文件")
    if f.uploader_id != user.id:
        raise HTTPException(status_code=400, detail="文件不属于申请人")
    if f.kind != expected_kind:
        raise HTTPException(
            status_code=400,
            detail=f"文件類別不符：需要 {expected_kind}，實際為 {f.kind}")
    if f.application_id is not None:
        raise HTTPException(status_code=400, detail="文件已被其他申請使用")
    return f


@router.post("/admin/merchant-applications", status_code=201)
def submit_application(body: schemas_line_b.MerchantApplicationCreateIn,
                       user: models.User = Depends(get_current_user),
                       db: Session = Depends(get_db)):
    pending = (db.query(MerchantApplication)
               .filter(MerchantApplication.user_id == user.id,
                       MerchantApplication.status == "pending").first())
    if pending is not None:
        raise HTTPException(status_code=400, detail="已有待審核的入駐申請")
    # P1-D: validate Hong Kong file references before creating anything.
    files_to_link = []
    for file_id, kind in ((body.br_file_id, "br"),
                          (body.ci_file_id, "ci"),
                          (body.director_id_file_id, "director_id")):
        if file_id is not None:
            files_to_link.append(
                _resolve_application_file(db, user, file_id, kind))
    for file_id in body.shop_photo_file_ids:
        files_to_link.append(
            _resolve_application_file(db, user, file_id, "shop_photo"))
    app = MerchantApplication(
        user_id=user.id, shop_name=body.shop_name,
        contact_name=body.contact_name, phone=body.phone,
        address=body.address, business_license=body.business_license,
        id_card=body.id_card,
        shop_photos=json.dumps(body.shop_photos, ensure_ascii=False),
        industry_license=body.industry_license, status="pending",
        br_number=body.br_number or "",
        br_file_id=body.br_file_id, ci_file_id=body.ci_file_id,
        director_id_file_id=body.director_id_file_id,
        shop_photo_file_ids=json.dumps(body.shop_photo_file_ids))
    db.add(app)
    db.flush()
    for f in files_to_link:
        f.application_id = app.id
    db.commit()
    db.refresh(app)
    return {"message": "入駐申請已提交，請等待審核",
            "application": _application_out(db, app)}


@router.get("/admin/merchant-applications")
def list_applications(status: str = Query(None),
                      page: int = Query(1, ge=1),
                      page_size: int = Query(20, ge=1, le=100),
                      admin: models.User = Depends(admin_only),
                      db: Session = Depends(get_db)):
    q = db.query(MerchantApplication).order_by(
        MerchantApplication.created_at.desc(), MerchantApplication.id.desc())
    if status in ("pending", "approved", "rejected"):
        q = q.filter(MerchantApplication.status == status)
    paged = paginate(q.all(), page, page_size)
    return {"current_page": paged["current_page"],
            "total_pages": paged["total_pages"], "total": paged["total"],
            "applications": _applications_out_batch(db, paged["items"])}


@router.get("/admin/merchant-applications/{application_id}")
def get_application(application_id: int,
                    admin: models.User = Depends(admin_only),
                    db: Session = Depends(get_db)):
    app = db.query(MerchantApplication).filter(
        MerchantApplication.id == application_id).first()
    if app is None:
        raise HTTPException(status_code=404, detail="找不到此入駐申請")
    return {"application": _application_out(db, app)}


@router.post("/admin/merchant-applications/{application_id}/review")
def review_application(application_id: int,
                       body: schemas_line_b.MerchantApplicationReviewIn,
                       admin: models.User = Depends(admin_only),
                       db: Session = Depends(get_db)):
    # Account deletion and other write paths lock the user first. Read the
    # identity, then lock user -> application to keep the same order.
    application_user_id = db.query(MerchantApplication.user_id).filter_by(id=application_id).scalar()
    if application_user_id is None:
        raise HTTPException(status_code=404, detail="找不到此入駐申請")
    applicant = db.query(models.User).filter_by(id=application_user_id).with_for_update().first()
    app = db.query(MerchantApplication).filter_by(id=application_id).with_for_update().populate_existing().first()
    if app is None or applicant is None or not applicant.is_active:
        raise HTTPException(status_code=409, detail="申請人帳戶不可用")
    if app.status != "pending":
        raise HTTPException(status_code=400, detail="此申請已審核，不可重複審核")
    if not body.approve and not body.reject_reason.strip():
        raise HTTPException(status_code=400, detail="拒絕時請填寫拒絕原因")
    if body.approve:
        # P1-D approval gates (rejection is not gated):
        # (1) the applicant signed the CURRENT contract version;
        # (2) Stripe onboarding is complete (P1-B writes these columns;
        #     until then admin records them via /stripe-onboarding).
        from ..models_line_b import (MerchantContractSignature,
                                     MerchantContractVersion)
        current = db.query(MerchantContractVersion).filter(
            MerchantContractVersion.is_current == True).first()  # noqa: E712
        sig = None
        if current is not None:
            sig = db.query(MerchantContractSignature).filter(
                MerchantContractSignature.application_id == app.id,
                MerchantContractSignature.contract_version_id == current.id
            ).first()
        if current is None or sig is None:
            any_sig = db.query(MerchantContractSignature).filter(
                MerchantContractSignature.application_id == app.id).first()
            if any_sig is not None:
                raise HTTPException(
                    status_code=400,
                    detail="合約版本已更新，請簽署當前版本")
            raise HTTPException(status_code=400,
                                detail="尚未簽署當前版本合約")
        if config.APP_ENV != "dev" and "【待法務確認】" in (current.body_text or ""):
            raise HTTPException(status_code=409,
                                detail="測試合約不能用於正式入駐")
        from ..models_connect import ApplicationConnectAccount
        from .. import application_connect
        actual_account = db.query(ApplicationConnectAccount).filter_by(
            application_id=app.id).first()
        if actual_account is not None:
            # Recheck with the provider and bind the resulting account to
            # the new shop in this same approval transaction.
            application_connect.approve_binding(db, app)
        elif config.APP_ENV != "dev":
            raise HTTPException(status_code=409,
                                detail="正式 Stripe 開戶核驗尚未接通，暫不能批准")
        elif (not (app.stripe_account_id or "").strip()
              or not app.stripe_charges_enabled or not app.stripe_payouts_enabled):
            raise HTTPException(status_code=400, detail="尚未完成 Stripe 開戶")
        else:
            # Only the development mock reaches this path.
            bind_approved_shop(db, app)
    app.status = "approved" if body.approve else "rejected"
    app.reject_reason = "" if body.approve else body.reject_reason.strip()
    app.reviewed_by = admin.id
    app.reviewed_at = _now()
    if body.approve and applicant is not None and applicant.role == "customer":
        applicant.role = "vendor"
    shop = None
    if body.approve and applicant is not None:
        # The existing approval flow has already bound exactly one shop
        # (and, when applicable, its verified Connect account).
        shop = db.get(models.Shop, app.approved_shop_id)
        if shop is None or shop.vendor_id != applicant.id:
            raise HTTPException(409, "店舖資料需要核對")
        notify(db, applicant.id, "入駐申請已通過",
               f"「{app.shop_name}」已通過審核，門店已開通，請完善門店資料後上架優惠券。",
               "application_approved", target_shop_id=shop.id)
    if not body.approve and applicant is not None:
        notify(db, applicant.id, "入駐申請被拒絕",
               f"「{app.shop_name}」未通過審核。原因：{app.reject_reason}",
               "application_rejected")
    action = ("merchant_application.approve" if body.approve
              else "merchant_application.reject")
    _log(db, admin.id, action, "merchant_application", app.id,
         f"shop_name={app.shop_name}" + ("" if body.approve
                                         else f"; reason={app.reject_reason}")
         + (f"; shop_id={shop.id}" if shop is not None else ""))
    db.commit()
    return {"message": "入駐申請已通過" if body.approve else "入駐申請已拒絕",
            "application": _application_out(db, app),
            "shop": shop_out(db, shop) if shop is not None else None}


@router.patch("/admin/merchant-applications/{application_id}")
def update_application(application_id: int,
                       body: schemas_line_b.MerchantApplicationUpdateIn,
                       admin: models.User = Depends(admin_only),
                       db: Session = Depends(get_db)):
    """Dianping §1.6: edit a PENDING application in place (admin only).

    A rejected application is still resubmitted as a NEW application —
    this only corrects material while the review is still open."""
    owner_id = db.query(MerchantApplication.user_id).filter_by(id=application_id).scalar()
    if owner_id is None:
        raise HTTPException(status_code=404, detail="找不到此入駐申請")
    from ..cashback_service import lock_account
    from ..models_line_b import MerchantContractSignature
    lock_account(db, owner_id)
    if db.get_bind().dialect.name == "sqlite":
        db.query(MerchantApplication).filter_by(id=application_id).update(
            {"id": MerchantApplication.id}, synchronize_session=False)
    app = (db.query(MerchantApplication).filter_by(id=application_id)
           .with_for_update().populate_existing().first())
    if app is None or app.user_id != owner_id:
        raise HTTPException(status_code=409, detail="申請資料已變更，請重新核對")
    if app.status != "pending":
        raise HTTPException(status_code=400, detail="只有待審核的申請可以修改")
    if (body.shop_name is not None and body.shop_name != app.shop_name
            and db.query(MerchantContractSignature.id).filter_by(application_id=app.id).first()):
        raise HTTPException(409, "合約已簽署，不能修改商戶名稱；請重新申請")
    if body.shop_name is not None:
        app.shop_name = body.shop_name
    if body.contact_name is not None:
        app.contact_name = body.contact_name
    if body.phone is not None:
        app.phone = body.phone
    if body.address is not None:
        app.address = body.address
    if body.business_license is not None:
        app.business_license = body.business_license
    if body.id_card is not None:
        app.id_card = body.id_card
    if body.shop_photos is not None:
        app.shop_photos = json.dumps(body.shop_photos, ensure_ascii=False)
    if body.industry_license is not None:
        app.industry_license = body.industry_license
    _log(db, admin.id, "merchant_application.update", "merchant_application",
         app.id, f"shop_name={app.shop_name}")
    db.commit()
    db.refresh(app)
    return {"message": "入駐申請已更新",
            "application": _application_out(db, app)}


@router.post("/admin/merchant-applications/{application_id}/stripe-onboarding")
def record_stripe_onboarding(
        application_id: int,
        body: schemas_line_b.StripeOnboardingIn,
        admin: models.User = Depends(admin_only),
        db: Session = Depends(get_db)):
    """Development-only mock; never represents a provider verification."""
    if config.APP_ENV != "dev":
        raise HTTPException(status_code=409,
                            detail="模擬開戶僅供測試環境使用")
    app = db.query(MerchantApplication).filter(
        MerchantApplication.id == application_id).with_for_update().first()
    if app is None:
        raise HTTPException(status_code=404, detail="找不到此入駐申請")
    if app.status != "pending":
        raise HTTPException(status_code=409, detail="已審核的申請不能修改開戶資料")
    account_id = body.stripe_account_id.strip()
    if not account_id:
        raise HTTPException(status_code=422, detail="請填寫模擬帳戶編號")
    if app.stripe_account_id and app.stripe_account_id != account_id:
        raise HTTPException(status_code=409, detail="申請已綁定其他模擬帳戶")
    if db.bind.dialect.name == "postgresql":
        # Serialize claims for one account across concurrent applications.
        key = int.from_bytes(hashlib.sha256(account_id.encode()).digest()[:8],
                             byteorder="big", signed=True)
        db.execute(text("SELECT pg_advisory_xact_lock(:key)"), {"key": key})
    else:
        # SQLite serializes writers rather than supporting FOR UPDATE.
        app.stripe_onboarding_updated_at = _now()
        db.flush()
    claimed = db.query(MerchantApplication.id).filter(
        MerchantApplication.stripe_account_id == account_id,
        MerchantApplication.user_id != app.user_id).first()
    if claimed:
        raise HTTPException(status_code=409, detail="模擬帳戶已綁定其他申請人")
    app.stripe_account_id = account_id
    app.stripe_charges_enabled = bool(body.charges_enabled)
    app.stripe_payouts_enabled = bool(body.payouts_enabled)
    app.stripe_onboarding_updated_at = _now()
    _log(db, admin.id, "merchant_application.stripe_onboarding",
         "merchant_application", app.id,
         f"stripe_account_id={app.stripe_account_id}; "
         f"charges={app.stripe_charges_enabled}; "
         f"payouts={app.stripe_payouts_enabled}")
    db.commit()
    db.refresh(app)
    return {"message": "已登記模擬 Stripe 開戶狀態，僅供測試",
            "application": _application_out(db, app)}


# ---------- read-only dashboard ----------
@router.get("/admin/dashboard")
def dashboard(admin: models.User = Depends(admin_only),
              db: Session = Depends(get_db)):
    coupon_status = {
        s: c for s, c in
        db.query(models.Coupon.status, func.count(models.Coupon.id))
        .group_by(models.Coupon.status).all()
    }
    wallet_status = {
        s: c for s, c in
        db.query(models.WalletItem.status, func.count(models.WalletItem.id))
        .filter(~db.query(models.CouponGift).filter(
            models.CouponGift.sender_wallet_item_id == models.WalletItem.id,
            models.CouponGift.recipient_wallet_item_id.is_not(None)).exists())
        .group_by(models.WalletItem.status).all()
    }
    return {
        "total_users": db.query(models.User).count(),
        "total_shops": db.query(models.Shop).count(),
        "total_coupons": db.query(models.Coupon).count(),
        "coupons_by_status": coupon_status,
        "wallet_by_status": {str(k): v for k, v in wallet_status.items()},
        "total_redemptions": db.query(models.Redemption).count(),
        "total_reviews": db.query(Review).count(),
        "rated_reviews": db.query(Review).filter(
            Review.status == "visible").count(),
        "pending_applications": db.query(MerchantApplication).filter(
            MerchantApplication.status == "pending").count(),
        "pending_coupons": db.query(models.Coupon).filter(
            models.Coupon.status == "pending_review").count(),
    }


@router.get("/admin/shops")
def admin_shops(page: int = Query(1, ge=1),
                page_size: int = Query(20, ge=1, le=100),
                admin: models.User = Depends(admin_only),
                db: Session = Depends(get_db)):
    from ..models_line_b import ShopRating
    all_shops = db.query(models.Shop).order_by(models.Shop.id).all()
    paged = paginate(all_shops, page, page_size)
    shops = paged["items"]
    shop_ids = [s.id for s in shops]
    vendor_ids = {s.vendor_id for s in shops if s.vendor_id}
    vendor_emails = (
        dict(db.query(models.User.id, models.User.email).filter(models.User.id.in_(vendor_ids)).all())
        if vendor_ids
        else {}
    )
    ratings = (
        {r.shop_id: r for r in db.query(ShopRating).filter(ShopRating.shop_id.in_(shop_ids)).all()}
        if shop_ids
        else {}
    )
    coupon_counts = (
        dict(
            db.query(models.Coupon.shop_id, func.count(models.Coupon.id))
            .filter(models.Coupon.shop_id.in_(shop_ids))
            .group_by(models.Coupon.shop_id)
            .all()
        )
        if shop_ids
        else {}
    )
    redemption_counts = (
        dict(
            db.query(models.Redemption.shop_id, func.count(models.Redemption.id))
            .filter(models.Redemption.shop_id.in_(shop_ids))
            .group_by(models.Redemption.shop_id)
            .all()
        )
        if shop_ids
        else {}
    )
    base_shops = shops_out_batch(db, shops)
    rows = []
    for s, base in zip(shops, base_shops):
        rating = ratings.get(s.id)
        rows.append({
            **base,
            "vendor_email": vendor_emails.get(s.vendor_id) or "",
            "coupon_count": int(coupon_counts.get(s.id, 0)),
            "redemption_count": int(redemption_counts.get(s.id, 0)),
            "rating_overall": rating.overall if rating else None,
            "review_count": rating.review_count if rating else 0,
        })
    return {"current_page": paged["current_page"],
            "total_pages": paged["total_pages"], "total": paged["total"],
            "shops": rows}


@router.get("/admin/coupons")
def admin_coupons(status: str = Query(None), shop_id: int = Query(None),
                  page: int = Query(1, ge=1),
                  page_size: int = Query(20, ge=1, le=100),
                  admin: models.User = Depends(admin_only),
                  db: Session = Depends(get_db)):
    q = db.query(models.Coupon).order_by(models.Coupon.id.desc())
    if status:
        q = q.filter(models.Coupon.status == status)
    if shop_id:
        q = q.filter(models.Coupon.shop_id == shop_id)
    paged = paginate(q.all(), page, page_size)
    return {"current_page": paged["current_page"],
            "total_pages": paged["total_pages"], "total": paged["total"],
            "coupons": coupons_out_batch(db, paged["items"])}


@router.get("/admin/redemptions")
def admin_redemptions(shop_id: int = Query(None), page: int = Query(1, ge=1),
                      page_size: int = Query(20, ge=1, le=100),
                      format: str = Query("json"),
                      admin: models.User = Depends(admin_only),
                      db: Session = Depends(get_db)):
    q = (db.query(models.Redemption)
         .order_by(models.Redemption.scanned_at.desc(),
                   models.Redemption.id.desc()))
    if shop_id:
        q = q.filter(models.Redemption.shop_id == shop_id)
    all_reds = q.all()
    paged = paginate(all_reds, page, page_size)
    target_reds = all_reds if format == "csv" else paged["items"]
    cids = {r.coupon_id for r in target_reds if r.coupon_id}
    sids = {r.shop_id for r in target_reds if r.shop_id}
    coupon_names = (
        dict(db.query(models.Coupon.id, models.Coupon.coupon_name).filter(models.Coupon.id.in_(cids)).all())
        if cids
        else {}
    )
    shop_names = (
        dict(db.query(models.Shop.id, models.Shop.name).filter(models.Shop.id.in_(sids)).all())
        if sids
        else {}
    )
    rows = [
        {
            "id": r.id, "wallet_item_id": r.wallet_item_id,
            "coupon_id": r.coupon_id,
            "coupon_name": coupon_names.get(r.coupon_id) or "",
            "shop_id": r.shop_id, "shop_name": shop_names.get(r.shop_id) or "",
            "scanned_by_vendor_id": r.scanned_by_vendor_id,
            "scanned_at": r.scanned_at.isoformat() if r.scanned_at else None,
        }
        for r in target_reds
    ]
    if format == "csv":
        columns = ["id", "wallet_item_id", "coupon_id", "coupon_name",
                   "shop_id", "shop_name", "scanned_by_vendor_id",
                   "scanned_at"]
        return csv_response("redemptions.csv", columns,
                            [[row[k] for k in columns] for row in rows])
    return {"current_page": paged["current_page"],
            "total_pages": paged["total_pages"], "total": paged["total"],
            "redemptions": rows}


@router.get("/admin/users")
def admin_users(role: str = Query(None), page: int = Query(1, ge=1),
                page_size: int = Query(20, ge=1, le=100),
                admin: models.User = Depends(admin_only),
                db: Session = Depends(get_db)):
    q = db.query(models.User).order_by(models.User.id)
    if role is not None:
        if role not in ALL_ROLES:
            raise HTTPException(status_code=400,
                                detail="未知角色：%s" % role)
        q = q.filter(models.User.role == role)
    rows = [{"id": u.id, "email": u.email, "name": u.name or "",
             "role": u.role, "is_active": u.is_active,
             "created_at": u.created_at.isoformat() if u.created_at else None}
            for u in q.all()]
    out = paginate(rows, page, page_size)
    return {"current_page": out["current_page"],
            "total_pages": out["total_pages"], "total": out["total"],
            "users": out["items"]}


@router.get("/admin/audit-logs")
def admin_audit_logs(page: int = Query(1, ge=1),
                     page_size: int = Query(20, ge=1, le=100),
                     admin_id: int = Query(None),
                     action: str = Query(None),
                     target_type: str = Query(None),
                     admin: models.User = Depends(admin_only),
                     db: Session = Depends(get_db)):
    """Audit-log list (GAP §5.9): filter by the admin who acted,
    the action, or the target type — the log is now searchable
    instead of page-through only."""
    q = db.query(AdminAuditLog).order_by(
        AdminAuditLog.created_at.desc(), AdminAuditLog.id.desc())
    if admin_id is not None:
        q = q.filter(AdminAuditLog.admin_id == admin_id)
    if action:
        q = q.filter(AdminAuditLog.action == action)
    if target_type:
        q = q.filter(AdminAuditLog.target_type == target_type)
    rows = q.all()
    out = paginate([{"id": l.id, "admin_id": l.admin_id, "action": l.action,
                  "target_type": l.target_type, "target_id": l.target_id,
                  "detail": l.detail or "",
                  "created_at": l.created_at.isoformat()
                  if l.created_at else None} for l in rows], page, page_size)
    return {"current_page": out["current_page"],
            "total_pages": out["total_pages"], "total": out["total"],
            "logs": out["items"]}
