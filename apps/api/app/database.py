"""SQLAlchemy engine / session / base with SQLite WAL tuning & hot-path indexes."""
import os
import sqlite3

from sqlalchemy import create_engine, event, inspect, text
from sqlalchemy.orm import declarative_base, sessionmaker

from . import config

connect_args = {}
if config.DATABASE_URL.startswith("sqlite"):
    connect_args = {"check_same_thread": False}

engine_kwargs = {"connect_args": connect_args}
if not config.DATABASE_URL.startswith("sqlite"):
    engine_kwargs.update(
        pool_pre_ping=True,
        pool_recycle=int(os.environ.get("DB_POOL_RECYCLE", "1800")),
        pool_size=int(os.environ.get("DB_POOL_SIZE", "10")),
        max_overflow=int(os.environ.get("DB_MAX_OVERFLOW", "20")),
    )

engine = create_engine(config.DATABASE_URL, **engine_kwargs)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
Base = declarative_base()


@event.listens_for(engine, "connect")
def _configure_sqlite_connection(dbapi_conn, _connection_record):
    if engine.dialect.name != "sqlite":
        return
    url_str = str(engine.url)
    read_only_uri = "mode=ro" in url_str
    in_memory = ":memory:" in url_str or not engine.url.database
    try:
        dbapi_conn.execute("PRAGMA busy_timeout=5000")
        dbapi_conn.execute("PRAGMA temp_store=MEMORY")
        dbapi_conn.execute("PRAGMA cache_size=-16000")
        if not in_memory:
            dbapi_conn.execute("PRAGMA mmap_size=67108864")
        if not read_only_uri and not in_memory:
            cur = dbapi_conn.execute("PRAGMA query_only")
            row = cur.fetchone()
            cur.close()
            if not row or not row[0]:
                dbapi_conn.execute("PRAGMA journal_mode=WAL")
                dbapi_conn.execute("PRAGMA synchronous=NORMAL")
    except sqlite3.Error:
        pass


# 24 hot-path single & composite indexes verified against ORM table schemas.
PERFORMANCE_INDEX_DDL: tuple[tuple[str, str, str], ...] = (
    ("ix_coupons_shop_status_kind", "coupons", "(shop_id, status, kind)"),
    ("ix_coupons_category_status", "coupons", "(category_id, status)"),
    ("ix_coupons_valid_to", "coupons", "(valid_to)"),
    ("ix_shops_approved_cat_area", "shops", "(is_approved, category_id, area_id)"),
    ("ix_shops_vendor_id", "shops", "(vendor_id)"),
    ("ix_branches_shop_id", "branches", "(shop_id)"),
    ("ix_coupon_branches_coupon_branch", "coupon_branches", "(coupon_id, branch_id)"),
    ("ix_wallet_items_user_status", "wallet_items", "(user_id, status)"),
    ("ix_wallet_items_coupon_status", "wallet_items", "(coupon_id, status)"),
    ("ix_wallet_items_order_id", "wallet_items", "(order_id)"),
    ("ix_redemptions_shop_scanned", "redemptions", "(shop_id, scanned_at)"),
    ("ix_redemptions_wallet_item", "redemptions", "(wallet_item_id)"),
    ("ix_point_tx_user_created", "point_transactions", "(user_id, created_at)"),
    ("ix_favorites_user_shop_coupon", "favorites", "(user_id, shop_id, coupon_id)"),
    ("ix_notifications_user_read_created", "notifications", "(user_id, is_read, created_at)"),
    ("ix_packages_shop_status", "packages", "(shop_id, status)"),
    ("ix_orders_user_paystatus_created", "orders", "(user_id, payment_status, created_at)"),
    ("ix_payments_order_id", "payments", "(order_id)"),
    ("ix_refunds_order_id", "refunds", "(order_id)"),
    ("ix_reviews_shop_status_created", "reviews", "(shop_id, status, created_at)"),
    ("ix_merchant_apps_status_created", "merchant_applications", "(status, created_at)"),
    ("ix_bargain_campaigns_status_shop", "bargain_campaigns", "(status, shop_id)"),
    ("ix_bargain_sessions_user_status", "bargain_sessions", "(user_id, status)"),
    ("ix_settlements_shop_period", "settlements", "(shop_id, period)"),
)


def ensure_performance_indexes(target_engine=None) -> int:
    """Idempotently create hot-path composite indexes on existing or fresh DBs."""
    bind = target_engine or engine
    existing_tables = set(inspect(bind).get_table_names())
    applied = 0
    with bind.begin() as conn:
        for index_name, table_name, cols_expr in PERFORMANCE_INDEX_DDL:
            if table_name not in existing_tables:
                continue
            conn.execute(
                text(f"CREATE INDEX IF NOT EXISTS {index_name} ON {table_name} {cols_expr}")
            )
            applied += 1
    return applied


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def init_db():
    from . import models  # noqa: F401  (register core models)
    from . import models_bargain  # noqa: F401  (line E: bargain tables)
    from . import models_cashback  # noqa: F401  (line D: cashback tables)
    from . import models_connect  # noqa: F401  (connect ledger tables)
    from . import models_engagement  # noqa: F401  (stamps & points mall)
    from . import models_line_b  # noqa: F401  (reviews & onboarding)
    from . import models_line_f  # noqa: F401  (finance & CMS)
    from . import models_packages  # noqa: F401  (packages & orders)
    from . import models_scheduler  # noqa: F401  (scheduler locks)

    Base.metadata.create_all(bind=engine)
    ensure_performance_indexes(engine)
