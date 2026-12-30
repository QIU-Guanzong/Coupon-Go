"""Catalogue-backed Q仔 place lookup. Device coordinates never enter the AI prompt."""
import re
from dataclasses import dataclass

from .routers.nearby import published_shops

# Neighbourhood centres are search reference points, never shop coordinates.
_NEIGHBOURHOODS = (
    ("中環", "Central", 22.2845, 114.1580, ("ifc", "國金", "国金", "蘭桂坊", "兰桂坊", "lkf", "蘇豪", "苏豪", "soho", "pmq", "元創方", "置地", "landmark")),
    ("金鐘", "Admiralty", 22.2790, 114.1655, ("金钟", "太古廣場", "太古广场", "pacific place")),
    ("上環", "Sheung Wan", 22.2867, 114.1517, ("上环",)),
    ("灣仔", "Wan Chai", 22.2775, 114.1722, ("湾仔", "wanchai", "利東街", "利东街")),
    ("銅鑼灣", "Causeway Bay", 22.2804, 114.1858, ("铜锣湾", "cwb", "時代廣場", "时代广场", "times square", "希慎", "希慎廣場", "hysan", "崇光", "sogo", "皇室堡")),
    ("天后", "Tin Hau", 22.2827, 114.1917, ("炮台山", "fortress hill")),
    ("北角", "North Point", 22.2911, 114.2006, ()),
    ("太古", "Taikoo", 22.2867, 114.2175, ("太古城", "cityplaza", "鰂魚涌", "鲗鱼涌", "quarry bay")),
    ("堅尼地城", "Kennedy Town", 22.2818, 114.1281, ("坚尼地城", "西環", "西环")),
    ("尖沙咀", "Tsim Sha Tsui", 22.2976, 114.1722, ("尖沙嘴", "tst", "海港城", "harbour city", "k11", "k11 musea", "美麗華", "美丽华", "the one", "尖東", "尖东")),
    ("佐敦", "Jordan", 22.3049, 114.1717, ()),
    ("西九龍", "West Kowloon", 22.3042, 114.1605, ("西九", "west kowloon", "圓方", "圆方", "elements")),
    ("油麻地", "Yau Ma Tei", 22.3131, 114.1707, ()),
    ("旺角", "Mong Kok", 22.3190, 114.1694, ("mongkok", "朗豪坊", "langham place", "moko", "新世紀廣場")),
    ("太子", "Prince Edward", 22.3245, 114.1688, ()),
    ("深水埗", "Sham Shui Po", 22.3308, 114.1622, ("深水埔",)),
    ("紅磡", "Hung Hom", 22.3050, 114.1885, ("红磡", "黃埔", "黄埔", "whampoa")),
    ("九龍塘", "Kowloon Tong", 22.3373, 114.1745, ("九龙塘", "又一城", "festival walk")),
    ("九龍城", "Kowloon City", 22.3302, 114.1894, ("九龙城",)),
    ("九龍灣", "Kowloon Bay", 22.3235, 114.2140, ("九龙湾", "德福", "telford", "megabox")),
    ("觀塘", "Kwun Tong", 22.3121, 114.2263, ("观塘", "apm")),
    ("將軍澳", "Tseung Kwan O", 22.3074, 114.2599, ("将军澳", "tko")),
    ("沙田", "Sha Tin", 22.3828, 114.1882, ("shatin", "新城市廣場", "新城市广场", "new town plaza")),
    ("大埔", "Tai Po", 22.4500, 114.1650, ()),
    ("葵芳", "Kwai Fong", 22.3570, 114.1277, ("新都會廣場", "新都会广场", "metroplaza")),
    ("荃灣", "Tsuen Wan", 22.3714, 114.1189, ("荃湾", "荃新天地", "citywalk", "如心廣場")),
    ("屯門", "Tuen Mun", 22.3950, 113.9767, ("屯门",)),
    ("元朗", "Yuen Long", 22.4453, 114.0222, ("yoho", "形點", "形点")),
    ("東涌", "Tung Chung", 22.2890, 113.9410, ("东涌", "東薈城", "东荟城", "citygate")),
)
_REGIONS = (
    ("香港島", "Hong Kong Island", ("香港", "香港岛", "港島", "港岛", "hong kong island")),
    ("九龍", "Kowloon", ("九龍", "九龙", "kowloon")),
    ("新界", "New Territories", ("新界", "new territories")),
)
_CATEGORIES = (
    (("飲食", "饮食", "餐廳", "餐厅", "食肆", "美食", "食飯", "吃飯", "吃饭", "搵食",
      "有咩食", "有什麼吃", "有什么吃", "食咩好", "醫肚", "医肚", "嘆茶", "叹茶",
      "鋸扒", "锯扒", "食晏", "掃街", "扫街",
      "早餐", "早茶", "飲茶", "饮茶", "午餐", "午市", "下午茶", "茶餐", "晚餐", "晚市",
      "宵夜", "夜宵", "聚餐", "約飯", "约饭", "茶餐廳", "茶餐厅", "冰室", "燒味", "烧味",
      "燒肉", "烧肉", "放題", "放题", "自助餐", "甜品", "糖水", "好食", "必食",
      "打邊爐", "打边炉", "邊爐", "边炉",
      "food", "restaurant", "restaurants", "dining", "breakfast", "brunch",
      "lunch", "afternoon tea", "dinner", "supper", "late night", "buffet",
      "dessert", "bbq", "yakiniku", "omakase", "ramen", "steak"), ("飲食", "food & drink", "餐飲", "餐饮")),
    (("產品零售", "产品零售", "零售", "購物", "购物", "retail", "shopping"),
     ("產品零售", "retail", "零售")),
    (("服務", "服务", "services"), ("服務", "services")),
)
_FOOD_SPECIALTIES = (
    ("咖啡", "coffee", "café", "cafe"),
    ("打邊爐", "打边炉", "邊爐", "边炉", "火鍋", "火锅", "hotpot", "hot pot"),
    ("壽司", "寿司", "omakase", "刺身", "日本菜", "日式", "sushi"),
    ("飲茶", "饮茶", "酒樓", "酒楼", "點心", "点心", "dim sum"),
    ("燒肉", "烧肉", "bbq", "yakiniku"),
    ("甜品", "糖水", "dessert", "bakery"),
    ("茶餐廳", "茶餐厅", "冰室", "燒味", "烧味"),
    ("牛扒", "西餐", "steak", "western"),
    ("拉麵", "拉面", "車仔麵", "ramen", "noodle"),
)
_NON_FOOD_SPECIALTIES = (
    ("美容", "beauty", "spa"),
    ("美甲", "nail", "nails"),
    ("健身", "gym", "fitness"),
    ("親子", "亲子", "kids"),
    ("寵物", "宠物", "pet", "pets"),
)
_SPECIALTIES = (*_FOOD_SPECIALTIES, *_NON_FOOD_SPECIALTIES)
_NEARBY = ("附近", "周邊", "周边", "就近", "我附近", "離我最近", "near me", "nearby", "around me", "closest")
_OFFERS = ("優惠", "优惠", "抵食", "deals", "offers", "discounts")
_RECOMMEND = ("推薦", "推介", "推荐", "好食", "必食", "有咩食", "有什麼吃", "有什么吃",
              "recommend", "recommended", "best")
_COUPONS = ("優惠券", "优惠券", "有券", "coupon", "coupons", "voucher", "vouchers")
_PACKAGES = ("套餐", "package", "packages", "set meal", "set meals")
_USAGE = ("點樣用", "怎麼用", "怎么用", "點樣領", "怎麼領", "怎么领", "點樣核銷",
          "how do i", "how to", "refund", "退款", "積分", "积分")


def _contains(text, terms):
    for term in terms:
        if term.isascii():
            if re.search(r"(?<![a-z0-9])" + re.escape(term.lower()) + r"(?![a-z0-9])", text):
                return True
        elif term in text:
            return True
    return False


_PLACES = {
    **{zh: (zh, en, (lat, lng), ()) for zh, en, lat, lng, _ in _NEIGHBOURHOODS},
    **{zh: (zh, en, None, aliases) for zh, en, aliases in _REGIONS},
}
_PLACE_ALIASES = {
    alias.casefold(): zh
    for zh, en, *rest in (*_NEIGHBOURHOODS, *_REGIONS)
    for alias in (zh, en, *rest[-1]) if alias != "香港"
}
_PLACE_PATTERN = re.compile("|".join(
    (rf"(?<![a-z0-9]){re.escape(alias)}(?![a-z0-9])" if alias.isascii() else re.escape(alias))
    for alias in sorted(_PLACE_ALIASES, key=len, reverse=True)
))


def named_place(text):
    # Nonoverlapping matches prefer the more specific name, then the last mention.
    match = next(iter(reversed(list(_PLACE_PATTERN.finditer(text.casefold())))), None)
    return _PLACES[_PLACE_ALIASES[match[0]]] if match else None


def saved_place(district):
    return _PLACES.get(district)


def expand_place_search_terms(keyword: str) -> tuple[list[str], list[str]]:
    """Expand HK landmark/mall/district aliases for Unified Search 2.0.

    Returns (place_terms_lower, residual_terms_lower) where place_terms_lower
    contains matched canonical Chinese/English district names (e.g. '海港城' ->
    ['尖沙咀', 'tsim sha tsui']) and residual_terms_lower holds any remaining
    non-place query tokens (e.g. '海港城 二人餐' -> ['二人餐']).
    """
    raw = (keyword or "").strip()
    if len(raw) < 2:
        return [], ([raw.casefold()] if raw else [])
    lowered = raw.casefold()
    matches = list(_PLACE_PATTERN.finditer(lowered))
    if not matches:
        return [], [t for t in re.split(r"\s+", lowered) if t]
    place_terms: list[str] = []
    spans: list[tuple[int, int]] = []
    for m in matches:
        spans.append((m.start(), m.end()))
        canonical_zh = _PLACE_ALIASES.get(m.group(0))
        place_info = _PLACES.get(canonical_zh) if canonical_zh else None
        if place_info:
            zh_name, en_name, _, region_aliases = place_info
            for cand in (zh_name.casefold(), en_name.casefold(), *(a.casefold() for a in region_aliases)):
                if cand and cand not in place_terms:
                    place_terms.append(cand)
    # Strip matched place substrings to isolate residual dish/deal tokens.
    chars = list(lowered)
    for s, e in spans:
        for idx in range(s, e):
            chars[idx] = " "
    residual = [
        tok for tok in re.split(r"[\s,，、/]+", "".join(chars))
        if tok and tok not in ("嘅", "的", "in", "at", "near")
    ]
    return place_terms, residual


@dataclass(frozen=True)
class PlaceLookup:
    place: tuple | None = None
    position: tuple[float, float] | None = None
    category: tuple[str, ...] = ()
    specialty: tuple[str, ...] = ()
    offer: str | None = None
    include_offers: bool = False


def place_lookup(question):
    text = question.message.casefold().strip()
    if _contains(text, _USAGE) and question.location is None:
        return None
    place = named_place(text)
    position = ((question.location.lat, question.location.lng)
                if question.location is not None else None)
    nearby = _contains(text, _NEARBY)
    # When a user asks a package query or multi-turn package follow-up (e.g.
    # "比較旺角2人日式燒肉套餐" / "改食壽司" / "改食火鍋"), do NOT inject a dining
    # category filter that would exclude package shops without category_id.
    in_package_flow = bool(
        _contains(text, _PACKAGES)
        or (question.shopping_context is not None and question.shopping_context.package)
        or (question.history and any(
            turn.role == "user" and "套餐" in turn.text for turn in question.history
        ))
    )
    category = (
        () if in_package_flow
        else next((names for terms, names in _CATEGORIES if _contains(text, terms)), ())
    )
    specialty = next((terms for terms in _SPECIALTIES if _contains(text, terms)), ())
    if not category and specialty in _FOOD_SPECIALTIES and not in_package_flow:
        category = _CATEGORIES[0][1]
    offer = ("package" if _contains(text, _PACKAGES)
             else "coupon" if _contains(text, _COUPONS)
             else "any" if _contains(text, _OFFERS) else None)
    include_offers = bool(
        offer or _contains(text, _RECOMMEND)
        or category == _CATEGORIES[0][1] or specialty in _FOOD_SPECIALTIES
    )
    if position is not None or nearby or (place and (category or specialty or offer
                                                    or len(text) < 16
                                                    or _contains(text, ("商戶", "商户", "shops", "places")))):
        return PlaceLookup(place, position, category, specialty, offer, include_offers=include_offers)
    # Follow-up such as “有咖啡嗎？” can reuse the latest named area.
    # Explicit new locations and device coordinates are never inferred from the assistant.
    if (specialty or category or offer) and len(text) < 40:
        if question.shopping_context is not None:
            place = saved_place(question.shopping_context.district)
        else:
            last = next((turn for turn in reversed(question.history) if turn.role == "user"), None)
            place = named_place(last.text) if last else None
        if place:
            return PlaceLookup(place, None, category, specialty, offer, include_offers=include_offers)
    return None


def place_answer(db, lookup, language, preview):
    en = language == "en"
    if lookup.place:
        zh, english, center, area_terms = lookup.place
        label = english if en else zh
    elif lookup.position:
        label = "your location" if en else "你的位置"
        center, area_terms = lookup.position, ()
    else:
        return {
            "answer": ("Choose a district or use your location to find nearby shops."
                       if en else "選擇地區或使用你的位置，就可以查附近商戶。"),
            "points_balance": None, "offers": [], "places": [], "needs_location": True,
        }
    radius = 2.0 if lookup.position and lookup.place is None else 1.5
    places = published_shops(db, center=center, radius_km=radius, area_terms=area_terms,
                            category_terms=lookup.category, shop_terms=lookup.specialty,
                            offer=lookup.offer, limit=6, by_branch=bool(center))
    relaxed_note = ""
    if not places and lookup.specialty and center:
        radius = 3.5
        places = published_shops(db, center=center, radius_km=radius, area_terms=area_terms,
                                 category_terms=lookup.category, shop_terms=lookup.specialty,
                                 offer=lookup.offer, limit=6, by_branch=True)
        if places:
            relaxed_note = (
                f" Expanded to {radius:g} km for matching options."
                if en else f" 已擴大至 {radius:g} 公里範圍為你搵到相關選擇。"
            )
    if not places and lookup.specialty and lookup.category:
        radius = 2.0 if lookup.position and lookup.place is None else 1.5
        places = published_shops(db, center=center, radius_km=radius, area_terms=area_terms,
                                 category_terms=lookup.category, shop_terms=(),
                                 offer=lookup.offer, limit=6, by_branch=bool(center))
        if places:
            relaxed_note = (
                " Showing nearby dining options in the same area."
                if en else " 暫未見完全對口商戶，先為你列出同區餐飲選擇。"
            )
    if places and center:
        answer = (f"Near {label} · within {radius:g} km by straight-line distance."
                  if en else f"{label}附近 · 直線距離 {radius:g} 公里內。")
        answer += relaxed_note
    elif places:
        answer = f"Coupon GO shops in {label}." if en else f"{label}的 Coupon GO 商戶。"
        answer += relaxed_note
    else:
        answer = (f"No matching shops near {label}. Try a nearby district or a different category."
                  if en else f"{label}暫時未有符合條件的商戶。可試試其他地區或分類。")
    if preview and places:
        answer += " Demo shops." if en else " 以下為示例商戶。"
    fields = ("shop_id", "shop_name", "name_en", "category_name", "area_name", "address",
              "latitude", "longitude", "image", "distance_km", "rating",
              "has_coupons", "has_packages")
    return {"answer": answer, "points_balance": None, "offers": [],
            "places": [{key: shop[key] for key in (*fields, "branch") if key in shop}
                       for shop in places],
            "needs_location": False}
