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
_WEEKDAY_EXPR = re.compile(
    r"(?:星期|週|周)([一二三四五六日天])((?:\s*[至到–—~、及和與,-]?\s*(?:星期|週|周)?[一二三四五六日天])*)"
)
_FEE_CLAUSE_RE = re.compile(
    r"加一|服務費|小費|附加費|單次明碼實價|無(?:隱藏|額外)?收費|service (?:fee|charge)|no (?:tips?|extra fees?)",
    re.I,
)
_WAIVE_RE = re.compile(
    r"免(?:收)?(?:加一|服務費|小費|附加費)|已包(?:全數)?(?:加一|服務費)|單次明碼實價(?:收費)?|"
    r"無(?:隱藏|額外)?(?:收費|附加費)|no service (?:fee|charge)|no (?:tips?|extra fees?)",
    re.I,
)
_CHARGE_RE = re.compile(r"加一|10\s*%")
_DAY_COND_RE = re.compile(r"假期|(?:星期|週|周)[一二三四五六日天]|週末|周末|平日")


# Published general holidays, in addition to Sundays. Source: Hong Kong 1823
# https://www.1823.gov.hk/common/ical/en.json (2025–2028 editions).
_HK_HOLIDAYS = {
    2025: {101, 129, 130, 131, 404, 418, 419, 421, 501, 505, 531, 701, 1001, 1007, 1029, 1225, 1226},
    2026: {101, 217, 218, 219, 403, 404, 406, 407, 501, 525, 619, 701, 926, 1001, 1019, 1225, 1226},
    2027: {101, 206, 208, 209, 326, 327, 329, 405, 501, 513, 609, 701, 916, 1001, 1008, 1225, 1227},
    2028: {101, 126, 127, 128, 404, 414, 415, 417, 501, 502, 529, 701, 1002, 1004, 1026, 1225, 1226},
}


def _parse_weekdays(text: str) -> set[int] | None:
    match = _WEEKDAY_EXPR.search(text)
    if not match:
        return None
    previous = _DAYS.index(match[1].replace("天", "日"))
    allowed = {previous}
    for separator, label in re.findall(r"([至到–—~、及和與,-]?)\s*(?:星期|週|周)?([一二三四五六日天])", match[2]):
        current = _DAYS.index(label.replace("天", "日"))
        if separator in ("至", "到", "–", "—", "~", "-"):
            allowed.update((previous + i) % 7 for i in range((current - previous) % 7 + 1))
        else:
            allowed.add(current)
        previous = current
    return allowed


def _is_hk_public_holiday(hk_day) -> bool:
    dates = _HK_HOLIDAYS.get(hk_day.year)
    return hk_day.weekday() == 6 or bool(dates and (hk_day.month * 100 + hk_day.day) in dates)


def _fee_clause_matches_day(clause: str, hk_day) -> tuple[bool, bool]:
    if not _DAY_COND_RE.search(clause):
        return False, True
    matched = False
    weekdays = _parse_weekdays(clause)
    if weekdays is not None and hk_day.weekday() in weekdays:
        matched = True
    if ("週末" in clause or "周末" in clause) and hk_day.weekday() >= 5:
        matched = True
    if "假期" in clause and _is_hk_public_holiday(hk_day):
        matched = True
    if "平日" in clause and hk_day.weekday() <= 4 and not _is_hk_public_holiday(hk_day):
        matched = True
    return True, matched


def _allowed_day(day, slot, rules, visit_day):
    raw_excludes = rules.get("excludes")
    excl_list = raw_excludes if isinstance(raw_excludes, list) else [raw_excludes]
    non_fee_excludes = " ".join(
        e for e in excl_list if isinstance(e, str) and not _FEE_CLAUSE_RE.search(e)
    )
    if (
        rules.get("holiday") is False
        or re.search(r"(?:公眾)?假期(?:除外|不適用)", slot)
        or re.search(r"(?:公眾)?假期(?:除外|不適用)", non_fee_excludes)
    ):
        dates = _HK_HOLIDAYS.get(visit_day.year)
        if visit_day.weekday() == 6 or (dates is not None and visit_day.month * 100 + visit_day.day in dates):
            return False
    if rules.get("weekday_only") and day.weekday() > 4:
        return False
    weekdays = _parse_weekdays(slot)
    if weekdays is not None:
        return day.weekday() in weekdays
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
    now_utc = now or utcnow()
    hk_now = now_utc + _HK
    notes = []
    for field in ("includes", "excludes", "service_charge_note"):
        value = rules.get(field)
        notes.extend(v for v in (value if isinstance(value, list) else [value]) if isinstance(v, str))
    text = " ".join(notes)
    included = rules.get("includes")
    if not isinstance(included, list):
        included = [included]
    fee_included = any(
        note.strip() in ("加一服務費", "服務費", "加一", "10%服務費")
        for note in included if isinstance(note, str)
    )
    # Only fee clauses establish the rate and its basis. A discount or a
    # booking restriction elsewhere in the terms does not change the bill.
    fee_clauses = [
        clause.strip()
        for note in notes
        for clause in re.split(r"[；;。]", note)
        if _FEE_CLAUSE_RE.search(clause)
    ]
    fee_terms = " ".join(fee_clauses)
    conditional = bool(_DAY_COND_RE.search(fee_terms))
    free = not conditional and (fee_included or bool(_WAIVE_RE.search(fee_terms)))
    fee = Decimal(0)
    fees_confirmed = False
    if free:
        fees_confirmed = True
    elif not conditional and _CHARGE_RE.search(fee_terms):
        basis = original if "原價" in fee_terms else price
        if basis is not None:
            fee = (Decimal(str(basis)) / 10).quantize(Decimal(".01"), ROUND_HALF_UP)
            fees_confirmed = True
    elif conditional:
        sub_clauses = [
            sub.strip()
            for clause in fee_clauses
            for sub in re.split(r"[，,]", clause)
            if sub.strip() and _FEE_CLAUSE_RE.search(sub)
        ]
        waive_subs = [s for s in sub_clauses if _WAIVE_RE.search(s)]
        charge_subs = [s for s in sub_clauses if not _WAIVE_RE.search(s) and _CHARGE_RE.search(s)]
        active_charge = next(
            (s for s in charge_subs if _fee_clause_matches_day(s, hk_now)[1]),
            None,
        )
        if active_charge is not None:
            basis = original if ("原價" in active_charge or "原價" in fee_terms) else price
            if basis is not None:
                fee = (Decimal(str(basis)) / 10).quantize(Decimal(".01"), ROUND_HALF_UP)
                fees_confirmed = True
        elif any(_fee_clause_matches_day(s, hk_now)[1] for s in waive_subs):
            fees_confirmed = True
        elif charge_subs and not waive_subs and all(_fee_clause_matches_day(s, hk_now)[0] for s in charge_subs):
            fees_confirmed = True

    headcount = max(1, people or 1)
    tea = re.search(r"(?:茶芥|茶位)(?:費)?[（(\s]*(?:每位|每人)\s*(?:HK)?\$\s*(\d+(?:\.\d+)?)", text)
    required = fee + (Decimal(tea[1]) * headcount if tea else 0)
    total = Decimal(str(price)) + required if price is not None else None
    today, available_now = _availability(rules, valid_from, valid_to, stock, now_utc)
    return {
        "today": today,
        "available_now": available_now,
        "walk_in": rules.get("need_booking") is False,
        "no_service": free,
        "fees_confirmed": fees_confirmed,
        "required_extra": float(required),
        "service_charge": float(fee),
        "optional_extras": [n for n in notes if re.search(r"升級|特飲另加|打包盒|可選|加購", n)],
        "total_hkd": float(total) if total is not None else None,
        "per_person_hkd": float((total / headcount).quantize(Decimal(".01"), ROUND_HALF_UP))
        if total is not None
        else None,
    }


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


def coupon_decision(c, package, assigned, eligible, *, parsed_rules=None):
    if package is not None and c.kind == "package" and c.shop_id == package.shop_id:
        return package_decision(package, assigned, eligible)
    # A discount or a free claim alone does not establish the cost of a meal.
    raw_rules = c.usage_rules if parsed_rules is None else parsed_rules
    decision = dining_decision(raw_rules, c.discount_price if c.coupon_type == "Price" else None,
                               c.regular_price, 1, c.valid_from, c.valid_to,
                               c.remaining if c.status == "active" else 0)
    return _branch_scope(decision, assigned, eligible)
