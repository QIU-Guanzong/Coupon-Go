"""Dining facts shared by the catalogue, search suggestions and QBot."""
from datetime import timedelta
from decimal import Decimal, ROUND_HALF_UP
import json
import re

from .timeutil import utcnow

_HK = timedelta(hours=8)
_DAY = timedelta(days=1)
_DAYS = "一二三四五六日"
_RANGE = re.compile(r"([01]?\d|2[0-3]):([0-5]\d)\s*[-–—~至]\s*([01]?\d|2[0-3]):([0-5]\d)")


# Published general holidays, in addition to Sundays. Source: Hong Kong 1823
# https://www.1823.gov.hk/common/ical/en.json (2025–2027 editions).
_HK_HOLIDAYS = {
    2025: {101, 129, 130, 131, 404, 418, 419, 421, 501, 505, 531, 701, 1001, 1007, 1029, 1225, 1226},
    2026: {101, 217, 218, 219, 403, 404, 406, 407, 501, 525, 619, 701, 926, 1001, 1019, 1225, 1226},
    2027: {101, 206, 208, 209, 326, 327, 329, 405, 501, 513, 609, 701, 916, 1001, 1008, 1225, 1227},
}


def _allowed_day(day, slot, rules, visit_day):
    if rules.get("holiday") is False or re.search(r"(?:公眾)?假期(?:除外|不適用)", slot):
        dates = _HK_HOLIDAYS.get(visit_day.year)
        if dates is None or visit_day.weekday() == 6 or visit_day.month * 100 + visit_day.day in dates:
            return False
    if rules.get("weekday_only") and day.weekday() > 4:
        return False
    match = re.search(r"(?:星期|週|周)([一二三四五六日天])((?:\s*[至到–—~、及和與,-]?\s*(?:星期|週|周)?[一二三四五六日天])*)", slot)
    if match:
        previous = _DAYS.index(match[1].replace("天", "日"))
        allowed = {previous}
        for separator, label in re.findall(r"([至到–—~、及和與,-]?)\s*(?:星期|週|周)?([一二三四五六日天])", match[2]):
            current = _DAYS.index(label.replace("天", "日"))
            if separator in ("至", "到", "–", "—", "~", "-"):
                allowed.update((previous + i) % 7 for i in range((current - previous) % 7 + 1))
            else:
                allowed.add(current)
            previous = current
        return day.weekday() in allowed
    if "週末" in slot or "周末" in slot:
        return day.weekday() >= 5
    return True


def _availability(rules, valid_from, valid_to, stock, now):
    midnight = (now + _HK).replace(hour=0, minute=0, second=0, microsecond=0) - _HK
    start = max(now, valid_from or now)
    end = min(midnight + _DAY, valid_to or midnight + _DAY)
    if not stock or stock < 0 or start >= end:
        return False, False
    slots = rules.get("time_slots") or []
    visit_day = midnight + _HK
    if not slots:
        today = _allowed_day(visit_day, "", rules, visit_day)
        return today, today and start == now
    today = False
    for origin in (midnight - _DAY, midnight):
        for slot in slots if isinstance(slots, list) else [slots]:
            if not isinstance(slot, str) or not _allowed_day(origin + _HK, slot, rules, visit_day):
                continue
            for match in _RANGE.finditer(slot):
                h, m, eh, em = map(int, match.groups())
                left = origin + timedelta(hours=h, minutes=m)
                right = origin + timedelta(hours=eh, minutes=em)
                if right <= left:
                    right += _DAY
                if max(start, left) < min(end, right):
                    today = True
                    if start == now and left <= now < right:
                        return True, True
    return today, False


def dining_decision(raw_rules, price, original, people, valid_from, valid_to, stock, *, now=None):
    try:
        rules = json.loads(raw_rules) if isinstance(raw_rules, str) else raw_rules
    except ValueError:
        rules = {}
    rules = rules if isinstance(rules, dict) else {}
    notes = []
    for field in ("includes", "excludes", "service_charge_note"):
        value = rules.get(field)
        notes.extend(v for v in (value if isinstance(value, list) else [value]) if isinstance(v, str))
    text = " ".join(notes)
    included = rules.get("includes")
    if not isinstance(included, list):
        included = [included]
    fee_included = any(note.strip() in ("加一服務費", "服務費", "加一", "10%服務費")
                       for note in included if isinstance(note, str))
    # Only fee clauses establish the rate and its basis. A discount or a
    # booking restriction elsewhere in the terms does not change the bill.
    fee_terms = " ".join(clause for note in notes for clause in re.split(r"[；;。]", note)
                         if re.search(r"加一|服務費|service (?:fee|charge)", clause, re.I))
    conditional = bool(re.search(r"假期|星期[一二三四五六日天]|週末|周末|平日", fee_terms))
    free = not conditional and (fee_included or bool(re.search(
        r"免(?:收)?(?:加一|服務費)|已包(?:全數)?(?:加一|服務費)|no service (?:fee|charge)", fee_terms, re.I)))
    fee = Decimal(0)
    basis = None
    if not conditional and not free and re.search(r"加一|10\s*%", fee_terms):
        basis = original if "原價" in fee_terms else price
        if basis is not None:
            fee = (Decimal(str(basis)) / 10).quantize(Decimal(".01"), ROUND_HALF_UP)
    headcount = max(1, people or 1)
    tea = re.search(r"(?:茶芥|茶位)(?:費)?[（(\s]*(?:每位|每人)\s*(?:HK)?\$\s*(\d+(?:\.\d+)?)", text)
    required = fee + (Decimal(tea[1]) * headcount if tea else 0)
    total = Decimal(str(price)) + required if price is not None else None
    today, available_now = _availability(rules, valid_from, valid_to, stock, now or utcnow())
    return {"today": today, "available_now": available_now,
            "walk_in": rules.get("need_booking") is False,
            "no_service": free, "fees_confirmed": free or basis is not None,
            "required_extra": float(required), "service_charge": float(fee),
            "optional_extras": [n for n in notes if re.search(r"升級|特飲另加|打包盒|可選|加購", n)],
            "total_hkd": float(total) if total is not None else None,
            "per_person_hkd": float((total / headcount).quantize(Decimal(".01"), ROUND_HALF_UP))
            if total is not None else None}


def _branch_scope(decision, assigned, eligible):
    if assigned is None:
        scope = "unknown"
    elif assigned:
        scope = "selected"
        if not eligible:
            decision.update(today=False, available_now=False)
    else:
        scope = "all"
    return {**decision, "branch_scope": scope, "branch_ids": sorted(eligible) if assigned else []}


def package_decision(p, assigned=None, eligible=()):
    decision = dining_decision(p.usage_rules, p.package_price, p.original_price, p.person_count,
                               p.valid_from, p.valid_to, p.stock_left if p.status == "active" else 0)
    return _branch_scope(decision, assigned, eligible)


def coupon_decision(c, package, assigned, eligible):
    if package is not None and c.kind == "package" and c.shop_id == package.shop_id:
        return package_decision(package, assigned, eligible)
    # A discount or a free claim alone does not establish the cost of a meal.
    decision = dining_decision(c.usage_rules, c.discount_price if c.coupon_type == "Price" else None,
                               c.regular_price, 1, c.valid_from, c.valid_to,
                               c.remaining if c.status == "active" else 0)
    return _branch_scope(decision, assigned, eligible)
