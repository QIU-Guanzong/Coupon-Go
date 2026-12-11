"""Regression tests for authentic Hong Kong district showcase seed."""
import os
from pathlib import Path

os.environ["COUPON_GO_ENV"] = "dev"
os.environ["SEED_ON_STARTUP"] = "0"

from sqlalchemy import create_engine  # noqa: E402
from sqlalchemy.orm import sessionmaker  # noqa: E402

from app import main as _app_main, models  # noqa: E402,F401
from app.database import Base  # noqa: E402
from app.models_line_b import Review, ShopRating  # noqa: E402
from app.models_packages import Package  # noqa: E402
from app.seed import seed  # noqa: E402
from app.seed_hk_showcase import HK_REVIEWS, HK_SHOWCASE_MERCHANTS, seed_hk_showcase  # noqa: E402
from app.seed_showcase import seed_showcase  # noqa: E402


def test_seed_hk_showcase_idempotent_and_assets_exist(tmp_path):
    db_path = tmp_path / "hk_showcase.db"
    engine = create_engine(
        f"sqlite:///{db_path}", connect_args={"check_same_thread": False}
    )
    Base.metadata.create_all(bind=engine)
    SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

    with SessionLocal() as db:
        seed(db)
        seed_showcase(db)
        seed_hk_showcase(db)
        shops_1 = db.query(models.Shop).count()
        pkgs_1 = db.query(Package).count()
        revs_1 = db.query(Review).count()

        # Second call must be a complete no-op
        seed_hk_showcase(db)
        assert db.query(models.Shop).count() == shops_1 == 26 + len(HK_SHOWCASE_MERCHANTS)
        assert db.query(Package).count() == pkgs_1 == 14 + sum(len(m[10]) for m in HK_SHOWCASE_MERCHANTS)
        expected_reviews = sum(len(v) for v in HK_REVIEWS.values())
        assert db.query(Review).count() == revs_1 == expected_reviews

        # Every reviewed shop has computed ShopRating count > 0 and overall >= 4.0
        for shop_en in HK_REVIEWS:
            shop = db.query(models.Shop).filter_by(name_en=shop_en).one()
            sr = db.query(ShopRating).filter_by(shop_id=shop.id).one()
            assert sr.review_count >= 1
            assert sr.overall >= 4.0

    # Verify all 15 HK districts (including Sham Shui Po, Tuen Mun, and Tai Wai),
    # exact dish subtotals, deterministic offer_decision fee confirmation, and local assets.
    from datetime import datetime, timedelta

    from app.offer_decision import dining_decision
    from app.seed_hk_showcase import _build_pkg_rules

    districts = {m[4] for m in HK_SHOWCASE_MERCHANTS}
    for required_district in (
        "灣仔",
        "銅鑼灣",
        "尖沙咀",
        "旺角",
        "中環",
        "佐敦",
        "觀塘",
        "沙田",
        "西環",
        "荃灣",
        "元朗",
        "將軍澳",
        "深水埗",
        "屯門",
        "大圍",
    ):
        assert required_district in districts, f"Missing district {required_district}"

    repo_root = Path(__file__).resolve().parents[3]
    mobile_root = repo_root / "apps/mobile"
    ref_weekday = datetime(2026, 12, 10, 5, 0, 0)  # Thursday 13:00 HKT
    ref_sunday = datetime(2026, 12, 13, 5, 0, 0)   # Sunday 13:00 HKT
    for m in HK_SHOWCASE_MERCHANTS:
        shop_en, shop_cover, offers, coupon_spec = m[1], m[8], m[10], m[11]
        assert (mobile_root / shop_cover).is_file(), f"Missing {shop_cover}"
        for offer in offers:
            title, people, orig, price, slot, booking, pkg_cover, contents, inc, exc = offer
            assert (mobile_root / pkg_cover).is_file(), f"Missing {pkg_cover}"
            subtotal = sum(int(item[1]) * float(item[2]) for item in contents)
            assert round(subtotal, 2) == round(float(orig), 2), (
                f"Subtotal mismatch for {shop_en} / {title}: {subtotal} != {orig}"
            )
            rules = _build_pkg_rules(slot, booking, inc, exc, title)
            for probe_now in (ref_weekday, ref_sunday):
                decision = dining_decision(
                    rules,
                    price,
                    orig,
                    people,
                    probe_now - timedelta(days=1),
                    probe_now + timedelta(days=90),
                    30,
                    now=probe_now,
                )
                assert decision["fees_confirmed"] is True, f"Unconfirmed fees on {title}"
        if coupon_spec:
            assert (mobile_root / coupon_spec[5]).is_file(), f"Missing {coupon_spec[5]}"

    for shop_en, rows in HK_REVIEWS.items():
        reviewer_indices = [r[0] for r in rows]
        assert len(reviewer_indices) == len(set(reviewer_indices)), (
            f"Duplicate reviewer index in {shop_en}"
        )
        for row in rows:
            for img_path in (row[7] if len(row) > 7 and row[7] else []):
                assert (mobile_root / img_path).is_file(), f"Missing review photo {img_path}"

    engine.dispose()
