"""Public offers available at a branch."""
from sqlalchemy import case, func, or_, select
from sqlalchemy.orm import aliased

from . import models


def live_coupons(db, now):
    coupon = models.Coupon
    return db.query(coupon).filter(
        coupon.status == "active", coupon.valid_from <= now,
        coupon.valid_to > now, coupon.is_points_exchange.is_(False))


def coupon_applies_to_branch(coupon_id, branch_id):
    scope = models.CouponBranch
    assignments = select(scope.id).where(scope.coupon_id == coupon_id).correlate_except(scope)
    return or_(~assignments.exists(),
               assignments.where(scope.branch_id == branch_id).exists())


def live_packages(db, now):
    package = models.Package
    return db.query(package).filter(
        package.status == "active", package.valid_from <= now,
        package.valid_to > now, package.stock_left > 0)


def package_applies_to_branch(branch_id, *, allow_merchant_pin=False):
    # Purchases require one current template, or one legacy template when
    # there is no current one. Superseded templates are for issued vouchers.
    package = models.Package
    template = aliased(models.Coupon)
    is_current = template.is_package_template.is_(True)
    is_legacy = template.is_package_template.is_(None)
    current_count = func.count(case((is_current, 1)))
    legacy_count = func.count(case((is_legacy, 1)))
    chosen = (select(case(
                  (current_count == 1, func.max(case((is_current, template.id)))),
                  ((current_count == 0) & (legacy_count == 1),
                   func.max(case((is_legacy, template.id))))))
              .where(template.package_id == package.id, template.kind == "package")
              .correlate(package).scalar_subquery())
    coupon = models.Coupon
    scope = coupon_applies_to_branch(coupon.id, branch_id)
    if allow_merchant_pin:
        scope = or_(branch_id.is_(None), scope)
    return (select(coupon.id).where(coupon.id == chosen, coupon.shop_id == package.shop_id, scope)
            .correlate_except(coupon).exists())
