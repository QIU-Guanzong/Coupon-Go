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

    # Verify all referenced image paths exist in apps/mobile/assets/images/
    repo_root = Path(__file__).resolve().parents[3]
    mobile_root = repo_root / "apps/mobile"
    for m in HK_SHOWCASE_MERCHANTS:
        shop_cover, offers, coupon_spec = m[8], m[10], m[11]
        assert (mobile_root / shop_cover).is_file(), f"Missing {shop_cover}"
        for offer in offers:
            assert (mobile_root / offer[6]).is_file(), f"Missing {offer[6]}"
        if coupon_spec:
            assert (mobile_root / coupon_spec[5]).is_file(), f"Missing {coupon_spec[5]}"

    engine.dispose()
