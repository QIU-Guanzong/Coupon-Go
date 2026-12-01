"""Alembic env: runs migrations against models.Base.metadata."""
import os
import sys
from logging.config import fileConfig

from alembic import context
from sqlalchemy import engine_from_config, pool

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from app import config as app_config  # noqa: E402
from app.database import Base  # noqa: E402
from app import models  # noqa: E402,F401
from app import models_cashback  # noqa: E402,F401  (Line D)
from app import models_bargain  # noqa: E402,F401  (line E)
from app import models_engagement  # noqa: E402,F401  (Stage 2)
config = context.config
if config.config_file_name is not None:
    fileConfig(config.config_file_name)
# ConfigParser interpolates percent signs; preserve encoded URL components.
config.set_main_option("sqlalchemy.url", app_config.DATABASE_URL.replace("%", "%%"))
target_metadata = Base.metadata


def run_migrations_offline():
    context.configure(url=app_config.DATABASE_URL, target_metadata=target_metadata,
                      literal_binds=True, dialect_opts={"paramstyle": "named"})
    with context.begin_transaction():
        context.run_migrations()


def run_migrations_online():
    connectable = engine_from_config(
        config.get_section(config.config_ini_section, {}),
        prefix="sqlalchemy.", poolclass=pool.NullPool)
    with connectable.connect() as connection:
        sqlite = connection.dialect.name == "sqlite"
        context.configure(connection=connection, target_metadata=target_metadata,
                          transactional_ddl=True if sqlite else None)
        with context.begin_transaction():
            # In legacy mode sqlite3 delays BEGIN until the first DML. Include
            # the first DDL and all subsequent revision stamps in this transaction.
            if sqlite and not connection.connection.driver_connection.in_transaction:
                connection.exec_driver_sql("BEGIN")
            context.run_migrations()


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
