"""Idempotent PostgreSQL production database bootstrapper.

Refuses SQLite URLs, applies Alembic migrations (`alembic upgrade head`),
and ensures all 24 hot-path composite performance indexes exist.
"""
import os
import subprocess
import sys
from pathlib import Path

from sqlalchemy import inspect

API_DIR = Path(__file__).resolve().parents[2] / "apps" / "api"
if str(API_DIR) not in sys.path:
    sys.path.insert(0, str(API_DIR))


def main() -> int:
    db_url = (os.environ.get("DATABASE_URL") or "").strip()
    if not db_url or db_url.startswith("sqlite"):
        print("REFUSED: DATABASE_URL must point to a PostgreSQL database.", file=sys.stderr)
        return 2

    print("Running Alembic migrations...")
    subprocess.run(
        [sys.executable, "-m", "alembic", "upgrade", "head"],
        cwd=str(API_DIR),
        check=True,
    )

    from app import main as _app_main  # noqa: F401 - register all ORM models
    from app.database import engine, ensure_performance_indexes

    applied = ensure_performance_indexes(engine)
    inspector = inspect(engine)
    tables = sorted(inspector.get_table_names())
    print(f"PostgreSQL ready: tables={len(tables)}, performance_indexes_ensured={applied}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
