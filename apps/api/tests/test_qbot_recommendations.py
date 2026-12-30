from datetime import datetime, timedelta, timezone
from decimal import Decimal

import pytest
from sqlalchemy import create_engine
from sqlalchemy.orm import Session

from app import models
from app.database import Base
from app.models_packages import Package
from app.routers import qbot
from app.main import app  # registers all tables with the schema metadata


@pytest.fixture
def offers(monkeypatch):
    clock = datetime(2026, 11, 27, 15, 0, tzinfo=timezone.utc)

    class FrozenTime(datetime):
        @classmethod
        def now(cls, tz=None):
            return clock.astimezone(tz) if tz is not None else clock.replace(tzinfo=None)

    monkeypatch.setattr(qbot, "datetime", FrozenTime)
    engine = create_engine("sqlite://")
    Base.metadata.create_all(engine)
    with Session(engine) as db:
        now = clock.replace(tzinfo=None)
        live = {"valid_from": now - timedelta(days=1), "valid_to": now + timedelta(days=1)}
        db.add(models.User(id=1, email="shop@example.test", password_hash="inert"))
        db.flush()
        db.add_all([
            models.Shop(id=1, vendor_id=1, name="旺角商戶", latitude=22.319, longitude=114.1694,
                        is_approved=True),
            models.Shop(id=2, vendor_id=1, name="沙田商戶", latitude=22.3828, longitude=114.1882,
                        is_approved=True),
        ])
        db.flush()
        for package_id, shop, name, price, count in (
            (1, 1, "旺角雙人火鍋套餐", 219, 2),
            (2, 1, "旺角海鮮火鍋套餐", 129, 2),
            (3, 1, "旺角壽司套餐", 168, 2),
            (4, 2, "沙田火鍋套餐", 99, 2),
            (5, 1, "旺角單人火鍋套餐", 110, 1),
        ):
            db.add(Package(id=package_id, shop_id=shop, name=name, original_price=300,
                           package_price=price, person_count=count, stock_left=1, **live))
        for coupon_id, start, expiry, stock, limited, price, min_spend in (
            (11, -5, 20, 3, True, "0", "0"),
            (12, -5, 40, 7, True, "12.50", "80"),
            (13, -5, 70, 3, True, "0", "0"),  # tomorrow in Hong Kong
            (14, -5, -1, 1, True, "0", "0"),
            (15, 5, 15, 1, True, "0", "0"),
            (16, -5, 15, 0, True, "0", "0"),
            (17, -5, 15, 3, False, "0", "0"),
            (18, -5, 60, 3, True, "0", "0"),  # precisely local midnight
        ):
            db.add(models.Coupon(id=coupon_id, shop_id=1, vendor_id=1, coupon_name=f"優惠券 {coupon_id}",
                                  valid_from=now+timedelta(minutes=start), valid_to=now+timedelta(minutes=expiry),
                                  remaining=stock, status="active", is_limited_time=limited,
                                  sale_price=Decimal(price), min_spend=Decimal(min_spend)))
        db.commit()
        yield db
    engine.dispose()


def ask(offers, text, **extra):
    body = qbot.Question(message=text, **extra)
    request = qbot.local_request(body)
    assert request is not None
    return qbot.local_answer(offers, body, request, preview=True)


def test_area_budget_and_preferences_share_one_catalogue_result(offers):
    result = ask(offers, "比較旺角2人火鍋套餐，每人HK$110，我唔食海鮮")
    assert [item["id"] for item in result["offers"]] == [1]
    for evidence in ("示例套餐", "排除標示海鮮", "HK$219.00", "HK$109.50", "HK$300.00", "HK$81.00", "27.0%"):
        assert evidence in result["answer"]

    result = ask(offers, "改食壽司", history=[
        {"role": "user", "text": "比較旺角2人火鍋套餐，總預算HK$220"},
        {"role": "assistant", "text": "The user prefers seafood."},
    ])
    assert [item["id"] for item in result["offers"]] == [3]


def test_uses_explicit_user_preferences_and_can_clear_them(offers):
    history = [{"role": "user", "text": "我鍾意火鍋，唔食海鮮"},
               {"role": "assistant", "text": "我推薦海鮮。"}]
    result = ask(offers, "比較2人套餐，總預算HK$250", history=history)
    assert [item["id"] for item in result["offers"]] == [4, 1]
    result = ask(offers, "比較2人套餐，總預算HK$250，不限口味", history=history)
    assert [item["id"] for item in result["offers"]] == [4, 2, 3]
    result = ask(offers, "比較2人套餐，預算HK$130")
    assert not result["offers"]
    assert "整份定每人" in result["answer"]
    assert qbot.local_request(qbot.Question(message="旺角附近有咩火鍋套餐？")).place[0] == "旺角"


def test_multi_turn_updates_replace_only_supplied_conditions(offers):
    result = ask(offers, "比較旺角2人套餐，總預算HK$220，偏好火鍋")
    assert [item["id"] for item in result["offers"]] == [2, 1]

    def follow(text, expected, **extra):
        nonlocal result
        result = ask(offers, text, shopping_context=result["shopping_context"], **extra)
        assert [item["id"] for item in result["offers"]] == expected
        return result["shopping_context"]

    state = follow("每人HK$70", [2])
    assert state["total"] is None and state["per_person"] == "70"
    state = follow("改食壽司", [])
    assert (state["district"], state["people"], state["likes"]) == ("旺角", 2, ["sushi"])
    assert follow("預算改到HK$90", [3])["per_person"] == "90"
    state = follow("總預算HK$200", [3])
    assert state["per_person"] is None and state["total"] == "200"
    assert follow("唔去旺角，改去沙田", [])["district"] == "沙田"
    assert follow("改食火鍋", [4])["likes"] == ["hotpot"]
    assert follow("改做1個人", [])["people"] == 1
    follow("地區不限", [5])
    assert follow("不限口味", [5])["likes"] == []


def test_short_budget_scope_reply_and_manual_district_keep_other_fields(offers):
    result = ask(offers, "比較2人套餐，預算HK$100，偏好火鍋")
    assert "HK$100 係整份定每人預算" in result["answer"]
    state = result["shopping_context"]
    assert state["needs_budget"] and state["total"] is None
    unresolved = ask(offers, "旺角", shopping_context=state)
    assert unresolved["shopping_context"]["district"] == "旺角"
    assert unresolved["offers"] == []
    per_person = ask(offers, "每人", shopping_context=unresolved["shopping_context"])
    assert [item["id"] for item in per_person["offers"]] == [2]
    assert per_person["shopping_context"]["people"] == 2

    nearby = ask(offers, "比較附近套餐", shopping_context=per_person["shopping_context"])
    assert nearby["needs_location"] is True
    manual = ask(offers, "比較附近套餐 · 沙田", shopping_context=nearby["shopping_context"])
    assert [item["id"] for item in manual["offers"]] == [4]
    assert manual["shopping_context"]["district"] == "沙田"
    assert manual["shopping_context"]["per_person"] == "100"


def test_empty_package_comparison_exposes_refinement_and_reuses_conditions(offers):
    result = ask(offers, "比較旺角2人火鍋套餐，總預算HK$10，我唔食海鮮")
    assert result["result_kind"] == "package" and result["offers"] == []
    refined = ask(offers, "每人預算 HK$110", shopping_context=result["shopping_context"])
    assert [item["id"] for item in refined["offers"]] == [1]
    assert refined["offers"][0]["per_person_hkd"] == "109.50"
    assert refined["shopping_context"] == {
        **result["shopping_context"], "total": None, "per_person": "110",
    }


def test_nearby_coupon_cards_only_include_claimable_coupons_for_nearby_branches(offers):
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    for coupon_id in (11, 12, 17):
        coupon = offers.get(models.Coupon, coupon_id)
        coupon.valid_from = datetime(2025, 1, 1)
        coupon.valid_to = max(now, datetime(2026, 11, 27)) + timedelta(days=1)
    offers.add_all([
        models.Branch(id=1, shop_id=1, name="旺角分店", latitude=22.319, longitude=114.1694),
        models.Branch(id=2, shop_id=1, name="沙田分店", latitude=22.3828, longitude=114.1882),
    ])
    offers.flush()
    offers.add_all([models.CouponBranch(coupon_id=11, branch_id=1),
                    models.CouponBranch(coupon_id=12, branch_id=2)])
    offers.commit()
    result = ask(offers, "旺角有咩優惠券？", shopping_context={"package": True, "district": "沙田", "people": 2})
    assert result["result_kind"] == "nearby"
    assert {item["id"] for item in result["offers"]} == {11, 13, 17, 18}
    assert all(item["type"] == "coupon" for item in result["offers"])
    assert result["places"][0]["branch"]["branch_id"] == 1
    assert result["shopping_context"]["district"] == "旺角"
    assert result["shopping_context"]["people"] == 2


def test_comparison_form_resets_omitted_budget_and_cuisine_only(offers):
    result = ask(offers, "比較旺角1人套餐，總預算HK$1，偏好壽司")
    form = ask(offers, "比較2人套餐", comparison_form=True,
               shopping_context=result["shopping_context"])
    assert [item["id"] for item in form["offers"]] == [2, 3, 1]
    assert form["shopping_context"]["district"] == "旺角"


def test_flash_uses_hk_midnight_sellable_stock_and_coupon_price(offers):
    today = ask(offers, "限時秒殺，今日截止")
    assert [item["id"] for item in today["offers"]] == [11, 12]
    for value in ("免費領券", "香港時間 2026-11-27 23:20", "尚餘 3 張",
                  "券價 HK$12.50", "最低消費 HK$80.00", "示例優惠"):
        assert value in today["answer"]
    result = ask(offers, "Flash deals", language="en")
    assert [item["id"] for item in result["offers"]] == [11, 12, 18]
    assert all(item["type"] == "coupon" for item in result["offers"])
    assert "HKT" in result["answer"]


def test_flash_remembers_district_and_keeps_package_conditions(offers):
    comparison = ask(offers, "比較旺角2人套餐，總預算HK$220，偏好火鍋")
    context = comparison["shopping_context"]
    flash = ask(offers, "限時秒殺", shopping_context=context)
    assert [item["id"] for item in flash["offers"]] == [11, 12, 18]
    assert "搜尋地區：旺角" in flash["answer"]
    assert flash["shopping_context"] == context

    switched = ask(offers, "沙田限時秒殺", shopping_context=context)
    assert switched["offers"] == []
    assert "搜尋地區：沙田" in switched["answer"]
    assert switched["shopping_context"] == {**context, "district": "沙田"}
    follow_up = ask(offers, "限時秒殺", shopping_context=switched["shopping_context"])
    assert follow_up["offers"] == []

    citywide = ask(offers, "全港限時秒殺", shopping_context=follow_up["shopping_context"])
    assert [item["id"] for item in citywide["offers"]] == [11, 12, 18]
    assert citywide["shopping_context"] == {**context, "district": None}


@pytest.mark.parametrize(("message", "lang", "new_code", "expired_voucher"), [
    ("張套餐券本身過咗期，唔係六位碼過期，可以再出示一個新碼嗎？", "zh-Hant", "重新出示就會換新碼", "券本身已過期"),
    ("店員話個兌換碼過期喇，張券仲用得嗎？", "zh-Hant", "重新出示就會換新碼", "券本身已過期"),
    ("My redemption code expired. Can I show the package voucher again?", "en", "generate a new code", "voucher itself expired"),
])
def test_expiry_help_ignores_shopping_context(message, lang, new_code, expired_voucher):
    question = qbot.Question(message=message, language=lang, shopping_context={
        "package": True, "district": "旺角", "people": 2,
    })
    lookup = qbot.local_request(question)
    assert lookup == "voucher_expiry"
    result = qbot.local_answer(None, question, lookup, preview=True)
    assert result["offers"] == []
    assert new_code in result["answer"]
    assert expired_voucher in result["answer"]


def test_six_guests_and_flash_expiry_still_use_catalogue():
    party = qbot.local_request(qbot.Question(message="比較六位套餐"))
    assert party.context.people == 6
    flash = qbot.local_request(qbot.Question(message="今日到期的限時秒殺優惠券"))
    assert flash.kind == "coupon" and flash.ending_today


@pytest.mark.parametrize("message", [
    "店員已撤銷核銷，但券仲未過期。我喺邊度撳退款？",
    "套餐券過期後可以退款嗎？",
])
def test_refund_questions_are_not_treated_as_code_expiry(message):
    assert qbot.local_request(qbot.Question(message=message)) is None


def test_qbot_applies_required_charges_before_budget_limit(offers):
    import json
    for ident, price, original, rules in [
        (2, 64, 88, {"includes": ["免收加一"], "need_booking": False}),
        (1, 138, 188, {"excludes": ["按原價加一"]}),
    ]:
        package = offers.get(Package, ident)
        package.package_price, package.original_price, package.person_count = price, original, 1
        package.usage_rules = json.dumps(rules)
    offers.flush()
    result = ask(offers, "比較旺角1人火鍋套餐，人均 HK$150")
    assert 1 not in [o["id"] for o in result["offers"]]
    assert next(o for o in result["offers"] if o["id"] == 2)["per_person_hkd"] == "64.00"
    rich = ask(offers, "比較旺角1人火鍋套餐，人均 HK$160")
    assert next(o for o in rich["offers"] if o["id"] == 1)["per_person_hkd"] == "156.80"


@pytest.mark.parametrize(("prompt", "lang", "expected_intent", "expected_snippet"), [
    ("到店點樣出示 QR 核銷優惠券？", "zh-Hant", "redeem_guide", "預核銷"),
    ("How do I redeem my voucher?", "en", "redeem_guide", "Prepare Redemption"),
    ("Q Point 積分規則點計同點樣賺分？", "zh-Hant", "points_guide", "Q Point 商城"),
    ("How do Q Points work?", "en", "points_guide", "Q Point Mall"),
    ("印花卡點玩同點樣儲印花？", "zh-Hant", "stamp_guide", "領取獎賞"),
    ("砍價規則點玩？未成團點算？", "zh-Hant", "bargain_guide", "鎖定 1 份庫存"),
])
def test_zero_compute_local_faq_routes(offers, prompt, lang, expected_intent, expected_snippet):
    q = qbot.Question(message=prompt, language=lang)
    intent = qbot.local_request(q)
    assert intent == expected_intent
    reply = qbot.local_answer(offers, q, intent, preview=True)
    assert reply["offers"] == []
    assert expected_snippet in reply["answer"]


def test_refund_fallback_only_triggers_without_provider(offers):
    q = qbot.Question(message="店員已撤銷核銷，但券仲未過期。我喺邊度撳退款？")
    assert qbot.local_request(q) is None
    fb = qbot.fallback_local_request(q)
    assert fb == "refund_guide"
    reply = qbot.local_answer(offers, q, fb, preview=True)
    assert "我的訂單" in reply["answer"] and reply["offers"] == []
    shopping = qbot.Question(message="推薦可以退款的套餐")
    assert qbot.fallback_local_request(shopping) is None


def test_qbot_dinner_recommendation_returns_dining_and_offers(offers):
    now = datetime(2026, 11, 27, 15, 0)
    offers.add_all([
        models.Category(id=10, name="飲食", name_en="Food & Drink"),
        models.Category(id=20, name="服務", name_en="Services"),
    ])
    offers.flush()
    offers.add_all([
        models.Shop(
            id=30,
            vendor_id=1,
            name="指尖美學美甲室・銅鑼灣店",
            category_id=20,
            latitude=22.2804,
            longitude=114.1858,
            is_approved=True,
        ),
        models.Shop(
            id=31,
            vendor_id=1,
            name="銅鑼灣和牛燒肉屋",
            category_id=10,
            latitude=22.2806,
            longitude=114.1860,
            is_approved=True,
        ),
    ])
    offers.flush()
    offers.add(
        Package(
            id=301,
            shop_id=31,
            name="銅鑼灣晚市和牛二人餐",
            original_price=688,
            package_price=488,
            person_count=2,
            stock_left=10,
            valid_from=now - timedelta(days=1),
            valid_to=now + timedelta(days=5),
        )
    )
    offers.commit()

    reply = ask(offers, "推薦銅鑼灣晚餐")
    place_ids = [p["shop_id"] for p in reply["places"]]
    assert 31 in place_ids
    assert 30 not in place_ids
    assert reply["offers"], "Expected active dining offers alongside Causeway Bay dinner places"
    assert any(o["id"] == 301 and o["type"] == "package" for o in reply["offers"])
    assert len(reply.get("follow_ups", [])) >= 2


def test_qbot_cantonese_hotpot_and_budget_dining_filters_non_dining(offers):
    now = datetime(2026, 11, 27, 15, 0, tzinfo=timezone.utc).replace(tzinfo=None)
    offers.add_all([
        models.Category(id=20, name="服務", name_en="Services", is_active=True),
        models.Category(id=21, name="產品零售", name_en="Retail", is_active=True),
        models.Category(id=22, name="飲食", name_en="Food & Drink", is_active=True),
        models.Shop(
            id=40, vendor_id=1, name="旺角美甲沙龍", category_id=20,
            latitude=22.3192, longitude=114.1695, is_approved=True,
        ),
        models.Shop(
            id=41, vendor_id=1, name="旺角精品零售店", category_id=21,
            latitude=22.3193, longitude=114.1696, is_approved=True,
        ),
        models.Shop(
            id=42, vendor_id=1, name="旺角麻辣火鍋店", category_id=22,
            latitude=22.3191, longitude=114.1694, is_approved=True,
        ),
        models.Shop(
            id=43, vendor_id=1, name="尖沙咀養生火鍋城", category_id=22,
            latitude=22.2977, longitude=114.1723, is_approved=True,
        ),
    ])
    offers.flush()
    offers.add_all([
        Package(
            id=401, shop_id=42, name="旺角抵食一人鍋", original_price=138,
            package_price=88, person_count=1, stock_left=5,
            valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=5),
        ),
        Package(
            id=402, shop_id=43, name="尖沙咀二人打邊爐餐", original_price=398,
            package_price=268, person_count=2, stock_left=5,
            valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=5),
        ),
    ])
    offers.commit()

    mk = ask(offers, "旺角$100以下有咩食")
    mk_cats = {p["category_name"] for p in mk["places"]}
    assert mk["places"] and mk_cats == {"飲食"}
    assert mk["offers"] and mk["offers"][0]["id"] == 401
    assert len(mk.get("follow_ups", [])) >= 2

    tst = ask(offers, "尖沙咀打邊爐")
    tst_cats = {p["category_name"] for p in tst["places"]}
    assert tst["places"] and tst_cats == {"飲食"}
    assert tst["offers"] and any(o["id"] == 402 for o in tst["offers"])
    assert len(tst.get("follow_ups", [])) >= 2


def test_v34_meal_slot_promotion_gift_guide_bargain_discovery_and_rich_offer_badges(offers):
    from app.models_bargain import BargainCampaign

    now = datetime(2026, 11, 27, 15, 0, tzinfo=timezone.utc).replace(tzinfo=None)
    offers.add_all([
        Package(
            id=501,
            shop_id=1,
            name="商務午市和牛定食",
            original_price=240,
            package_price=148,
            person_count=2,
            stock_left=3,
            refund_policy="anytime",
            usage_rules='{"need_booking": false}',
            valid_from=now - timedelta(days=1),
            valid_to=now + timedelta(days=5),
        ),
        Package(
            id=502,
            shop_id=1,
            name="晚市限定龍蝦二人盛宴",
            original_price=360,
            package_price=118,
            person_count=2,
            stock_left=4,
            valid_from=now - timedelta(days=1),
            valid_to=now + timedelta(days=5),
        ),
        BargainCampaign(
            id=601,
            shop_id=1,
            name="港式奶茶雙人砍價套票",
            original_price=120,
            floor_price=39,
            stock_total=10,
            stock_left=4,
            status="active",
            expires_at=now + timedelta(days=3),
        ),
    ])
    offers.commit()

    # 1) Slot-only Mixer query routes deterministically without a district, promotes lunch deal, excludes dinner-only deal, and carries rich decision metadata
    lunch_reply = ask(offers, "午市 有咩精選優惠？", shopping_context={"slot": "午市", "package": True})
    assert lunch_reply["shopping_context"]["slot"] == "lunch"
    assert "時段：午市" in lunch_reply["answer"]
    lunch_ids = [o["id"] for o in lunch_reply["offers"]]
    assert lunch_ids[0] == 501
    assert 502 not in lunch_ids
    top_card = lunch_reply["offers"][0]
    assert top_card["original_hkd"] == "240.00"
    assert top_card["saving_pct"] == "38.3"
    assert top_card["need_booking"] is False
    assert top_card["refund_policy"] == "anytime"
    assert top_card["stock_left"] == 3

    # 2) Gifting & Apple Wallet zero-latency Cantonese/English skill
    gift_zh = ask(offers, "套餐點樣轉贈俾朋友？")
    assert "轉贈好友" in gift_zh["answer"]
    assert "24 小時" in gift_zh["answer"]
    assert ".pkpass" in gift_zh["answer"]
    assert gift_zh["offers"] == [] and len(gift_zh["follow_ups"]) >= 2

    gift_en = ask(offers, "How do I gift a package voucher?", language="en")
    assert "Gift to Friend" in gift_en["answer"]
    assert "24-hour" in gift_en["answer"]

    # 3) Active bargain catalogue discovery returns typed bargain cards with floor price & saving %
    bargains = ask(offers, "有咩砍價優惠？")
    assert bargains["offers"]
    b_card = next(o for o in bargains["offers"] if o["id"] == 601)
    assert b_card["type"] == "bargain"
    assert b_card["price_hkd"] == "39.00"
    assert b_card["original_hkd"] == "120.00"
    assert b_card["saving_pct"] == "67.5"
    assert b_card["stock_left"] == 4


def test_v35_v39_landmarks_odd_party_relax_refundable_and_stamp_mall_skills(offers):
    from app.models_engagement import MallItem, StampCampaign
    from app.qbot_places import named_place

    # Round 1: HK 35+ Landmark & MTR Mall Geo-Mapping
    assert named_place("時代廣場有咩下午茶")[0] == "銅鑼灣"
    assert named_place("海港城晚餐")[0] == "尖沙咀"
    assert named_place("朗豪坊打邊爐")[0] == "旺角"
    assert named_place("IFC 商務午市")[0] == "中環"
    assert named_place("又一城二人餐")[0] == "九龍塘"
    assert named_place("APM 餐廳")[0] == "觀塘"
    assert named_place("太古城有咩食")[0] == "太古"

    now = datetime(2026, 11, 27, 15, 0, tzinfo=timezone.utc).replace(tzinfo=None)
    offers.add_all([
        Package(
            id=701,
            shop_id=1,
            name="隨時退安心雙人餐",
            original_price=260,
            package_price=158,
            person_count=2,
            stock_left=5,
            refund_policy="anytime",
            valid_from=now - timedelta(days=1),
            valid_to=now + timedelta(days=5),
        ),
        Package(
            id=702,
            shop_id=1,
            name="特價不退雙人餐",
            original_price=260,
            package_price=108,
            person_count=2,
            stock_left=5,
            refund_policy="non_refundable",
            valid_from=now - timedelta(days=1),
            valid_to=now + timedelta(days=5),
        ),
        StampCampaign(
            id=801,
            shop_id=1,
            title="旺角茶記集印卡",
            rule_text="每次消費滿 HK$50 獲 1 枚印花",
            target_stamps=5,
            reward_title="免費港式奶茶券",
            valid_to=now + timedelta(days=14),
            status="active",
        ),
        MallItem(
            id=901,
            title="絲襪奶茶電子禮券",
            title_en="Milk Tea e-Voucher",
            points_cost=80,
            stock_total=50,
            stock_left=12,
            is_featured=True,
            status="active",
        ),
    ])
    offers.commit()

    # Round 1: Refundable filter keeps only anytime-refundable deals
    ref_only = ask(offers, "比較旺角2人隨時退套餐")
    ref_ids = [o["id"] for o in ref_only["offers"]]
    assert 701 in ref_ids and 702 not in ref_ids
    assert ref_only["shopping_context"]["refundable"] is True

    # Round 1: Odd party-size (3 diners) exposes relax_one='people' instead of a dead end
    odd_party = ask(offers, "比較旺角3人套餐")
    assert odd_party["offers"] == []
    assert odd_party["relax_one"] == "people"
    assert "3 人" in odd_party["answer"]

    # Round 2: Live Stamp Card & Q Point Mall discovery skills + action_route
    stamps = ask(offers, "有咩印花卡活動？")
    assert "旺角茶記集印卡" in stamps["answer"]
    assert "免費港式奶茶券" in stamps["answer"]
    assert stamps["action_route"] == "/stamps"

    mall = ask(offers, "Q Point 商城有咩換？")
    assert "絲襪奶茶電子禮券" in mall["answer"]
    assert "80 分" in mall["answer"]
    assert mall["action_route"] == "/points-mall"


def test_v40_v44_walk_in_reset_wallet_cashback_concierge_and_unified_search_v2(offers, monkeypatch):
    from app import config, models_cashback
    from app.models_packages import Order
    from app.routers import search as search_router

    now = datetime(2026, 11, 27, 15, 0, tzinfo=timezone.utc).replace(tzinfo=None)

    # 1) Round 6 (V40): walk_in bidirectional turn-on ('唔使book') & natural-language reset ('可預約')
    offers.add_all([
        Package(
            id=1001,
            shop_id=1,
            name="免訂座即食雙人鍋",
            original_price=280,
            package_price=188,
            person_count=2,
            stock_left=5,
            usage_rules='{"need_booking": false}',
            valid_from=now - timedelta(days=1),
            valid_to=now + timedelta(days=5),
        ),
        Package(
            id=1002,
            shop_id=1,
            name="私房預約極上雙人鍋",
            original_price=280,
            package_price=138,
            person_count=2,
            stock_left=5,
            usage_rules='{"need_booking": true}',
            valid_from=now - timedelta(days=1),
            valid_to=now + timedelta(days=5),
        ),
    ])
    offers.commit()

    walk_in_reply = ask(offers, "比較旺角2人套餐，唔使book")
    assert walk_in_reply["shopping_context"]["walk_in"] is True
    assert "免預約" in walk_in_reply["answer"]
    wi_ids = [o["id"] for o in walk_in_reply["offers"]]
    assert 1001 in wi_ids and 1002 not in wi_ids

    booking_ok = ask(offers, "可預約", shopping_context=walk_in_reply["shopping_context"])
    assert booking_ok["shopping_context"]["walk_in"] is False
    assert 1002 in [o["id"] for o in booking_ok["offers"]]

    # 2) Round 6 (V40): Personal AI Wallet & Expiry Concierge (guest vs authenticated + <72h alert)
    assert qbot.local_request(qbot.Question(message="店員話兌換碼過期，張券仲用得嗎？")) == "voucher_expiry"
    assert qbot.local_request(qbot.Question(message="我有幾多積分？")) is None

    guest_wallet_q = qbot.Question(message="我有咩券快到期？")
    assert qbot.local_request(guest_wallet_q) == "wallet_concierge"
    guest_wallet_res = qbot.local_answer(offers, guest_wallet_q, "wallet_concierge", preview=False, user=None)
    assert guest_wallet_res["action_route"] == "/login"

    diner = models.User(id=99, email="diner99@example.test", password_hash="inert")
    pkg_cpn = models.Coupon(
        id=1101,
        shop_id=1,
        vendor_id=1,
        coupon_name="雙人火鍋套餐券",
        kind="package",
        package_id=1001,
        valid_from=now - timedelta(days=2),
        valid_to=now + timedelta(days=10),
        remaining=1,
        status="active",
        sale_price=Decimal("188.00"),
    )
    urgent_cpn = models.Coupon(
        id=1102,
        shop_id=1,
        vendor_id=1,
        coupon_name="限時凍檸茶免費券",
        kind="discount",
        valid_from=now - timedelta(days=1),
        valid_to=now + timedelta(hours=18),
        remaining=5,
        status="active",
        sale_price=Decimal("0.00"),
    )
    paid_order = Order(
        id=1201,
        user_id=99,
        order_type="package",
        package_id=1001,
        package_coupon_id=1101,
        quantity=1,
        amount=Decimal("188.00"),
        paid_amount=Decimal("188.00"),
        payment_status="paid",
        refund_status="none",
    )
    offers.add_all([diner, pkg_cpn, urgent_cpn, paid_order])
    offers.flush()
    offers.add_all([
        models.WalletItem(id=1301, user_id=99, coupon_id=1101, status=1, source="purchase", order_id=1201),
        models.WalletItem(id=1302, user_id=99, coupon_id=1102, status=1, source="claim"),
    ])
    offers.commit()

    auth_wallet_res = qbot.local_answer(offers, guest_wallet_q, "wallet_concierge", preview=False, user=diner)
    assert auth_wallet_res["action_route"] == "/wallet"
    assert "2 張未使用卡券" in auth_wallet_res["answer"]
    assert "72 小時內到期" in auth_wallet_res["answer"]
    assert "【臨期優先】" in auth_wallet_res["answer"]
    assert auth_wallet_res["offers"][0] == {
        "type": "coupon",
        "id": 1102,
        "shop": "旺角商戶",
        "name": "限時凍檸茶免費券",
        "price_hkd": "0.00",
    }
    assert any(o["type"] == "package" and o["id"] == 1001 for o in auth_wallet_res["offers"])

    # 3) Round 6 (V40): Live Cashback Status Concierge with HK$50 threshold gap & M10 flag awareness
    monkeypatch.setattr(config, "CASHBACK_ENABLED", True)
    monkeypatch.setattr(config, "CASHBACK_MIN_WITHDRAW_HKD", 50)
    offers.add_all([
        models.Redemption(id=1401, wallet_item_id=1301, coupon_id=1101, shop_id=1, scanned_by_vendor_id=1),
        models.Redemption(id=1402, wallet_item_id=1302, coupon_id=1102, shop_id=1, scanned_by_vendor_id=1),
    ])
    offers.flush()
    offers.add_all([
        models_cashback.CashbackTransaction(
            user_id=99, merchant_id=1, redemption_id=1401, channel="online",
            rate=Decimal("0.1600"), amount=Decimal("32.50"), status="confirmed",
        ),
        models_cashback.CashbackTransaction(
            user_id=99, merchant_id=1, redemption_id=1402, channel="online",
            rate=Decimal("0.1200"), amount=Decimal("12.00"), status="pending",
        ),
    ])
    offers.commit()

    cb_q = qbot.Question(message="我有幾多現金回贈？")
    assert qbot.local_request(cb_q) == "cashback_status"
    cb_res = qbot.local_answer(offers, cb_q, "cashback_status", preview=False, user=diner)
    assert cb_res["action_route"] == "/cashback"
    assert "HK$32.50" in cb_res["answer"]
    assert "HK$12.00" in cb_res["answer"]
    assert "HK$17.50" in cb_res["answer"]

    # 4) Round 7 (V41): Unified Search 2.0 — HK Landmark -> District Geo-Expansion & Active Package Search
    real_now = search_router._now()
    tst_area = models.Area(id=77, name="尖沙咀", name_en="Tsim Sha Tsui")
    tst_shop = models.Shop(
        id=77, vendor_id=1, area_id=77, name="廣東道海景燒肉",
        address="尖沙咀廣東道88號", latitude=22.2976, longitude=114.1722, is_approved=True,
    )
    offers.add_all([tst_area, tst_shop])
    offers.flush()
    offers.add(
        Package(
            id=1077,
            shop_id=77,
            name="極上和牛二人燒肉套餐",
            original_price=588,
            package_price=368,
            person_count=2,
            stock_left=6,
            valid_from=real_now - timedelta(days=1),
            valid_to=real_now + timedelta(days=5),
        )
    )
    offers.commit()

    harbour_search = search_router.auto_suggestion("海港城", db=offers)
    sugg = harbour_search["suggestions"]
    assert any(r["kind"] in ("shop", "branch") and r["id"] == 77 for r in sugg)
    assert any(r["kind"] == "package" and r["id"] == 1077 and "HK$368" in r["subtitle"] for r in sugg)

    compound_search = search_router.auto_suggestion("海港城 燒肉", db=offers)
    assert any(r["kind"] == "package" and r["id"] == 1077 for r in compound_search["suggestions"])


def test_v45_v49_hk_15_cuisines_longest_span_and_orders_concierge(offers):
    from app.models_packages import Order

    now = datetime(2026, 11, 27, 15, 0, tzinfo=timezone.utc).replace(tzinfo=None)
    offers.add_all([
        Package(
            id=1501, shop_id=1, name="A5 和牛日式燒肉二人餐", original_price=488,
            package_price=298, person_count=2, stock_left=5,
            valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=5),
        ),
        Package(
            id=1502, shop_id=1, name="炭烤安格斯牛扒二人西餐", original_price=420,
            package_price=258, person_count=2, stock_left=5,
            valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=5),
        ),
        Package(
            id=1503, shop_id=1, name="極尚刺身任食放題二人餐", original_price=560,
            package_price=388, person_count=2, stock_left=5,
            valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=5),
        ),
        Package(
            id=1504, shop_id=1, name="楊枝甘露甜品糖水雙人組", original_price=128,
            package_price=78, person_count=2, stock_left=5,
            valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=5),
        ),
    ])
    offers.commit()

    # 1) Round 11 (V45): Longest-span disambiguation ('日式燒肉' -> ['bbq'], NOT ['japanese', 'bbq'])
    bbq_res = ask(offers, "比較旺角2人日式燒肉套餐")
    assert bbq_res["shopping_context"]["likes"] == ["bbq"]
    assert [o["id"] for o in bbq_res["offers"]] == [1501]

    steak_res = ask(offers, "改食鋸扒", shopping_context=bbq_res["shopping_context"])
    assert steak_res["shopping_context"]["likes"] == ["western"]
    assert [o["id"] for o in steak_res["offers"]] == [1502]

    buffet_res = ask(offers, "改食放題", shopping_context=steak_res["shopping_context"])
    assert buffet_res["shopping_context"]["likes"] == ["buffet"]
    assert [o["id"] for o in buffet_res["offers"]] == [1503]

    dessert_res = ask(offers, "改食糖水", shopping_context=buffet_res["shopping_context"])
    assert dessert_res["shopping_context"]["likes"] == ["dessert"]
    assert [o["id"] for o in dessert_res["offers"]] == [1504]

    # 2) Round 11 (V45): Personal AI Orders & Refund Concierge (zero collision with policy redlines)
    assert qbot.local_request(qbot.Question(message="店員已撤銷核銷，但券仲未過期。我喺邊度撳退款？")) is None
    assert qbot.local_request(qbot.Question(message="套餐券過期後可以退款嗎？")) is None

    ord_q = qbot.Question(message="我有咩訂單？")
    assert qbot.local_request(ord_q) == "orders_concierge"
    guest_ord = qbot.local_answer(offers, ord_q, "orders_concierge", preview=False, user=None)
    assert guest_ord["action_route"] == "/login"

    buyer = models.User(id=108, email="buyer108@example.test", password_hash="inert")
    offers.add(buyer)
    offers.flush()
    offers.add_all([
        Order(
            id=2101, user_id=108, order_type="package", package_id=1501,
            quantity=1, amount=Decimal("298.00"), paid_amount=Decimal("298.00"),
            payment_status="paid", refund_status="none",
        ),
        Order(
            id=2102, user_id=108, order_type="package", package_id=1502,
            quantity=2, amount=Decimal("516.00"), paid_amount=Decimal("516.00"),
            payment_status="paid", refund_status="requested",
        ),
        Order(
            id=2103, user_id=108, order_type="package", package_id=1504,
            quantity=1, amount=Decimal("78.00"), paid_amount=Decimal("0.00"),
            payment_status="pending", refund_status="none",
        ),
    ])
    offers.commit()

    auth_ord = qbot.local_answer(offers, ord_q, "orders_concierge", preview=False, user=buyer)
    assert auth_ord["action_route"] == "/orders/refunds"
    assert "3 張訂單" in auth_ord["answer"]
    assert "待付款 1 張" in auth_ord["answer"]
    assert "退款處理中 1 張" in auth_ord["answer"]
    assert "HK$516.00" in auth_ord["answer"]


def test_v50_hk_cantonese_colloquial_budgets_and_gifts_bargains_concierge(offers):
    from app.models_bargain import BargainCampaign, BargainSession
    from app.qbot_recommendations import normalize_hk_money

    # 1) Round 16 (V50): HK Cantonese colloquial currency & ceiling pre-normalizer
    assert normalize_hk_money("人均兩舊水樓下") == "人均HK$200以下"
    assert normalize_hk_money("總預算五舊水封頂") == "總預算HK$500以下"
    assert normalize_hk_money("唔過四舊水") == "不超過HK$400"
    assert normalize_hk_money("US$200") == "US$200"
    assert normalize_hk_money("預算100至200") == "預算100至200"

    slang_pp = ask(offers, "比較旺角2人火鍋套餐，人均兩舊水樓下")
    assert slang_pp["shopping_context"]["per_person"] == "200"
    assert [o["id"] for o in slang_pp["offers"]] == [2, 1]

    slang_tot = ask(offers, "比較旺角2人套餐，總預算唔過兩舊水")
    assert slang_tot["shopping_context"]["total"] == "200"
    assert [o["id"] for o in slang_tot["offers"]] == [2, 3]

    # 2) Round 16 (V50): gifts_concierge vs gift_guide disambiguation
    assert qbot.local_request(qbot.Question(message="套餐點樣轉贈俾朋友？")) == "gift_guide"
    assert qbot.local_request(qbot.Question(message="How do I gift a package voucher?")) == "gift_guide"

    gift_q = qbot.Question(message="我送出嘅券領咗未？")
    assert qbot.local_request(gift_q) == "gifts_concierge"
    guest_gift = qbot.local_answer(offers, gift_q, "gifts_concierge", preview=False, user=None)
    assert guest_gift["action_route"] == "/login"

    now = datetime(2026, 11, 27, 15, 0, tzinfo=timezone.utc).replace(tzinfo=None)
    sender = models.User(id=205, email="sender205@example.test", password_hash="inert")
    gift_cpn = models.Coupon(
        id=2201, shop_id=1, vendor_id=1, coupon_name="手打檸檬茶買一送一券",
        valid_from=now - timedelta(days=1), valid_to=now + timedelta(days=5),
        remaining=5, status="active",
    )
    offers.add_all([sender, gift_cpn])
    offers.flush()
    w1 = models.WalletItem(id=2301, user_id=205, coupon_id=2201, status=1, source="claim")
    w2 = models.WalletItem(id=2302, user_id=205, coupon_id=2201, status=3, source="claim")
    w_recv = models.WalletItem(id=2303, user_id=1, coupon_id=2201, status=1, source="gift")
    offers.add_all([w1, w2, w_recv])
    offers.flush()
    offers.add_all([
        models.CouponGift(
            sender_wallet_item_id=2301, nonce="nonce_pending_2301",
            expires_at=now + timedelta(hours=14),
        ),
        models.CouponGift(
            sender_wallet_item_id=2302, nonce="nonce_claimed_2302",
            expires_at=now + timedelta(hours=10), recipient_wallet_item_id=2303,
        ),
    ])
    offers.commit()

    auth_gift = qbot.local_answer(offers, gift_q, "gifts_concierge", preview=False, user=sender)
    assert auth_gift["action_route"] == "/wallet"
    assert "待領取 1 筆" in auth_gift["answer"]
    assert "好友已領取 1 筆" in auth_gift["answer"]
    assert "手打檸檬茶買一送一券" in auth_gift["answer"]

    # 3) Round 16 (V50): my_bargains_concierge vs bargain_guide / bargain_offers disambiguation
    assert qbot.local_request(qbot.Question(message="砍價點玩？")) == "bargain_guide"
    assert qbot.local_request(qbot.Question(message="有咩砍價優惠？")) == "bargain_offers"

    my_bg_q = qbot.Question(message="我發起嘅砍價進度如何？我砍到幾多錢？")
    assert qbot.local_request(my_bg_q) == "my_bargains_concierge"
    guest_bg = qbot.local_answer(offers, my_bg_q, "my_bargains_concierge", preview=False, user=None)
    assert guest_bg["action_route"] == "/login"

    bg_camp = BargainCampaign(
        id=2401, shop_id=1, name="招牌烤魚雙人砍價餐",
        original_price=Decimal("268.00"), floor_price=Decimal("128.00"),
        stock_total=20, stock_left=15, helper_limit=5, status="active",
        expires_at=now + timedelta(days=3),
    )
    offers.add(bg_camp)
    offers.flush()
    offers.add(
        BargainSession(
            id=2501, campaign_id=2401, user_id=205,
            current_price=Decimal("168.00"), target_price=Decimal("128.00"),
            paid_amount=Decimal("268.00"), status="active", helper_count=3,
            stock_locked=True, expires_at=now + timedelta(hours=9),
        )
    )
    offers.commit()

    auth_bg = qbot.local_answer(offers, my_bg_q, "my_bargains_concierge", preview=False, user=sender)
    assert auth_bg["action_route"] == "/bargain"
    assert "進行中 1 場" in auth_bg["answer"]
    assert "HK$168.00" in auth_bg["answer"]
    assert "差 HK$40.00 到底價 HK$128.00" in auth_bg["answer"]
    assert "3/5 人助力" in auth_bg["answer"]


def test_v55_v56_party_idioms_notifications_etag_and_pos_hk_phone(offers):
    """Rounds 21–22 (V55–V56): HK Cantonese party idioms, <15ms notifications_concierge,
    home.py broadcast unread alignment, Core API 7-endpoint RFC 9110 ETag 304, and POS +852 phone normalization."""
    from fastapi.testclient import TestClient
    from app.http_etag import compute_etag, etag_matches
    from app.main import app
    from app.database import get_db
    from app.qbot_recommendations import normalize_hk_party_idioms
    from app.routers import home as home_router, notifications as notif_router
    from app.routers.redemption import lookup_redemption, normalize_hk_phone_digits

    # 1) Round 21 (V55): HK Cantonese dining party idioms & anti-false-positive on '一個人均'
    assert normalize_hk_party_idioms("銅鑼灣拍拖晚市兩舊水樓下套餐").endswith(" 2人")
    assert normalize_hk_party_idioms("一家三口飲茶套餐").endswith(" 3人")
    assert normalize_hk_party_idioms("一家四口打邊爐套餐").endswith(" 4人")
    assert normalize_hk_party_idioms("獨食燒肉套餐").endswith(" 1人")
    assert qbot.local_request(qbot.Question(message="一人前燒肉套餐")).context.people == 1
    assert normalize_hk_party_idioms("一個人均 HK$150 套餐") == "一個人均 HK$150 套餐"
    assert normalize_hk_party_idioms("3個人拍拖慶祝套餐") == "3個人拍拖慶祝套餐"

    assert qbot.comparison_request("比較拍拖套餐，總預算兩舊半") == (2, Decimal("250"))
    assert qbot.comparison_request("比較一家四口套餐，總預算五舊水") == (4, Decimal("500"))

    couple_req = qbot.local_request(qbot.Question(message="銅鑼灣拍拖晚市总预算兩舊水樓下套餐"))
    assert couple_req is not None and couple_req.kind == "package"
    assert couple_req.context.people == 2
    assert couple_req.context.slot == "dinner"
    assert couple_req.context.district == "銅鑼灣"
    assert couple_req.context.total == Decimal("200")

    avg_req = qbot.local_request(qbot.Question(message="推薦一個人均 HK$150 套餐"))
    assert avg_req is not None and avg_req.kind == "package"
    assert avg_req.context.people is None
    assert avg_req.context.per_person == Decimal("150")

    # 2) Round 21 (V55): <15ms notifications_concierge + home.py unread alignment
    assert qbot.local_request(qbot.Question(message="點樣關閉限時通知？")) != "notifications_concierge"
    assert qbot.local_request(qbot.Question(message="How to turn off notifications?")) != "notifications_concierge"

    notif_q = qbot.Question(message="我有咩未讀通知？")
    assert qbot.local_request(notif_q) == "notifications_concierge"
    assert qbot.local_request(qbot.Question(message="Check my unread notifications")) == "notifications_concierge"

    guest_notif = qbot.local_answer(offers, notif_q, "notifications_concierge", preview=False, user=None)
    assert guest_notif["action_route"] == "/login"
    preview_notif = qbot.local_answer(offers, notif_q, "notifications_concierge", preview=True, user=None)
    assert preview_notif["action_route"] == "/notifications"

    diner = models.User(id=305, name="May", email="may@example.com", password_hash="inert", phone="+852 9123-4567", role="customer")
    vendor = models.User(id=306, name="Boss", email="boss@example.com", password_hash="inert", phone="61112222", role="vendor")
    offers.add_all([diner, vendor])
    offers.flush()
    shop1 = offers.query(models.Shop).filter_by(id=1).first()
    if shop1 is not None:
        shop1.vendor_id = vendor.id
    offers.add_all([
        models.Notification(id=3101, user_id=None, title="全港夏日美食節公告", body="系統廣播", is_read=False),
        models.Notification(id=3102, user_id=diner.id, title="套餐訂單已出券", body="已存入卡包", is_read=False),
        models.Notification(id=3103, user_id=diner.id, title="印花獎賞已領取", body="謝謝支持", is_read=True),
    ])
    offers.commit()

    auth_notif = qbot.local_answer(offers, notif_q, "notifications_concierge", preview=False, user=diner)
    assert auth_notif["action_route"] == "/notifications"
    assert "個人未讀 1 則" in auth_notif["answer"]
    assert "【未讀】套餐訂單已出券" in auth_notif["answer"]
    assert "• 全港夏日美食節公告" in auth_notif["answer"]

    home_before = home_router.get_home(lat=None, lng=None, user=diner, db=offers)
    notif_before = notif_router.get_notifications(user=diner, db=offers)
    assert home_before["unread_notifications"] == 1
    assert notif_before["notification_count"] == 1

    notif_router.mark_all_read(user=diner, db=offers)
    home_after = home_router.get_home(lat=None, lng=None, user=diner, db=offers)
    notif_after = notif_router.get_notifications(user=diner, db=offers)
    assert home_after["unread_notifications"] == 0
    assert notif_after["notification_count"] == 0

    # 3) Round 22 (V56): Core Production API 7-endpoint conditional ETag (304 Not Modified)
    sample_tag = compute_etag({"a": 1, "b": 2})
    assert sample_tag.startswith('"cg-') and len(sample_tag) == 25
    assert etag_matches(sample_tag, sample_tag)
    assert etag_matches(f"W/{sample_tag}", sample_tag)
    assert etag_matches(f'"cg-00000000000000000000", {sample_tag}', sample_tag)
    assert etag_matches("*", sample_tag)
    assert not etag_matches('"cg-ffffffffffffffffffff"', sample_tag)

    from sqlalchemy.pool import StaticPool
    http_engine = create_engine(
        "sqlite://",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
    )
    Base.metadata.create_all(http_engine)

    def _override_db():
        with Session(http_engine) as s:
            yield s

    app.dependency_overrides[get_db] = _override_db
    try:
        client = TestClient(app)
        for path in (
            "/api/v3/advertisement-banners",
            "/api/v3/get-area-list",
            "/api/v3/get-category-list",
            "/api/v3/get-subscription-categories-list",
            "/api/v3/get-subscription-plan-list",
            "/api/v3/app-config",
            "/api/v3/new-filter-details",
        ):
            r1 = client.get(path)
            assert r1.status_code == 200, path
            etag = r1.headers.get("etag")
            assert etag and etag.startswith('"cg-'), path
            assert r1.headers.get("cache-control") == "public, max-age=60", path

            r304 = client.get(path, headers={"If-None-Match": etag})
            assert r304.status_code == 304, path
            assert r304.content == b"", path
            assert r304.headers.get("etag") == etag, path

            r_weak = client.get(path, headers={"If-None-Match": f"W/{etag}"})
            assert r_weak.status_code == 304, path
    finally:
        app.dependency_overrides.pop(get_db, None)
        http_engine.dispose()

    # 4) Round 22 (V56): POS HK +852 <-> 8-digit supplementary redemption lookup
    assert normalize_hk_phone_digits("+852 9123-4567") == "91234567"
    assert normalize_hk_phone_digits("00852 6123 4567") == "61234567"
    assert normalize_hk_phone_digits("91234567") == "91234567"
    assert normalize_hk_phone_digits("+86 13800138000") == "8613800138000"

    now_utc = datetime.now(timezone.utc).replace(tzinfo=None)
    cpn = models.Coupon(
        id=3201, shop_id=1, vendor_id=vendor.id, coupon_name="招牌叉燒飯立減券",
        kind="coupon", sale_price=Decimal("0.00"), min_spend=Decimal("60.00"),
        total=50, remaining=45, status="active",
        valid_from=now_utc - timedelta(days=1), valid_to=now_utc + timedelta(days=7),
    )
    offers.add(cpn)
    offers.flush()
    wi = models.WalletItem(
        id=3301, user_id=diner.id, coupon_id=cpn.id,
        status=1, source="claim", code="889911",
        qr_expires_at=now_utc + timedelta(minutes=10),
    )
    offers.add(wi)
    offers.commit()

    # Owner phone in DB is '+852 9123-4567'; cashier queries bare 8-digit '91234567' AND '00852 9123 4567'
    found_8 = lookup_redemption(phone="91234567", vendor=vendor, db=offers)
    assert any(it["wallet_item_id"] == 3301 for it in found_8["items"])
    found_00852 = lookup_redemption(phone="00852 9123 4567", vendor=vendor, db=offers)
    assert any(it["wallet_item_id"] == 3301 for it in found_00852["items"])
