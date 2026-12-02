"""Authentic Hong Kong district showcase dataset (Wan Chai, Causeway Bay,
Tsim Sha Tsui, Mong Kok, Central, Jordan) for internal & public showcase
environments.

100% original fictional merchants, structured 1/2/4-person packages,
coupons, and Cantonese/Hong Kong verified customer reviews + merchant
replies. Designed to be idempotent and strictly separated from the core
26-shop unit-test fixture so existing count assertions remain intact.
"""
import json
from datetime import datetime, timedelta, timezone

from . import config, models, security
from .cashback_service import lock_account
from .models_line_b import Review
from .routers.packages import store_package
from .routers.reviews import recompute_rating
from .schemas_packages import PackageCreateIn


# (name, name_en, category, area, district, street_address, lat, lng,
#  shop_cover, intro, packages, coupon_spec)
# packages: [(title, people, orig_hkd, price_hkd, slot, need_booking,
#             cover, items, includes, excludes)]
HK_SHOWCASE_MERCHANTS = [
    (
        "金鳳冰室・灣仔店", "Golden Phoenix Bing Sutt", "飲食", "香港", "灣仔",
        "灣仔軒尼詩道 188 號地下", 22.2778, 114.1731,
        "assets/images/mvp-shop-cha-chaan-teng.jpg",
        "港式懷舊冰室，主打即焗酥皮菠蘿油、滑蛋叉燒飯及絲襪奶茶，平日午市翻枱極快。",
        [
            ("1 人工作日招牌午市餐", 1, 88, 64, "星期一至五 11:30–14:30", False,
             "assets/images/mvp-offer-hong-kong-lunch.jpg",
             [("滑蛋叉燒飯 / 沙嗲牛肉麵", 1), ("即焗菠蘿油", 1), ("熱／凍絲襪奶茶", 1)],
             "免收加一服務費", "凍飲轉特飲"),
            ("2 人懷舊冰室下午茶", 2, 148, 108, "每日 14:30–17:30", False,
             "assets/images/mvp-offer-iced-lemon-tea.jpg",
             [("厚切西多士", 1), ("瑞士雞翼（4 隻）", 1), ("招牌菠蘿油", 2), ("凍檸茶／奶茶", 2)],
             "免加一", "外賣盒"),
        ],
        ("午市滿 $80 減 $15", "Cash", 15, None, 80, "assets/images/mvp-offer-hong-kong-lunch.jpg"),
    ),
    (
        "炭火燒肉屋・灣仔店", "Sumibi Yakiniku Wan Chai", "飲食", "香港", "灣仔",
        "灣仔莊士敦道 74 號 1 樓", 22.2764, 114.1715,
        "assets/images/mvp-shop-sichuan-hotpot.jpg",
        "備長炭直烤和牛燒肉店，主打鹿兒島 A4 和牛拼盤及午市一人燒肉定食。",
        [
            ("1 人午市和牛燒肉定食", 1, 188, 138, "星期一至五 12:00–14:30", False,
             "assets/images/mvp-offer-beef-rib-slices.jpg",
             [("A4 和牛五花及牛舌（180g）", 1), ("日本越光米飯及麵豉湯", 1), ("前菜泡菜拼盤", 1)],
             "白飯任添", "另收加一服務費"),
            ("2 人備長炭和牛盛合晚餐", 2, 688, 498, "每日 18:00–21:30", True,
             "assets/images/mvp-deal-hotpot-duo.jpg",
             [("鹿兒島 A4 和牛五點盛合", 1), ("厚切鹽燒牛舌", 1), ("溫泉蛋凱撒沙律", 1), ("烏龍茶／柚子梳打", 2)],
             "包炭爐費", "加一服務費"),
        ],
        ("晚市燒肉 88 折", "Discount", None, 12, 300, "assets/images/mvp-offer-beef-rib-slices.jpg"),
    ),
    (
        "翠苑點心茶樓・銅鑼灣店", "Jade Garden Dim Sum CWB", "飲食", "香港", "銅鑼灣",
        "銅鑼灣羅素街 38 號 5 樓", 22.2784, 114.1823,
        "assets/images/mvp-shop-dim-sum-room.jpg",
        "銅鑼灣摩登粵式點心茶樓，堅持即叫即蒸，供應黑松露蝦餃及古法馬拉糕。",
        [
            ("2 人早午茶精選點心席", 2, 298, 218, "每日 10:00–15:30", False,
             "assets/images/mvp-set-dim-sum-tea.jpg",
             [("黑松露筍尖蝦餃（4 件）", 1), ("蟹籽燒賣皇（4 件）", 1), ("鮮蝦脆皮紅米腸", 1), ("古法馬拉糕", 1)],
             "包兩位香片／普洱茗茶", "加一按原價計算"),
            ("4 人銅鑼灣家庭茗茶宴", 4, 628, 468, "每日 11:00–16:00", True,
             "assets/images/mvp-offer-dim-sum-platter.jpg",
             [("精選點心六籠", 1), ("蜜汁叉燒拼燒腩仔", 1), ("上湯浸時蔬", 1), ("瑤柱蛋白炒飯", 1)],
             "四位茶芥", "公眾假期加一"),
        ],
        ("全日點心滿 $200 減 $35", "Cash", 35, None, 200, "assets/images/mvp-offer-siu-mai.jpg"),
    ),
    (
        "泰香館・銅鑼灣店", "Siam Aroma Causeway Bay", "飲食", "香港", "銅鑼灣",
        "銅鑼灣登龍街 28 號 2 樓", 22.2789, 114.1818,
        "assets/images/mvp-shop-seafood-restaurant.jpg",
        "曼谷大廚主理正宗泰菜，招牌冬蔭功大頭蝦湯、炭燒豬頸肉及芒果糯米飯。",
        [
            ("2 人曼谷經典晚餐", 2, 398, 288, "每日 17:30–21:30", False,
             "assets/images/mvp-set-steamed-family-dinner.jpg",
             [("冬蔭功大頭蝦湯（細）", 1), ("炭燒豬頸肉配青木瓜沙律", 1), ("泰式炒金邊粉", 1), ("芒果糯米飯", 1), ("泰式青檸梳打", 2)],
             "無隱藏茶芥", "加一服務費"),
        ],
        ("泰菜晚市滿 $250 減 $40", "Cash", 40, None, 250, "assets/images/mvp-offer-steamed-sea-fish.jpg"),
    ),
    (
        "海景打邊爐・尖沙咀店", "Harbour Hotpot TST", "飲食", "九龍", "尖沙咀",
        "尖沙咀彌敦道 132 號 4 樓", 22.3005, 114.1722,
        "assets/images/mvp-shop-sichuan-hotpot.jpg",
        "主打招牌花膠濃雞湯及手切本地騸牯牛，卡位寬敞適合朋友聚餐。",
        [
            ("2 人手切肥牛花膠雞鍋", 2, 598, 438, "每日 17:30–22:30", True,
             "assets/images/mvp-offer-hotpot-buffet.jpg",
             [("招牌花膠走地雞湯底", 1), ("手切本地牛頸脊（中）", 1), ("手打墨魚滑及蝦滑雙拼", 1), ("時令蔬菜籃及響鈴", 1)],
             "包兩位醬料費", "加一服務費"),
            ("4 人維港歡聚火鍋宴", 4, 1180, 868, "每日 17:30–22:30", True,
             "assets/images/mvp-set-hotpot-for-four.jpg",
             [("花膠濃雞湯／重慶麻辣鴛鴦鍋", 1), ("手切牛頸脊及安格斯牛小排雙拼", 1), ("游水海蝦及鮑魚拼盤", 1), ("手打丸類拼盤及蔬菜籃", 1), ("竹蔗茅根一大壺", 1)],
             "包四位醬料及湯底", "加一服務費"),
        ],
        ("火鍋宵夜時段 85 折", "Discount", None, 15, 300, "assets/images/mvp-offer-hotpot-buffet.jpg"),
    ),
    (
        "鮨匠 Omakase・尖沙咀店", "Sushi Takumi TST", "飲食", "九龍", "尖沙咀",
        "尖沙咀亞士厘道 21 號 3 樓", 22.2974, 114.1704,
        "assets/images/mvp-shop-sushi-bar.jpg",
        "每日由豐洲及九州直送時令魚生，12 位檜木吧枱由日籍師傅即席握製。",
        [
            ("1 人午市廚師發辦 12 貫", 1, 520, 388, "星期二至日 12:00–14:30", True,
             "assets/images/mvp-offer-nigiri-selection.jpg",
             [("季節前菜及茶碗蒸", 1), ("時令握壽司 10 貫", 1), ("海膽拖羅手卷", 1), ("赤麵豉湯及靜岡蜜瓜", 1)],
             "包日本玄米茶", "加一服務費"),
            ("2 人晚市時令刺身壽司席", 2, 1380, 998, "星期二至日 18:30–21:30", True,
             "assets/images/mvp-set-sushi-for-two.jpg",
             [("時令刺身五點（兩位）", 1), ("師傅精選握壽司 16 貫", 1), ("炙燒吞拿魚腩手卷", 2), ("魚湯及抹茶雪糕", 2)],
             "包吧枱席位", "清酒及加一服務費"),
        ],
        ("壽司單點滿 $400 減 $60", "Cash", 60, None, 400, "assets/images/mvp-offer-hand-rolls.jpg"),
    ),
    (
        "老字號燒味王・旺角店", "Heritage Roast Mong Kok", "飲食", "九龍", "旺角",
        "旺角通菜街 62 號地下", 22.3189, 114.1708,
        "assets/images/mvp-shop-roast-meat-shop.jpg",
        "明爐炭燒燶邊叉燒與脆皮燒鵝，每日新鮮出爐，街坊與上班族排隊名店。",
        [
            ("1 人招牌雙拼燒味飯套餐", 1, 78, 58, "每日 11:00–20:30", False,
             "assets/images/mvp-offer-roast-pork-rice.jpg",
             [("半肥瘦叉燒拼脆皮燒鵝飯", 1), ("老火例湯", 1), ("蠔油郊外油菜", 1)],
             "免收加一", "轉燒鵝髀另加 $25"),
            ("2 人脆皮燒鵝半隻斬料餐", 2, 238, 178, "每日 11:30–21:00", False,
             "assets/images/mvp-offer-barbecue-platter.jpg",
             [("明爐脆皮燒鵝（例牌）", 1), ("蜜汁燶邊叉燒（例牌）", 1), ("白飯兩碗及老火例湯兩盅", 1)],
             "堂食外賣同價", "外賣膠袋費"),
        ],
        ("外賣斬料滿 $120 減 $20", "Cash", 20, None, 120, "assets/images/mvp-offer-barbecue-platter.jpg"),
    ),
    (
        "慢活咖啡館・旺角店", "Slow Brew Mong Kok", "飲食", "九龍", "旺角",
        "旺角黑布街 15 號地下", 22.3181, 114.1726,
        "assets/images/mvp-shop-coffee-house.jpg",
        "旺角靜巷自家烘焙咖啡館，供應全日酸種多士早午餐與自家製巴斯克蛋糕。",
        [
            ("1 人全日酸種早午餐配手沖", 1, 138, 98, "每日 09:00–17:00", False,
             "assets/images/mvp-set-pour-over-breakfast.jpg",
             [("牛油果慢煮蛋酸種多士", 1), ("單品手沖／燕麥奶拿鐵", 1)],
             "免收加一", "轉冷萃咖啡"),
            ("2 人週末咖啡蛋糕雙人組", 2, 198, 148, "每日 13:00–18:30", False,
             "assets/images/mvp-offer-cappuccino-pair.jpg",
             [("開心果巴斯克芝士蛋糕", 1), ("法式牛角窩夫", 1), ("精品咖啡兩杯", 2)],
             "免費 Wi-Fi 及插座", "額外甜品"),
        ],
        ("精品咖啡買一送一", "Gift", None, None, 0, "assets/images/mvp-offer-espresso-cake.jpg"),
    ),
    (
        "蘭桂坊小酒館・中環店", "Central Bistro", "飲食", "香港", "中環",
        "中環士丹利街 50 號 2 樓", 22.2825, 114.1552,
        "assets/images/mvp-shop-coffee-house.jpg",
        "中環上班族午市與放工小酌首選，主打慢煮牛肋骨、黑松露意粉及精選餐酒。",
        [
            ("1 人中環商務三道菜午市", 1, 218, 158, "星期一至五 11:45–14:30", False,
             "assets/images/mvp-set-claypot-for-two.jpg",
             [("今日濃湯或凱撒沙律", 1), ("黑松露野菌寬條麵／慢煮春雞", 1), ("美式咖啡或檸檬茶", 1)],
             "45 分鐘內上齊", "加一服務費"),
            ("2 人放工微醺牛扒晚餐", 2, 648, 468, "星期一至六 18:00–22:00", True,
             "assets/images/mvp-set-hakka-family-table.jpg",
             [("炭烤肉眼牛扒（12oz）", 1), ("蒜香白酒煮青口", 1), ("黑松露薯條", 1), ("紅／白酒或無酒精特飲", 2)],
             "包餐前麵包", "加一服務費"),
        ],
        ("中環晚市滿 $350 減 $50", "Cash", 50, None, 350, "assets/images/mvp-offer-espresso-cake.jpg"),
    ),
    (
        "靜心泰式水療・中環店", "Serene Thai Spa Central", "服務", "香港", "中環",
        "中環皇后大道中 70 號 8 樓", 22.2819, 114.1566,
        "assets/images/mvp-shop-spa-room.jpg",
        "全獨立套房泰式水療中心，由資深泰籍理療師主理，放工舒壓首選。",
        [
            ("1 人 60 分鐘泰式古法／香薰按摩", 1, 480, 328, "每日 11:00–22:00", True,
             "assets/images/mvp-offer-hot-stone-spa.jpg",
             [("海鹽足浴 10 分鐘", 1), ("全身古法或有機香薰按摩 60 分鐘", 1), ("泰式香茅熱茶及小點", 1)],
             "免小費硬性要求、獨立套房", "額外加鐘"),
            ("2 人同行 90 分鐘熱石水療", 2, 1280, 888, "每日 11:00–21:30", True,
             "assets/images/mvp-offer-couples-spa.jpg",
             [("雙人獨立套房熱石深層放鬆 90 分鐘", 2), ("肩頸草球熱敷", 2), ("有機花茶及芒果甜品", 2)],
             "已包服務費", "公眾假期需提前兩日預約"),
        ],
        ("首次水療體驗減 $120", "Cash", 120, None, 350, "assets/images/mvp-offer-hot-stone-spa.jpg"),
    ),
    (
        "廟街避風塘海鮮・佐敦店", "Typhoon Shelter Seafood Jordan", "飲食", "九龍", "佐敦",
        "佐敦吳松街 112 號地下", 22.3055, 114.1703,
        "assets/images/mvp-shop-seafood-restaurant.jpg",
        "鑊氣十足港式大排檔海鮮館，招牌避風塘炒辣蟹、椒鹽瀨尿蝦及蒜蓉粉絲蒸蟶子。",
        [
            ("2 人避風塘鑊氣海鮮餐", 2, 468, 348, "每日 17:30–23:00", False,
             "assets/images/mvp-offer-steamed-sea-fish.jpg",
             [("蒜蓉粉絲蒸蟶子皇（2 隻）", 1), ("椒鹽鮮魷", 1), ("豉椒炒蜆", 1), ("干炒牛河", 1)],
             "免茶芥", "啤酒飲品"),
            ("4 人招牌避風塘辣蟹宴", 4, 1080, 798, "每日 18:00–23:00", True,
             "assets/images/mvp-set-steamed-family-dinner.jpg",
             [("避風塘炒大肉蟹（約一斤半）", 1), ("清蒸沙巴龍躉", 1), ("椒鹽九肚魚", 1), ("蒜蓉炒通菜及揚州炒飯", 1)],
             "包四位白飯及茶芥", "加一服務費"),
        ],
        ("晚市小炒滿 $300 減 $45", "Cash", 45, None, 300, "assets/images/mvp-offer-steamed-sea-fish.jpg"),
    ),
    (
        "指尖美學美甲室・銅鑼灣店", "Atelier Nail CWB", "服務", "香港", "銅鑼灣",
        "銅鑼灣百德新街 55 號 3 樓", 22.2812, 114.1856,
        "assets/images/mvp-shop-nail-studio.jpg",
        "銅鑼灣日系私密美甲空間，採用日本進口 Presto 軟膠，絕不硬銷套票。",
        [
            ("1 人日系單色／漸變 Soak-off Gel 甲", 1, 360, 238, "每日 11:30–20:30", True,
             "assets/images/mvp-offer-manicure.jpg",
             [("修甲型及精緻去死皮", 1), ("日本進口單色或貓眼 Gel 甲", 1), ("指緣油滋養護理", 1)],
             "包卸除本單舊甲、絕不硬銷", "複雜手繪及立體飾品"),
        ],
        ("手腳 Gel 甲同行 85 折", "Discount", None, 15, 250, "assets/images/mvp-offer-manicure.jpg"),
    ),
]


REVIEWERS = [
    ("wing.foodie@hk-showcase.example", "阿Wing 搵食記"),
    ("kenji.wanchai@hk-showcase.example", "Kenji L."),
    ("mandy.cwb@hk-showcase.example", "Mandy C."),
    ("derek.tst@hk-showcase.example", "Derek 港島飯腳"),
    ("chloe.mk@hk-showcase.example", "Chloe 週末探店"),
]


# Curated authentic Cantonese / HK reviews mapped by shop name_en
# Each entry: (reviewer_idx, taste, ambience, service, tags, content, merchant_reply)
HK_REVIEWS = {
    "Golden Phoenix Bing Sutt": [
        (0, 5, 4, 5, ["性價比高", "上菜快", "上班族首選"],
         "灣仔軒尼詩道呢間午市真係快手，滑蛋叉燒飯炒得夠滑，菠蘿油仲係微暖脆皮，買午市套餐 $64 免加一好抵食。",
         "多謝阿Wing支持！午市每一轉菠蘿油都係即焗出爐，歡迎下星期再嚟幫襯。"),
        (1, 5, 4, 5, ["奶茶香滑", "核銷順暢"],
         "用 Coupon GO! 掃碼核銷兩秒搞掂，絲襪奶茶茶底夠厚唔會過甜，下午茶西多士兩個人分啱啱好。",
         None),
        (2, 4, 4, 5, ["懷舊環境", "份量足"],
         "瑞士雞翼入味，份量比想像中大，平日兩點半後去唔使排隊坐得好舒服。",
         "多謝你嘅評價，期待下次再見到你！"),
    ],
    "Sumibi Yakiniku Wan Chai": [
        (1, 5, 5, 5, ["和牛入口即溶", "午市抵食"],
         "莊士敦道午市一人燒肉 $138 食到 A4 和牛同牛舌，抽風做得好好，食完返公司完全無油煙味。",
         "多謝 Kenji！我哋特別加強咗炭爐抽風，等灣仔上班族午市都可以輕鬆嘆和牛。"),
        (3, 5, 5, 4, ["約會推介", "炭火夠香"],
         "同女朋友試咗二人和牛盛合，$498 質素拍得住千幾蚊放題，厚切牛舌爽口彈牙，記住提前預約。",
         None),
    ],
    "Jade Garden Dim Sum CWB": [
        (2, 5, 5, 5, ["即叫即蒸", "蝦餃皮薄"],
         "銅鑼灣食點心好難得環境咁企理，黑松露蝦餃皮薄大粒，紅米腸炸得夠脆唔油膩，二人茶席包茶芥好划算。",
         "多謝 Mandy 讚賞，師傅每日朝早手打蝦膠，希望你同朋友下次再嚟嘆茶！"),
        (4, 4, 5, 5, ["適合聚餐", "位置方便"],
         "星期日帶屋企人食四人茗茶宴，上菜次序幾好，炒飯有鑊氣，店員換碟好勤力。",
         None),
    ],
    "Siam Aroma Causeway Bay": [
        (0, 5, 4, 5, ["冬蔭功夠正", "份量夠兩人"],
         "登龍街呢間冬蔭功大頭蝦湯酸辣夠醒胃，豬頸肉邊位微焦好香，芒果糯米飯椰漿濃，兩人套餐 $288 飽到行唔郁。",
         "多謝支持！我哋湯底每日用新鮮香茅南薑熬製，好開心你鍾意。"),
        (4, 4, 4, 5, ["唔使等好耐", "無隱藏收費"],
         "條款寫得好清楚無古怪茶芥，店員核銷熟手，金邊粉炒得夠乾身。",
         None),
    ],
    "Harbour Hotpot TST": [
        (3, 5, 5, 5, ["花膠湯底濃郁", "手切肥牛正"],
         "四個朋友買咗維港火鍋宴，花膠雞湯第一碗飲落真係黏嘴！本地手切牛頸脊雪花靚，人均二百頭抵到爛。",
         "多謝 Derek 同班朋友幫襯！花膠雞湯每日熬足六個鐘，下次過嚟可以試埋我哋新出嘅手打蝦滑。"),
        (0, 5, 4, 5, ["卡位闊落", "服務貼心"],
         "尖沙咀打邊爐卡位夠闊，店員會主動幫手撇油同加湯，用券流程完全無任何白眼，會再回購。",
         None),
    ],
    "Sushi Takumi TST": [
        (1, 5, 5, 5, ["魚生新鮮", "師傅健談"],
         "亞士厘道午市 Omakase $388 有 12 貫加海膽拖羅手卷，醋飯溫度啱啱好，性價比喺尖沙咀算數一數二。",
         "多謝 Kenji 光臨！每逢星期二、五都有九州新貨到港，歡迎再預約吧枱位。"),
        (2, 5, 5, 5, ["慶生推介", "環境高雅"],
         "同老公慶祝紀念日買咗二人晚市席，炙燒拖羅油香爆棚，靜岡蜜瓜好甜，完全無因為用套餐而縮水。",
         None),
    ],
    "Heritage Roast Mong Kok": [
        (4, 5, 4, 4, ["燶邊叉燒正", "街坊名店"],
         "通菜街呢間半肥瘦叉燒燶邊帶蜜香，燒鵝皮脆肉嫩，午市雙拼飯包例湯 $58 喺旺角真係無得彈。",
         "多謝支持老字號！燒鵝每兩個鐘出一爐，建議十二點半前或者六點前嚟最脆口。"),
        (0, 4, 3, 5, ["外賣方便", "份量足"],
         "買咗二人斬料餐拎返屋企加餸，堂食外賣同價好公道，掃碼即拎唔使等。",
         None),
    ],
    "Slow Brew Mong Kok": [
        (4, 5, 5, 5, ["巴斯克必試", "文青打卡"],
         "黑布街靜中帶旺，開心果巴斯克芝士蛋糕流心唔膩，手沖耶加雪菲花香好突出，週末雙人組 $148 坐足一個下晝。",
         "多謝 Chloe！開心果巴斯克係我哋每日限量烘焙，好開心你鍾意。"),
        (2, 5, 5, 5, ["有插座Wi-Fi", "唔趕客"],
         "酸種多士烘得外脆內軟，店員好友善，平日帶電腦做嘢一流。",
         None),
    ],
    "Central Bistro": [
        (1, 5, 5, 5, ["中環快手午市", "環境有格調"],
         "士丹利街返工族救星！$158 三道菜 40 分鐘內上齊，慢煮春雞皮脆多汁，見客食飯好得體。",
         "多謝 Kenji！我哋專為中環午市優化咗出餐流程，歡迎再帶同事過嚟。"),
        (3, 5, 5, 4, ["牛扒高質", "放工小酌"],
         "二人肉眼牛扒套餐五成熟啱啱好，白酒煮青口鮮甜無沙，中環區計好抵食。",
         None),
    ],
    "Serene Thai Spa Central": [
        (2, 5, 5, 5, ["零硬銷", "手勢夠力"],
         "最怕美容按摩店 hard sell，呢間真係全程零推銷！泰籍師傅按肩頸穴位好準，做完海鹽足浴同香薰按摩即刻鬆晒。",
         "多謝 Mandy 信任！我哋堅持明碼實價絕不硬銷，歡迎隨時預約再嚟放鬆。"),
        (4, 5, 5, 5, ["獨立套房私密", "熱石好舒服"],
         "同閨蜜買咗雙人 90 分鐘熱石水療，套房乾淨香噴噴，做完仲有熱香茅茶飲。",
         None),
    ],
    "Typhoon Shelter Seafood Jordan": [
        (3, 5, 4, 5, ["鑊氣十足", "避風塘蟹必叫"],
         "佐敦大排檔風味但冷氣夠凍，避風塘炒蟹蒜蓉炸得金黃香脆，蟹肉結實鮮甜，四人餐 $798 免茶芥超抵！",
         "多謝 Derek！我哋隻隻肉蟹都係即叫即劏，下次過嚟可以試埋椒鹽瀨尿蝦。"),
        (0, 5, 4, 4, ["蟶子鮮甜", "乾炒牛河夠鑊氣"],
         "二人海鮮餐樣樣都熱辣辣上枱，豉椒炒蜆無沙，宵夜時間都好旺場。",
         None),
    ],
    "Atelier Nail CWB": [
        (2, 5, 5, 5, ["不硬銷", "款式持久"],
         "銅鑼灣呢間美甲室好細心，去死皮修得好乾淨完全唔痛，日本貓眼膠做完三個禮拜都仲好閃無甩邊。",
         "多謝 Mandy！記住平時多搽指緣油可以令甲面更持久，期待下次為你轉新色。"),
    ],
    # Also enrich core shops so home cards & detail pages show lively reviews
    "Sakura Sushi": [
        (0, 5, 5, 5, ["壽司新鮮", "位置方便"],
         "銅鑼灣行街順便食，雙人套餐三文魚腩同海膽都夠厚切，QR 碼核銷好順手。",
         "多謝支持櫻花壽司屋，歡迎下次再嚟試我哋季節限定手卷！"),
        (3, 5, 4, 5, ["性價比高", "回購多次"],
         "用埋 85 折券好抵食，平日晚市六點半前入座唔使排太耐。",
         None),
    ],
    "Shu Xiang Hotpot": [
        (1, 5, 4, 5, ["麻辣夠香", "牛小排高質"],
         "旺角打邊爐首選，麻辣湯底香而唔嗆喉，四人特價套餐份量足，免費送嘅麻辣牛小排好嫩滑。",
         "多謝 Kenji！我哋湯底用四川漢源花椒炒製，歡迎同朋友再嚟聚餐！"),
        (4, 5, 4, 5, ["份量夠四人", "核銷好快"],
         "四個人食完全夠飽，店員加湯換碟好快手，掃碼即用無任何額外限制。",
         None),
    ],
    "Tide Steam Kitchen": [
        (2, 5, 5, 5, ["蒸點清新", "西營盤必試"],
         "西營盤開放式蒸點吧好有氣氛，蝦餃同陳皮牛肉球都係即蒸，午市二人茶席 $198 好適合放假慢食。",
         "多謝 Mandy！小竹籠分批即蒸可以保持最佳溫度，歡迎下次試埋晚市蒸鮮家宴。"),
    ],
    "Clay Day Studio": [
        (4, 5, 5, 5, ["導師耐心", "成品好靚"],
         "同朋友報咗雙人釉彩小碟班，導師講解好細心，新手都畫到好靚嘅碟，三星期後去新蒲崗拎燒好嘅成品超有滿足感！",
         "多謝 Chloe 分享！見到你哋拎成品咁開心我哋都好有成功感。"),
    ],
}


def seed_hk_showcase(db):
    """Idempotently seed authentic Hong Kong district merchants, structured
    1/2/4-person packages, coupons, and verified Cantonese customer reviews."""
    if config.APP_ENV != "dev":
        return
    vendor = db.query(models.User).filter_by(
        email="vendor@coupon-go.example", role="vendor"
    ).first()
    if not vendor:
        return
    lock_account(db, vendor.id)
    now = datetime.now(timezone.utc).replace(tzinfo=None)

    # 1. Seed authentic HK district shops, branches, packages, and coupons
    for (name, en, category, area, district, address, lat, lng,
         shop_cover, intro, offers, coupon_spec) in HK_SHOWCASE_MERCHANTS:
        shop = db.query(models.Shop).filter_by(
            vendor_id=vendor.id, name_en=en
        ).first()
        if shop is None:
            cat_id = db.query(models.Category.id).filter_by(name=category).scalar()
            area_id = db.query(models.Area.id).filter_by(name=area).scalar()
            shop = models.Shop(
                vendor_id=vendor.id,
                name=name,
                name_en=en,
                category_id=cat_id,
                area_id=area_id,
                latitude=lat,
                longitude=lng,
                address=address,
                description=intro,
                phone="+852 2890 1234",
                image=shop_cover,
                is_approved=True,
                business_hours="每日 11:00–22:00",
            )
            db.add(shop)
            db.flush()
            db.add(models.Branch(
                shop_id=shop.id,
                name=name,
                address=address,
                latitude=lat,
                longitude=lng,
            ))

            for (title, people, orig, price, slot, booking,
                 pkg_cover, contents, includes, excludes) in offers:
                pkg, coupon = store_package(
                    db,
                    shop,
                    PackageCreateIn(
                        shop_id=shop.id,
                        name=title,
                        person_count=people,
                        original_price=orig,
                        package_price=price,
                        valid_from=now - timedelta(days=1),
                        valid_to=now + timedelta(days=90),
                        items=[{"name": n, "qty": q} for n, q in contents],
                        stock_total=30 if booking else 80,
                        refund_policy="anytime",
                        usage_rules={
                            "time_slots": [slot],
                            "need_booking": booking,
                            "weekday_only": "星期一至五" in slot,
                            "stackable": False,
                            "includes": [includes],
                            "excludes": [excludes],
                        },
                    ),
                )
                pkg.status = "active"
                pkg.images = json.dumps([pkg_cover, shop_cover])
                coupon.status = "active"
                coupon.image = pkg_cover

            if coupon_spec:
                c_title, c_type, cash_amt, pct, min_spend, c_img = coupon_spec
                db.add(models.Coupon(
                    shop_id=shop.id,
                    vendor_id=vendor.id,
                    coupon_type=c_type,
                    coupon_name=c_title,
                    name_en=c_title,
                    category_id=cat_id,
                    cash_amount=cash_amt,
                    percentage=pct,
                    gift=c_title if c_type == "Gift" else "",
                    min_spend=min_spend,
                    image=c_img,
                    valid_from=now - timedelta(days=1),
                    valid_to=now + timedelta(days=90),
                    total=200,
                    remaining=168,
                    downloads=32,
                    status="active",
                    kind="coupon",
                ))

    db.flush()

    # 2. Seed reviewer accounts
    reviewer_users = []
    for email, display_name in REVIEWERS:
        u = db.query(models.User).filter_by(email=email).first()
        if u is None:
            u = models.User(
                email=email,
                password_hash=security.hash_password("ShowcaseReview123!"),
                name=display_name,
                role="reviewer",
                is_active=False,
            )
            db.add(u)
            db.flush()
        reviewer_users.append(u)

    # 3. Seed verified reviews + merchant replies (idempotent per shop+reviewer)
    touched_shop_ids = set()
    for shop_en, review_rows in HK_REVIEWS.items():
        shop = db.query(models.Shop).filter_by(name_en=shop_en).first()
        if shop is None:
            continue
        coupon = db.query(models.Coupon).filter_by(
            shop_id=shop.id, status="active"
        ).first()
        if coupon is None:
            continue
        for idx, (r_idx, taste, ambience, service, tags, content, reply) in enumerate(review_rows):
            reviewer = reviewer_users[r_idx % len(reviewer_users)]
            exists = db.query(Review.id).filter_by(
                shop_id=shop.id, user_id=reviewer.id
            ).first()
            if exists:
                continue
            scan_time = now - timedelta(days=15 + idx * 3, hours=r_idx + 1)
            wi = models.WalletItem(
                user_id=reviewer.id,
                coupon_id=coupon.id,
                source="claim",
                status=2,
                claimed_at=scan_time - timedelta(hours=2),
                used_at=scan_time,
            )
            db.add(wi)
            db.flush()
            red = models.Redemption(
                wallet_item_id=wi.id,
                coupon_id=coupon.id,
                shop_id=shop.id,
                scanned_by_vendor_id=vendor.id,
                scanned_at=scan_time,
            )
            db.add(red)
            db.flush()
            overall = round((taste + ambience + service) / 3.0, 2)
            rev = Review(
                user_id=reviewer.id,
                shop_id=shop.id,
                redemption_id=red.id,
                wallet_item_id=wi.id,
                taste=taste,
                ambience=ambience,
                service=service,
                overall=overall,
                content=content,
                tags=json.dumps(tags, ensure_ascii=False),
                status="visible",
                counts_toward_rating=True,
                reply_text=reply or "",
                replied_at=(scan_time + timedelta(hours=5)) if reply else None,
                replied_by=vendor.id if reply else None,
                created_at=scan_time + timedelta(hours=1),
            )
            db.add(rev)
            touched_shop_ids.add(shop.id)

    db.flush()
    for sid in touched_shop_ids:
        recompute_rating(db, sid)
    seed_engagement_showcase(db)
    db.commit()


MALL_SHOWCASE_ITEMS = [
    ("Tesla Model 3 後輪驅動版", "Tesla Model 3 RWD", "現已開放 Q Point 兌換", "auto",
     4800000, 1, "精選", "assets/images/mall-tesla-model3.jpg", True),
    ("珍珠奶茶（大杯）", "Bubble Milk Tea (Large)", "指定台式飲品門市換領", "food",
     1200, 100, "熱門", "assets/images/mall-bubble-tea.jpg", False),
    ("手沖精品咖啡雙人券", "Pour-Over Coffee Pair", "慢活咖啡館門市換領", "food",
     1800, 60, "", "assets/images/mvp-offer-cappuccino-pair.jpg", False),
    ("Apple AirPods 4", "Apple AirPods 4", "原廠行貨一年保養", "digital",
     28000, 15, "精選", "assets/images/mall-airpods-4.jpg", True),
    ("Philips 健康空氣炸鍋", "Philips Airfryer", "家電生活熱換之選", "home",
     45000, 10, "", "assets/images/mall-air-fryer.jpg", False),
    ("iPhone 17 Pro 256GB", "iPhone 17 Pro 256GB", "旗艦智能手機限量兌換", "digital",
     399000, 3, "精選", "assets/images/mall-iphone-17-pro.jpg", True),
    ("精選餐飲 HK$50 禮券", "HK$50 Dining Cash Voucher", "全線合作餐廳通用", "voucher",
     500, 200, "熱門", "assets/images/mvp-offer-dim-sum-platter.jpg", False),
]


def seed_engagement_showcase(db):
    """Idempotently seed Q Point Mall rewards, Stamp Card campaigns, and initial customer Q Points."""
    from .deps import add_points, points_balance
    from .models_engagement import MallItem, MallOrder, StampCampaign, StampEvent, UserStampCard

    now = datetime.now(timezone.utc).replace(tzinfo=None)
    for title, title_en, sub, cat, pts, stock, badge, img, featured in MALL_SHOWCASE_ITEMS:
        existing = db.query(MallItem).filter_by(title=title).first()
        if existing is None:
            db.add(MallItem(
                title=title,
                title_en=title_en,
                subtitle=sub,
                category=cat,
                points_cost=pts,
                stock_total=stock,
                stock_left=stock,
                badge=badge,
                image=img,
                is_featured=featured,
                status="active",
                valid_to=now + timedelta(days=90),
            ))
        else:
            existing.category = cat
            existing.image = img
            existing.is_featured = featured
            existing.subtitle = sub
            existing.badge = badge

    stamp_specs = [
        ("Sakura Sushi", "櫻花壽司印花卡", "消費滿 $100 可獲 1 個印花", 5, "$50 優惠券",
         "assets/images/mvp-offer-nigiri-selection.jpg", 12, 3),
        ("Bliss Spa", "Bliss Spa 水療印花卡", "消費滿 $300 可獲 1 個印花", 10, "免費按摩 30 分鐘",
         "assets/images/mvp-offer-hot-stone-spa.jpg", 18, 5),
        ("Slow Brew Mong Kok", "慢活咖啡館印花卡", "消費滿 $50 可獲 1 個印花", 8, "1 杯免費咖啡",
         "assets/images/mvp-offer-cappuccino-pair.jpg", 30, 4),
    ]
    demo_customer = db.query(models.User).filter_by(
        email="demo@coupon-go.example"
    ).first()
    if demo_customer is not None:
        has_mall_order = (
            db.query(MallOrder.id).filter_by(user_id=demo_customer.id).first()
            is not None
        )
        cur_bal = points_balance(db, demo_customer.id)
        if not has_mall_order and cur_bal < 5869:
            add_points(db, demo_customer.id, 5869 - cur_bal, "welcome_bonus")

    for shop_en, title, rule, target, reward, cover, days, initial_stamps in stamp_specs:
        shop = db.query(models.Shop).filter_by(name_en=shop_en).first()
        if shop is None:
            continue
        camp = db.query(StampCampaign).filter_by(
            shop_id=shop.id, title=title
        ).first()
        if camp is None:
            reward_coupon = db.query(models.Coupon).filter_by(
                shop_id=shop.id, status="active"
            ).first()
            camp = StampCampaign(
                shop_id=shop.id,
                title=title,
                rule_text=rule,
                target_stamps=target,
                reward_title=reward,
                reward_coupon_id=reward_coupon.id if reward_coupon else None,
                cover_image=cover,
                valid_to=now + timedelta(days=days),
                status="active",
            )
            db.add(camp)
            db.flush()
        if demo_customer is not None:
            card = db.query(UserStampCard).filter_by(
                user_id=demo_customer.id, campaign_id=camp.id
            ).first()
            if card is None:
                card = UserStampCard(
                    user_id=demo_customer.id,
                    campaign_id=camp.id,
                    stamps_collected=initial_stamps,
                    status="in_progress",
                )
                db.add(card)
                db.flush()
                for idx in range(initial_stamps):
                    db.add(StampEvent(
                        card_id=card.id,
                        delta=1,
                        note=rule,
                        created_at=now - timedelta(days=initial_stamps - idx),
                    ))

