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
