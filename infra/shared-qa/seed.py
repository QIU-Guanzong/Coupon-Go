"""Prepare synthetic accounts for the private, shared PostgreSQL environment."""
import os
import secrets

from sqlalchemy import text

from app import config, main, models, security  # main registers all models
from app.database import SessionLocal, engine
from app.models_line_f import ShopMember
from app.models_packages import Package
from app.seed import seed
from app.seed_showcase import seed_showcase
from seed_accounts import ACCOUNTS


def main_seed():
    if (engine.url.get_backend_name() != "postgresql"
            or engine.url.database != "coupon_go_shared_qa"
            or config.APP_ENV != "dev" or config.STRIPE_SECRET_KEY):
        raise SystemExit("Use the dedicated coupon_go_shared_qa database and payment simulator")
    passwords = {key: os.environ[f"QA_{key}_PASSWORD"] for key in ACCOUNTS}
    if len(set(passwords.values())) != len(passwords) or min(map(len, passwords.values())) < 16:
        raise SystemExit("Give each QA account a distinct generated password")

    with SessionLocal() as db:
        if db.scalar(text("SELECT current_database()")) != "coupon_go_shared_qa":
            raise SystemExit("Unexpected database")
        seed(db)
        seed_showcase(db)
        users = {}
        for key, (email, role) in ACCOUNTS.items():
            user = db.query(models.User).filter_by(email=email).one_or_none()
            if user is None:
                user = models.User(email=email, name="測試收銀員", role=role)
                db.add(user)
            user.password_hash = security.hash_password(passwords[key])
            if user.id is not None:
                user.token_version += 1
            users[key] = user
        for email in ("auditor@coupon-go.example", "support@coupon-go.example"):
            user = db.query(models.User).filter_by(email=email).one()
            user.password_hash = security.hash_password(secrets.token_urlsafe(32))
            user.token_version += 1
        db.flush()

        package = db.query(Package).filter_by(name="櫻花壽司雙人套餐").one()
        cashier = users["CASHIER"]
        if db.query(ShopMember).filter_by(shop_id=package.shop_id, user_id=cashier.id).one_or_none() is None:
            db.add(ShopMember(shop_id=package.shop_id, user_id=cashier.id, role="cashier",
                              status="active", added_by=users["MERCHANT"].id))
        db.commit()
        print(f"Shared QA ready: package_id={package.id}, shop_id={package.shop_id}")


if __name__ == "__main__":
    main_seed()
