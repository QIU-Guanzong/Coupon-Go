"""Populate a NEW isolated preview database with the repository's demo seed."""
from pathlib import Path
import os
import secrets

from app import main, models, security  # register every model before create_all

from app.database import init_db, SessionLocal
from app.seed import seed
from app.seed_bargain import seed_bargain_campaigns
from app.seed_hk_showcase import seed_hk_showcase
from app.seed_showcase import seed_showcase

path = Path(os.environ["PREVIEW_SEED_PATH"])
if path.exists():
    raise SystemExit("Refusing to overwrite an existing catalogue")
path.parent.mkdir(parents=True, exist_ok=True)
init_db()
with SessionLocal() as db:
    seed(db)
    seed_bargain_campaigns(db)
    seed_showcase(db)
    seed_hk_showcase(db)
    # Discard every known demo password before the database is published.
    for user in db.query(models.User):
        user.password_hash = security.hash_password(secrets.token_urlsafe(32))
    db.commit()
from app.database import engine
import sqlite3
engine.dispose()
if path.exists():
    with sqlite3.connect(path) as raw_conn:
        # Preview mounts catalog.db read-only without per-session clock shifting;
        # ensure active showcase items remain valid for at least 365 days of uptime.
        existing_tables = {
            row[0]
            for row in raw_conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            ).fetchall()
        }
        for table, col in (
            ("coupons", "valid_to"),
            ("packages", "valid_to"),
            ("bargain_campaigns", "expires_at"),
            ("stamp_campaigns", "valid_to"),
            ("mall_items", "valid_to"),
        ):
            if table in existing_tables:
                raw_conn.execute(
                    f"UPDATE {table} SET {col}=datetime('now', '+365 days') "
                    f"WHERE status='active' AND {col} IS NOT NULL "
                    f"AND {col} > datetime('now') AND {col} < datetime('now', '+365 days')"
                )
        raw_conn.commit()
        raw_conn.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        raw_conn.execute("PRAGMA journal_mode=DELETE")
print("Fresh isolated demo catalogue created")
