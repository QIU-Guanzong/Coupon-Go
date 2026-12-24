"""V24 regression tests: SQLite WAL + 24 hot-path composite indexes,
cashback batch serializer query-count bound, and merchant_finance
redemption context batch preload parity.
"""
from decimal import Decimal
import os
import sys
from tempfile import TemporaryDirectory

from sqlalchemy import create_engine, event, inspect, text
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

os.environ.setdefault("COUPON_GO_ENV", "dev")
os.environ.setdefault("SEED_ON_STARTUP", "0")

from app import cashback_service, merchant_finance, models  # noqa: E402
from app.database import (  # noqa: E402
    Base,
    PERFORMANCE_INDEX_DDL,
    ensure_performance_indexes,
)
from app.models_cashback import CashbackTransaction  # noqa: E402
from app.seed import seed  # noqa: E402


def test_ensure_performance_indexes_is_idempotent_and_complete():
    with TemporaryDirectory(prefix="cg-v24-idx-") as tmp:
        db_path = os.path.join(tmp, "idx.db")
        eng = create_engine(
            f"sqlite:///{db_path}", connect_args={"check_same_thread": False}
        )
        # Import all ORM modules before create_all
        from app import (  # noqa: F401
            models_bargain,
            models_cashback,
            models_connect,
            models_engagement,
            models_line_b,
            models_line_f,
            models_packages,
            models_scheduler,
        )

        Base.metadata.create_all(bind=eng)
        first_count = ensure_performance_indexes(eng)
        second_count = ensure_performance_indexes(eng)
        assert first_count == len(PERFORMANCE_INDEX_DDL) == 24
        assert second_count == 24

        insp = inspect(eng)
        for idx_name, tbl_name, _ in PERFORMANCE_INDEX_DDL:
            names = {i["name"] for i in insp.get_indexes(tbl_name)}
            assert idx_name in names, f"Missing index {idx_name} on {tbl_name}"
        eng.dispose()


def test_cashback_txns_out_batch_matches_single_and_bounds_queries():
    with TemporaryDirectory(prefix="cg-v24-cb-") as tmp:
        db_path = os.path.join(tmp, "cb.db")
        eng = create_engine(
            f"sqlite:///{db_path}", connect_args={"check_same_thread": False}
        )
        from app import (  # noqa: F401
            models_bargain,
            models_cashback,
            models_connect,
            models_engagement,
            models_line_b,
            models_line_f,
            models_packages,
            models_scheduler,
        )

        Base.metadata.create_all(bind=eng)
        Session = sessionmaker(bind=eng)
        with Session() as db:
            seed(db)
            user = db.query(models.User).first()
            shops = db.query(models.Shop).limit(5).all()
            txns = []
            for idx in range(25):
                t = CashbackTransaction(
                    user_id=user.id,
                    merchant_id=shops[idx % len(shops)].id,
                    redemption_id=5000 + idx,
                    channel="dinein",
                    amount=Decimal("12.50"),
                    rate=Decimal("0.05"),
                    status="pending" if idx % 2 == 0 else "withdrawable",
                    funded_by="platform",
                )
                db.add(t)
                txns.append(t)
            db.commit()
            for t in txns:
                db.refresh(t)

            expected = [cashback_service._tx_out(db, t) for t in txns]

            queries = []

            def _count_sql(_conn, _cursor, stmt, *_args):
                if stmt.lstrip().upper().startswith("SELECT"):
                    queries.append(stmt)

            event.listen(eng, "before_cursor_execute", _count_sql)
            try:
                batched = cashback_service._txns_out_batch(db, txns)
            finally:
                event.remove(eng, "before_cursor_execute", _count_sql)

            assert batched == expected
            # 25 rows across 5 shops must resolve in exactly 1 batched SELECT!
            assert len(queries) == 1
        eng.dispose()


def test_merchant_finance_preload_redemption_context_bounds_queries():
    with TemporaryDirectory(prefix="cg-v24-mf-") as tmp:
        db_path = os.path.join(tmp, "mf.db")
        eng = create_engine(
            f"sqlite:///{db_path}", connect_args={"check_same_thread": False}
        )
        from app import (  # noqa: F401
            models_bargain,
            models_cashback,
            models_connect,
            models_engagement,
            models_line_b,
            models_line_f,
            models_packages,
            models_scheduler,
        )

        Base.metadata.create_all(bind=eng)
        Session = sessionmaker(bind=eng)
        with Session() as db:
            seed(db)
            shop = db.query(models.Shop).first()
            coupon = (
                db.query(models.Coupon)
                .filter(models.Coupon.shop_id == shop.id)
                .first()
            )
            user = db.query(models.User).first()
            reds = []
            for i in range(15):
                wi = models.WalletItem(
                    user_id=user.id,
                    coupon_id=coupon.id,
                    status=2,
                    code=f"99{i:04d}",
                )
                db.add(wi)
                db.flush()
                r = models.Redemption(
                    wallet_item_id=wi.id,
                    coupon_id=coupon.id,
                    shop_id=shop.id,
                    scanned_by_vendor_id=shop.vendor_id or user.id,
                    face_value=Decimal("58.00"),
                )
                db.add(r)
                db.flush()
                reds.append(r)
            db.commit()

            queries = []

            def _count_sql(_conn, _cursor, stmt, *_args):
                if stmt.lstrip().upper().startswith("SELECT"):
                    queries.append(stmt)

            event.listen(eng, "before_cursor_execute", _count_sql)
            try:
                entries = merchant_finance.balance_entries(db, shop, page=1, per_page=20)
            finally:
                event.remove(eng, "before_cursor_execute", _count_sql)

            assert entries["total"] >= 15
            # Batched context keeps SELECT count bounded (< 10 regardless of N=15 redemptions)
            assert len(queries) <= 10, f"Expected <=10 SELECTs, got {len(queries)}"
        eng.dispose()
