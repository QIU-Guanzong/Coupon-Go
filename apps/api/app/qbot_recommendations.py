"""Bounded interpretation of shopping questions for catalogue-only answers."""
from dataclasses import dataclass
from decimal import Decimal
import re
from typing import Annotated, Literal

from pydantic import BaseModel, Field, field_validator

from .qbot_places import PlaceLookup, named_place, place_lookup, saved_place

_FLASH = re.compile(r"秒[殺杀]|[閃闪][購购]|^限[時时][？?]?$|限[時时](?:搶購|抢购|優惠|优惠|券|活動|活动)|flash (?:sales?|deals?|coupons?)", re.I)
_PKG = re.compile(r"套餐|\b(?:packages?|set meals?)\b", re.I)
_ANALYSIS = re.compile(r"比較|比较|對比|对比|分析|最抵|划算|推介|推薦|推荐|有咩|有冇|有嗎|有没有|有什麼|有什么|想食|想吃|"
                       r"\b(?:compare|recommend|best value|find|which|looking for)\b", re.I)
_EXPLICIT_ANALYSIS = re.compile(r"比較|比较|對比|对比|分析|最抵|划算|推介|推薦|推荐|"
                                r"\b(?:compare|recommend|best value|analysis)\b", re.I)
_PREFERENCE_SIGNAL = re.compile(r"喜[歡欢]|[鍾钟]意|偏好|想食|想吃|改食|改吃|[換换]成|唔食|不[吃食要]|"
                                r"\b(?:prefer|like|avoid|looking for|switch to)\b", re.I)
_NEGATION = re.compile(r"唔[食要鍾]|不[吃食要喜]|別|别|避免|\b(?:no|avoid|without|not)\b", re.I)
_CLEAR = re.compile(r"不限口味|[沒没]有偏好|任何口味|\b(?:any cuisine|no preference)\b", re.I)
_USAGE = re.compile(r"退款|[積积]分|點樣用|怎麼用|怎么用|點樣[買搶]|如何[搶抢領领买買]|過敏|过敏|"
                    r"\b(?:refund|points|allerg\w*|how to|how do i)\b", re.I)
_PARTY = re.compile(r"(?<!\d)([1-9]\d?|[一二三四五六七八九十兩两双雙])\s*(?:[個个]?人(?!均)|位(?![數数碼码])|\bpeople\b|"
                    r"\bpersons?\b|\bdiners?\b)", re.I)
_FOR_PARTY = re.compile(r"\bfor\s+([1-9]\d?)\b", re.I)
_PARTY_RANGE = re.compile(r"\d+\s*(?:至|到|[-–]|to)\s*\d+\s*(?:[個个]?人|位|people|diners)", re.I)
_HK_PARTY_IDIOM_RULES: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"一家四口|四人幫|四人帮"), "4人"),
    (re.compile(r"一家三口|三口子|三人行"), "3人"),
    (
        re.compile(
            r"二人世界|撐枱腳|撑台脚|撐檯腳|撑檯腳|兩公婆|两公婆|拍拖|情侶|情侣|雙人|双人|\bcouple\b",
            re.I,
        ),
        "2人",
    ),
    (
        re.compile(
            r"一人前|獨食|独食|自己食|一個人(?!均)|一个人(?!均)|\bsolo\s+dining\b",
            re.I,
        ),
        "1人",
    ),
)
_HK_COLLOQUIAL_MONEY: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"(?<![一二兩两三四五六七八九十\d])半百"), "HK$50"),
    (re.compile(r"(?:一|1)[舊旧]半"), "HK$150"),
    (re.compile(r"(?:兩|两|二|2)[舊旧]半"), "HK$250"),
    (re.compile(r"(?:三|3)[舊旧]半"), "HK$350"),
    (re.compile(r"(?:四|4)[舊旧]半"), "HK$450"),
    (re.compile(r"(?:五|5)[舊旧]半"), "HK$550"),
    (re.compile(r"(?:六|6)[舊旧]半"), "HK$650"),
    (re.compile(r"(?:七|7)[舊旧]半"), "HK$750"),
    (re.compile(r"(?:八|8)[舊旧]半"), "HK$850"),
    (re.compile(r"(?:九|9)[舊旧]半"), "HK$950"),
    (re.compile(r"(?:一|1)[舊旧]水"), "HK$100"),
    (re.compile(r"(?:兩|两|二|2)[舊旧]水"), "HK$200"),
    (re.compile(r"(?:三|3)[舊旧]水"), "HK$300"),
    (re.compile(r"(?:四|4)[舊旧]水"), "HK$400"),
    (re.compile(r"(?:五|5)[舊旧]水"), "HK$500"),
    (re.compile(r"(?:六|6)[舊旧]水"), "HK$600"),
    (re.compile(r"(?:七|7)[舊旧]水"), "HK$700"),
    (re.compile(r"(?:八|8)[舊旧]水"), "HK$800"),
    (re.compile(r"(?:九|9)[舊旧]水"), "HK$900"),
    (re.compile(r"(?:一|1)千蚊"), "HK$1000"),
)
_DIGITS_MAN = re.compile(
    r"(?:(?:US|HK)\$|USD|HKD|RMB|CNY|港[幣币]|[€£¥￥])?\s*(\d{1,6}(?:\.\d{1,2})?)\s*蚊",
    re.I,
)
_CEILING_PREFIX = re.compile(r"唔[過过]")
_CEILING_SUFFIX = re.compile(r"(?:[樓楼]下|封[頂顶])")


def _replace_digits_man(match: re.Match[str]) -> str:
    prefix = match.group(0)[: match.start(1) - match.start(0)].upper()
    if any(fx in prefix for fx in ("US$", "USD", "RMB", "CNY", "€", "£", "¥", "￥")):
        return match.group(0)
    return f"HK${match.group(1)}"


def normalize_hk_money(text: str) -> str:
    """Normalize HK Cantonese colloquial currency & ceiling phrases into standard HK$ tokens."""
    out = text
    for pattern, repl in _HK_COLLOQUIAL_MONEY:
        out = pattern.sub(repl, out)
    out = _DIGITS_MAN.sub(_replace_digits_man, out)
    out = _CEILING_PREFIX.sub("不超過", out)
    out = _CEILING_SUFFIX.sub("以下", out)
    return out


_MONEY = r"(?:HK\$|HKD|港[幣币])?\s*([0-9]{1,8}(?:\.[0-9]{1,2})?)(?![\d.,])\s*(?:港元|元)?"
_TOTAL = re.compile(r"(?:[總总][預预]算|(?:全份|整份)[預预]算|total budget)\s*(?:[:：≤]|不超[過过]|under|of|是)?\s*" + _MONEY, re.I)
_PER_PERSON = re.compile(r"(?:人均|每人|per person)\s*(?:[預预]算|budget)?\s*"
                         r"(?:under|不超[過过]|[:：≤])?\s*" + _MONEY, re.I)
_UNSCOPED = re.compile(r"(?:[預预]算|budget)\s*(?:[:：≤]|不超[過过]|under|of|是)?\s*" + _MONEY, re.I)
_BUDGET_CHANGE = re.compile(r"(?:[預预]算\s*(?:改[為为做成到]|加[到至]|減[到至]|降[到至])|"
                            r"budget\s+(?:to|is now))\s*" + _MONEY, re.I)
_BUDGET = re.compile(r"[預预]算|上限|不超[過过]|\$\s*\d|[＄￥]|HKD\s*\d|\b(?:budget|under\s+\d|USD|RMB|CNY)\b", re.I)
_PRICE_RANGE = re.compile(r"\d\s*(?:至|到|[-–]|to)\s*(?:HK\$|HKD|港[幣币])?\s*\d", re.I)
_OTHER_CURRENCY = re.compile(r"\b(?:USD|RMB|CNY|GBP|EUR|JPY|US\$)\b|美元|美金|人民[幣币]|台幣|臺幣|日圓|[€£¥]", re.I)
_ENDS_TODAY = re.compile(r"(?:今日|今天)\s*(?:到期|截止|[結结]束)|\b(?:ending|expiring) today\b", re.I)
_NO_BUDGET = re.compile(r"不限[預预]算|[預预]算不限|不設上限|\b(?:no budget limit|any budget)\b", re.I)
_NO_DISTRICT = re.compile(r"不限地[區区]|地[區区]不限|\b(?:any district|any area)\b", re.I)
_CITYWIDE_FLASH = re.compile(r"全港|\b(?:citywide|all of Hong Kong)\b", re.I)
_NO_PARTY = re.compile(r"不限人[數数]|人[數数]不限|\bany party size\b", re.I)
_NO_SLOT = re.compile(r"不限時段|不限时段|隨時|随时|任何時段|任何时段|\b(?:anytime|any time|all day)\b", re.I)
_BUDGET_SCOPE = re.compile(r"^(整份|全份|[總总][預预]算|total|whole package|每人|人均|per person)[。.!！?？]?$", re.I)
_FOLLOW_UP = re.compile(r"^(?:仲有|[還还]有|再推介|再推[薦荐]|再[搵找]|再比較|more options|any others)", re.I)
_SHOPS = re.compile(r"商[戶户]|餐[廳厅]|\b(?:shops?|stores?|restaurants?)\b", re.I)
_PARTY_DIGITS = dict(zip("一二三四五六七八九十", range(1, 11)))
_SLOTS = {
    "lunch": ("午市", "午餐", "食晏", "商務午市", "lunch", "midday"),
    "tea": ("下午茶", "茶餐", "嘆茶", "叹茶", "afternoon tea", "tea time", "high tea"),
    "dinner": ("晚市", "晚餐", "晚飯", "晚饭", "dinner"),
    "late_night": ("宵夜", "夜宵", "late night", "supper"),
}
_SLOT_LABELS = {
    "lunch": ("午市", "Lunch"),
    "tea": ("下午茶", "Tea time"),
    "dinner": ("晚市", "Dinner"),
    "late_night": ("宵夜", "Late night"),
}
_SLOT_ALIASES = {
    alias.casefold(): key
    for key, terms in _SLOTS.items()
    for alias in (key, *terms)
}
_CUISINES = {
    "hotpot": ("火鍋", "火锅", "打邊爐", "打边炉", "邊爐", "边炉", "hotpot", "hot pot"),
    "sushi": ("壽司", "寿司", "omakase", "刺身", "sushi"),
    "dim_sum": ("點心", "点心", "飲茶", "饮茶", "茶樓", "茶楼", "dim sum"),
    "coffee": ("咖啡", "coffee", "café", "cafe"),
    "vegetarian": ("素食", "齋菜", "斋菜", "vegetarian"),
    "cantonese": ("粵菜", "粤菜", "廣東菜", "广东菜", "cantonese"),
    "seafood": ("海鮮", "海鲜", "seafood"),
    "bbq": ("日式燒肉", "日式烧肉", "燒肉", "烧肉", "韓燒", "韩烧", "烤肉", "bbq", "yakiniku"),
    "western": ("西餐", "牛扒", "鋸扒", "锯扒", "扒房", "意粉", "steak", "steakhouse", "western", "pasta"),
    "buffet": ("放題", "放题", "自助餐", "任食", "buffet", "all you can eat"),
    "dessert": ("甜品", "糖水", "蛋糕", "烘焙", "雪糕", "dessert", "desserts", "bakery"),
    "japanese": ("日本菜", "日式", "日料", "japanese"),
    "korean": ("韓國菜", "韩国菜", "韓式", "韩式", "korean"),
    "thai": ("泰國菜", "泰国菜", "泰式", "thai"),
    "sichuan": ("川菜", "四川", "sichuan", "szechuan"),
}
_LABELS = {
    "hotpot": ("火鍋", "Hot pot"), "sushi": ("壽司", "Sushi"),
    "dim_sum": ("點心", "Dim sum"), "coffee": ("咖啡", "Coffee"),
    "vegetarian": ("素食", "Vegetarian"), "cantonese": ("粵菜", "Cantonese"),
    "seafood": ("海鮮", "Seafood"), "bbq": ("燒肉", "BBQ"),
    "western": ("西餐牛扒", "Western & Steak"), "buffet": ("放題自助餐", "Buffet"),
    "dessert": ("甜品糖水", "Dessert"), "japanese": ("日式", "Japanese"),
    "korean": ("韓式", "Korean"), "thai": ("泰式", "Thai"),
    "sichuan": ("川菜", "Sichuan"),
}


Cuisine = Literal[
    "hotpot", "sushi", "dim_sum", "coffee", "vegetarian", "cantonese",
    "seafood", "bbq", "western", "buffet", "dessert",
    "japanese", "korean", "thai", "sichuan",
]
MealSlot = Literal["lunch", "tea", "dinner", "late_night"]
Money = Annotated[Decimal, Field(ge=0, max_digits=10, decimal_places=2)]


class ShoppingContext(BaseModel):
    today: bool = False
    walk_in: bool = False
    no_service: bool = False
    refundable: bool = False
    package: bool = False
    district: str | None = Field(default=None, max_length=32)
    slot: MealSlot | None = None

    @field_validator("slot", mode="before")
    @classmethod
    def _normalize_slot(cls, value):
        if value is None:
            return None
        if isinstance(value, str):
            cleaned = value.strip().casefold()
            if not cleaned:
                return None
            return _SLOT_ALIASES.get(cleaned, value)
        return value
    people: int | None = Field(default=None, ge=1, le=99)
    total: Money | None = None
    per_person: Money | None = None
    likes: tuple[Cuisine, ...] = Field(default=(), max_length=len(_CUISINES))
    dislikes: tuple[Cuisine, ...] = Field(default=(), max_length=len(_CUISINES))
    needs_people: bool = False
    needs_budget: bool = False
    pending_budget: Money | None = None


@dataclass(frozen=True)
class OfferSearch:
    kind: str
    context: ShoppingContext
    place: PlaceLookup | None = None
    ending_today: bool = False


def _keywords(text):
    if _CLEAR.search(text):
        return (), ()
    # Longest-match span consumption prevents '日式燒肉' from double-matching '日式' (japanese) + '燒肉' (bbq).
    candidates: list[tuple[int, int, str, re.Match[str]]] = []
    for key, words in _CUISINES.items():
        for word in words:
            pattern = re.escape(word)
            if word[0].isascii():
                pattern = rf"\b{pattern}\b"
            for m in re.finditer(pattern, text, re.I):
                candidates.append((m.end() - m.start(), -m.start(), key, m))
    candidates.sort(reverse=True)
    occupied = [False] * len(text)
    chosen_by_key: dict[str, re.Match[str]] = {}
    for _, _, key, m in candidates:
        s, e = m.start(), m.end()
        if any(occupied[s:e]):
            continue
        for idx in range(s, e):
            occupied[idx] = True
        prev = chosen_by_key.get(key)
        if prev is None or m.start() >= prev.start():
            chosen_by_key[key] = m
    likes, dislikes = [], []
    for key in _CUISINES:
        match = chosen_by_key.get(key)
        if match is not None:
            context = re.split(r"[,，。；;.!?]|\b(?:but|instead|prefer|switch to)\b|但|想食|想吃|改食|改吃|偏好",
                               text[:match.start()], flags=re.I)[-1][-24:]
            (dislikes if _NEGATION.search(context) else likes).append(key)
    return tuple(likes), tuple(dislikes)


def _last(pattern, message):
    return next(reversed(list(pattern.finditer(message))), None)


def detect_slot(text: str) -> MealSlot | None:
    best: tuple[int, MealSlot] | None = None
    for key, words in _SLOTS.items():
        for word in words:
            pattern = rf"\b{re.escape(word)}\b" if word[0].isascii() else re.escape(word)
            for match in re.finditer(pattern, text, re.I):
                if best is None or match.start() >= best[0]:
                    best = (match.start(), key)  # type: ignore[assignment]
    return best[1] if best else None


def normalize_hk_party_idioms(text: str) -> str:
    """Append canonical '<N>人' token for unambiguous HK party idioms when no explicit party count exists."""
    if not text:
        return text
    if _PARTY.search(text) or _FOR_PARTY.search(text) or _PARTY_RANGE.search(text) or _NO_PARTY.search(text):
        return text
    for pattern, canonical in _HK_PARTY_IDIOM_RULES:
        if pattern.search(text):
            return f"{text} {canonical}"
    return text


def _updates(message, previous):
    changes = {}
    bool_rules = (
        (
            "today",
            r"今日可用|今天可用|即日可用|\bavailable\s+today\b",
            r"不限今日|改日用|唔使今日|\bany\s+day\b",
        ),
        (
            "walk_in",
            r"免預約|免预约|免訂座|免订座|唔使\s*(?:book|預約|预约|訂座|订座)|不用預約|不用预约|毋須預約|毋须预约|無需預約|无需预约|\bwalk[\s-]?in\b|\bno\s+(?:booking|reservation)(?:\s+(?:needed|required))?\b",
            r"可預約|可预约|不限預約|不限预约|要預約都得|\ballow\s+booking\b|\bbooking\s+(?:ok|allowed)\b",
        ),
        (
            "no_service",
            r"免加一|免服務費|免服务费|\bno\s+service\s+(?:fee|charge)\b",
            r"不限加一|可加一|\bservice\s+fee\s+ok\b",
        ),
        (
            "refundable",
            r"隨時退|随时退|\brefundable\b",
            r"不限隨時退|不限随时退|唔使隨時退|不用隨時退|\bany\s+refund\s+policy\b|\bnon[\s-]?refundable\s+ok\b",
        ),
    )
    for field, pos_pattern, neg_pattern in bool_rules:
        if re.search(neg_pattern, message, re.I):
            changes[field] = False
        elif re.search(pos_pattern, message, re.I):
            changes[field] = True
    district = named_place(message)
    if district or _NO_DISTRICT.search(message):
        changes["district"] = district[0] if district and not _NO_DISTRICT.search(message) else None
    slot = detect_slot(message)
    if _NO_SLOT.search(message):
        changes["slot"] = None
    elif slot is not None:
        changes["slot"] = slot
    party_msg = normalize_hk_party_idioms(message)
    party = _last(_PARTY, party_msg) or _last(_FOR_PARTY, party_msg)
    if _PARTY_RANGE.search(message):
        changes.update(people=None, needs_people=True)
    elif party or _NO_PARTY.search(message):
        label = party[1] if party else ""
        people = int(label) if label.isascii() and label.isdigit() else _PARTY_DIGITS.get(label, 2)
        changes.update(people=None if _NO_PARTY.search(message) else people, needs_people=False)

    money_msg = normalize_hk_money(message)
    total, each = _last(_TOTAL, money_msg), _last(_PER_PERSON, money_msg)
    scope = _BUDGET_SCOPE.fullmatch(message.strip())
    if _NO_BUDGET.search(message):
        changes.update(total=None, per_person=None, needs_budget=False, pending_budget=None)
    elif _OTHER_CURRENCY.search(message) or (_BUDGET.search(money_msg)
                                            and _PRICE_RANGE.search(_PARTY_RANGE.sub("", money_msg))):
        changes.update(total=None, per_person=None, needs_budget=True, pending_budget=None)
    elif total or each:
        changes.update(total=Decimal(total[1]) if total else None,
                       per_person=Decimal(each[1]) if each else None,
                       needs_budget=False, pending_budget=None)
    elif scope and previous.pending_budget is not None:
        each = scope[1].casefold() in ("每人", "人均", "per person")
        changes.update(total=None if each else previous.pending_budget,
                       per_person=previous.pending_budget if each else None,
                       needs_budget=False, pending_budget=None)
    elif _BUDGET.search(money_msg):
        amendment = _last(_BUDGET_CHANGE, money_msg)
        if amendment and (previous.total is None) != (previous.per_person is None):
            amount = Decimal(amendment[1])
            changes.update(total=amount if previous.total is not None else None,
                           per_person=amount if previous.per_person is not None else None,
                           needs_budget=False, pending_budget=None)
        else:
            pending = amendment or _last(_UNSCOPED, money_msg)
            changes.update(total=None, per_person=None, needs_budget=True,
                           pending_budget=Decimal(pending[1]) if pending else None)

    likes, dislikes = _keywords(message)
    if dislikes and not likes:
        likes = tuple(like for like in previous.likes if like not in dislikes)
    if likes or dislikes or _CLEAR.search(message):
        changes.update(likes=likes, dislikes=dislikes)
    return changes


def _previous_context(question):
    if question.shopping_context is not None:
        return question.shopping_context
    context = ShoppingContext()
    for turn in question.history:
        if turn.role != "user" or _USAGE.search(turn.text) or _FLASH.search(turn.text):
            continue
        changes = _updates(turn.text, context)
        if context.package or _PKG.search(turn.text) or _PREFERENCE_SIGNAL.search(turn.text):
            context = context.model_copy(update={**changes, "package": True})
        elif "district" in changes:
            context = context.model_copy(update={"district": changes["district"]})
    return context


def request_for(question, comparison):
    message = question.message
    if _USAGE.search(message):
        return None
    previous = _previous_context(question)
    changes = _updates(message, previous)
    if _FLASH.search(message):
        place = place_lookup(question)
        if _NO_DISTRICT.search(message) or _CITYWIDE_FLASH.search(message):
            place = None
            changes["district"] = None
        elif place and place.position is not None and not named_place(message):
            changes["district"] = None
        district = changes.get("district", previous.district)
        if place is None and (saved := saved_place(district)):
            place = PlaceLookup(place=saved)
        return OfferSearch("coupon", ShoppingContext(
            district=district, likes=changes.get("likes", ()),
            dislikes=changes.get("dislikes", ())),
            place, bool(_ENDS_TODAY.search(message)))

    place = place_lookup(question)
    if place and place.offer in ("coupon", "any") and not _PKG.search(message):
        return None
    if comparison:
        changes.update(people=comparison[0], needs_people=False)
    if question.comparison_form:
        changes.update(total=changes.get("total"), per_person=None, needs_budget=False,
                       pending_budget=None, likes=(), dislikes=())
    if question.preference:
        changes.update(likes=(question.preference,), dislikes=())
    slot_only_deal = (
        place is None
        and not _SHOPS.search(message)
        and (
            "slot" in changes
            or previous.slot is not None
            or changes.get("walk_in") is True
            or changes.get("refundable") is True
        )
        and bool(_ANALYSIS.search(message) or re.search(r"優惠|优惠|精選|精选|\bdeals?\b|\boffers?\b", message, re.I))
    )
    explicit = (comparison or question.preference or question.comparison_form
                or (_PKG.search(message) and (_ANALYSIS.search(message) or changes))
                or (_PREFERENCE_SIGNAL.search(message) and ("likes" in changes))
                or slot_only_deal
                or _CLEAR.search(message))
    if not explicit and not (previous.package and not _SHOPS.search(message)
                             and (changes or _FOLLOW_UP.search(message) or _PKG.search(message))):
        return None

    if (place and not previous.package and not comparison and not question.preference
            and not question.comparison_form and not (
                _EXPLICIT_ANALYSIS.search(message) or _BUDGET.search(normalize_hk_money(message))
                or _PREFERENCE_SIGNAL.search(message) or "people" in changes
                or changes.get("walk_in") is True or changes.get("refundable") is True)):
        return None  # A simple "packages nearby" still opens shop discovery.
    if place and place.position is not None and not named_place(message):
        changes["district"] = None
    context = previous.model_copy(update={**changes, "package": True})
    if "district" in changes and changes["district"] is None and not (place and place.position):
        place = None
    if place is None and (district := saved_place(context.district)):
        place = PlaceLookup(place=district)
    return OfferSearch("package", context, place)


def match_terms(keys):
    return [tuple(word.casefold() for word in _CUISINES[key]) for key in keys]


def slot_terms(slot: MealSlot | None) -> tuple[str, ...]:
    if slot is None:
        return ()
    return tuple(word.casefold() for word in _SLOTS.get(slot, ()))


def conflicting_slot_terms(slot: MealSlot | None) -> tuple[str, ...]:
    if slot is None:
        return ()
    exclusive_markers = {
        "lunch": ("午市限定", "午市專享", "lunch only"),
        "tea": ("下午茶限定", "下午茶專享", "tea time only", "afternoon tea only"),
        "dinner": ("晚市限定", "晚市專享", "dinner only"),
        "late_night": ("宵夜限定", "宵夜專享", "late night only"),
    }
    return tuple(
        term.casefold()
        for other, markers in exclusive_markers.items()
        if other != slot
        for term in markers
    )


def slot_label(slot: MealSlot | None, english: bool) -> str | None:
    if slot is None or slot not in _SLOT_LABELS:
        return None
    return _SLOT_LABELS[slot][int(english)]


def preference_summary(search, english):
    language = int(english)
    details = []
    slot = getattr(search, "slot", None)
    if slot in _SLOT_LABELS:
        details.append(f"Time: {_SLOT_LABELS[slot][1]}" if english else f"時段：{_SLOT_LABELS[slot][0]}")
    if getattr(search, "walk_in", False):
        details.append("Walk-in" if english else "免預約")
    if getattr(search, "refundable", False):
        details.append("Refundable anytime" if english else "隨時退")
    if getattr(search, "no_service", False):
        details.append("No service fee" if english else "免加一")
    if getattr(search, "today", False):
        details.append("Available today" if english else "今日可用")
    if search.likes:
        details.append(("Looks for " if english else "偏好") +
                       " / ".join(_LABELS[key][language] for key in search.likes))
    if search.dislikes:
        details.append(("Excludes listings mentioning " if english else "排除標示") +
                       " / ".join(_LABELS[key][language] for key in search.dislikes))
    return " · ".join(details)
