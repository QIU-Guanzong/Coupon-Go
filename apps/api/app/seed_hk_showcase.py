"""Authentic Hong Kong district showcase dataset (Wan Chai, Causeway Bay,
Tsim Sha Tsui, Mong Kok, Central, Jordan, Kwun Tong, Sha Tin, Sai Wan,
Tsuen Wan, Yuen Long, Tseung Kwan O, Sham Shui Po, Tuen Mun, Tai Wai)
for internal & public showcase environments.

100% original fictional merchants, Dianping / OpenRice-grade structured
1/2/4-person packages (with per-dish unit prices, category groups, and
multi-photo galleries), detailed voucher usage clauses, store announcements
& opening hours, and Cantonese/Hong Kong verified customer reviews (with
food photos, helpful vote counts, 4-5 star variance, and merchant replies).

Designed to be idempotent and strictly separated from the core 26-shop
unit-test fixture so existing count assertions remain 100% intact.
"""
import json
from datetime import datetime, timedelta, timezone

from . import config, models, security
from .cashback_service import lock_account
from .models_line_b import Review, ReviewHelpfulVote
from .models_packages import Package
from .routers.packages import store_package
from .routers.reviews import recompute_rating
from .schemas_packages import PackageCreateIn


# (name, name_en, category, area, district, street_address, lat, lng,
#  shop_cover, intro, packages, coupon_spec)
# packages: [(title, people, orig_hkd, price_hkd, slot, need_booking,
#             cover, items, includes, excludes)]
# items tuples support (dish_name, qty) OR (dish_name, qty, unit_price, group_label)
HK_SHOWCASE_MERCHANTS = [
    (
        "金鳳冰室・灣仔店", "Golden Phoenix Bing Sutt", "飲食", "香港", "灣仔",
        "灣仔軒尼詩道 188 號地下", 22.2778, 114.1731,
        "assets/images/mvp-shop-cha-chaan-teng.jpg",
        "港式懷舊冰室，主打即焗酥皮菠蘿油、滑蛋叉燒飯及絲襪奶茶，平日午市翻枱極快。",
        [
            ("1 人工作日招牌午市餐", 1, 88, 64, "星期一至五 11:30–14:30", False,
             "assets/images/mvp-offer-hong-kong-lunch.jpg",
             [("滑蛋叉燒飯／沙嗲牛肉公仔麵（二選一）", 1, 52, "招牌主食"),
              ("每日鮮焗酥皮菠蘿油", 1, 18, "烘焙小食"),
              ("古法瓦煲絲襪奶茶／凍檸茶", 1, 18, "港式茶飲")],
             "免收加一服務費", "凍飲轉紅豆冰／特飲另加 $8"),
            ("2 人懷舊冰室下午茶", 2, 148, 108, "每日 14:30–17:30", False,
             "assets/images/mvp-offer-iced-lemon-tea.jpg",
             [("花生醬厚切法蘭西多士", 1, 42, "招牌烘焙"),
              ("秘製瑞士汁雞翼（4 隻）", 1, 38, "熱辣小食"),
              ("即焗酥皮冰火菠蘿油", 2, 16, "招牌烘焙"),
              ("手沖絲襪奶茶／鮮檸茶", 2, 18, "港式茶飲")],
             "免收加一服務費及茶芥", "外賣打包盒每個 $2"),
        ],
        ("午市滿 $80 減 $15", "Cash", 15, None, 80, "assets/images/mvp-offer-hong-kong-lunch.jpg"),
    ),
    (
        "炭火燒肉屋・灣仔店", "Sumibi Yakiniku Wan Chai", "飲食", "香港", "灣仔",
        "灣仔莊士敦道 74 號 1 樓", 22.2764, 114.1715,
        "assets/images/mvp-shop-sichuan-hotpot.jpg",
        "備長炭直烤和牛燒肉店，主打鹿兒島 A4 和牛拼盤及午市一人燒肉定食，下吸式無煙烤爐食完零油煙。",
        [
            ("1 人午市和牛燒肉定食", 1, 188, 138, "星期一至五 12:00–14:30", False,
             "assets/images/mvp-offer-beef-rib-slices.jpg",
             [("鹿兒島 A4 和牛五花拼鹽燒牛舌（180g）", 1, 138, "炭火主菜"),
              ("日本新潟越光米飯及赤麵豉湯", 1, 28, "定食主食"),
              ("自家製韓式泡菜及胡麻豆腐前菜", 1, 22, "前菜小鉢")],
             "越光米白飯免費任添、免炭爐費", "堂食另收原價加一服務費"),
            ("2 人備長炭和牛盛合晚餐", 2, 688, 498, "每日 18:00–21:30", True,
             "assets/images/mvp-deal-hotpot-duo.jpg",
             [("鹿兒島 A4 和牛五點盛合（牛小排／肩胛／牛五花 320g）", 1, 428, "嚴選和牛"),
              ("仙台風厚切鹽燒牛舌芯", 1, 128, "人氣必點"),
              ("溫泉蛋黑松露凱撒沙律", 1, 68, "清爽前菜"),
              ("冷泡烏龍茶／日本柚子梳打", 2, 32, "特調飲品")],
             "包日本備長炭爐費及秘製燒肉醬料", "堂食另收原價加一服務費"),
        ],
        ("晚市燒肉 88 折", "Discount", None, 88, 300, "assets/images/mvp-offer-beef-rib-slices.jpg"),
    ),
    (
        "翠苑點心茶樓・銅鑼灣店", "Jade Garden Dim Sum CWB", "飲食", "香港", "銅鑼灣",
        "銅鑼灣羅素街 38 號 5 樓", 22.2784, 114.1823,
        "assets/images/mvp-shop-dim-sum-room.jpg",
        "銅鑼灣摩登粵式點心茶樓，俯瞰時代廣場街景，堅持每日早市手打蝦膠、即叫即蒸。",
        [
            ("2 人早午茶精選點心席", 2, 298, 218, "每日 10:00–15:30", False,
             "assets/images/mvp-set-dim-sum-tea.jpg",
             [("黑松露筍尖水晶蝦餃皇（4 件）", 1, 78, "招牌蒸點"),
              ("原隻鮮蝦蟹籽燒賣皇（4 件）", 1, 68, "招牌蒸點"),
              ("金網鮮蝦脆皮紅米腸粉", 1, 68, "手工腸粉"),
              ("古法黑糖鬆化馬拉糕", 1, 48, "傳統美點"),
              ("精選香片／陳年普洱茗茶茶位", 2, 18, "茗茶茶芥")],
             "已包兩位茗茶茶位費", "堂食按套餐原價另收加一服務費"),
            ("4 人銅鑼灣家庭茗茶宴", 4, 628, 468, "每日 11:00–16:00", True,
             "assets/images/mvp-offer-dim-sum-platter.jpg",
             [("手工精選點心拼盤六籠（蝦餃／燒賣／小籠包等）", 1, 248, "點心盛合"),
              ("蜜汁燶邊叉燒拼化皮燒腩仔", 1, 148, "明爐燒味"),
              ("瑤柱貴妃蛋白炒絲苗飯", 1, 118, "鑊氣主食"),
              ("濃雞湯杞子浸時令菜苗", 1, 66, "時令田園"),
              ("四位精選茗茶茶芥", 4, 12, "茗茶茶芥")],
             "已包四位茶芥及前菜小食", "星期日及公眾假期按原價另收加一服務費"),
        ],
        ("全日點心滿 $200 減 $35", "Cash", 35, None, 200, "assets/images/mvp-offer-siu-mai.jpg"),
    ),
    (
        "泰香館・銅鑼灣店", "Siam Aroma Causeway Bay", "飲食", "香港", "銅鑼灣",
        "銅鑼灣登龍街 28 號 2 樓", 22.2789, 114.1818,
        "assets/images/mvp-shop-seafood-restaurant.jpg",
        "曼谷大廚主理正宗泰菜，每日空運泰國香茅南薑及金枕頭芒果，招牌冬蔭功大頭蝦湯酸辣醒胃。",
        [
            ("2 人曼谷經典晚餐", 2, 398, 288, "每日 17:30–21:30", False,
             "assets/images/mvp-set-steamed-family-dinner.jpg",
             [("正宗冬蔭功大頭蝦湯（細鍋）", 1, 118, "泰式湯品"),
              ("炭燒泰北豬頸肉配青木瓜沙律", 1, 108, "炭燒招牌"),
              ("大頭蝦泰式炒金邊粉 Pad Thai", 1, 88, "經典主食"),
              ("椰汁雙色芒果糯米飯", 1, 48, "泰式甜品"),
              ("手打泰式青檸梳打／泰式奶綠", 2, 18, "特調飲品")],
             "無隱藏茶芥及前菜費", "堂食另收加一服務費"),
        ],
        ("泰菜晚市滿 $250 減 $40", "Cash", 40, None, 250, "assets/images/mvp-offer-steamed-sea-fish.jpg"),
    ),
    (
        "海景打邊爐・尖沙咀店", "Harbour Hotpot TST", "飲食", "九龍", "尖沙咀",
        "尖沙咀彌敦道 132 號 4 樓", 22.3005, 114.1722,
        "assets/images/mvp-shop-sichuan-hotpot.jpg",
        "尖沙咀人氣港式養生火鍋館，主打每日熬足 6 小時花膠濃雞湯及手切本地騸牯牛頸脊，卡位闊落。",
        [
            ("2 人手切肥牛花膠雞鍋", 2, 598, 438, "每日 17:30–22:30", True,
             "assets/images/mvp-offer-hotpot-buffet.jpg",
             [("招牌養生花膠走地雞濃湯鍋（含半隻鮮雞）", 1, 198, "招牌湯底"),
              ("手切本地騸牯牛頸脊（中碟）", 1, 218, "手切鮮肉"),
              ("手打鮮蝦滑拼墨魚滑雙拼", 1, 88, "手工滑類"),
              ("有機田園蔬菜籃配即炸響鈴卷", 1, 58, "時蔬豆品"),
              ("自助九宮格混醬料位", 2, 18, "醬料茶位")],
             "已包兩位混醬料費及湯底費", "堂食另收加一服務費；用餐時限 120 分鐘"),
            ("4 人維港歡聚火鍋宴", 4, 1180, 868, "每日 17:30–22:30", True,
             "assets/images/mvp-set-hotpot-for-four.jpg",
             [("花膠濃雞湯拼重慶牛油麻辣鴛鴦鍋", 1, 248, "鴛鴦湯底"),
              ("手切本地牛頸脊拼極佳級安格斯牛小排", 1, 398, "頂級肉類"),
              ("游水海蝦、鮮鮑魚及脆鯇魚片海鮮盛合", 1, 268, "時令海鮮"),
              ("潮州手打四寶丸拼有機蔬菜籃", 1, 142, "丸類時蔬"),
              ("自家煲竹蔗茅根馬蹄水（大壺）", 1, 52, "清潤飲品"),
              ("四位自助醬料位", 4, 18, "醬料茶位")],
             "已包四位醬料及鴛鴦湯底", "堂食另收加一服務費；用餐時限 120 分鐘"),
        ],
        ("火鍋宵夜時段 85 折", "Discount", None, 85, 300, "assets/images/mvp-offer-hotpot-buffet.jpg"),
    ),
    (
        "鮨匠 Omakase・尖沙咀店", "Sushi Takumi TST", "飲食", "九龍", "尖沙咀",
        "尖沙咀亞士厘道 21 號 3 樓", 22.2974, 114.1704,
        "assets/images/mvp-shop-sushi-bar.jpg",
        "每日由東京豐洲及九州空運時令魚鮮，12 席日本檜木吧枱由廿年經驗師傅即席握製江戶前壽司。",
        [
            ("1 人午市廚師發辦 12 貫", 1, 520, 388, "星期二至日 12:00–14:30", True,
             "assets/images/mvp-offer-nigiri-selection.jpg",
             [("季節先付三點及松葉蟹肉茶碗蒸", 1, 78, "前菜蒸物"),
              ("江戶前時令握壽司 10 貫（含中拖羅／金目鯛／帆立貝）", 1, 298, "板前握壽司"),
              ("北海道馬糞海膽吞拿魚蓉手卷", 1, 98, "招牌手卷"),
              ("魚骨赤麵豉湯及靜岡溫室蜜瓜", 1, 46, "吸物甘味")],
             "包檜木吧枱席位及宇治玄米茶", "堂食另收原價加一服務費"),
            ("2 人晚市時令刺身壽司席", 2, 1380, 998, "星期二至日 18:30–21:30", True,
             "assets/images/mvp-set-sushi-for-two.jpg",
             [("九州空運時令刺身五點盛（兩位份）", 1, 420, "時令造り"),
              ("師傅精選江戶前握壽司 16 貫（含備長炭炙燒大拖羅）", 1, 640, "板前握壽司"),
              ("極上海膽拖羅紫菜手卷", 2, 110, "招牌手卷"),
              ("鮮魚清湯及宇治抹茶雪糕配紅豆", 2, 50, "吸物甘味")],
             "包雙人吧枱連位及熱茶", "清酒單點及原價加一服務費"),
        ],
        ("壽司單點滿 $400 減 $60", "Cash", 60, None, 400, "assets/images/mvp-offer-hand-rolls.jpg"),
    ),
    (
        "老字號燒味王・旺角店", "Heritage Roast Mong Kok", "飲食", "九龍", "旺角",
        "旺角通菜街 62 號地下", 22.3189, 114.1708,
        "assets/images/mvp-shop-roast-meat-shop.jpg",
        "旺角街坊排隊四十年老字號，自設工場每日四輪明爐炭燒燶邊蜜汁叉燒與古法脆皮燒鵝。",
        [
            ("1 人招牌雙拼燒味飯套餐", 1, 78, 58, "每日 11:00–20:30", False,
             "assets/images/mvp-offer-roast-pork-rice.jpg",
             [("明爐脆皮燒鵝拼蜜汁燶邊叉燒雙拼絲苗飯", 1, 56, "明爐燒味"),
              ("每日鮮煲南北杏西洋菜老火例湯", 1, 12, "足料例湯"),
              ("蠔油郊外油菜", 1, 10, "時令灼菜")],
             "免收加一服務費、包例湯油菜", "升級原隻燒鵝髀另加 $25"),
            ("2 人脆皮燒鵝半隻斬料餐", 2, 238, 178, "每日 11:30–21:00", False,
             "assets/images/mvp-offer-barbecue-platter.jpg",
             [("古法明爐脆皮燒鵝（下庄例牌）", 1, 128, "招牌燒鵝"),
              ("半肥瘦蜜汁燶邊叉燒（例牌）", 1, 78, "鎮店叉燒"),
              ("泰國絲苗白飯兩碗配酸梅醬及老火例湯兩盅", 1, 32, "主食例湯")],
             "堂食及外賣斬料同價、免加一", "外賣保溫盒及膠袋費 $3"),
        ],
        ("外賣斬料滿 $120 減 $20", "Cash", 20, None, 120, "assets/images/mvp-offer-barbecue-platter.jpg"),
    ),
    (
        "慢活咖啡館・旺角店", "Slow Brew Mong Kok", "飲食", "九龍", "旺角",
        "旺角黑布街 15 號地下", 22.3181, 114.1726,
        "assets/images/mvp-shop-coffee-house.jpg",
        "旺角黑布街綠植木系自家烘焙咖啡館，供應天然酵母酸種多士早午餐與西西里開心果流心巴斯克。",
        [
            ("1 人全日酸種早午餐配手沖", 1, 138, 98, "每日 09:00–17:00", False,
             "assets/images/mvp-set-pour-over-breakfast.jpg",
             [("哈斯牛油果煙三文魚慢煮水波蛋酸種多士", 1, 88, "全日早午餐"),
              ("衣索比亞單品手沖咖啡／Oatly 燕麥奶拿鐵", 1, 50, "精品咖啡")],
             "免收加一服務費、免費高速 Wi-Fi", "升級冰滴咖啡另加 $12"),
            ("2 人週末咖啡蛋糕雙人組", 2, 198, 148, "每日 13:00–18:30", False,
             "assets/images/mvp-offer-cappuccino-pair.jpg",
             [("西西里開心果流心巴斯克芝士蛋糕", 1, 58, "自家烘焙甜品"),
              ("焦糖脆皮法式牛角窩夫配雲呢拿雪糕", 1, 52, "自家烘焙甜品"),
              ("自選意式精品咖啡／宇治抹茶拿鐵", 2, 44, "精品飲品")],
             "免收加一、設有充電插座", "繁忙時段入座限時 90 分鐘"),
        ],
        ("精品咖啡買一送一", "Gift", None, None, 0, "assets/images/mvp-offer-espresso-cake.jpg"),
    ),
    (
        "蘭桂坊小酒館・中環店", "Central Bistro", "飲食", "香港", "中環",
        "中環士丹利街 50 號 2 樓", 22.2825, 114.1552,
        "assets/images/mvp-shop-coffee-house.jpg",
        "中環士丹利街歐陸小酒館，午市承諾 40 分鐘高效率上齊三道菜，晚市適合放工微醺聚餐。",
        [
            ("1 人中環商務三道菜午市", 1, 218, 158, "星期一至五 11:45–14:30", False,
             "assets/images/mvp-set-claypot-for-two.jpg",
             [("法式牛肝菌忌廉濃湯／帕瑪森凱撒沙律", 1, 48, "前菜湯品"),
              ("黑松露野菌手工寬條麵／慢煮香草法國春雞（二選一）", 1, 138, "歐陸主菜"),
              ("即磨美式咖啡／有機伯爵茶", 1, 32, "餐後飲品")],
             "承諾 40 分鐘內上齊、包手工餐包", "堂食另收原價加一服務費"),
            ("2 人放工微醺牛扒晚餐", 2, 648, 468, "星期一至六 18:00–22:00", True,
             "assets/images/mvp-set-hakka-family-table.jpg",
             [("炭烤美國 Prime 肉眼牛扒（12oz）配烤蒜", 1, 348, "炭烤主菜"),
              ("法國白酒蒜香忌廉煮藍青口", 1, 128, "歐陸海鮮"),
              ("帕瑪森芝士黑松露脆薯條", 1, 68, "佐酒小食"),
              ("精選 House Red/White 餐酒或無酒精氣泡特飲", 2, 52, "微醺餐酒")],
             "包自家製酸種餐前麵包", "堂食另收原價加一服務費"),
        ],
        ("中環晚市滿 $350 減 $50", "Cash", 50, None, 350, "assets/images/mvp-offer-espresso-cake.jpg"),
    ),
    (
        "靜心泰式水療・中環店", "Serene Thai Spa Central", "服務", "香港", "中環",
        "中環皇后大道中 70 號 8 樓", 22.2819, 114.1566,
        "assets/images/mvp-shop-spa-room.jpg",
        "中環全獨立套房泰式水療中心，由十年經驗泰籍理療師主理，嚴格執行零硬銷承諾。",
        [
            ("1 人 60 分鐘泰式古法／香薰按摩", 1, 480, 328, "每日 11:00–22:00", True,
             "assets/images/mvp-offer-hot-stone-spa.jpg",
             [("喜馬拉雅玫瑰海鹽暖足浴（10 分鐘）", 1, 60, "迎賓足浴"),
              ("正宗泰式古法拉筋或有機植物香薰精油按摩（60 分鐘）", 1, 380, "深層理療"),
              ("清邁有機香茅薑茶及養生茶點", 1, 40, "療程茶點")],
             "全程零硬銷保證、獨立私密房間、免收小費", "如需指定理療師請於預約時說明"),
            ("2 人同行 90 分鐘熱石水療", 2, 1280, 888, "每日 11:00–21:30", True,
             "assets/images/mvp-offer-couples-spa.jpg",
             [("雙人獨立景觀套房火山熱石精油深層按摩（90 分鐘）", 2, 520, "雙人王牌療程"),
              ("泰北草本熱敷球肩頸舒緩護理", 2, 80, "重點舒緩"),
              ("有機蝶豆花香茅熱茶及迷你芒果糯米甜品", 2, 40, "療程茶點")],
             "已包全數服務費、雙人獨立套房、淋浴設施", "星期六日及公眾假期請提前 48 小時預約"),
        ],
        ("首次水療體驗減 $120", "Cash", 120, None, 350, "assets/images/mvp-offer-hot-stone-spa.jpg"),
    ),
    (
        "廟街避風塘海鮮・佐敦店", "Typhoon Shelter Seafood Jordan", "飲食", "九龍", "佐敦",
        "佐敦吳松街 112 號地下", 22.3055, 114.1703,
        "assets/images/mvp-shop-seafood-restaurant.jpg",
        "室內冷氣港式大排檔海鮮館，老師傅猛火生炒避風塘辣蟹、椒鹽瀨尿蝦及蒜蓉粉絲蒸蟶子皇。",
        [
            ("2 人避風塘鑊氣海鮮餐", 2, 468, 348, "每日 17:30–23:00", False,
             "assets/images/mvp-offer-steamed-sea-fish.jpg",
             [("金銀蒜粉絲蒸蘇格蘭蟶子皇（2 大隻）", 1, 148, "生猛海鮮"),
              ("避風塘椒鹽脆炸鮮魷鬚", 1, 108, "鑊氣小炒"),
              ("秘製豉椒紫蘇炒沙白蜆", 1, 108, "生猛海鮮"),
              ("猛火牌檔乾炒安格斯牛河", 1, 104, "牌檔主食")],
             "免收加一服務費、茶芥及花生前菜費", "啤酒汽水及酒水單點"),
            ("4 人招牌避風塘辣蟹宴", 4, 1080, 798, "每日 18:00–23:00", True,
             "assets/images/mvp-set-steamed-family-dinner.jpg",
             [("古法避風塘金蒜炒生猛大肉蟹（約一斤半）", 1, 488, "鎮店招牌"),
              ("古法蔥油清蒸沙巴龍躉（約一斤）", 1, 238, "游水鮮魚"),
              ("避風塘脆皮椒鹽九肚魚", 1, 118, "佐酒小炒"),
              ("馬拉盞啫啫唐生菜煲配揚州叉燒炒飯", 1, 188, "牌檔主食"),
              ("四位茶芥及絲苗白飯", 4, 12, "茶芥主食")],
             "已包四位白飯及茶芥、即叫即劏游水海鮮", "堂食另收加一服務費"),
        ],
        ("晚市小炒滿 $300 減 $45", "Cash", 45, None, 300, "assets/images/mvp-offer-steamed-sea-fish.jpg"),
    ),
    (
        "指尖美學美甲室・銅鑼灣店", "Atelier Nail CWB", "服務", "香港", "銅鑼灣",
        "銅鑼灣百德新街 55 號 3 樓", 22.2812, 114.1856,
        "assets/images/mvp-shop-nail-studio.jpg",
        "銅鑼灣百德新街日系採光美甲空間，全店採用日本 Presto 及 Riccagel 無毒孕婦可用軟膠，單次收費零硬銷。",
        [
            ("1 人日系單色／漸變 Soak-off Gel 甲", 1, 360, 238, "每日 11:30–20:30", True,
             "assets/images/mvp-offer-manicure.jpg",
             [("日式精細修甲型及甘皮死皮護理", 1, 90, "基礎護理"),
              ("日本 Presto 單色／晶石貓眼／柔霧漸變 Gel 甲（200 色任選）", 1, 230, "凝膠美甲"),
              ("法國天然植物指緣油及手部保濕修護", 1, 40, "滋養修護")],
             "包免費卸除舊 Soft Gel、7 日免費修補保養、單次明碼實價免收服務費", "複雜立體雕花、貼鑽及延長甲另議"),
        ],
        ("手腳 Gel 甲同行 85 折", "Discount", None, 85, 250, "assets/images/mvp-offer-manicure.jpg"),
    ),
    (
        "巧手台灣牛肉麵・觀塘駿業街店", "Artisan Beef Noodle Kwun Tong", "飲食", "九龍", "觀塘",
        "觀塘駿業街 56 號中海日升中心地下", 22.3116, 114.2248,
        "assets/images/mvp-rice-yard.jpg",
        "觀塘工廈區人氣台式手作湯麵店，每日慢熬 12 小時牛骨藥膳湯底，半筋半肉刀削麵配冷泡高山茶深得駿業街上班族追捧。",
        [
            ("1 人觀塘工廈紅燒半筋半肉麵午市", 1, 108, 76, "星期一至五 11:30–14:30", False,
             "assets/images/mvp-offer-hong-kong-lunch.jpg",
             [("慢熬 12 小時紅燒半筋半肉刀削麵", 1, 68, "鎮店湯麵"),
              ("古早味滷水溏心蛋拼鹽酥杏鮑菇", 1, 22, "台式小食"),
              ("南投冷泡高山四季春／黑糖冬瓜茶", 1, 18, "手作茶飲")],
             "免收加一服務費", "外賣湯麵分裝盒每個 $2"),
            ("2 人駿業街放工台式小聚餐", 2, 238, 168, "每日 17:30–21:00", False,
             "assets/images/mvp-set-claypot-for-two.jpg",
             [("紅燒半筋半肉牛肉麵／麻油雞腿麵（任選兩碗）", 2, 68, "招牌主食"),
              ("夜市鹽酥雞拼台南手工蝦卷雙拼", 1, 58, "夜市小食"),
              ("手作芋圓仙草凍／黑糖珍珠鮮奶", 2, 22, "台式甜品飲品")],
             "免收加一服務費及茶芥", "加配麻辣鴨血另加 $28"),
        ],
        ("觀塘午晚市滿 $100 減 $18", "Cash", 18, None, 100, "assets/images/mvp-offer-hong-kong-lunch.jpg"),
    ),
    (
        "活絡筋膜伸展館・觀塘成業街店", "FlexCore Stretch Studio Kwun Tong", "服務", "九龍", "觀塘",
        "觀塘成業街 7 號寧晉中心 15 樓", 22.3105, 114.2261,
        "assets/images/mvp-shop-fitness-loft.jpg",
        "觀塘東廣場旁運動科學筋膜伸展中心，專為東九龍寫字樓久坐族舒緩肩頸圓肩及腰背繃緊，單次明碼實價零硬銷。",
        [
            ("1 人 50 分鐘辦公室肩頸腰背筋膜伸展", 1, 520, 348, "每日 11:00–21:30", True,
             "assets/images/mvp-offer-gym-first-month.jpg",
             [("姿勢體態與脊骨活動度評估（10 分鐘）", 1, 100, "專業評估"),
              ("一對一深層筋膜刀鬆解及被動伸展（50 分鐘）", 1, 380, "核心理療"),
              ("居家彈力帶強化動作指導及草本熱敷", 1, 40, "課後舒緩")],
             "單次明碼實價免收服務費、絕不硬銷套票、免費借用運動服", "指定高級物理伸展導師另加 $80"),
            ("2 人同行工廈久坐族運動恢復體驗", 2, 980, 668, "每日 11:00–21:00", True,
             "assets/images/mvp-offer-cardio-membership.jpg",
             [("雙人同步下肢與肩胛深層被動伸展（50 分鐘）", 2, 390, "雙人核心理療"),
              ("Hyperice 氣壓腿部循環恢復靴放鬆（20 分鐘）", 2, 100, "運動恢復")],
             "已包全數服務費、提供獨立更衣室及運動短褲", "星期六日請提前 24 小時預約"),
        ],
        ("觀塘上班族首次筋膜伸展減 $100", "Cash", 100, None, 320, "assets/images/mvp-offer-gym-first-month.jpg"),
    ),
    (
        "沙田紅燒乳鴿小館・連城廣場店", "Sha Tin Pigeon & Claypot House", "飲食", "新界", "沙田",
        "沙田車站圍 1 號連城廣場 6 樓", 22.3822, 114.1878,
        "assets/images/mvp-tide-steam-kitchen.jpg",
        "傳承沙田三十年脆皮乳鴿與生滾雞粥手藝，選用廿五日齡妙齡乳鴿即叫即炸，皮脆肉嫩爆汁，新城市家庭聚餐熱選。",
        [
            ("2 人沙田招牌紅燒乳鴿雞粥餐", 2, 338, 248, "每日 11:30–21:30", False,
             "assets/images/mvp-set-claypot-for-two.jpg",
             [("生炸脆皮紅燒BB乳鴿（原隻即叫即炸）", 2, 88, "鎮店乳鴿"),
              ("沙田古法生滾鮮雞粥（足料細窩）", 1, 88, "生滾綿粥"),
              ("蒜蓉竹籠蒸山水滑豆腐配郊外油菜", 1, 50, "鄉土小菜"),
              ("兩位香片／鐵觀音茗茶茶芥", 2, 12, "茗茶茶芥")],
             "已包兩位茗茶茶芥費", "堂食按套餐原價另收加一服務費"),
            ("4 人新城市家庭乳鴿煲仔小菜宴", 4, 728, 538, "每日 17:30–21:30", True,
             "assets/images/mvp-set-hakka-family-table.jpg",
             [("生炸脆皮紅燒BB乳鴿（4 隻原隻上）", 1, 336, "鎮店乳鴿"),
              ("沙田生滾走地雞粥（家庭大窩）", 1, 148, "生滾綿粥"),
              ("金銀蒜粉絲蒸大元貝（4 隻）", 1, 116, "時令海鮮"),
              ("啫啫蝦醬通菜煲配山水豆腐花四碗", 1, 80, "小菜甜品"),
              ("四位精選茗茶茶芥", 4, 12, "茗茶茶芥")],
             "已包四位茶芥及餐後山水豆腐花", "堂食按套餐原價另收加一服務費"),
        ],
        ("沙田晚市小菜滿 $280 減 $40", "Cash", 40, None, 280, "assets/images/mvp-set-hakka-family-table.jpg"),
    ),
    (
        "城門河畔單車咖啡室・沙田店", "Riverside Cycle Cafe Sha Tin", "飲食", "新界", "沙田",
        "沙田源禾路 16 號沙田運動場地下河畔舖", 22.3849, 114.1924,
        "assets/images/mvp-lane-end-roastery.jpg",
        "坐擁城門河開揚河景的單車友善精品咖啡店，門外設專屬泊車架及免費補水站，主打高蛋白酸種早午餐與宇治抹茶麻糬窩夫。",
        [
            ("1 人城門河畔單車補給全日早餐", 1, 128, 92, "每日 08:30–17:30", False,
             "assets/images/mvp-set-pour-over-breakfast.jpg",
             [("黑松露炒滑蛋大啡菇烤雞胸酸種包全日早餐", 1, 86, "河畔早午餐"),
              ("自家烘焙單品冰美式／鮮榨奇異果蘋果冷壓汁", 1, 42, "活力飲品")],
             "免收加一服務費、門外設免費單車停泊架及打氣筒", "轉手沖藝伎咖啡豆另加 $18"),
            ("2 人河景慢活窩夫咖啡下午茶", 2, 208, 152, "每日 14:00–18:30", False,
             "assets/images/mvp-set-coffee-blending.jpg",
             [("宇治小山園抹茶麻糬比利時烈日窩夫配雪糕", 1, 68, "手作烘焙"),
              ("明太子芝士焗薯角配黑松露醬", 1, 52, "分享小食"),
              ("精選意式燕麥奶拿鐵／手搖凍檸啡", 2, 44, "精品咖啡")],
             "免收加一服務費、寵物友善河畔露天茶座", "週末繁忙時段用餐限時 90 分鐘"),
        ],
        ("單車友外賣精品咖啡 8 折", "Discount", None, 80, 40, "assets/images/mvp-offer-cappuccino-pair.jpg"),
    ),
    (
        "堅尼地城海傍手工意麵酒館", "Cadogan Harbour Pasta Bistro", "飲食", "香港", "西環",
        "西環堅尼地城新海傍街 38 號地下", 22.2836, 114.1274,
        "assets/images/mvp-shop-seafood-restaurant.jpg",
        "正對西環卑路乍灣海傍日落海景，每日以意大利 00 號麵粉及日本雞蛋鮮製手工意粉，黃昏嘆杯 Prosecco 睇日落人氣極高。",
        [
            ("2 人西環海傍日落手工意麵海鮮餐", 2, 538, 388, "每日 12:00–22:00", True,
             "assets/images/mvp-set-steamed-family-dinner.jpg",
             [("北海道海膽紅蝦墨魚汁手工扁意粉", 1, 198, "手工鮮製意麵"),
              ("意大利白酒香草炒大蜆配烤蒜酸種包", 1, 148, "海傍海鮮"),
              ("流心布拉塔芝士配意大利車厘茄黑醋沙律", 1, 96, "意式前菜"),
              ("西西里血橙氣泡特飲／精選意大利 Prosecco", 2, 48, "日落微醺")],
             "包海傍景觀座位優先安排及意式橄欖油餐包", "堂食另收原價加一服務費"),
            ("1 人港大西環區午市鮮製意麵套餐", 1, 158, 118, "星期一至五 12:00–15:00", False,
             "assets/images/mvp-offer-steamed-sea-fish.jpg",
             [("慢煮和牛面頰肉手工寬條麵／蒜香大蜆意粉（二選一）", 1, 112, "手工鮮製意麵"),
              ("是日意式烤南瓜忌廉湯或火箭菜沙律", 1, 24, "前菜湯品"),
              ("即磨意式濃縮美式咖啡／檸檬冰茶", 1, 22, "餐後飲品")],
             "午市免收加一服務費及茶芥", "升級經典提拉米蘇 Tiramisu 另加 $28"),
        ],
        ("西環海傍晚市滿 $320 減 $45", "Cash", 45, None, 320, "assets/images/mvp-set-steamed-family-dinner.jpg"),
    ),
    (
        "木漏れ日日式炭酸頭皮水療・西環店", "Komorebi Head Spa Sai Wan", "服務", "香港", "西環",
        "西環香港大學站 B1 出口德輔道西 342 號 2 樓", 22.2868, 114.1355,
        "assets/images/mvp-shop-hair-salon.jpg",
        "港大商圈日系靜謐頭部睡眠水療專門店，引入東京高濃度炭酸泉頭浸浴及 200 倍毛囊檢測，深層潔淨油脂並舒緩失眠頭痛。",
        [
            ("1 人 65 分鐘日本高濃度炭酸泉頭皮深層睡眠水療", 1, 580, 388, "每日 11:00–21:00", True,
             "assets/images/mvp-offer-scalp-care.jpg",
             [("200 倍高清光學頭皮毛囊檢測及水油分析", 1, 80, "專業檢測"),
              ("日本高濃度炭酸泉瀑布頭浸浴拼穴位指壓助眠按摩（50 分鐘）", 1, 420, "炭酸睡眠水療"),
              ("日本 Milbon 絲柔護髮吹整及宇治焙茶茶點", 1, 80, "養護吹整")],
             "獨立半躺式靜音水療房、單次明碼實價免收服務費、絕不硬銷套票", "過肩及腰長髮深層髮膜加配另議"),
        ],
        ("西環炭酸頭皮水療雙人同行 85 折", "Discount", None, 85, 380, "assets/images/mvp-offer-scalp-care.jpg"),
    ),
    (
        "路德圍爆汁生煎皇・荃灣店", "Lo Tak Court Pan-Fried Bun House", "飲食", "新界", "荃灣",
        "荃灣路德圍 28 號安富大廈地下", 22.3719, 114.1157,
        "assets/images/mvp-shop-dim-sum-room.jpg",
        "荃灣路德圍掃街人氣上海小館，師傅每日現包鮮肉爆汁生煎包與上海擔擔拉麵，底部煎至金黃焦脆芝麻香撲鼻，咬開滿口滾熱肉汁。",
        [
            ("1 人路德圍招牌爆汁生煎擔擔麵餐", 1, 92, 66, "每日 11:30–21:30", False,
             "assets/images/mvp-offer-siu-mai.jpg",
             [("招牌鮮肉爆汁生煎包（4 隻即煎起鑊）", 1, 38, "鎮店生煎"),
              ("滬式濃香花生麻醬擔擔拉麵／酸辣湯麵（二選一）", 1, 38, "手工湯麵"),
              ("自家磨製無糖黑豆漿／冰鎮桂花酸梅湯", 1, 16, "滬式飲品")],
             "免收加一服務費", "外賣防漏湯碗及生煎紙盒每套 $2"),
            ("2 人荃灣滬式小籠生煎二人小聚餐", 2, 218, 158, "每日 11:30–22:00", False,
             "assets/images/mvp-set-dim-sum-tea.jpg",
             [("招牌鮮肉爆汁生煎包（4 隻）拼皮薄鮮肉小籠包（4 隻）", 1, 78, "雙招牌點心"),
              ("鎮江香醋排骨配上海菜飯兩碗", 1, 76, "滬式小菜主食"),
              ("紹興花雕醉雞翼（4 隻）", 1, 36, "冷盤前菜"),
              ("自家製桂花酒釀丸子／鮮磨熱豆漿", 2, 14, "甜品飲品")],
             "免收加一服務費及茶芥", "升級蟹粉小籠包另加 $28"),
        ],
        ("路德圍堂食外賣滿 $90 減 $15", "Cash", 15, None, 90, "assets/images/mvp-offer-siu-mai.jpg"),
    ),
    (
        "南豐紗廠植萃調香工坊・荃灣店", "The Mills Botanical Scents Studio", "服務", "新界", "荃灣",
        "荃灣白田壩街 45 號南豐紗廠 2 樓 206 室", 22.3752, 114.1112,
        "assets/images/mvp-leaf-page-workshop.jpg",
        "進駐荃灣南豐紗廠文創地標的手作香氛工作室，嚴選法國格拉斯天然精油與美國大豆蠟，週末文青拍拖及閨蜜減壓手作熱點。",
        [
            ("1 人南豐紗廠天然大豆蠟燭調香工作坊", 1, 380, 268, "星期二至日 11:30–19:30", True,
             "assets/images/mvp-set-moss-terrariums.jpg",
             [("法國格拉斯 24 款天然單方精油嗅覺測評與前中後調配搭", 1, 100, "專業調香指導"),
              ("手作 180g 天然大豆蠟木芯香氛蠟燭連乾花裝飾（即場帶走）", 1, 240, "手作香氛成品"),
              ("有機洋甘菊花草茶及紗廠限定燙金禮盒包裝", 1, 40, "茶點禮盒")],
             "包全套調香工具材料及禮盒包裝、單次明碼實價免收服務費", "加購同款隨身滾珠香水油（10ml）另加 $88"),
            ("2 人閨蜜紗廠木質調室內擴香瓶手作班", 2, 720, 498, "星期二至日 11:30–19:30", True,
             "assets/images/mvp-set-desk-planter.jpg",
             [("雙人專屬木質／茶香／花果調香水配方設計指導（90 分鐘）", 2, 110, "雙人調香指導"),
              ("手作 150ml 藤枝室內無火擴香瓶連客製化英文刻字標籤", 2, 210, "手作擴香成品"),
              ("手沖玫瑰烏龍花茶及迷你香氛石掛飾兩枚", 2, 40, "茶點紀念品")],
             "已包全數材料導師費及免費燙金刻字、免收服務費", "包場私人派對（6 人以上）另議"),
        ],
        ("南豐紗廠手作香氛班二人同行 85 折", "Discount", None, 85, 380, "assets/images/mvp-set-moss-terrariums.jpg"),
    ),
    (
        "教育路秘製沙爹牛煲仔麵・元朗店", "Yuen Long Satay Beef Claypot Cafe", "飲食", "新界", "元朗",
        "元朗教育路 42 號地下", 22.4426, 114.0289,
        "assets/images/mvp-shop-cha-chaan-teng.jpg",
        "元朗街坊排隊名店，鎮店秘製白芝麻花生沙爹醬每日鮮炒，滾熱瓦煲沙爹肥牛公仔麵配即叫生炸大雞髀堪稱新界西邪惡美食代表。",
        [
            ("1 人元朗濃香沙爹肥牛瓦煲麵餐", 1, 86, 62, "每日 11:00–21:30", False,
             "assets/images/mvp-offer-hong-kong-lunch.jpg",
             [("秘製花生醬香沙爹美國肥牛瓦煲公仔麵（配太陽流心蛋）", 1, 52, "瓦煲招牌"),
              ("脆炸一口西多士配煉奶／蒜香牛油雞翼（2 隻）", 1, 18, "邪惡小食"),
              ("手撞港式絲襪凍奶茶／鹹檸七", 1, 16, "冰室特飲")],
             "免收加一服務費", "麵底轉出前一丁另加 $4；外賣盒每個 $2"),
            ("2 人教育路沙爹牛煲拼生炸大雞髀孖寶餐", 2, 176, 128, "每日 11:30–21:30", False,
             "assets/images/mvp-set-claypot-for-two.jpg",
             [("秘製濃香沙爹肥牛芝士瓦煲公仔麵", 1, 58, "瓦煲招牌"),
              ("即叫生炸脆皮巨型雞髀配沙律薯條", 1, 52, "鎮店炸髀"),
              ("懷舊黑松露炒滑蛋厚多士", 1, 34, "烘焙輕食"),
              ("手沖絲襪奶茶／粒粒紅豆冰", 2, 16, "港式茶飲")],
             "免收加一服務費及茶芥", "加配秘製沙爹金錢肚另加 $28"),
        ],
        ("元朗教育路全日滿 $80 減 $15", "Cash", 15, None, 80, "assets/images/mvp-offer-hong-kong-lunch.jpg"),
    ),
    (
        "形點北海道神黑石岩盤浴・元朗店", "YOHO Ganbanyoku Wellness Spa", "服務", "新界", "元朗",
        "元朗朗日路 8 號形點 II 期 3 樓 A312 號舖", 22.4462, 114.0354,
        "assets/images/mvp-shop-spa-room.jpg",
        "毗鄰港鐵元朗站的日式溫熱岩盤浴養生館，鋪設北海道天然神黑石釋放遠紅外線及負離子，躺平排汗祛濕助眠，堅持單次明碼實價零硬銷。",
        [
            ("1 人 50 分鐘北海道神黑石遠紅外線排毒岩盤浴", 1, 398, 248, "每日 11:00–22:00", True,
             "assets/images/mvp-offer-hot-stone-spa.jpg",
             [("InBody 身體水份代謝分析及養生黑豆茶迎賓", 1, 60, "課前評估"),
              ("北海道天然神黑石溫熱負離子岩盤浴躺平排汗（50 分鐘）", 1, 298, "神黑石岩盤浴"),
              ("獨立淋浴更衣套組及玫瑰電解質補水飲", 1, 40, "沐浴補給")],
             "包浴衣毛巾及淋浴用品、單次明碼實價免收服務費、絕不硬銷套票", "升級獨立私密雙人岩盤房另加 $60"),
            ("2 人同行神黑石岩盤浴配肩頸草本熱敷水療", 2, 960, 648, "每日 11:00–21:30", True,
             "assets/images/mvp-offer-couples-spa.jpg",
             [("雙人獨立私密套房北海道神黑石岩盤浴（45 分鐘）", 2, 280, "雙人岩盤浴"),
              ("日式芳香精油肩頸背穴位指壓舒緩（30 分鐘）", 2, 160, "肩頸深層理療"),
              ("沖繩黑糖薑母茶及膠原桃膠雪燕糖水", 2, 40, "養生茶點")],
             "已包全數服務費、雙人獨立岩盤套房、全程零硬銷保證", "星期六日及公眾假期請提前 24 小時預約"),
        ],
        ("元朗岩盤浴首次體驗減 $80", "Cash", 80, None, 240, "assets/images/mvp-offer-hot-stone-spa.jpg"),
    ),
    (
        "澳南海岸海景西班牙 Tapas 餐酒館", "O'South Coast Tapas & Paella Bistro", "飲食", "新界", "將軍澳",
        "將軍澳唐俊街 23 號 Monterey Place 地下海濱長廊 G08 號舖", 22.3036, 114.2621,
        "assets/images/mvp-shop-seafood-restaurant.jpg",
        "坐落將軍澳澳南海岸海濱長廊，望住跨灣大橋海景嘆正宗西班牙藏紅花海鮮飯 Paella 與黑毛豬火腿 Tapas，設寵物友善露天海風雅座。",
        [
            ("2 人澳南海岸日落西班牙海鮮飯晚餐", 2, 548, 398, "每日 12:00–22:00", True,
             "assets/images/mvp-set-steamed-family-dinner.jpg",
             [("傳統鐵鍋藏紅花大蝦青口西班牙海鮮飯 Paella（兩位用）", 1, 238, "招牌鐵鍋飯"),
              ("橄欖油蒜片辣椒鐵板海蝦 Gambas al Ajillo 配脆法包", 1, 118, "經典熱 Tapas"),
              ("西班牙伊比利亞黑毛豬火腿脆炸流心可樂餅（4 件）", 1, 88, "手工小食"),
              ("鮮果紅酒 Sangria／無酒精蜜桃氣泡特飲", 2, 52, "海濱微醺")],
             "包番茄蒜香烤麵包 Pan con Tomate 前菜", "堂食另收原價加一服務費"),
            ("4 人將軍澳海濱長廊 Tapas 歡聚派對宴", 4, 1080, 788, "每日 12:00–22:00", True,
             "assets/images/mvp-set-hakka-family-table.jpg",
             [("風乾 36 個月伊比利亞黑毛豬火腿拼曼徹格芝士木板", 1, 228, "冷盤盛合"),
              ("巨型鐵鍋墨魚汁海膽帶子大蝦西班牙海鮮飯（四位用）", 1, 388, "招牌鐵鍋飯"),
              ("慢煮西班牙煙燻紅椒八爪魚腳拼脆辣薯角 Patatas Bravas", 1, 216, "經典熱 Tapas"),
              ("即炸西班牙玉桂條 Churros 配濃黑朱古力醬", 1, 88, "傳統甜品"),
              ("自家浸製鮮果 Sangria（1L 分享壺）", 1, 160, "派對特飲")],
             "包四位餐前橄欖及烤蒜番茄麵包", "堂食另收原價加一服務費"),
        ],
        ("澳南海岸海景晚市滿 $350 減 $50", "Cash", 50, None, 350, "assets/images/mvp-set-steamed-family-dinner.jpg"),
    ),
    (
        "將軍澳核心器械普拉提室・TKO 店", "CoreFlow Reformer Pilates TKO", "服務", "新界", "將軍澳",
        "將軍澳唐賢街 19 號天晉匯 II 期 1 樓 118 號舖", 22.3069, 114.2598,
        "assets/images/mvp-shop-fitness-loft.jpg",
        "將軍澳站步行 3 分鐘全採光器械普拉提專門店，配備美國 Balanced Body 原廠 Reformer 核心床，最多 4 人精品小班精準雕塑體態及改善久坐腰背痛。",
        [
            ("1 人 55 分鐘 Reformer 器械普拉提核心雕塑小班", 1, 420, 258, "每日 09:30–21:00", True,
             "assets/images/mvp-offer-cardio-membership.jpg",
             [("脊柱核心穩定度與骨盆體態評估（10 分鐘）", 1, 80, "體態評估"),
              ("美國 Balanced Body Reformer 器械普拉提 4 人精品小班（55 分鐘）", 1, 300, "器械核心課"),
              ("防滑普拉提專業襪一對（全新贈送可帶走）", 1, 40, "專屬裝備")],
             "贈送全新防滑普拉提襪一對、單次明碼實價免收服務費、絕不硬銷套票", "升級一對一私人器械普拉提課另加 $280"),
        ],
        ("將軍澳器械普拉提雙人同行 85 折", "Discount", None, 85, 250, "assets/images/mvp-offer-cardio-membership.jpg"),
    ),
    (
        "合益泰竹昇雲吞蝦子麵・深水埗店", "Hop Yik Bamboo Noodle Sham Shui Po", "飲食", "九龍", "深水埗",
        "深水埗汝州街 168 號地下", 22.3304, 114.1618,
        "assets/images/mvp-rice-yard.jpg",
        "深水埗汝州街三代傳承古法竹昇壓麵老店，每日以大竹竿手壓全鴨蛋銀絲麵，配大地魚乾慢熬鮮蝦雲吞及現炸南乳脆豬手，街坊口碑載道。",
        [
            ("1 人深水埗古法竹昇蝦子撈麵雲吞餐", 1, 78, 56, "每日 11:00–21:30", False,
             "assets/images/mvp-offer-hong-kong-lunch.jpg",
             [("自家竹昇手打蝦子蠔油撈麵", 1, 44, "竹昇招牌"),
              ("大地魚湯原隻鮮蝦雲吞（4 粒）", 1, 20, "鮮蝦湯品"),
              ("自家煲夏枯草羅漢果涼茶／熱豆漿", 1, 14, "地道飲品")],
             "免收加一服務費", "外賣湯麵分裝盒每個 $2"),
            ("2 人汝州街竹昇麵南乳炸豬手孖寶餐", 2, 168, 118, "每日 11:30–21:30", False,
             "assets/images/mvp-set-claypot-for-two.jpg",
             [("竹昇鮮蝦雲吞湯麵拼蝦子薑蔥撈麵（各一碗）", 1, 78, "雙招牌麵食"),
              ("秘製南乳脆炸豬手（例牌 4 件）", 1, 52, "鎮店小食"),
              ("腐乳通菜／蠔油芥蘭（例牌）", 1, 18, "時令灼菜"),
              ("自家製竹蔗茅根水／冰凍豆漿", 2, 10, "清潤飲品")],
             "免收加一服務費及茶芥", "加配鮮炸鯪魚球另加 $22"),
        ],
        ("深水埗竹昇麵滿 $80 減 $15", "Cash", 15, None, 80, "assets/images/mvp-offer-hong-kong-lunch.jpg"),
    ),
    (
        "大南街手作植鞣皮革工坊・深水埗店", "Tai Nan Street Leathercraft Studio", "服務", "九龍", "深水埗",
        "深水埗大南街 198 號 1 樓", 22.3279, 114.1627,
        "assets/images/mvp-clay-day-studio.jpg",
        "坐落深水埗大南街皮革文青街區的手作皮具工作室，嚴選意大利托斯卡納植鞣牛皮，由職人手把手教授雙針馬鞍縫與燙金壓字，成品當日即場帶走。",
        [
            ("1 人大南街意大利植鞣牛皮卡片套手作班", 1, 380, 258, "星期二至日 12:00–20:00", True,
             "assets/images/mvp-set-handbuilt-mug.jpg",
             [("意大利托斯卡納 Pueblo 植鞣牛皮選色與裁皮打斬指導", 1, 100, "職人指導"),
              ("雙針馬鞍縫手縫多卡位名片套材料包（成品即場帶走）", 1, 240, "手作皮具成品"),
              ("免費英文名字燙金／壓印及大南街手沖掛耳咖啡", 1, 40, "燙金茶點")],
             "包全套皮革工具材料及免費燙金壓字、單次明碼實價免收服務費", "升級霍爾文馬臀皮 Shell Cordovan 另議"),
            ("2 人情侶閨蜜大南街植鞣皮短銀包手作班", 2, 880, 598, "星期二至日 12:00–20:00", True,
             "assets/images/mvp-set-glazed-plates.jpg",
             [("雙人一對二皮革床面打磨封邊與雙針手縫教學（150 分鐘）", 2, 120, "雙人職人指導"),
              ("意大利植鞣牛皮對摺短銀包材料套組連同色皮匙扣", 2, 280, "手作皮具成品"),
              ("免費雙人紀念日燙金刻字及牛皮紙禮盒包裝", 2, 40, "燙金禮盒")],
             "已包全數材料導師費及免費燙金禮盒、單次明碼實價免收服務費", "星期六日班次請提前 48 小時預約"),
        ],
        ("大南街皮革工作坊二人同行 85 折", "Discount", None, 85, 380, "assets/images/mvp-set-handbuilt-mug.jpg"),
    ),
    (
        "紅橋炭火串燒居酒屋・屯門店", "Hung Kiu Charcoal Skewers Izakaya", "飲食", "新界", "屯門",
        "屯門井財街 15 號金銘大廈地下（紅橋美食區）", 22.4018, 113.9774,
        "assets/images/mvp-shop-sichuan-hotpot.jpg",
        "屯門紅橋人氣深夜炭火串燒專門店，堅持日本備長炭生烤不油炸，主打鹽燒安格斯牛肋條、自家製月見免治雞肉棒及北海道一夜干花魚。",
        [
            ("2 人屯門紅橋備長炭串燒盛合晚餐", 2, 428, 298, "每日 17:30–00:30", False,
             "assets/images/mvp-offer-beef-rib-slices.jpg",
             [("炭燒美國安格斯牛肋條拼鹽燒厚切牛舌（共 4 串）", 1, 138, "炭火牛串"),
              ("日本阿波尾雞腿蔥串、明太子雞翼及自家製月見免治雞肉棒（共 6 串）", 1, 148, "招牌雞串"),
              ("蒜蓉牛油燒廣島蠔（2 隻）配炭燒明太子紫菜飯糰（2 個）", 1, 86, "海鮮主食"),
              ("日本生啤／巨峰提子梳打", 2, 28, "佐酒特飲")],
             "免收茶芥及前菜費", "堂食另收原價加一服務費"),
            ("4 人紅橋街坊宵夜炭火串燒清酒歡聚宴", 4, 868, 618, "每日 18:00–01:00", True,
             "assets/images/mvp-deal-hotpot-duo.jpg",
             [("主廚發辦備長炭串燒十六本盛合（含和牛肋條／豚肉荔枝卷／日本雞串）", 1, 388, "炭火串燒盛"),
              ("北海道一夜干花魚炭火直烤（原條）", 1, 138, "一夜干海鮮"),
              ("金銀蒜粉絲燒大元貝（4 隻）拼蜜汁燒菠蘿", 1, 148, "海鮮果蔬"),
              ("日式炒讚岐烏冬配枝豆前菜", 1, 74, "和風主食"),
              ("精選日本清酒一合（300ml）或無酒精特飲四杯", 1, 120, "微醺酒水")],
             "包毛豆前菜及備長炭直烤", "堂食另收原價加一服務費"),
        ],
        ("屯門紅橋晚市宵夜滿 $250 減 $40", "Cash", 40, None, 250, "assets/images/mvp-offer-beef-rib-slices.jpg"),
    ),
    (
        "屯門市廣場泰式草本足道水療・屯門店", "Tuen Mun Herbal Foot & Body Spa", "服務", "新界", "屯門",
        "屯門屯順街 1 號屯門市廣場 1 期 2 樓 2188 號舖", 22.3932, 113.9762,
        "assets/images/mvp-shop-spa-room.jpg",
        "屯門站天橋直達屯門市廣場的泰式草本足道及全身精油水療館，全獨立隔音房間配電動沙發，嚴守單次明碼實價零硬銷承諾。",
        [
            ("1 人 60 分鐘皇牌泰式草本足道肩頸舒緩", 1, 368, 238, "每日 11:00–22:30", True,
             "assets/images/mvp-offer-hot-stone-spa.jpg",
             [("清邁香茅檸檬葉暖足浴拼肩頸草本熱敷袋（15 分鐘）", 1, 78, "草本暖足"),
              ("古法泰式足底反射區穴位按摩拼小腿排酸（45 分鐘）", 1, 250, "皇牌足道"),
              ("泰北有機龍眼蜜茶及手工椰汁糕點", 1, 40, "養生茶點")],
             "單次明碼實價免收服務費及小費、書面保證全程零硬銷", "指定資深泰籍技師另加 $40"),
            ("2 人同行 90 分鐘全身泰式香薰精油舒壓水療", 2, 1080, 728, "每日 11:00–22:00", True,
             "assets/images/mvp-offer-couples-spa.jpg",
             [("雙人獨立靜音房玫瑰海鹽足浴（10 分鐘）", 2, 50, "迎賓足浴"),
              ("全身泰式天然植物香薰精油深層推拿（80 分鐘）", 2, 450, "雙人深層理療"),
              ("熱香茅薑茶及泰式紫米露甜品", 2, 40, "療程茶點")],
             "已包全數服務費、雙人獨立套房、全程零硬銷保證", "星期六日及公眾假期請提前 24 小時預約"),
        ],
        ("屯門泰式足道水療首次體驗減 $80", "Cash", 80, None, 230, "assets/images/mvp-offer-hot-stone-spa.jpg"),
    ),
    (
        "積存圍馳名雞粥煲仔飯・大圍店", "Tai Wai Claypot Rice & Chicken Congee", "飲食", "新界", "大圍",
        "大圍積存街 36 號地下", 22.3738, 114.1782,
        "assets/images/mvp-tide-steam-kitchen.jpg",
        "大圍站步行 3 分鐘積存圍三十年口碑老店，堅持原個砂煲生米猛火現煲臘味滑雞煲仔飯，揭蓋金黃脆飯焦香氣撲鼻，配生滾走地雞粥深受街坊食客推崇。",
        [
            ("2 人大圍炭香臘味滑雞煲仔飯雞粥孖寶", 2, 248, 178, "每日 11:30–23:00", False,
             "assets/images/mvp-set-claypot-for-two.jpg",
             [("原煲生米現煲古法臘腸潤腸北菇滑雞煲仔飯（金黃脆飯焦）", 1, 98, "鎮店煲仔飯"),
              ("大圍傳統生滾鮮走地雞粥（足料雙人細窩）", 1, 82, "馳名綿粥"),
              ("椒鹽脆炸九肚魚／蒜蓉炒時令油菜（二選一）", 1, 44, "風味小菜"),
              ("自家煲竹蔗茅根水／熱香片茶位", 2, 12, "清潤茶飲")],
             "免收加一服務費、已包兩位茶水", "煲仔飯加窩蛋每隻另加 $10；外賣砂煲按金另計"),
            ("4 人大圍圍村風味煲仔小菜家宴", 4, 568, 398, "每日 17:30–23:00", True,
             "assets/images/mvp-set-hakka-family-table.jpg",
             [("招牌臘味滑雞煲仔飯拼豉汁白鱔煲仔飯（雙瓦煲同上）", 1, 216, "雙招牌煲仔飯"),
              ("大圍馳名生滾貴妃雞粥（家庭大窩）", 1, 138, "馳名綿粥"),
              ("沙薑蔥油浸爽皮走地雞（半隻）", 1, 118, "圍村名菜"),
              ("啫啫蝦醬唐生菜煲配山水豆腐花四碗", 1, 96, "鑊氣小菜甜品")],
             "免收加一服務費及茶芥、送餐後山水豆腐花", "啤酒汽水單點另計"),
        ],
        ("大圍煲仔飯雞粥晚市宵夜滿 $200 減 $35", "Cash", 35, None, 200, "assets/images/mvp-set-claypot-for-two.jpg"),
    ),
    (
        "圍方日式岩鹽熱瑜珈普拉提館・大圍店", "The Wai Hot Yoga & Wellness Studio", "服務", "新界", "大圍",
        "大圍車公廟路 18 號圍方商場 4 樓 426 號舖", 22.3724, 114.1795,
        "assets/images/mvp-shop-fitness-loft.jpg",
        "大圍站上蓋圍方 The Wai 商場人氣身心靈運動空間，全房鋪設喜馬拉雅粉紅岩鹽牆釋放溫和遠紅外線，提供溫熱排毒瑜珈與低空絲綢空中瑜珈小班，零硬銷單次收費。",
        [
            ("1 人 60 分鐘喜馬拉雅岩鹽溫熱排毒伸展瑜珈", 1, 360, 228, "每日 09:30–21:30", True,
             "assets/images/mvp-offer-gym-first-month.jpg",
             [("喜馬拉雅粉紅岩鹽牆 38°C 遠紅外線溫熱瑜珈小班（60 分鐘）", 1, 280, "岩鹽熱瑜珈"),
              ("Manduka 專業防滑瑜珈墊與大小汗巾免費借用", 1, 40, "專屬裝備"),
              ("獨立淋浴更衣設施及沖繩海鹽檸檬電解質飲", 1, 40, "沐浴補給")],
             "單次明碼實價免收服務費、絕不硬銷會籍套票、包瑜珈墊毛巾", "遲到逾 10 分鐘為安全起見恕未能進場"),
            ("2 人閨蜜圍方空中瑜珈舒壓塑形體驗班", 2, 760, 498, "每日 10:00–21:00", True,
             "assets/images/mvp-offer-cardio-membership.jpg",
             [("雙人零基礎低空絲綢吊床倒立減壓與肩背開展小班（60 分鐘）", 2, 320, "雙人空中瑜珈"),
              ("導師課後懸浮打卡美照拍攝協助及有機花草茶", 2, 60, "打卡茶點")],
             "已包全數服務費及吊床裝備、最多 6 人精品小班、全程零硬銷", "上課請穿著有袖貼身運動上衣以防摩擦"),
        ],
        ("大圍岩鹽熱瑜珈及空中瑜珈雙人同行 85 折", "Discount", None, 85, 220, "assets/images/mvp-offer-gym-first-month.jpg"),
    ),
]


# Extra Dianping/OpenRice store metadata (MTR exit, signature dishes, structured hours, galleries)
HK_SHOP_EXTRAS = {
    "Golden Phoenix Bing Sutt": {
        "phone": "+852 2890 6188",
        "business_hours": {"星期一至五": "07:30–21:30", "星期六、日及公眾假期": "08:00–21:30", "菠蘿油出爐時段": "08:30 / 11:30 / 14:30"},
        "announcement": "港鐵灣仔站 A4 出口步行 2 分鐘｜必食即焗酥皮菠蘿油、滑蛋叉燒飯｜全日免收加一服務費",
        "gallery": [
            "assets/images/mvp-shop-cha-chaan-teng.jpg",
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-offer-iced-lemon-tea.jpg",
            "assets/images/mvp-offer-roast-pork-rice.jpg",
        ],
    },
    "Sumibi Yakiniku Wan Chai": {
        "phone": "+852 2574 8820",
        "business_hours": {"星期一至五": "12:00–15:00, 18:00–22:30", "星期六、日及公眾假期": "12:00–22:30", "最後截單": "21:45"},
        "announcement": "港鐵灣仔站 B2 出口步行 3 分鐘｜日本鹿兒島 A4 和牛直送・下吸式無煙炭爐食完唔留味",
        "gallery": [
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
            "assets/images/mvp-offer-beef-rib-slices.jpg",
            "assets/images/mvp-deal-hotpot-duo.jpg",
        ],
    },
    "Jade Garden Dim Sum CWB": {
        "phone": "+852 2838 7791",
        "business_hours": {"星期一至五": "10:00–16:30, 18:00–22:00", "星期六、日及公眾假期": "09:30–22:00"},
        "announcement": "港鐵銅鑼灣站 A 出口時代廣場對面｜點心師傅每日朝早手打鮮蝦膠，即叫即蒸",
        "gallery": [
            "assets/images/mvp-shop-dim-sum-room.jpg",
            "assets/images/mvp-set-dim-sum-tea.jpg",
            "assets/images/mvp-offer-dim-sum-platter.jpg",
            "assets/images/mvp-offer-siu-mai.jpg",
        ],
    },
    "Siam Aroma Causeway Bay": {
        "phone": "+852 2893 4412",
        "business_hours": {"星期一至日": "12:00–15:30, 17:30–22:30", "最後點餐": "21:45"},
        "announcement": "港鐵銅鑼灣站 B 出口登龍街美食區｜曼谷泰籍主廚主理・無隱藏茶芥收費",
        "gallery": [
            "assets/images/mvp-shop-seafood-restaurant.jpg",
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-offer-steamed-sea-fish.jpg",
        ],
    },
    "Harbour Hotpot TST": {
        "phone": "+852 2368 9210",
        "business_hours": {"星期一至日": "17:00–01:00", "宵夜優惠時段": "21:30 後入座享宵夜折扣"},
        "announcement": "港鐵尖沙咀站 B1 出口美麗華旁｜招牌花膠走地雞湯每日鮮熬 6 小時・手切本地騸牯牛",
        "gallery": [
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
            "assets/images/mvp-offer-hotpot-buffet.jpg",
            "assets/images/mvp-set-hotpot-for-four.jpg",
            "assets/images/mvp-offer-beef-rib-slices.jpg",
        ],
    },
    "Sushi Takumi TST": {
        "phone": "+852 2721 6098",
        "business_hours": {"星期二至日": "12:00–15:00, 18:30–22:30", "逢星期一": "例休（公眾假期照常營業）"},
        "announcement": "港鐵尖沙咀站 L5 出口步行 2 分鐘｜逢週二、五東京豐洲及九州空運魚鮮到港，建議提前留吧枱位",
        "gallery": [
            "assets/images/mvp-shop-sushi-bar.jpg",
            "assets/images/mvp-offer-nigiri-selection.jpg",
            "assets/images/mvp-set-sushi-for-two.jpg",
            "assets/images/mvp-offer-hand-rolls.jpg",
        ],
    },
    "Heritage Roast Mong Kok": {
        "phone": "+852 2395 1168",
        "business_hours": {"星期一至日": "10:30–21:30", "燒鵝出爐時間": "11:30 / 13:00 / 17:30 / 19:00"},
        "announcement": "港鐵旺角站 D3 出口步行 3 分鐘｜四十年自設炭爐工場・堂食與外賣斬料同價免加一",
        "gallery": [
            "assets/images/mvp-shop-roast-meat-shop.jpg",
            "assets/images/mvp-offer-roast-pork-rice.jpg",
            "assets/images/mvp-offer-barbecue-platter.jpg",
        ],
    },
    "Slow Brew Mong Kok": {
        "phone": "+852 2381 5022",
        "business_hours": {"星期一至五": "09:00–19:30", "星期六、日及公眾假期": "09:00–20:30"},
        "announcement": "港鐵旺角東站 B 出口／旺角站 E2 出口步行 5 分鐘｜自家烘焙單品豆・提供免費 Wi-Fi 及牆身插座",
        "gallery": [
            "assets/images/mvp-shop-coffee-house.jpg",
            "assets/images/mvp-set-pour-over-breakfast.jpg",
            "assets/images/mvp-offer-cappuccino-pair.jpg",
            "assets/images/mvp-offer-espresso-cake.jpg",
        ],
    },
    "Central Bistro": {
        "phone": "+852 2523 8910",
        "business_hours": {"星期一至六": "11:45–15:00, 17:30–23:00", "星期日": "休息"},
        "announcement": "港鐵中環站 D2 出口步行 3 分鐘｜午市商務套餐承諾 40 分鐘內上齊，放工 Happy Hour 特飲供應",
        "gallery": [
            "assets/images/mvp-shop-coffee-house.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-set-hakka-family-table.jpg",
        ],
    },
    "Serene Thai Spa Central": {
        "phone": "+852 2526 3308",
        "business_hours": {"星期一至日": "11:00–22:30", "最遲預約入場": "21:00"},
        "announcement": "港鐵中環站 C 出口步行 3 分鐘｜全獨立隔音私密套房・書面保證全程零硬銷、免簽套票",
        "gallery": [
            "assets/images/mvp-shop-spa-room.jpg",
            "assets/images/mvp-offer-hot-stone-spa.jpg",
            "assets/images/mvp-offer-couples-spa.jpg",
        ],
    },
    "Typhoon Shelter Seafood Jordan": {
        "phone": "+852 2770 4828",
        "business_hours": {"星期一至日": "17:00–00:30"},
        "announcement": "港鐵佐敦站 A 出口步行 3 分鐘｜室內冷氣企理座位・游水肉蟹及沙巴龍躉即叫即劏",
        "gallery": [
            "assets/images/mvp-shop-seafood-restaurant.jpg",
            "assets/images/mvp-offer-steamed-sea-fish.jpg",
            "assets/images/mvp-set-steamed-family-dinner.jpg",
        ],
    },
    "Atelier Nail CWB": {
        "phone": "+852 2882 9105",
        "business_hours": {"星期一至日": "11:30–21:00"},
        "announcement": "港鐵銅鑼灣站 E 出口百德新街步行 2 分鐘｜採用日本 Presto 無毒軟膠・包 7 天免費修補保養",
        "gallery": [
            "assets/images/mvp-shop-nail-studio.jpg",
            "assets/images/mvp-offer-manicure.jpg",
            "assets/images/mvp-shop-beauty-studio.jpg",
        ],
    },
    "Artisan Beef Noodle Kwun Tong": {
        "phone": "+852 2342 6618",
        "business_hours": {"星期一至六": "11:30–21:30", "星期日及公眾假期": "12:00–21:00"},
        "announcement": "港鐵觀塘站 B2 出口駿業街步行 4 分鐘｜每日慢熬 12 小時牛骨藥膳湯底・全日免收加一服務費",
        "gallery": [
            "assets/images/mvp-rice-yard.jpg",
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
        ],
    },
    "FlexCore Stretch Studio Kwun Tong": {
        "phone": "+852 2790 5512",
        "business_hours": {"星期一至五": "11:00–22:00", "星期六、日及公眾假期": "10:30–21:00"},
        "announcement": "港鐵觀塘站 B1 出口成業街寧晉中心步行 2 分鐘｜運動科學認證伸展師一對一理療・書面承諾零硬銷",
        "gallery": [
            "assets/images/mvp-shop-fitness-loft.jpg",
            "assets/images/mvp-offer-gym-first-month.jpg",
            "assets/images/mvp-offer-cardio-membership.jpg",
        ],
    },
    "Sha Tin Pigeon & Claypot House": {
        "phone": "+852 2698 3310",
        "business_hours": {"星期一至日": "11:00–22:00", "乳鴿新鮮出爐": "全日即叫生炸約需 15 分鐘"},
        "announcement": "港鐵沙田站 A 出口直達連城廣場 6 樓｜傳承三十年脆皮妙齡乳鴿與生滾走地雞粥",
        "gallery": [
            "assets/images/mvp-tide-steam-kitchen.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-set-hakka-family-table.jpg",
        ],
    },
    "Riverside Cycle Cafe Sha Tin": {
        "phone": "+852 2604 7782",
        "business_hours": {"星期一至五": "08:30–19:00", "星期六、日及公眾假期": "08:00–20:00"},
        "announcement": "港鐵沙田站行經新城市至城門河畔步行 7 分鐘｜設單車停泊架及寵物友善河景露天位・全日免加一",
        "gallery": [
            "assets/images/mvp-lane-end-roastery.jpg",
            "assets/images/mvp-set-pour-over-breakfast.jpg",
            "assets/images/mvp-set-coffee-blending.jpg",
            "assets/images/mvp-offer-cappuccino-pair.jpg",
        ],
    },
    "Cadogan Harbour Pasta Bistro": {
        "phone": "+852 2818 6023",
        "business_hours": {"星期一至五": "12:00–15:30, 17:30–22:30", "星期六、日及公眾假期": "11:30–22:30"},
        "announcement": "港鐵堅尼地城站 C 出口步行 4 分鐘直達新海傍｜每日鮮製手工意粉・日落海景窗邊位建議提前預留",
        "gallery": [
            "assets/images/mvp-shop-seafood-restaurant.jpg",
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-offer-steamed-sea-fish.jpg",
        ],
    },
    "Komorebi Head Spa Sai Wan": {
        "phone": "+852 2549 8830",
        "business_hours": {"星期一至日": "11:00–21:30", "最遲預約時段": "20:00"},
        "announcement": "港鐵香港大學站 B1 出口步行 1 分鐘｜日本高濃度炭酸泉瀑布頭浸浴・全獨立靜音房間零硬銷",
        "gallery": [
            "assets/images/mvp-shop-hair-salon.jpg",
            "assets/images/mvp-offer-scalp-care.jpg",
        ],
    },
    "Lo Tak Court Pan-Fried Bun House": {
        "phone": "+852 2412 7738",
        "business_hours": {"星期一至日": "11:30–22:30", "生煎出爐時段": "每 15 分鐘新鮮起鑊"},
        "announcement": "港鐵荃灣站 A1 出口路德圍美食街步行 3 分鐘｜每日現包鮮肉爆汁生煎包・全日免收加一服務費",
        "gallery": [
            "assets/images/mvp-shop-dim-sum-room.jpg",
            "assets/images/mvp-offer-siu-mai.jpg",
            "assets/images/mvp-set-dim-sum-tea.jpg",
        ],
    },
    "The Mills Botanical Scents Studio": {
        "phone": "+852 2498 6120",
        "business_hours": {"星期二至日": "11:30–20:00", "逢星期一": "工作室備料休館"},
        "announcement": "港鐵荃灣站 A3 出口愉景新城天橋直達南豐紗廠（或乘免費穿梭巴士）｜法國格拉斯天然精油手作・寵物友善文創空間",
        "gallery": [
            "assets/images/mvp-leaf-page-workshop.jpg",
            "assets/images/mvp-set-moss-terrariums.jpg",
            "assets/images/mvp-set-desk-planter.jpg",
        ],
    },
    "Yuen Long Satay Beef Claypot Cafe": {
        "phone": "+852 2476 3918",
        "business_hours": {"星期一至日": "07:30–22:00", "生炸雞髀供應": "11:30–21:30 即叫生炸"},
        "announcement": "港鐵朗屏站 B2 出口／輕鐵康樂路站步行 4 分鐘直達教育路｜每日現炒花生芝麻沙爹醬・全日免收加一",
        "gallery": [
            "assets/images/mvp-shop-cha-chaan-teng.jpg",
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
        ],
    },
    "YOHO Ganbanyoku Wellness Spa": {
        "phone": "+852 2479 8805",
        "business_hours": {"星期一至日": "11:00–22:30", "最遲入場時段": "21:00"},
        "announcement": "港鐵元朗站 F 出口直通形點 II 期商場｜日本北海道天然神黑石遠紅外線排汗祛濕・書面保證全程零硬銷",
        "gallery": [
            "assets/images/mvp-shop-spa-room.jpg",
            "assets/images/mvp-offer-hot-stone-spa.jpg",
            "assets/images/mvp-offer-couples-spa.jpg",
        ],
    },
    "O'South Coast Tapas & Paella Bistro": {
        "phone": "+852 2701 9388",
        "business_hours": {"星期一至五": "12:00–22:30", "星期六、日及公眾假期": "11:30–23:00"},
        "announcement": "港鐵將軍澳站 A2 出口步行 6 分鐘直達澳南海岸 Monterey 海濱長廊｜正對跨灣大橋日落海景・設寵物友善露天位",
        "gallery": [
            "assets/images/mvp-shop-seafood-restaurant.jpg",
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-set-hakka-family-table.jpg",
        ],
    },
    "CoreFlow Reformer Pilates TKO": {
        "phone": "+852 2703 5510",
        "business_hours": {"星期一至五": "09:30–21:30", "星期六、日及公眾假期": "09:00–19:30"},
        "announcement": "港鐵將軍澳站 B1 出口天晉匯 II 期步行 3 分鐘｜美國 Balanced Body 原廠器械 4 人小班・單次明碼實價零硬銷",
        "gallery": [
            "assets/images/mvp-shop-fitness-loft.jpg",
            "assets/images/mvp-offer-cardio-membership.jpg",
            "assets/images/mvp-offer-gym-first-month.jpg",
        ],
    },
    "Hop Yik Bamboo Noodle Sham Shui Po": {
        "phone": "+852 2386 4419",
        "business_hours": {"星期一至日": "10:30–22:00", "竹昇壓麵出爐": "每日清早新鮮手打"},
        "announcement": "港鐵深水埗站 A2／C2 出口汝州街步行 3 分鐘｜三代傳承全鴨蛋竹昇蝦子麵・全日免收加一服務費",
        "gallery": [
            "assets/images/mvp-rice-yard.jpg",
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
        ],
    },
    "Tai Nan Street Leathercraft Studio": {
        "phone": "+852 2392 7108",
        "business_hours": {"星期二至日": "12:00–20:30", "逢星期一": "皮革備料休館"},
        "announcement": "港鐵深水埗站 A2 出口／太子站 C2 出口步行 5 分鐘直達大南街｜意大利托斯卡納植鞣牛皮手作・免費燙金壓字",
        "gallery": [
            "assets/images/mvp-clay-day-studio.jpg",
            "assets/images/mvp-set-handbuilt-mug.jpg",
            "assets/images/mvp-set-glazed-plates.jpg",
        ],
    },
    "Hung Kiu Charcoal Skewers Izakaya": {
        "phone": "+852 2459 8320",
        "business_hours": {"星期一至日": "17:30–01:30", "最後截單": "00:45"},
        "announcement": "輕鐵景峰站／港鐵兆康站及屯門站轉乘直達紅橋井財街｜日本備長炭生烤串燒・大西北街坊宵夜聚腳點",
        "gallery": [
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
            "assets/images/mvp-offer-beef-rib-slices.jpg",
            "assets/images/mvp-deal-hotpot-duo.jpg",
        ],
    },
    "Tuen Mun Herbal Foot & Body Spa": {
        "phone": "+852 2451 6690",
        "business_hours": {"星期一至日": "11:00–23:00", "最遲預約入場": "21:30"},
        "announcement": "港鐵屯門站 B 出口冷氣天橋直達屯門市廣場 1 期｜全獨立隔音電動沙發房・書面保證零硬銷免小費",
        "gallery": [
            "assets/images/mvp-shop-spa-room.jpg",
            "assets/images/mvp-offer-hot-stone-spa.jpg",
            "assets/images/mvp-offer-couples-spa.jpg",
        ],
    },
    "Tai Wai Claypot Rice & Chicken Congee": {
        "phone": "+852 2691 5528",
        "business_hours": {"星期一至日": "11:30–23:30", "煲仔飯現煲時間": "生米原煲現煮約需 18 分鐘"},
        "announcement": "港鐵大圍站 A 出口積存街步行 3 分鐘｜三十年原煲生米炭香煲仔飯與生滾走地雞粥・全日免收加一",
        "gallery": [
            "assets/images/mvp-tide-steam-kitchen.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-set-hakka-family-table.jpg",
        ],
    },
    "The Wai Hot Yoga & Wellness Studio": {
        "phone": "+852 2682 9015",
        "business_hours": {"星期一至五": "09:30–22:00", "星期六、日及公眾假期": "09:00–20:30"},
        "announcement": "港鐵大圍站 B 出口上蓋圍方 The Wai 商場 4 樓直達｜喜馬拉雅粉紅岩鹽遠紅外線熱瑜珈・單次明碼實價零硬銷",
        "gallery": [
            "assets/images/mvp-shop-fitness-loft.jpg",
            "assets/images/mvp-offer-gym-first-month.jpg",
            "assets/images/mvp-offer-cardio-membership.jpg",
        ],
    },
    # Core popular shops enriched with hours, MTR notes & galleries (without altering row counts)
    "Sakura Sushi": {
        "business_hours": {"星期一至日": "11:30–15:00, 17:30–22:30"},
        "announcement": "港鐵灣仔站 A3 出口步行 3 分鐘｜飛機魚生每日午後抵店，支援 Coupon GO! 即買即掃碼核銷",
        "gallery": [
            "assets/images/mvp-shop-sushi-bar.jpg",
            "assets/images/mvp-deal-sushi-buffet.jpg",
            "assets/images/mvp-offer-nigiri-selection.jpg",
            "assets/images/mvp-set-sushi-for-two.jpg",
        ],
    },
    "Shu Xiang Hotpot": {
        "business_hours": {"星期一至日": "12:00–00:00"},
        "announcement": "港鐵旺角站 E1 出口雅蘭旁｜四川漢源花椒手工炒料・鴛鴦鍋底兼顧唔食辣朋友",
        "gallery": [
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
            "assets/images/mvp-offer-hotpot-buffet.jpg",
            "assets/images/mvp-offer-beef-rib-slices.jpg",
        ],
    },
    "Tide Steam Kitchen": {
        "phone": "+852 2548 6120",
        "business_hours": {"星期一至五": "11:30–15:00, 18:00–21:30", "星期六、日": "10:30–21:30"},
        "announcement": "港鐵西營盤站 B2 出口步行 4 分鐘｜開放式小竹籠即叫即蒸，保留食材原汁鮮甜",
        "gallery": [
            "assets/images/mvp-tide-steam-kitchen.jpg",
            "assets/images/mvp-set-dim-sum-tea.jpg",
            "assets/images/mvp-set-steamed-family-dinner.jpg",
        ],
    },
    "Clay Day Studio": {
        "phone": "+852 2328 7490",
        "business_hours": {"星期三至日": "10:00–19:00", "星期一、二": "窯房燒製整理日"},
        "announcement": "港鐵鑽石山站 A2 出口步行 6 分鐘｜小班制最多 6 人一檯，包圍裙借用及作品兩次窯燒",
        "gallery": [
            "assets/images/mvp-clay-day-studio.jpg",
            "assets/images/mvp-set-handbuilt-mug.jpg",
            "assets/images/mvp-set-glazed-plates.jpg",
        ],
    },
}


# Structured voucher terms & usage_rules for the 12 HK showcase coupons
HK_COUPON_DETAILS = {
    "午市滿 $80 減 $15": {
        "time_slots": ["星期一至五 11:30–14:30（公眾假期除外）"],
        "rules": {
            "time_slots": ["星期一至五 11:30–14:30（公眾假期除外）"],
            "need_booking": False,
            "weekday_only": True,
            "stackable": False,
            "dine_in_only": False,
            "service_charge_note": "冰室免收加一服務費",
            "highlights": ["免預約即領即用", "堂食及外賣自取通用", "免收加一服務費"],
        },
        "terms": (
            "1. 適用時段：逢星期一至五 11:30–14:30 適用（公眾假期除外）。\n"
            "2. 最低消費：單一收據折實滿 HK$80 即可扣減 HK$15。\n"
            "3. 堂食外賣：堂食及外賣自取均適用（外賣盒每個另收 HK$2）。\n"
            "4. 疊加規則：每張收據限用 1 張優惠券，不可與午市團購套餐同時疊加使用。\n"
            "5. 核銷方式：落單或埋單前向收銀員出示 Coupon GO! 動態 QR 碼掃描即可。"
        ),
    },
    "晚市燒肉 88 折": {
        "time_slots": ["每日 18:00–22:00"],
        "rules": {
            "time_slots": ["每日 18:00–22:00"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "按折扣前原價另收加一服務費",
            "highlights": ["全單單點肉類通用", "週末及假期適用", "下吸式無煙炭爐"],
        },
        "terms": (
            "1. 適用時段：星期一至日晚市 18:00–22:00 堂食單點滿 HK$300 即可享 88 折。\n"
            "2. 預約提示：星期五、六晚市座位緊張，建議提前致電 +852 2574 8820 留座。\n"
            "3. 加一計算：堂食加一服務費按折扣前原價計算；酒精飲品及特價盛合不參與折扣。\n"
            "4. 疊加規則：每枱每次限用 1 張折扣券，不可拆單或與團購套餐同時使用。"
        ),
    },
    "全日點心滿 $200 減 $35": {
        "time_slots": ["每日 10:00–16:30"],
        "rules": {
            "time_slots": ["每日 10:00–16:30"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "茶芥每位 HK$18 及原價加一另計",
            "highlights": ["早茶午市通用", "星期六日照常可用", "即叫即蒸手工點心"],
        },
        "terms": (
            "1. 適用時段：每日早午茶市 10:00–16:30 堂食單點點心或小菜滿 HK$200 即減 HK$35。\n"
            "2. 茶芥加一：茶芥（每位 HK$18）及按原價計算之加一服務費須於店內另行結算。\n"
            "3. 疊加規則：每枱限用 1 張優惠券，不可與《早午茶精選點心席》等團購套餐同時使用。"
        ),
    },
    "泰菜晚市滿 $250 減 $40": {
        "time_slots": ["每日 17:30–22:00"],
        "rules": {
            "time_slots": ["每日 17:30–22:00"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "無茶芥收費，堂食另收加一服務費",
            "highlights": ["免預約直入", "無隱藏茶芥", "招牌冬蔭功及海鮮通用"],
        },
        "terms": (
            "1. 適用時段：每日晚市 17:30–22:00 堂食單點滿 HK$250 立減 HK$40。\n"
            "2. 收費說明：本店不設茶芥及前菜費；堂食按原價另收 10% 服務費。\n"
            "3. 疊加規則：每枱限用 1 張，不可拆單或與雙人團購晚餐疊加。"
        ),
    },
    "火鍋宵夜時段 85 折": {
        "time_slots": ["每日 21:15–00:30（以入座時間計）"],
        "rules": {
            "time_slots": ["每日 21:15–00:30（以入座時間計）"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "湯底、醬料位及酒水除外；另收原價加一",
            "highlights": ["9點15分後入座即享", "手切牛頸脊及海鮮通用", "星期五六宵夜照用"],
        },
        "terms": (
            "1. 適用時段：每晚 21:15 後入座堂食單點火鍋配料滿 HK$300 即享 85 折。\n"
            "2. 折扣範圍：適用於全線手切鮮肉、游水海鮮、手打滑類及蔬菜；鍋底、醬料費（HK$18/位）及酒水除外。\n"
            "3. 疊加規則：每枱限用 1 張，不可與其他折扣或套餐券同用。"
        ),
    },
    "壽司單點滿 $400 減 $60": {
        "time_slots": ["星期二至日 12:00–14:30, 18:30–22:00"],
        "rules": {
            "time_slots": ["星期二至日 12:00–14:30, 18:30–22:00"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "另收原價加一服務費；逢星期一例休",
            "highlights": ["午晚市板前單點通用", "空運時令魚生適用", "獨立卡位或檜木吧枱"],
        },
        "terms": (
            "1. 適用時段：星期二至日午晚市單點刺身、握壽司或卷物滿 HK$400 減 HK$60（逢星期一例休）。\n"
            "2. 預約建議：檜木吧枱僅設 12 席，建議致電 +852 2721 6098 提前留位。\n"
            "3. 疊加規則：每單限用 1 張，清酒及廚師發辦套餐不適用。"
        ),
    },
    "外賣斬料滿 $120 減 $20": {
        "time_slots": ["每日 11:00–21:00"],
        "rules": {
            "time_slots": ["每日 11:00–21:00"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": False,
            "service_charge_note": "免收加一；外賣斬料專享即掃即減",
            "highlights": ["燒鵝叉燒斬料通用", "免排隊專屬核銷", "全日無時段限制"],
        },
        "terms": (
            "1. 適用範圍：每日 11:00–21:00 外賣斬料（燒鵝、燶邊叉燒、燒腩仔、豉油雞）滿 HK$120 即減 HK$20。\n"
            "2. 貼心提示：明爐燒鵝每日 11:30、13:00、17:30、19:00 新鮮出爐，原隻或半隻可致電預留。\n"
            "3. 疊加規則：每人每次限用 1 張，不可與雙人斬料團購餐同時使用。"
        ),
    },
    "精品咖啡買一送一": {
        "time_slots": ["星期一至五 14:00–18:30"],
        "rules": {
            "time_slots": ["星期一至五 14:00–18:30"],
            "need_booking": False,
            "weekday_only": True,
            "stackable": False,
            "dine_in_only": False,
            "service_charge_note": "免收加一；贈送價值較低或同等之飲品",
            "highlights": ["堂食外賣自取皆可", "手沖及燕麥奶特調通用", "免費領取即用"],
        },
        "terms": (
            "1. 適用時段：逢星期一至五 14:00–18:30 購買任何標準價精品咖啡，免費獲贈同等或較低價值咖啡一杯。\n"
            "2. 堂食外賣：堂食及外賣自取均適用；自攜環保杯可額外獲贈曲奇小點一塊。\n"
            "3. 疊加規則：每人每次限用 1 張，公眾假期除外。"
        ),
    },
    "中環晚市滿 $350 減 $50": {
        "time_slots": ["星期一至六 18:00–22:30"],
        "rules": {
            "time_slots": ["星期一至六 18:00–22:30"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "堂食按原價另收加一服務費",
            "highlights": ["牛扒海鮮及餐酒通用", "放工聚餐即減", "中環 D2 出口 3 分鐘"],
        },
        "terms": (
            "1. 適用時段：星期一至六晚市 18:00–22:30 堂食單點食品及餐酒滿 HK$350 立減 HK$50。\n"
            "2. 疊加規則：每枱限用 1 張，不可與 Happy Hour 半價酒水或雙人牛扒套餐同時使用。"
        ),
    },
    "首次水療體驗減 $120": {
        "time_slots": ["每日 11:00–21:00（須提前致電預約）"],
        "rules": {
            "time_slots": ["每日 11:00–21:00（須提前致電預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "免收服務費及小費；承諾零硬銷",
            "highlights": ["全獨立隔音套房", "書面承諾絕不硬銷", "免收額外服務費"],
        },
        "terms": (
            "1. 適用對象：首次到訪《靜心泰式水療・中環店》之顧客，惠顧正價單項療程滿 HK$350 即減 HK$120。\n"
            "2. 預約規則：請至少提前 4 小時致電 +852 2526 3308 預約房間並說明使用 Coupon GO! 優惠券；改期請於 3 小時前通知。\n"
            "3. 安心保障：本店嚴禁理療師推銷套票或索取小費，核銷後無任何附加收費。"
        ),
    },
    "晚市小炒滿 $300 減 $45": {
        "time_slots": ["每日 17:30–00:00"],
        "rules": {
            "time_slots": ["每日 17:30–00:00"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "免收茶芥；堂食另收加一服務費",
            "highlights": ["晚市及宵夜全時段通用", "免收茶芥前菜費", "時價海鮮同樣適用"],
        },
        "terms": (
            "1. 適用時段：每晚 17:30–00:00 堂食惠顧小炒或時令海鮮滿 HK$300 即減 HK$45。\n"
            "2. 收費透明：游水海鮮落單前均當面稱重報價；免收茶芥及花生費。\n"
            "3. 疊加規則：每枱限用 1 張，不可與二人或四人海鮮團購餐同時使用。"
        ),
    },
    "手腳 Gel 甲同行 85 折": {
        "time_slots": ["每日 11:30–20:00（須提前預約）"],
        "rules": {
            "time_slots": ["每日 11:30–20:00（須提前預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "單次明碼實價收費・包 7 天免費修補",
            "highlights": ["日本 Presto 無毒軟膠", "手腳同做或二人同行皆可", "包 7 日免費保養"],
        },
        "terms": (
            "1. 適用條件：單人同時惠顧手部及足部 Gel 甲，或兩位顧客同行惠顧滿 HK$250 即享全單 85 折。\n"
            "2. 預約提示：請提前致電 +852 2882 9105 預約美甲師時段，遲到逾 15 分鐘或需順延。\n"
            "3. 保養承諾：完成後 7 天內如有非人為起邊可免費回店修補，全程零硬銷。"
        ),
    },
    "觀塘午晚市滿 $100 減 $18": {
        "time_slots": ["星期一至日 11:30–21:00"],
        "rules": {
            "time_slots": ["星期一至日 11:30–21:00"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": False,
            "service_charge_note": "全日免收加一服務費",
            "highlights": ["駿業街堂食外賣通用", "免預約即掃即減", "全日免收加一"],
        },
        "terms": (
            "1. 適用範圍：每日 11:30–21:00 堂食或外賣自取單點滿 HK$100 即減 HK$18。\n"
            "2. 外賣說明：湯麵均採用湯麵分離防漏碗包裝（外賣盒每個 HK$2）。\n"
            "3. 疊加規則：每張收據限用 1 張，不可與單人或雙人團購套餐同時使用。"
        ),
    },
    "觀塘上班族首次筋膜伸展減 $100": {
        "time_slots": ["每日 11:00–21:00（須提前預約）"],
        "rules": {
            "time_slots": ["每日 11:00–21:00（須提前預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "免收服務費；書面保證零硬銷套票",
            "highlights": ["觀塘站 B1 出口 2 分鐘", "免費借用運動服", "全程零硬銷承諾"],
        },
        "terms": (
            "1. 適用對象：首次到訪《活絡筋膜伸展館・觀塘店》惠顧正價單次伸展滿 HK$320 立減 HK$100。\n"
            "2. 預約規則：請至少提前 3 小時致電 +852 2790 5512 預約伸展師時段；店內免費提供乾淨運動短褲及上衣更換。\n"
            "3. 零硬銷保障：核銷後絕無隱藏收費或強迫推銷套票。"
        ),
    },
    "沙田晚市小菜滿 $280 減 $40": {
        "time_slots": ["每日 17:30–21:30"],
        "rules": {
            "time_slots": ["每日 17:30–21:30"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "茶芥每位 HK$12 及原價加一另計",
            "highlights": ["連城廣場直達超方便", "招牌紅燒乳鴿通用", "週末家庭聚餐適用"],
        },
        "terms": (
            "1. 適用時段：每日晚市 17:30–21:30 堂食單點乳鴿、雞粥及粵式小菜滿 HK$280 即減 HK$40。\n"
            "2. 茶芥加一：茶芥（HK$12/位）及按原價計算之加一服務費於店內結算。\n"
            "3. 疊加規則：每枱限用 1 張，不可與二人或四人乳鴿套餐同時使用。"
        ),
    },
    "單車友外賣精品咖啡 8 折": {
        "time_slots": ["每日 08:30–18:30"],
        "rules": {
            "time_slots": ["每日 08:30–18:30"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": False,
            "service_charge_note": "免收加一；自攜單車水樽再減 HK$3",
            "highlights": ["城門河單車徑直達", "堂食外賣皆適用", "免費單車泊架及補水"],
        },
        "terms": (
            "1. 適用範圍：每日 08:30–18:30 購買手沖咖啡、意式咖啡或冷壓鮮果汁滿 HK$40 即享 8 折。\n"
            "2. 單車友善：門外設有單車停泊架、打氣筒及免費飲用水補給。\n"
            "3. 疊加規則：每人每次限用 1 張，不可與全日早餐或下午茶套餐同用。"
        ),
    },
    "西環海傍晚市滿 $320 減 $45": {
        "time_slots": ["每日 17:30–22:00"],
        "rules": {
            "time_slots": ["每日 17:30–22:00"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "堂食按折扣前原價另收加一服務費",
            "highlights": ["堅尼地城新海傍日落位", "鮮製手工意麵及海鮮通用", "週末晚市照常可用"],
        },
        "terms": (
            "1. 適用時段：每日 17:30–22:00 堂食單點手工意麵、海鮮及餐酒滿 HK$320 即減 HK$45。\n"
            "2. 海傍留位：17:30–19:00 日落時段窗邊海景位緊絀，建議提前致電 +852 2818 6023 留座。\n"
            "3. 疊加規則：每枱限用 1 張，不可與雙人日落套餐同時使用。"
        ),
    },
    "西環炭酸頭皮水療雙人同行 85 折": {
        "time_slots": ["每日 11:00–20:30（須提前預約）"],
        "rules": {
            "time_slots": ["每日 11:00–20:30（須提前預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "單次明碼實價免收服務費・絕不硬銷",
            "highlights": ["香港大學站 B1 出口 1 分鐘", "日本炭酸泉瀑布頭浸浴", "包 200 倍毛囊檢測"],
        },
        "terms": (
            "1. 適用條件：兩位顧客同行預約正價炭酸頭皮睡眠水療滿 HK$380 即享全單 85 折。\n"
            "2. 預約提示：店內設雙人靜音水療房，請提前 1 天致電 +852 2549 8830 預約。\n"
            "3. 安心承諾：全程單次收費無附加費，絕不推銷預繳套票。"
        ),
    },
    "路德圍堂食外賣滿 $90 減 $15": {
        "time_slots": ["每日 11:30–22:00"],
        "rules": {
            "time_slots": ["每日 11:30–22:00"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": False,
            "service_charge_note": "全日免收加一服務費",
            "highlights": ["荃灣路德圍堂食外賣通用", "爆汁生煎即叫即煎", "全日免收加一"],
        },
        "terms": (
            "1. 適用範圍：每日 11:30–22:00 堂食或外賣自取單點滿 HK$90 立減 HK$15。\n"
            "2. 貼心提示：生煎包堅持即煎起鑊，咬開時請小心滾熱湯汁（外賣盒每套 HK$2）。\n"
            "3. 疊加規則：每張收據限用 1 張，不可與單人或雙人套餐同時使用。"
        ),
    },
    "南豐紗廠手作香氛班二人同行 85 折": {
        "time_slots": ["星期二至日 11:30–19:30（須提前預約）"],
        "rules": {
            "time_slots": ["星期二至日 11:30–19:30（須提前預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "單次明碼實價免收服務費・包全套禮盒材料",
            "highlights": ["南豐紗廠文創地標", "法國格拉斯天然精油", "成品即場連禮盒帶走"],
        },
        "terms": (
            "1. 適用條件：兩位顧客同行報名正價手作蠟燭、擴香瓶或香水工作坊滿 HK$380 即享 85 折（逢星期一休館）。\n"
            "2. 預約規則：小班教學每節限 8 位，請提前 1 天致電 +852 2498 6120 預留席位。\n"
            "3. 材料包含：已包全數天然精油、器皿及燙金禮盒，無任何隱藏附加費。"
        ),
    },
    "元朗教育路全日滿 $80 減 $15": {
        "time_slots": ["每日 11:00–21:30"],
        "rules": {
            "time_slots": ["每日 11:00–21:30"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": False,
            "service_charge_note": "免收加一服務費",
            "highlights": ["午晚市下午茶全日通用", "招牌沙爹牛及生炸雞髀適用", "堂食外賣皆可"],
        },
        "terms": (
            "1. 適用範圍：每日 11:00–21:30 堂食或外賣自取單點滿 HK$80 即減 HK$15。\n"
            "2. 出餐說明：巨型生炸雞髀即叫即炸需時約 10 分鐘，保證皮脆肉嫩。\n"
            "3. 疊加規則：每單限用 1 張，不可與團購套餐券同時疊加。"
        ),
    },
    "元朗岩盤浴首次體驗減 $80": {
        "time_slots": ["每日 11:00–21:30（須提前預約）"],
        "rules": {
            "time_slots": ["每日 11:00–21:30（須提前預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "免收服務費及小費；書面承諾零硬銷",
            "highlights": ["元朗站形點商場直達", "北海道天然神黑石排汗", "包浴衣淋浴零硬銷"],
        },
        "terms": (
            "1. 適用對象：首次到訪《形點北海道神黑石岩盤浴》惠顧正價單項岩盤浴或按摩滿 HK$240 即減 HK$80。\n"
            "2. 預約提示：請至少提前 3 小時致電 +852 2479 8805 預約岩盤床位；店內已備齊乾淨浴衣及洗護用品。\n"
            "3. 安心保障：全程單次透明消費，嚴禁顧問硬銷預繳套票。"
        ),
    },
    "澳南海岸海景晚市滿 $350 減 $50": {
        "time_slots": ["每日 17:30–22:00"],
        "rules": {
            "time_slots": ["每日 17:30–22:00"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "堂食按折扣前原價另收加一服務費",
            "highlights": ["將軍澳海濱長廊跨灣海景", "正宗鐵鍋海鮮飯通用", "寵物友善露天茶座"],
        },
        "terms": (
            "1. 適用時段：每日晚市 17:30–22:00 堂食單點 Tapas、西班牙海鮮飯及 Sangria 滿 HK$350 即減 HK$50。\n"
            "2. 海濱留座：攜帶毛孩或欲預留日落海景露天位，建議提前致電 +852 2701 9388 留座。\n"
            "3. 疊加規則：每枱限用 1 張，不可與二人或四人海鮮飯套餐同時使用。"
        ),
    },
    "將軍澳器械普拉提雙人同行 85 折": {
        "time_slots": ["每日 09:30–21:00（須提前預約）"],
        "rules": {
            "time_slots": ["每日 09:30–21:00（須提前預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "單次明碼實價免收服務費・絕不硬銷",
            "highlights": ["將軍澳站天晉匯步行 3 分鐘", "美國 Balanced Body 原廠器械", "最多 4 人精品小班"],
        },
        "terms": (
            "1. 適用條件：兩位顧客同行預約正價 Reformer 器械普拉提課堂滿 HK$250 即享全單 85 折。\n"
            "2. 預約規則：為保障最多 4 人小班教學質素，請至少提前 1 天致電 +852 2703 5510 預約時段；上課須穿著防滑襪。\n"
            "3. 零硬銷承諾：單次課堂明碼實價，絕不強迫購買大額預繳套票。"
        ),
    },
    "深水埗竹昇麵滿 $80 減 $15": {
        "time_slots": ["每日 11:00–21:30"],
        "rules": {
            "time_slots": ["每日 11:00–21:30"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": False,
            "service_charge_note": "全日免收加一服務費",
            "highlights": ["深水埗汝州街老字號", "堂食外賣自取通用", "全日免收加一"],
        },
        "terms": (
            "1. 適用範圍：每日 11:00–21:30 堂食或外賣自取單點竹昇麵、雲吞及南乳豬手滿 HK$80 立減 HK$15。\n"
            "2. 外賣說明：外賣湯麵均採湯麵分開防浸軟包裝（外賣盒每個 HK$2）；乾蝦子亦可使用。\n"
            "3. 疊加規則：每張收據限用 1 張，不可與單人或雙人竹昇麵套餐同時疊加。"
        ),
    },
    "大南街皮革工作坊二人同行 85 折": {
        "time_slots": ["星期二至日 12:00–20:00（須提前預約）"],
        "rules": {
            "time_slots": ["星期二至日 12:00–20:00（須提前預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "單次明碼實價免收服務費・免費燙金壓字",
            "highlights": ["大南街文青手作地標", "意大利植鞣牛皮任選", "成品即場連禮盒帶走"],
        },
        "terms": (
            "1. 適用條件：兩位顧客同行報名正價手作皮具課程滿 HK$380 即享全單 85 折（逢星期一休館）。\n"
            "2. 預約規則：小班制每節限 6 位，請至少提前 1 天致電 +852 2392 7108 預約時段。\n"
            "3. 材料包含：已包全套意大利植鞣牛皮、五金配件及英文燙金壓字，無額外隱藏收費。"
        ),
    },
    "屯門紅橋晚市宵夜滿 $250 減 $40": {
        "time_slots": ["每日 17:30–01:00"],
        "rules": {
            "time_slots": ["每日 17:30–01:00"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "免茶芥；堂食按原價另收加一服務費",
            "highlights": ["屯門紅橋宵夜熱點", "日本備長炭即叫即燒", "晚市及宵夜全時段通用"],
        },
        "terms": (
            "1. 適用時段：每晚 17:30–01:00 堂食單點炭火串燒、一夜干及酒水滿 HK$250 立減 HK$40。\n"
            "2. 出餐提示：全店串燒以備長炭生烤，落單後約需 12–15 分鐘烤製以鎖住肉汁。\n"
            "3. 疊加規則：每枱限用 1 張，不可與二人或四人串燒團購套餐同時使用。"
        ),
    },
    "屯門泰式足道水療首次體驗減 $80": {
        "time_slots": ["每日 11:00–21:30（須提前預約）"],
        "rules": {
            "time_slots": ["每日 11:00–21:30（須提前預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "免收服務費及小費；書面保證零硬銷",
            "highlights": ["屯門市廣場直達超方便", "全獨立隔音電動沙發房", "全程零硬銷承諾"],
        },
        "terms": (
            "1. 適用對象：首次到訪《屯門市廣場泰式草本足道水療》惠顧正價單項足道或全身按摩滿 HK$230 即減 HK$80。\n"
            "2. 預約規則：請至少提前 3 小時致電 +852 2451 6690 預約房間及技師時段。\n"
            "3. 安心保障：單次明碼實價，嚴禁技師推銷套票或索取小費。"
        ),
    },
    "大圍煲仔飯雞粥晚市宵夜滿 $200 減 $35": {
        "time_slots": ["每日 17:30–23:00"],
        "rules": {
            "time_slots": ["每日 17:30–23:00"],
            "need_booking": False,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "全日免收加一服務費",
            "highlights": ["大圍站積存街 3 分鐘", "生米原煲金黃脆飯焦", "全日免收加一"],
        },
        "terms": (
            "1. 適用時段：每晚 17:30–23:00 堂食單點瓦煲煲仔飯、生滾雞粥及鑊氣小菜滿 HK$200 立減 HK$35。\n"
            "2. 現煲提示：煲仔飯堅持原個砂煲生米現煮以起脆飯焦，落單後約需等候 18 分鐘。\n"
            "3. 疊加規則：每枱限用 1 張，不可與二人或四人煲仔飯套餐同時使用。"
        ),
    },
    "大圍岩鹽熱瑜珈及空中瑜珈雙人同行 85 折": {
        "time_slots": ["每日 09:30–21:00（須提前預約）"],
        "rules": {
            "time_slots": ["每日 09:30–21:00（須提前預約）"],
            "need_booking": True,
            "weekday_only": False,
            "stackable": False,
            "dine_in_only": True,
            "service_charge_note": "單次明碼實價免收服務費・包瑜珈墊毛巾零硬銷",
            "highlights": ["大圍站上蓋圍方商場直達", "喜馬拉雅粉紅岩鹽熱瑜珈", "包防滑墊毛巾及淋浴"],
        },
        "terms": (
            "1. 適用條件：兩位顧客同行預約正價岩鹽熱瑜珈或空中瑜珈小班課堂滿 HK$220 即享全單 85 折。\n"
            "2. 預約規則：每班限 6–8 位小班教學，請至少提前 1 天致電 +852 2682 9015 預留席位。\n"
            "3. 零硬銷保障：單次透明收費，絕不強迫簽署預繳會籍套票。"
        ),
    },
}


# Extra package gallery photos & structured Dianping booking/dining notes
HK_PACKAGE_EXTRAS = {
    "1 人工作日招牌午市餐": {
        "images": [
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-offer-iced-lemon-tea.jpg",
            "assets/images/mvp-shop-cha-chaan-teng.jpg",
        ],
        "booking_notice": "免預約，到店搵位後向店員出示 QR 碼即可落單",
        "dining_duration": "堂食及外賣自取通用",
        "per_table_limit": "每單不限張數，同事聚餐可合併核銷",
    },
    "2 人懷舊冰室下午茶": {
        "images": [
            "assets/images/mvp-offer-iced-lemon-tea.jpg",
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-shop-cha-chaan-teng.jpg",
        ],
        "booking_notice": "免預約，平日 15:00 後入座基本免等位",
        "dining_duration": "堂食入座起計 75 分鐘",
        "per_table_limit": "每枱最多可使用 2 張套餐券",
    },
    "1 人午市和牛燒肉定食": {
        "images": [
            "assets/images/mvp-offer-beef-rib-slices.jpg",
            "assets/images/mvp-deal-hotpot-duo.jpg",
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
        ],
        "booking_notice": "免預約，設有一人吧枱烤爐位，午市即到即燒",
        "dining_duration": "午市用餐時限 60 分鐘",
        "per_table_limit": "每人每單限用 1 張",
    },
    "2 人備長炭和牛盛合晚餐": {
        "images": [
            "assets/images/mvp-deal-hotpot-duo.jpg",
            "assets/images/mvp-offer-beef-rib-slices.jpg",
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
        ],
        "booking_notice": "請至少提前 3 小時致電留座；星期五、六建議提前 1 天預約",
        "dining_duration": "晚市用餐時限 90 分鐘",
        "per_table_limit": "每枱最多可使用 2 張（4 人同行可疊加 2 份）",
    },
    "2 人早午茶精選點心席": {
        "images": [
            "assets/images/mvp-set-dim-sum-tea.jpg",
            "assets/images/mvp-offer-siu-mai.jpg",
            "assets/images/mvp-offer-dim-sum-platter.jpg",
            "assets/images/mvp-shop-dim-sum-room.jpg",
        ],
        "booking_notice": "平日免預約；星期六、日 12:00–14:00 建議提前取票",
        "dining_duration": "用餐時限 90 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "4 人銅鑼灣家庭茗茶宴": {
        "images": [
            "assets/images/mvp-offer-dim-sum-platter.jpg",
            "assets/images/mvp-set-dim-sum-tea.jpg",
            "assets/images/mvp-offer-roast-pork-rice.jpg",
            "assets/images/mvp-shop-dim-sum-room.jpg",
        ],
        "booking_notice": "請至少提前半日致電預留圓枱座位",
        "dining_duration": "用餐時限 100 分鐘",
        "per_table_limit": "每枱限用 1 張套餐券",
    },
    "2 人曼谷經典晚餐": {
        "images": [
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-offer-steamed-sea-fish.jpg",
            "assets/images/mvp-shop-seafood-restaurant.jpg",
        ],
        "booking_notice": "免預約，即買即用；冬蔭功湯可選小辣／中辣／走辣",
        "dining_duration": "晚市用餐時限 90 分鐘",
        "per_table_limit": "每枱最多可用 2 張",
    },
    "2 人手切肥牛花膠雞鍋": {
        "images": [
            "assets/images/mvp-offer-hotpot-buffet.jpg",
            "assets/images/mvp-set-hotpot-for-four.jpg",
            "assets/images/mvp-offer-beef-rib-slices.jpg",
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
        ],
        "booking_notice": "晚市 19:00–21:00 高峰期請至少提前 2 小時致電留卡位",
        "dining_duration": "入座起計 120 分鐘充裕用餐",
        "per_table_limit": "每枱限用 1 張鍋底套餐券",
    },
    "4 人維港歡聚火鍋宴": {
        "images": [
            "assets/images/mvp-set-hotpot-for-four.jpg",
            "assets/images/mvp-offer-hotpot-buffet.jpg",
            "assets/images/mvp-offer-beef-rib-slices.jpg",
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
        ],
        "booking_notice": "請提前致電預留四人寬敞卡位及新鮮游水鮑魚",
        "dining_duration": "入座起計 120 分鐘",
        "per_table_limit": "每枱限用 1 張",
    },
    "1 人午市廚師發辦 12 貫": {
        "images": [
            "assets/images/mvp-offer-nigiri-selection.jpg",
            "assets/images/mvp-offer-hand-rolls.jpg",
            "assets/images/mvp-shop-sushi-bar.jpg",
        ],
        "booking_notice": "吧枱僅設 12 席，請至少提前 1 天致電預約（逢週一例休）",
        "dining_duration": "板前席次約 75 分鐘",
        "per_table_limit": "每位顧客每次限用 1 張",
    },
    "2 人晚市時令刺身壽司席": {
        "images": [
            "assets/images/mvp-set-sushi-for-two.jpg",
            "assets/images/mvp-offer-nigiri-selection.jpg",
            "assets/images/mvp-offer-hand-rolls.jpg",
            "assets/images/mvp-shop-sushi-bar.jpg",
        ],
        "booking_notice": "請提前 1–2 天致電預約晚市首輪（18:30）或次輪（20:15）；可免費寫慶生甜品碟",
        "dining_duration": "板前席次 105 分鐘",
        "per_table_limit": "每對席位限用 1 張",
    },
    "1 人招牌雙拼燒味飯套餐": {
        "images": [
            "assets/images/mvp-offer-roast-pork-rice.jpg",
            "assets/images/mvp-offer-barbecue-platter.jpg",
            "assets/images/mvp-shop-roast-meat-shop.jpg",
        ],
        "booking_notice": "免預約，堂食或外賣自取即掃即出餐",
        "dining_duration": "堂食外賣通用",
        "per_table_limit": "不限張數，多買多省",
    },
    "2 人脆皮燒鵝半隻斬料餐": {
        "images": [
            "assets/images/mvp-offer-barbecue-platter.jpg",
            "assets/images/mvp-offer-roast-pork-rice.jpg",
            "assets/images/mvp-shop-roast-meat-shop.jpg",
        ],
        "booking_notice": "免預約；如需預留原庄燒鵝下庄可提前 1 小時致電",
        "dining_duration": "堂食及外賣斬料同價",
        "per_table_limit": "每單最多可用 2 張",
    },
    "1 人全日酸種早午餐配手沖": {
        "images": [
            "assets/images/mvp-set-pour-over-breakfast.jpg",
            "assets/images/mvp-offer-cappuccino-pair.jpg",
            "assets/images/mvp-shop-coffee-house.jpg",
        ],
        "booking_notice": "免預約，平日全日不限時（週末繁忙時段限 90 分鐘）",
        "dining_duration": "平日不限時・提供 Wi-Fi 及插座",
        "per_table_limit": "每人限用 1 張",
    },
    "2 人週末咖啡蛋糕雙人組": {
        "images": [
            "assets/images/mvp-offer-cappuccino-pair.jpg",
            "assets/images/mvp-offer-espresso-cake.jpg",
            "assets/images/mvp-set-pour-over-breakfast.jpg",
            "assets/images/mvp-shop-coffee-house.jpg",
        ],
        "booking_notice": "免預約；開心果巴斯克每日限量出爐，售完可轉伯爵茶巴斯克",
        "dining_duration": "繁忙時段用餐 90 分鐘",
        "per_table_limit": "每枱最多可用 2 張",
    },
    "1 人中環商務三道菜午市": {
        "images": [
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-offer-espresso-cake.jpg",
            "assets/images/mvp-shop-coffee-house.jpg",
        ],
        "booking_notice": "免預約，12:30–13:15 高峰期可提前 30 分鐘致電留位",
        "dining_duration": "40 分鐘高效出餐",
        "per_table_limit": "商務聚餐每枱最多可用 4 張",
    },
    "2 人放工微醺牛扒晚餐": {
        "images": [
            "assets/images/mvp-set-hakka-family-table.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-shop-coffee-house.jpg",
        ],
        "booking_notice": "請提前致電預留梳化位；牛扒預設五成熟（Medium），可按喜好調整",
        "dining_duration": "晚市用餐時限 120 分鐘",
        "per_table_limit": "每枱限用 1 張",
    },
    "1 人 60 分鐘泰式古法／香薰按摩": {
        "images": [
            "assets/images/mvp-offer-hot-stone-spa.jpg",
            "assets/images/mvp-offer-couples-spa.jpg",
            "assets/images/mvp-shop-spa-room.jpg",
        ],
        "booking_notice": "請至少提前 4 小時致電預約獨立套房及理療師；改期請提前 3 小時通知",
        "dining_duration": "全程約 75 分鐘（含 10 分鐘海鹽足浴及茶點）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "2 人同行 90 分鐘熱石水療": {
        "images": [
            "assets/images/mvp-offer-couples-spa.jpg",
            "assets/images/mvp-offer-hot-stone-spa.jpg",
            "assets/images/mvp-shop-spa-room.jpg",
        ],
        "booking_notice": "雙人連通套房每日名額有限，平日請提前 1 天、週末請提前 2 天致電預約",
        "dining_duration": "全程約 105 分鐘（含肩頸草球及有機花茶）",
        "per_table_limit": "每次雙人套房限用 1 張",
    },
    "2 人避風塘鑊氣海鮮餐": {
        "images": [
            "assets/images/mvp-offer-steamed-sea-fish.jpg",
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-shop-seafood-restaurant.jpg",
        ],
        "booking_notice": "免預約，晚市及宵夜即到即炒",
        "dining_duration": "用餐時限 90 分鐘",
        "per_table_limit": "每枱限用 1 張",
    },
    "4 人招牌避風塘辣蟹宴": {
        "images": [
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-offer-steamed-sea-fish.jpg",
            "assets/images/mvp-shop-seafood-restaurant.jpg",
        ],
        "booking_notice": "為確保預留一斤半生猛大肉蟹，請至少提前 3 小時致電留蟹（辣度可選微辣／中辣／大辣）",
        "dining_duration": "用餐時限 120 分鐘",
        "per_table_limit": "每枱限用 1 張",
    },
    "1 人日系單色／漸變 Soak-off Gel 甲": {
        "images": [
            "assets/images/mvp-offer-manicure.jpg",
            "assets/images/mvp-shop-nail-studio.jpg",
            "assets/images/mvp-shop-beauty-studio.jpg",
        ],
        "booking_notice": "全預約制，請提前 1 天致電預約美甲師時段",
        "dining_duration": "施作時間約 75–90 分鐘（含卸舊甲及死皮護理）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "1 人觀塘工廈紅燒半筋半肉麵午市": {
        "images": [
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-rice-yard.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
        ],
        "booking_notice": "免預約，堂食及外賣自取均適用；12:45 高峰期翻枱約 5–8 分鐘",
        "dining_duration": "堂食外賣通用",
        "per_table_limit": "每單不限張數，同事午飯可合併核銷",
    },
    "2 人駿業街放工台式小聚餐": {
        "images": [
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-rice-yard.jpg",
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
        ],
        "booking_notice": "免預約，晚市即到即入座",
        "dining_duration": "用餐時限 75 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "1 人 50 分鐘辦公室肩頸腰背筋膜伸展": {
        "images": [
            "assets/images/mvp-offer-gym-first-month.jpg",
            "assets/images/mvp-shop-fitness-loft.jpg",
            "assets/images/mvp-offer-cardio-membership.jpg",
        ],
        "booking_notice": "請至少提前 3 小時致電預約伸展師時段；午飯及放工 18:30–20:30 時段建議提前 1 天預約",
        "dining_duration": "全程約 65 分鐘（含 10 分鐘體態評估及課後熱敷）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "2 人同行工廈久坐族運動恢復體驗": {
        "images": [
            "assets/images/mvp-offer-cardio-membership.jpg",
            "assets/images/mvp-offer-gym-first-month.jpg",
            "assets/images/mvp-shop-fitness-loft.jpg",
        ],
        "booking_notice": "請提前 1 天致電預留雙人同步伸展床及氣壓恢復靴",
        "dining_duration": "全程約 70 分鐘",
        "per_table_limit": "每次雙人預約限用 1 張",
    },
    "2 人沙田招牌紅燒乳鴿雞粥餐": {
        "images": [
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-tide-steam-kitchen.jpg",
            "assets/images/mvp-set-hakka-family-table.jpg",
        ],
        "booking_notice": "免預約；妙齡乳鴿堅持即叫生炸，落單後約需等候 15 分鐘",
        "dining_duration": "用餐時限 90 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "4 人新城市家庭乳鴿煲仔小菜宴": {
        "images": [
            "assets/images/mvp-set-hakka-family-table.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-tide-steam-kitchen.jpg",
        ],
        "booking_notice": "星期六、日及公眾假期晚市請至少提前 3 小時致電留圓枱並預留四隻乳鴿",
        "dining_duration": "用餐時限 105 分鐘",
        "per_table_limit": "每枱限用 1 張",
    },
    "1 人城門河畔單車補給全日早餐": {
        "images": [
            "assets/images/mvp-set-pour-over-breakfast.jpg",
            "assets/images/mvp-lane-end-roastery.jpg",
            "assets/images/mvp-offer-cappuccino-pair.jpg",
        ],
        "booking_notice": "免預約，踩完單車直入即可；門外設有單車停泊架",
        "dining_duration": "平日不限時（週末繁忙時段 90 分鐘）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "2 人河景慢活窩夫咖啡下午茶": {
        "images": [
            "assets/images/mvp-set-coffee-blending.jpg",
            "assets/images/mvp-offer-cappuccino-pair.jpg",
            "assets/images/mvp-lane-end-roastery.jpg",
        ],
        "booking_notice": "免預約；攜帶寵物可優先安排河畔露天遮陽茶座",
        "dining_duration": "用餐時限 90 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "2 人西環海傍日落手工意麵海鮮餐": {
        "images": [
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-offer-steamed-sea-fish.jpg",
            "assets/images/mvp-shop-seafood-restaurant.jpg",
        ],
        "booking_notice": "如需預留 17:30–19:00 海傍日落窗邊雙人位，請至少提前 1 天致電預約",
        "dining_duration": "用餐時限 105 分鐘",
        "per_table_limit": "每枱限用 1 張",
    },
    "1 人港大西環區午市鮮製意麵套餐": {
        "images": [
            "assets/images/mvp-offer-steamed-sea-fish.jpg",
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-shop-seafood-restaurant.jpg",
        ],
        "booking_notice": "免預約，港大師生及西環上班族午市即到即煮",
        "dining_duration": "午市用餐時限 75 分鐘",
        "per_table_limit": "每單最多可用 4 張",
    },
    "1 人 65 分鐘日本高濃度炭酸泉頭皮深層睡眠水療": {
        "images": [
            "assets/images/mvp-offer-scalp-care.jpg",
            "assets/images/mvp-shop-hair-salon.jpg",
        ],
        "booking_notice": "全獨立水療房採預約制，請至少提前 4 小時致電預留房間",
        "dining_duration": "全程約 75 分鐘（含頭皮檢測、炭酸水療及護髮吹整）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "1 人路德圍招牌爆汁生煎擔擔麵餐": {
        "images": [
            "assets/images/mvp-offer-siu-mai.jpg",
            "assets/images/mvp-set-dim-sum-tea.jpg",
            "assets/images/mvp-shop-dim-sum-room.jpg",
        ],
        "booking_notice": "免預約，堂食及外賣自取通用；生煎包即煎起鑊熱辣爆汁",
        "dining_duration": "堂食外賣通用",
        "per_table_limit": "每單不限張數，街坊掃街可合併核銷",
    },
    "2 人荃灣滬式小籠生煎二人小聚餐": {
        "images": [
            "assets/images/mvp-set-dim-sum-tea.jpg",
            "assets/images/mvp-offer-siu-mai.jpg",
            "assets/images/mvp-shop-dim-sum-room.jpg",
        ],
        "booking_notice": "免預約，晚市 19:00–20:30 高峰期或需稍候 5–10 分鐘",
        "dining_duration": "用餐時限 75 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "1 人南豐紗廠天然大豆蠟燭調香工作坊": {
        "images": [
            "assets/images/mvp-set-moss-terrariums.jpg",
            "assets/images/mvp-leaf-page-workshop.jpg",
            "assets/images/mvp-set-desk-planter.jpg",
        ],
        "booking_notice": "請至少提前 1 天致電預約導師時段（逢週一休館）；成品冷卻凝固後當日即可連禮盒帶走",
        "dining_duration": "工作坊體驗約 90 分鐘",
        "per_table_limit": "每人每次限用 1 張",
    },
    "2 人閨蜜紗廠木質調室內擴香瓶手作班": {
        "images": [
            "assets/images/mvp-set-desk-planter.jpg",
            "assets/images/mvp-leaf-page-workshop.jpg",
            "assets/images/mvp-set-moss-terrariums.jpg",
        ],
        "booking_notice": "週末南豐紗廠班次搶手，建議提前 2 天預約並提供客製化英文刻字名稱",
        "dining_duration": "工作坊體驗約 90 分鐘",
        "per_table_limit": "每次雙人預約限用 1 張",
    },
    "1 人元朗濃香沙爹肥牛瓦煲麵餐": {
        "images": [
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-shop-cha-chaan-teng.jpg",
            "assets/images/mvp-offer-iced-lemon-tea.jpg",
        ],
        "booking_notice": "免預約，到店入座出示 QR 碼即叫即煲",
        "dining_duration": "堂食外賣通用",
        "per_table_limit": "每單不限張數",
    },
    "2 人教育路沙爹牛煲拼生炸大雞髀孖寶餐": {
        "images": [
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-shop-cha-chaan-teng.jpg",
        ],
        "booking_notice": "免預約；巨型生炸雞髀堅持生肉即炸不預炸，約需等候 10 分鐘",
        "dining_duration": "用餐時限 75 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "1 人 50 分鐘北海道神黑石遠紅外線排毒岩盤浴": {
        "images": [
            "assets/images/mvp-offer-hot-stone-spa.jpg",
            "assets/images/mvp-shop-spa-room.jpg",
            "assets/images/mvp-offer-couples-spa.jpg",
        ],
        "booking_notice": "請至少提前 3 小時致電預約岩盤床位；店內已包乾淨浴衣、毛巾及淋浴護膚用品",
        "dining_duration": "全程約 75 分鐘（含水份分析、50 分鐘岩盤浴及沐浴補水）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "2 人同行神黑石岩盤浴配肩頸草本熱敷水療": {
        "images": [
            "assets/images/mvp-offer-couples-spa.jpg",
            "assets/images/mvp-offer-hot-stone-spa.jpg",
            "assets/images/mvp-shop-spa-room.jpg",
        ],
        "booking_notice": "雙人獨立私密岩盤房每日名額有限，平日請提前 1 天、週末請提前 24 小時以上預約",
        "dining_duration": "全程約 95 分鐘（含 45 分鐘岩盤浴、30 分鐘肩頸指壓及桃膠糖水）",
        "per_table_limit": "每間雙人房每次限用 1 張",
    },
    "2 人澳南海岸日落西班牙海鮮飯晚餐": {
        "images": [
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-shop-seafood-restaurant.jpg",
            "assets/images/mvp-set-hakka-family-table.jpg",
        ],
        "booking_notice": "傳統鐵鍋 Paella 以生米加藏紅花高湯現焗約需 20 分鐘；欲坐海濱露天日落位請提前致電預留",
        "dining_duration": "用餐時限 105 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "4 人將軍澳海濱長廊 Tapas 歡聚派對宴": {
        "images": [
            "assets/images/mvp-set-hakka-family-table.jpg",
            "assets/images/mvp-set-steamed-family-dinner.jpg",
            "assets/images/mvp-shop-seafood-restaurant.jpg",
        ],
        "booking_notice": "請至少提前半日致電預留海景四人雅座（攜帶寵物可安排海濱遮陽露天區）",
        "dining_duration": "用餐時限 120 分鐘",
        "per_table_limit": "每枱限用 1 張",
    },
    "1 人 55 分鐘 Reformer 器械普拉提核心雕塑小班": {
        "images": [
            "assets/images/mvp-offer-cardio-membership.jpg",
            "assets/images/mvp-shop-fitness-loft.jpg",
            "assets/images/mvp-offer-gym-first-month.jpg",
        ],
        "booking_notice": "全預約制 4 人精品小班，請至少提前 1 天預約時段並提前 10 分鐘到店做體態評估",
        "dining_duration": "全程約 65 分鐘（含 10 分鐘評估及 55 分鐘器械核心課）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "1 人深水埗古法竹昇蝦子撈麵雲吞餐": {
        "images": [
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
            "assets/images/mvp-rice-yard.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
        ],
        "booking_notice": "免預約，堂食及外賣自取即掃即煮；竹昇麵即叫即淥保持爽彈無鹼水味",
        "dining_duration": "堂食外賣通用",
        "per_table_limit": "每單不限張數，街坊掃街可合併核銷",
    },
    "2 人汝州街竹昇麵南乳炸豬手孖寶餐": {
        "images": [
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-rice-yard.jpg",
            "assets/images/mvp-offer-hong-kong-lunch.jpg",
        ],
        "booking_notice": "免預約，南乳豬手即叫現炸外脆內軟膠質滿滿",
        "dining_duration": "用餐時限 75 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "1 人大南街意大利植鞣牛皮卡片套手作班": {
        "images": [
            "assets/images/mvp-set-handbuilt-mug.jpg",
            "assets/images/mvp-clay-day-studio.jpg",
            "assets/images/mvp-set-glazed-plates.jpg",
        ],
        "booking_notice": "請至少提前 1 天致電預約時段（逢週一休館）；現場可任選 8 種意大利植鞣皮色並免費壓印英文名",
        "dining_duration": "工作坊體驗約 105 分鐘（成品當日即場帶走）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "2 人情侶閨蜜大南街植鞣皮短銀包手作班": {
        "images": [
            "assets/images/mvp-set-glazed-plates.jpg",
            "assets/images/mvp-clay-day-studio.jpg",
            "assets/images/mvp-set-handbuilt-mug.jpg",
        ],
        "booking_notice": "週末大南街手作班名額緊絀，建議提前 2 天致電預留雙人工作枱",
        "dining_duration": "工作坊體驗約 150 分鐘（含雙人皮匙扣及燙金禮盒）",
        "per_table_limit": "每次雙人預約限用 1 張",
    },
    "2 人屯門紅橋備長炭串燒盛合晚餐": {
        "images": [
            "assets/images/mvp-offer-beef-rib-slices.jpg",
            "assets/images/mvp-deal-hotpot-duo.jpg",
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
        ],
        "booking_notice": "平日晚市及 22:00 後宵夜免預約；星期五、六 19:30–21:30 建議提前致電留卡位",
        "dining_duration": "用餐時限 105 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "4 人紅橋街坊宵夜炭火串燒清酒歡聚宴": {
        "images": [
            "assets/images/mvp-deal-hotpot-duo.jpg",
            "assets/images/mvp-offer-beef-rib-slices.jpg",
            "assets/images/mvp-shop-sichuan-hotpot.jpg",
        ],
        "booking_notice": "請至少提前 2 小時致電留四人卡位並預留北海道一夜干花魚",
        "dining_duration": "用餐時限 120 分鐘",
        "per_table_limit": "每枱限用 1 張",
    },
    "1 人 60 分鐘皇牌泰式草本足道肩頸舒緩": {
        "images": [
            "assets/images/mvp-offer-hot-stone-spa.jpg",
            "assets/images/mvp-shop-spa-room.jpg",
            "assets/images/mvp-offer-couples-spa.jpg",
        ],
        "booking_notice": "請至少提前 3 小時致電預約獨立電動沙發房；行街攰隨時上屯門市廣場嘆足道",
        "dining_duration": "全程約 70 分鐘（含 15 分鐘草本暖足、45 分鐘穴位足道及茶點）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "2 人同行 90 分鐘全身泰式香薰精油舒壓水療": {
        "images": [
            "assets/images/mvp-offer-couples-spa.jpg",
            "assets/images/mvp-offer-hot-stone-spa.jpg",
            "assets/images/mvp-shop-spa-room.jpg",
        ],
        "booking_notice": "雙人獨立隔音套房名額有限，平日請提前半日、週末請提前 24 小時以上致電預約",
        "dining_duration": "全程約 105 分鐘（含海鹽足浴、80 分鐘全身精油推拿及紫米露）",
        "per_table_limit": "每間雙人套房每次限用 1 張",
    },
    "2 人大圍炭香臘味滑雞煲仔飯雞粥孖寶": {
        "images": [
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-tide-steam-kitchen.jpg",
            "assets/images/mvp-set-hakka-family-table.jpg",
        ],
        "booking_notice": "免預約，原個砂煲生米現煲起脆飯焦約需 18 分鐘，入座即掃即煲",
        "dining_duration": "用餐時限 90 分鐘",
        "per_table_limit": "每枱最多可使用 2 張",
    },
    "4 人大圍圍村風味煲仔小菜家宴": {
        "images": [
            "assets/images/mvp-set-hakka-family-table.jpg",
            "assets/images/mvp-set-claypot-for-two.jpg",
            "assets/images/mvp-tide-steam-kitchen.jpg",
        ],
        "booking_notice": "秋冬煲仔飯旺季晚市 19:00–21:00 建議提前 2 小時致電留圓枱及預留新鮮白鱔",
        "dining_duration": "用餐時限 105 分鐘",
        "per_table_limit": "每枱限用 1 張",
    },
    "1 人 60 分鐘喜馬拉雅岩鹽溫熱排毒伸展瑜珈": {
        "images": [
            "assets/images/mvp-offer-gym-first-month.jpg",
            "assets/images/mvp-shop-fitness-loft.jpg",
            "assets/images/mvp-offer-cardio-membership.jpg",
        ],
        "booking_notice": "全預約制小班教學，請至少提前 1 天預約時段並於課前 10 分鐘到圍方門市更衣",
        "dining_duration": "課堂 60 分鐘（包免費淋浴及電解質飲補給）",
        "per_table_limit": "每人每次限用 1 張",
    },
    "2 人閨蜜圍方空中瑜珈舒壓塑形體驗班": {
        "images": [
            "assets/images/mvp-offer-cardio-membership.jpg",
            "assets/images/mvp-shop-fitness-loft.jpg",
            "assets/images/mvp-offer-gym-first-month.jpg",
        ],
        "booking_notice": "最多 6 人精品吊床小班，請提前 1–2 天致電預留相鄰吊床位；餐後 1.5 小時內不宜倒立",
        "dining_duration": "全程約 75 分鐘（含 60 分鐘空中瑜珈及課後打卡拍美照）",
        "per_table_limit": "每次雙人預約限用 1 張",
    },
}


REVIEWERS = [
    ("wing.foodie@hk-showcase.example", "阿Wing 搵食記"),
    ("kenji.wanchai@hk-showcase.example", "Kenji L."),
    ("mandy.cwb@hk-showcase.example", "Mandy C."),
    ("derek.tst@hk-showcase.example", "Derek 港島飯腳"),
    ("chloe.mk@hk-showcase.example", "Chloe 週末探店"),
    ("jason.central@hk-showcase.example", "Jason 中環食家"),
    ("rainie.foodie@hk-showcase.example", "Rainie カフェ巡り"),
    ("uncle.chan@hk-showcase.example", "陳生 地道老饕"),
]


# Curated authentic Cantonese / HK Dianping & OpenRice style reviews mapped by shop name_en.
# Tuple format:
#   (reviewer_idx, taste, ambience, service, tags, content, merchant_reply, images, helpful_votes)
HK_REVIEWS = {
    "Golden Phoenix Bing Sutt": [
        (0, 5, 4, 5, ["性價比高", "上菜快", "菠蘿油酥脆", "免收加一"],
         "灣仔站 A4 出口行兩分鐘就到，平日十二點半去到翻枱好快。滑蛋叉燒飯隻蛋炒到半熟流心，叉燒係有蜜汁燶邊嗰種！菠蘿油啱啱出爐熱辣辣夾凍厚牛油，午市套餐 $64 免加一喺灣仔真係無敵。",
         "多謝阿Wing支持！午市每一轉菠蘿油都係師傅即焗出爐，歡迎下星期再嚟嘆奶茶！",
         ["assets/images/mvp-offer-hong-kong-lunch.jpg", "assets/images/mvp-offer-iced-lemon-tea.jpg"], 6),
        (1, 5, 4, 5, ["奶茶香滑", "核銷順暢", "上班族首選"],
         "用 Coupon GO! 掃碼核銷兩秒搞掂，收銀姐姐好熟手完全唔使等。絲襪奶茶茶底夠厚夠香滑唔會死甜，下午茶西多士切開入面滿滿花生醬，兩個人開心 share 啱啱好。",
         "多謝 Kenji 讚賞！我哋茶膽每日用五種錫蘭紅茶拼配撞茶，等你放工或者下午茶再過嚟坐！",
         ["assets/images/mvp-offer-iced-lemon-tea.jpg"], 4),
        (2, 4, 4, 5, ["懷舊環境", "份量足", "瑞士雞翼入味"],
         "卡位保留咗舊式冰室綠白階磚好有港味，瑞士雞翼滷得好入味連骨都有甜香，平日三點後去唔使排隊坐得好舒服。",
         "多謝 Mandy 嘅用心評價，瑞士汁每日慢火浸煮，期待下次再見到你！",
         ["assets/images/mvp-shop-cha-chaan-teng.jpg"], 3),
        (7, 5, 4, 4, ["沙嗲牛夠濃", "街坊推介"],
         "試埋沙嗲牛肉公仔麵，花生醬香好濃郁唔係行貨罐頭味，午市滿 $80 減 $15 券連外賣自取都用得，夠晒貼地。",
         None, [], 2),
    ],
    "Sumibi Yakiniku Wan Chai": [
        (1, 5, 5, 5, ["和牛入口即溶", "午市抵食", "零油煙味"],
         "莊士敦道午市一人燒肉 $138 食到鹿兒島 A4 和牛五花同鹽燒牛舌，油花分佈好靚，輕輕炙幾秒點少少岩鹽已經爆晒肉汁！最讚係下吸式抽風做得極好，食完返 office 開會完全無油煙味。",
         "多謝 Kenji！我哋特別由日本引入下吸式無煙炭爐，等灣仔上班族午市都可以零負擔嘆靚和牛。",
         ["assets/images/mvp-offer-beef-rib-slices.jpg", "assets/images/mvp-deal-hotpot-duo.jpg"], 7),
        (3, 5, 5, 4, ["約會推介", "備長炭夠香", "牛舌厚切爽彈"],
         "同女朋友試咗二人備長炭和牛盛合晚餐，$498 有五款部位加仙台厚切牛舌芯，炭火烤出嚟陣焦香真係電爐無得比，溫泉蛋凱撒沙律好解膩，記住星期五晚要早一日打電話留位。",
         "多謝 Derek！厚切牛舌芯只取每條牛舌最嫩中段，好開心你同女朋友食得滿意！",
         ["assets/images/mvp-deal-hotpot-duo.jpg"], 5),
        (5, 4, 5, 5, ["越光米好食", "店員會教燒"],
         "日本新潟越光米飯粒粒分明仲可以免費添飯，店員見我哋燒極上牛小排仲主動提點燒五成熟最嫩，服務加分。",
         None, ["assets/images/mvp-offer-beef-rib-slices.jpg"], 3),
    ],
    "Jade Garden Dim Sum CWB": [
        (2, 5, 5, 5, ["即叫即蒸", "蝦餃皮薄餡靚", "位置超方便"],
         "時代廣場對面羅素街上樓，環境光猛企理無傳統酒樓咁嘈雜。黑松露筍尖蝦餃皇皮薄透光，咬開入面有成兩隻爽彈鮮蝦同黑松露香；脆皮紅米腸外軟內脆完全唔油膩，二人茶席 $218 包埋茶位真係銅鑼灣性價比之選！",
         "多謝 Mandy 詳細食評！點心師傅每日朝早新鮮手打蝦膠及現拉紅米腸，歡迎下次再約朋友嚟嘆早午茶！",
         ["assets/images/mvp-set-dim-sum-tea.jpg", "assets/images/mvp-offer-siu-mai.jpg"], 6),
        (4, 4, 5, 5, ["長輩滿意", "適合家庭聚餐", "換骨碟勤快"],
         "星期日帶爸媽食四人家庭茗茶宴，燶邊叉燒同燒腩仔雙拼水準好穩，瑤柱蛋白炒飯炒得乾身粒粒分明，侍應姐姐斟茶換碟好勤力。",
         "多謝 Chloe 帶埋屋企人幫襯！長輩食得開心係我哋最大嘅鼓勵。",
         ["assets/images/mvp-offer-dim-sum-platter.jpg"], 4),
        (6, 5, 4, 5, ["古法馬拉糕正", "核銷方便"],
         "古法黑糖馬拉糕鬆軟到好似海綿咁仲有淡淡發酵清香，掃 QR Code 用滿 $200 減 $35 券埋單好順暢。",
         None, [], 2),
    ],
    "Siam Aroma Causeway Bay": [
        (0, 5, 4, 5, ["冬蔭功夠正宗", "份量夠兩人", "豬頸肉焦香"],
         "登龍街呢間泰菜由曼谷師傅主理真係有驚喜！冬蔭功大頭蝦湯蝦膏味超濃，酸辣度好平衡；炭燒豬頸肉邊位微焦爽口配酸辣汁一流，埋尾芒果糯米飯隻芒果超甜無渣，兩人套餐 $288 飽到捧住個肚走。",
         "多謝阿Wing支持！我哋冬蔭功湯底每日用新鮮泰國大頭蝦頭同香茅南薑慢熬，好開心啱你口味！",
         ["assets/images/mvp-set-steamed-family-dinner.jpg", "assets/images/mvp-offer-steamed-sea-fish.jpg"], 5),
        (4, 4, 4, 5, ["無隱藏茶芥", "出餐快手", "核銷爽快"],
         "最欣賞佢購買須知寫得清清楚楚無古怪前菜茶芥費，店員睇一睇電話 QR 碼即刻核銷，炒金邊粉鑊氣夠又唔會太油。",
         None, ["assets/images/mvp-set-steamed-family-dinner.jpg"], 3),
        (5, 5, 4, 4, ["泰式奶綠好飲", "登龍街必食"],
         "手打青檸梳打同泰式奶綠都好地道，晚市單點用減 $40 券叫埋明爐烏頭魚好抵食。",
         "多謝 Jason 推介！明爐青檸蒸烏頭都係我哋晚市人氣王，歡迎再臨！",
         [], 2),
    ],
    "Harbour Hotpot TST": [
        (3, 5, 5, 5, ["花膠湯底黏嘴", "手切騸牯牛", "聚餐首選"],
         "四個麻甩仔買咗 $868 維港歡聚火鍋宴，未落料前每人飲兩碗花膠走地雞湯，真係濃郁到黏嘴！手切本地騸牯牛頸脊雪花均勻，淥八秒入口牛味超濃，仲有游水鮮鮑魚上枱仲郁緊，人均二百頭喺尖沙咀無對手！",
         "多謝 Derek 同班兄弟幫襯！花膠濃雞湯每日用足十斤鮮雞同老雞熬足六個鐘，下次過嚟試埋宵夜 85 折一樣咁抵！",
         ["assets/images/mvp-set-hotpot-for-four.jpg", "assets/images/mvp-offer-hotpot-buffet.jpg"], 7),
        (0, 5, 4, 5, ["卡位闊落", "服務貼心", "絕無白眼"],
         "彌敦道地鐵出嚟兩分鐘就上到樓，卡位坐得闊落，店員每隔十幾分鐘主動幫手撇油同加清雞湯，用團購券態度依然超好，100% 會回頭。",
         None, ["assets/images/mvp-offer-hotpot-buffet.jpg"], 4),
        (7, 4, 5, 5, ["手打墨魚滑彈牙", "竹蔗水清甜"],
         "雙人套餐包晒兩位九宮格醬料費無額外雜費，手打蝦滑同墨魚滑食到粒粒鮮蝦墨魚肉，好有誠意。",
         "多謝陳生讚賞！我哋每日下午新鮮手打蝦滑墨魚滑，絕不摻粉！",
         [], 3),
    ],
    "Sushi Takumi TST": [
        (1, 5, 5, 5, ["豐洲直送魚鮮", "醋飯溫度極佳", "高性價比Omakase"],
         "亞士厘道呢間午市 Omakase $388 有齊前菜三點、松葉蟹茶碗蒸、10 貫握壽司加北海道海膽拖羅手卷！赤醋飯微暖鬆散度啱啱好，金目鯛經輕微備長炭炙過魚油香即刻爆出嚟，尖沙咀同級數正價起碼六七百蚊。",
         "多謝 Kenji 專業點評！逢星期二、五下午都有九州及豐洲飛機貨抵店，歡迎隨時再預約板前席！",
         ["assets/images/mvp-offer-nigiri-selection.jpg", "assets/images/mvp-offer-hand-rolls.jpg"], 6),
        (2, 5, 5, 5, ["慶生紀念日推介", "海膽鮮甜無明礬味", "無縮水"],
         "同老公慶祝結婚週年買咗 $998 二人晚市席，預約時講聲仲免費幫我哋喺抹茶雪糕碟畫咗週年快樂字樣！馬糞海膽鮮甜完全無苦澀味，大拖羅入口即化，完全無因為團購券而將貨就價。",
         "再次祝 Mandy 同先生週年快樂！能夠參與你哋重要日子係師傅團隊嘅榮幸。",
         ["assets/images/mvp-set-sushi-for-two.jpg"], 5),
        (6, 5, 5, 4, ["檜木吧枱清幽", "師傅細心講解"],
         "12 個位檜木吧枱好靜好有東京小店感覺，師傅每上一貫都會介紹產地同食法，靜岡蜜瓜甜度爆燈。",
         None, ["assets/images/mvp-shop-sushi-bar.jpg"], 3),
    ],
    "Heritage Roast Mong Kok": [
        (4, 5, 4, 4, ["燶邊叉燒天花板", "燒鵝皮脆多汁", "街坊名店"],
         "通菜街排隊王果然名不虛傳！半肥瘦蜜汁叉燒條燶邊帶炭火焦香，肉質鬆化唔韌；明爐燒鵝皮脆到咬落咔嚓聲，鵝油滲入絲苗白飯超邪惡，單人雙拼套餐包埋足料老火湯同油菜先 $58，旺角打燈籠都搵唔到。",
         "多謝 Chloe 支持老字號！我哋堅持自設炭爐每日四輪新鮮出爐，十二點半同六點出爐嗰轉燒鵝最靚！",
         ["assets/images/mvp-offer-roast-pork-rice.jpg", "assets/images/mvp-offer-barbecue-platter.jpg"], 6),
        (0, 4, 4, 5, ["外賣斬料方便", "份量十足", "堂食外賣同價"],
         "放工買咗 $178 二人脆皮燒鵝斬料餐返屋企加餸，下庄燒鵝啖啖肉仲跟埋酸梅醬同兩盅西洋菜老火湯，出示 QR 碼即掃即斬唔使排長龍。",
         None, ["assets/images/mvp-offer-barbecue-platter.jpg"], 4),
        (7, 5, 3, 5, ["四十年老味道", "例湯無味精"],
         "食咗十幾年水準無跌過，碗南北杏西洋菜豬骨湯真材實料飲完唔口渴，外賣滿 $120 減 $20 券好實用。",
         "多謝陳生多年捧場！老火例湯每日朝早六點開始煲，街坊飲得健康最緊要。",
         [], 3),
    ],
    "Slow Brew Mong Kok": [
        (4, 5, 5, 5, ["開心果巴斯克必試", "文青木系環境", "手沖花香突出"],
         "黑布街鬧中取靜嘅寶藏 Cafe！西西里開心果巴斯克芝士蛋糕切開真係流心，開心果醬超濃郁又唔甜膩；手沖衣索比亞耶加雪菲茉莉花同白桃酸質好乾淨，週末雙人組 $148 兩杯啡加兩件甜品超抵。",
         "多謝 Chloe 喜歡！開心果巴斯克採用義大利 Bronte 開心果醬每日新鮮焗製，歡迎下次試埋新豆單！",
         ["assets/images/mvp-offer-cappuccino-pair.jpg", "assets/images/mvp-offer-espresso-cake.jpg"], 6),
        (6, 5, 5, 5, ["有插座Wi-Fi", "平日唔趕客", "酸種多士外脆內軟"],
         "天然酵母酸種多士烘得外皮酥脆入面濕潤有麥香，牛油果同煙三文魚份量慷慨。平日下晝帶 Macbook 坐窗口位做嘢有齊 Wi-Fi 同插頭，店員笑容好好。",
         "多謝 Rainie！平日歡迎隨時帶電腦過嚟嘆杯手沖慢慢做嘢。",
         ["assets/images/mvp-set-pour-over-breakfast.jpg"], 5),
        (2, 4, 5, 5, ["牛角窩夫酥脆", "燕麥奶拿鐵順滑"],
         "用買一送一券同同事外賣兩杯 Oatly 燕麥奶拿鐵，拉花好靚，咖啡油脂同燕麥奶融合得好順口。",
         None, [], 2),
    ],
    "Central Bistro": [
        (5, 5, 5, 5, ["40分鐘極速上齊", "中環商務午市首選", "春雞皮脆多汁"],
         "士丹利街中環返工族救星！午飯得一個鐘最怕等，呢間 $158 三道菜真係 35 分鐘內順暢上齊湯、主菜同咖啡。慢煮法國春雞外皮煎到金黃香脆，雞胸位都仲好嫩滑多汁，帶 client 食 lunch 好得體。",
         "多謝 Jason 認可！我哋廚房團隊專為中環午市節奏精準控時，歡迎再約客戶同事過嚟！",
         ["assets/images/mvp-set-claypot-for-two.jpg"], 5),
        (3, 5, 5, 4, ["Prime肉眼夠炭香", "放工微醺一流", "黑松露薯條邪惡"],
         "禮拜五放工買咗 $468 二人微醺牛扒晚餐，12oz 美國 Prime 肉眼牛扒五成熟粉嫩多汁，白酒忌廉藍青口隻隻飽滿無沙，仲包兩杯 House Wine，中環地段呢個價錢夫復何求。",
         "多謝 Derek！禮拜五晚飲杯紅酒配炭烤肉眼最啱放鬆心情，期待再見！",
         ["assets/images/mvp-set-hakka-family-table.jpg"], 4),
    ],
    "Serene Thai Spa Central": [
        (2, 5, 5, 5, ["100%零硬銷", "泰籍師傅手勢正", "獨立套房夠私隱"],
         "喺中環試過好多間按摩最怕做完俾人困住簽幾萬蚊 package，呢間真係由入門口到飲完香茅茶離開全程零推銷！泰籍女師傅按肩頸同斜方肌穴位超準，60 分鐘香薰按摩加 10 分鐘玫瑰鹽浸腳，$328 做完個人輕晒！",
         "多謝 Mandy 信任！《靜心》創立初心就係讓中環客人安心休息，嚴守零硬銷承諾，歡迎隨時再預約放鬆。",
         ["assets/images/mvp-offer-hot-stone-spa.jpg"], 7),
        (4, 5, 5, 5, ["閨蜜雙人熱石", "環境香茅清香", "免收小費"],
         "同閨蜜買咗 $888 雙人 90 分鐘火山熱石水療，雙人獨立套房燈光柔和仲有獨立淋浴間，熱石推背溫熱滲透入肌肉深層，做完仲有熱蝶豆花茶同芒果糯米小點，超嘆！",
         "多謝 Chloe 同朋友光臨！火山熱石特別適合冷氣房久坐族驅寒解乏，期待下次再為你哋服務。",
         ["assets/images/mvp-offer-couples-spa.jpg", "assets/images/mvp-shop-spa-room.jpg"], 5),
    ],
    "Typhoon Shelter Seafood Jordan": [
        (3, 5, 4, 5, ["鑊氣衝天", "避風塘炒蟹必食", "即叫即劏"],
         "吳松街呢間既有廟街大排檔猛火鑊氣，但又有室內凍冷氣同乾淨洗手間！四人辣蟹宴 $798 隻大肉蟹足稱一斤半，蟹鉗啖啖肉鮮甜彈牙，金蒜豆豉炸得乾身香脆撈白飯一流，清蒸沙巴龍躉火候啱啱好離骨！",
         "多謝 Derek 捧場！師傅炒避風塘金蒜堅持每鍋現炸唔回鍋，下次過嚟試埋椒鹽瀨尿蝦皇！",
         ["assets/images/mvp-set-steamed-family-dinner.jpg", "assets/images/mvp-offer-steamed-sea-fish.jpg"], 6),
        (0, 5, 4, 4, ["蟶子皇超巨型", "豉椒炒蜆無沙", "免收茶芥"],
         "二人海鮮餐 $348 有齊兩大隻蒜蓉粉絲蒸蟶子皇、椒鹽鮮魷、豉椒炒蜆同乾炒牛河，碟乾炒牛河夠晒乾身上色均勻，仲免茶芥花生費，佐敦食宵夜首選。",
         None, ["assets/images/mvp-offer-steamed-sea-fish.jpg"], 4),
    ],
    "Atelier Nail CWB": [
        (2, 5, 5, 5, ["絕不硬銷套票", "死皮修得乾淨", "日本膠持久度高"],
         "百德新街上樓日系白色裝修好治癒，美甲師修甘皮超級溫柔完全無流血，日本 Presto 晶石貓眼吸出嚟道光超立體！做完三個半禮拜打字洗頭都完全無起邊，包埋卸舊甲 $238 明碼實價。",
         "多謝 Mandy 認證！我哋全線選用日本無毒軟膠保護真甲，記得每日搽少少指緣油會更閃亮持久～",
         ["assets/images/mvp-offer-manicure.jpg", "assets/images/mvp-shop-nail-studio.jpg"], 5),
        (6, 5, 5, 5, ["200隻日本色任揀", "7日免費保養"],
         "色板有成二百幾隻日系透肌裸色同暈染漸變，美甲師好有耐性幫我試咗三隻色上手對比膚色，完全無黑面無 hard sell，已介紹同事一齊用同行 85 折券！",
         "多謝 Rainie 介紹朋友過嚟！揀到最顯白嘅命定色最重要，期待下次見！",
         ["assets/images/mvp-offer-manicure.jpg"], 4),
    ],
    # Core shops enriched for lively home & detail screens
    "Sakura Sushi": [
        (0, 5, 5, 5, ["刺身厚切新鮮", "位置方便", "核銷秒過"],
         "灣仔軒尼詩道行街順便食，櫻花壽司雙人套餐三文魚刺身切得夠厚身肥美，特選壽司 12 件款式豐富無用平價腐皮壽司充數，QR 碼一掃即過。",
         "多謝支持櫻花壽司屋，每日午後均有飛機挪威三文魚返貨，歡迎下次再臨！",
         ["assets/images/mvp-deal-sushi-buffet.jpg", "assets/images/mvp-set-sushi-for-two.jpg"], 5),
        (3, 5, 4, 5, ["放題85折抵食", "上菜唔漏單"],
         "用埋壽司放題 8.5 折優惠券好抵食，手機落單刺身同天婦羅都上得好快完全無漏單，平日六點半前入座唔使等位。",
         None, ["assets/images/mvp-offer-nigiri-selection.jpg"], 3),
        (5, 4, 4, 5, ["滿$200減$30實用", "店員有禮"],
         "午市同同事兩個人單點魚生丼用滿 $200 減 $30 券，埋單人均八十幾蚊好划算。",
         "多謝 Jason 光臨！午市丼飯配麵豉湯深受附近上班族歡迎，期待再見。",
         [], 2),
    ],
    "Shu Xiang Hotpot": [
        (1, 5, 4, 5, ["牛油麻辣夠香", "牛小排嫩滑", "份量夠四人"],
         "旺角彌敦道打邊爐熱點，四川麻辣湯底用漢源花椒炒製麻香唔嗆喉，四人特價套餐牛小排同手工丸子份量好足，仲免費領埋送麻辣牛小排券，食肉獸大滿足！",
         "多謝 Kenji！我哋堅持手工炒製牛油紅鍋，歡迎下次再約朋友過嚟滾起！",
         ["assets/images/mvp-offer-hotpot-buffet.jpg", "assets/images/mvp-offer-beef-rib-slices.jpg"], 5),
        (4, 5, 4, 5, ["加湯勤快", "掃碼即減"],
         "店員加湯換骨碟好快手，自助醬料台有齊蔥花芫荽蒜泥好企理，用 9 折券核銷完全無難度。",
         None, [], 3),
    ],
    "Tide Steam Kitchen": [
        (2, 5, 5, 5, ["竹籠即叫即蒸", "海蝦餃彈牙", "西營盤慢活"],
         "西營盤開放式蒸點吧好有質感，坐吧枱望住師傅用小竹籠逐籠即蒸。海蝦餃同陳皮牛肉球充滿肉汁，荷葉珍珠雞糯米軟糯入味，午市雙人蒸點茶席 $198 包埋壽眉茶位好寫意。",
         "多謝 Mandy！小竹籠分批即蒸可以鎖住點心水份，歡迎下次試埋晚市四人蒸鮮家宴。",
         ["assets/images/mvp-tide-steam-kitchen.jpg", "assets/images/mvp-set-dim-sum-tea.jpg"], 4),
        (6, 5, 5, 4, ["陳皮香濃", "環境乾淨舒服"],
         "陳皮牛肉球食得出用靚新會陳皮，清香解膩，完全無傳統酒樓味精感。",
         None, [], 2),
    ],
    "Clay Day Studio": [
        (4, 5, 5, 5, ["導師超有耐性", "成品釉色好靚", "週末減壓活動"],
         "同閨蜜報咗新蒲崗雙人釉彩小碟班，導師由拉坯修邊到釉下彩配色都一步步細心指導，手殘黨都畫到超可愛嘅早餐碟！三星期後收到通知去拎窯燒成品，實物光澤感超有成功感！",
         "多謝 Chloe 分享成品靚相！見到每件手作品出窯時大家嘅笑容就係陶房最開心嘅時刻。",
         ["assets/images/mvp-clay-day-studio.jpg", "assets/images/mvp-set-glazed-plates.jpg"], 5),
        (6, 5, 5, 5, ["小班教學", "工具齊全包燒製"],
         "單人手捏早餐杯兩小時過程好治癒，工作室採光好靚，包埋 500g 陶泥同兩次燒製無額外收費。",
         None, ["assets/images/mvp-set-handbuilt-mug.jpg"], 3),
    ],
    "Artisan Beef Noodle Kwun Tong": [
        (0, 5, 4, 5, ["湯底濃郁回甘", "牛筋軟糯入味", "觀塘午飯救星"],
         "駿業街 lunch time 搵食永遠排長龍，好彩呢間出餐超快手！紅燒牛骨湯底飲得出用藥材同蔬果慢熬，香濃得嚟唔會死鹹；半筋半肉條牛筋炆到膠質滿滿入口即化，刀削麵煙韌掛湯，配埋冷泡四季春 $76 免加一真係觀塘打工仔福音！",
         "多謝阿Wing捧場！我哋牛骨湯每日凌晨五點開始熬足 12 個鐘，歡迎平日午市再同同事過嚟醫肚！",
         ["assets/images/mvp-offer-hong-kong-lunch.jpg", "assets/images/mvp-rice-yard.jpg"], 6),
        (1, 5, 4, 5, ["鹽酥雞香脆無油益味", "芋圓煙韌", "核銷極快"],
         "放工同同事買咗 $168 雙人台式小聚餐，麻油雞腿麵陣黑麻油同老薑香好正宗，鹽酥雞拼台南蝦卷炸得乾身脆口，埋尾碗芋圓仙草凍份量十足，QR 碼一掃即過零囉嗦。",
         "多謝 Kenji 支持！夜市鹽酥雞用台灣九層塔現點現炸，放工過嚟食碗熱湯麵最舒壓～",
         ["assets/images/mvp-set-claypot-for-two.jpg"], 4),
        (7, 4, 4, 5, ["湯麵分裝貼心", "性價比高"],
         "外賣自取用滿 $100 減 $18 券買返工廈食，外賣碗將刀削麵同滾湯分開兩層裝，返到 office 倒落去依然咁彈牙唔會發脹，抵讚！",
         None, [], 2),
    ],
    "FlexCore Stretch Studio Kwun Tong": [
        (1, 5, 5, 5, ["零硬銷超放心", "肩頸即刻鬆晒", "成業街超近地鐵"],
         "成業街寧晉中心一上就到，日日對住雙 mon 寫 code 搞到斜方肌硬過石頭。伸展師先做 10 分鐘體態評估搵出圓肩根源，再用筋膜刀加被動拉筋精準鬆開肩胛骨縫位，做完 50 分鐘隻手舉高輕鬆晒，而且全程真係零 sell 套票！",
         "多謝 Kenji 詳細分享！寫字樓久坐最易令胸小肌同上斜方肌代償繃緊，記得得閒做埋教你嗰組彈力帶動作呀！",
         ["assets/images/mvp-offer-gym-first-month.jpg", "assets/images/mvp-shop-fitness-loft.jpg"], 6),
        (5, 5, 5, 5, ["氣壓恢復靴超爽", "免費借運動衫", "手勢專業"],
         "同跑山師兄買咗 $668 雙人運動恢復體驗，唔使自己帶衫有乾淨運動短褲換。拉完下肢膕繩肌同髂脛束再套對 Hyperice 氣壓靴按廿分鐘，對腳好似換咗新電咁輕盈！",
         "多謝 Jason 同師兄支持！長課跑山後 48 小時內做筋膜伸展加氣壓循環恢復效果最好，隨時再約！",
         ["assets/images/mvp-offer-cardio-membership.jpg"], 4),
        (6, 5, 4, 5, ["環境乾淨企理", "改善腰背痛"],
         "首次減 $100 券好抵用，女伸展師好細心詢問受力程度，唔會夾硬啪骨，拉完下背即刻無咁扯住痛。",
         None, [], 3),
    ],
    "Sha Tin Pigeon & Claypot House": [
        (2, 5, 4, 5, ["乳鴿皮脆爆汁", "雞粥綿滑鮮甜", "連城廣場直達"],
         "沙田站一出上連城廣場就到，落雨都唔怕淋濕！二人餐 $248 有齊兩隻原隻生炸 BB 乳鴿同一窩生滾鮮雞粥，乳鴿啱啱炸起熱辣辣，撕開隻鴿髀肉汁直頭飆出嚟，皮脆如玻璃紙；雞粥米花煲到綿滑入味，配埋山水蒸豆腐超滿足！",
         "多謝 Mandy 讚賞！我哋堅持每隻妙齡乳鴿即叫生炸唔翻炸，所以肉汁鎖得特別好，歡迎再嚟沙田嘆乳鴿！",
         ["assets/images/mvp-set-claypot-for-two.jpg", "assets/images/mvp-tide-steam-kitchen.jpg"], 7),
        (4, 5, 5, 5, ["屋企人一致好評", "元貝新鮮大隻", "送山水豆腐花"],
         "週末同屋企人行完新城市食 $538 四人乳鴿小菜宴，四隻乳鴿人人有份唔使爭，蒜蓉粉絲蒸大元貝好厚肉鮮甜，啫啫通菜煲上枱仲滋滋聲夠晒鑊氣，最後仲送埋四碗滑溜山水豆腐花，爸媽讚不絕口！",
         "多謝 Chloe 一家大細幫襯！能夠令長輩食得開心盡興係我哋廚房最大嘅動力！",
         ["assets/images/mvp-set-hakka-family-table.jpg"], 5),
        (7, 5, 4, 4, ["三十年沙田味道", "雞件嫩滑唔嚡"],
         "生滾雞粥用新鮮走地雞斬件落粥膽生滾，雞肉完全唔嚡口，加少少蔥花薑絲已經鮮甜到極，真材實料老字號。",
         None, [], 3),
    ],
    "Riverside Cycle Cafe Sha Tin": [
        (0, 5, 5, 5, ["城門河景超Chill", "單車泊架超貼心", "全日早餐足料"],
         "禮拜六朝早由大圍踩單車沿城門河過嚟補給一流！門口有齊單車泊架同免費水樽補水站，坐露天位望住城門河景吹風好寫意。$92 全日早餐塊慢煮烤雞胸嫩滑多汁，黑松露炒蛋夠滑溜，配杯果香單品冰美式即刻回滿血！",
         "多謝阿Wing支持！我哋自己都係單車友，最明踩完車想安心泊好架車嘆杯靚啡嘅心情，下次踩去大美督前再嚟補給！",
         ["assets/images/mvp-set-pour-over-breakfast.jpg", "assets/images/mvp-lane-end-roastery.jpg"], 6),
        (6, 5, 5, 5, ["抹茶麻糬窩夫必食", "寵物友善", "免收加一"],
         "下晝帶埋哥基嚟嘆 $152 二人河景下午茶，店員主動拎水兜俾狗狗超友善！小山園抹茶烈日窩夫外脆內煙韌，入面拉絲麻糬配抹茶味好濃回甘，手搖凍檸啡清爽醒神，仲免加一真係可以坐足成個下晝。",
         "多謝 Rainie 帶埋得意狗狗過嚟！河畔露天位隨時歡迎毛孩一齊嚟曬太陽嘆窩夫～",
         ["assets/images/mvp-set-coffee-blending.jpg", "assets/images/mvp-offer-cappuccino-pair.jpg"], 5),
        (4, 4, 5, 5, ["外賣咖啡8折抵", "燕麥奶拉花靚"],
         "用單車友 8 折券外賣杯 Oatly 燕麥奶拿鐵散步，豆香堅果味突出，沙田難得唔係連鎖店嘅高質河景 Cafe。",
         None, [], 2),
    ],
    "Cadogan Harbour Pasta Bistro": [
        (3, 5, 5, 5, ["西環日落海景無敵", "手工意粉彈牙掛汁", "約會天花板"],
         "早一日打電話留咗六點鐘新海傍窗邊位，望住堅尼地城海面鹹蛋黃日落食飯浪漫到爆！北海道海膽紅蝦墨魚汁手工扁意粉鮮味炸裂，手工麵條咬落有蛋香同嚼勁；流心布拉塔芝士切開奶香十足，配埋兩杯冰凍 Prosecco，$388 呢個質素同景觀完全超值！",
         "多謝 Derek 靚相分享！西環黃昏五點半至七點海傍日落最靚，我哋每日下午鮮製手工意粉，期待下次再見！",
         ["assets/images/mvp-set-steamed-family-dinner.jpg", "assets/images/mvp-shop-seafood-restaurant.jpg"], 7),
        (6, 5, 5, 5, ["港大午市免加一", "和牛面頰肉軟腍", "出餐穩定"],
         "喺港大落山行過嚟食 weekday $118 午市套餐，慢煮和牛面頰肉手工寬條麵炆到膠質融化喺醬汁入面，每一條寬麵都掛滿濃汁，跟埋烤南瓜湯同冰美式仲免收加一，西環 lunch 高質之選！",
         "多謝 Rainie 捧場！平日午市特別免收加一回饋港大師生同西環街坊，歡迎常來！",
         ["assets/images/mvp-offer-steamed-sea-fish.jpg"], 4),
        (5, 5, 5, 4, ["白酒炒蜆鮮甜無沙", "酸種包蘸汁一流"],
         "晚市同朋友單點用滿 $320 減 $45 券，白酒香草炒大蜆隻隻肥美無沙，用烤蒜酸種包蘸埋啲蜆湯白酒汁食到一滴唔剩！",
         None, [], 3),
    ],
    "Komorebi Head Spa Sai Wan": [
        (2, 5, 5, 5, ["一秒入睡超治癒", "炭酸瀑布水療舒服", "港大站1分鐘"],
         "香港大學站 B1 出口行一分鐘就上到樓，日系木質調隔音房好安靜。治療師先用 200 倍鏡頭俾我睇頭皮油脂堵塞情況，跟住躺平嘆日本高濃度炭酸泉瀑布頭浸浴，暖笠笠水流聲加埋頭部穴位指壓，按咗十分鐘已經忍唔住瞓著咗！做完再睇鏡頭毛囊乾淨晒，髮根蓬鬆咗成倍！",
         "多謝 Mandy 詳細體驗分享！高濃度炭酸泉能溫和溶解毛囊氧化油脂並促進頭部微循環，特別適合睡眠淺同用腦過度嘅都市人～",
         ["assets/images/mvp-offer-scalp-care.jpg", "assets/images/mvp-shop-hair-salon.jpg"], 6),
        (6, 5, 5, 5, ["Milbon護髮超順滑", "100%零硬銷", "焙茶茶點好味"],
         "最怕去美容美髮店俾人疲勞轟炸 sell 套票，呢間真係清流，$388 單次明碼實價連服務費都免埋。吹頭用日本 Milbon 護髮素吹完頭髮又滑又有光澤，飲埋杯熱宇治焙茶成個人叉滿電！",
         "多謝 Rainie 信任！《木漏れ日》堅持單次透明收費，希望每位客人都可以毫無壓力咁享受寧靜午后。",
         ["assets/images/mvp-offer-scalp-care.jpg"], 5),
        (4, 5, 5, 5, ["閨蜜雙人同行85折", "偏頭痛舒緩晒"],
         "約埋好姊妹用雙人同行 85 折券一齊做炭酸頭浸，治療師按太陽穴同風池穴力道恰到好處，做完連困擾幾日嘅偏頭痛都舒緩晒！",
         None, [], 3),
    ],
    "Lo Tak Court Pan-Fried Bun House": [
        (0, 5, 4, 5, ["生煎爆汁脆底", "擔擔麵花生香濃", "路德圍必食"],
         "荃灣站 A1 出口落天橋行入路德圍就聞到生煎包陣芝麻蔥花香！$66 單人餐四隻生煎啱啱起鑊，個底煎到好似餅乾咁脆，輕輕咬開真係成湯匙鮮甜肉汁湧出嚟（千祈唔好一啖咬落去會辣親嘴）！配埋濃香花生醬擔擔麵同無糖黑豆漿，免收加一性價比爆燈！",
         "多謝阿Wing貼心提醒街坊小心燙口！我哋生煎包堅持每十五分鐘新鮮生煎起鑊，歡迎下次再嚟荃灣掃街！",
         ["assets/images/mvp-offer-siu-mai.jpg", "assets/images/mvp-shop-dim-sum-room.jpg"], 7),
        (4, 5, 4, 5, ["鎮江排骨酸甜開胃", "小籠包皮薄多汁", "核銷爽快"],
         "同男朋友行完荃新天地過嚟食 $158 二人滬式小聚餐，一次過食齊生煎包同小籠包唔使揀！鎮江香醋排骨收汁收得超靚撈上海菜飯一流，花雕醉雞翼酒香撲鼻，店員掃 QR Code 兩秒核銷態度超好。",
         "多謝 Chloe 同男朋友幫襯！花雕醉雞翼用十年陳年紹興酒浸足一晚，好開心啱你哋口味！",
         ["assets/images/mvp-set-dim-sum-tea.jpg"], 5),
        (7, 5, 4, 4, ["街坊抵食之選", "黑豆漿夠濃"],
         "外賣自取用滿 $90 減 $15 券買兩底生煎加酸辣湯返屋企加餸，生煎紙盒有透氣孔返到屋企個底都仲係脆卜卜，真材實料。",
         None, [], 3),
    ],
    "The Mills Botanical Scents Studio": [
        (6, 5, 5, 5, ["南豐紗廠文青打卡", "法國精油好高級", "木芯蠟燭治癒"],
         "週末去荃灣南豐紗廠行街順便報咗 $268 大豆蠟燭調香班，工作室採光超靚充滿乾花同木質香氣！導師帶我試聞咗廿幾款法國格拉斯精油，自己調咗隻雪松佛手柑白茶味，點著木芯仲會有劈啪柴火聲超治癒，包埋燙金禮盒即場帶走好有儀式感！",
         "多謝 Rainie 喜歡！雪松配白茶係秋冬好受歡迎嘅舒眠木質調，記得第一次點燃要燒到蠟面完全融化就唔會起隧道啦～",
         ["assets/images/mvp-set-moss-terrariums.jpg", "assets/images/mvp-leaf-page-workshop.jpg"], 6),
        (4, 5, 5, 5, ["閨蜜週末好去處", "免費英文刻字", "零附加費"],
         "同好姊妹買咗 $498 雙人擴香瓶手作班，導師超有耐性教我哋計前中後調比例，仲免費幫我哋印埋英文名燙金貼紙貼喺擴香瓶身，送埋兩塊迷你香氛石掛衣櫃，全程明碼實價零推銷！",
         "多謝 Chloe 同閨蜜過嚟玩！親手調配嘅專屬香氣擺喺睡房最減壓，隨時歡迎再嚟紗廠搵我哋！",
         ["assets/images/mvp-set-desk-planter.jpg"], 5),
        (2, 5, 5, 4, ["愉景新城天橋直達", "送禮首選"],
         "荃灣站行愉景新城冷氣天橋過南豐紗廠完全唔使曬，同朋友用二人同行 85 折券整生日禮物俾同事，包裝好精緻得體。",
         None, [], 3),
    ],
    "Yuen Long Satay Beef Claypot Cafe": [
        (0, 5, 4, 5, ["沙爹汁花生香爆棚", "生炸雞髀巨型皮脆", "元朗名物"],
         "入元朗教育路點可以唔食沙爹牛煲仔麵！個沙爹湯底用白芝麻同粗粒花生醬每日現炒，濃稠到掛晒喺每條公仔麵同肥牛上面，篤穿埋隻太陽流心蛋撈勻簡直邪惡到極點！雙人餐 $128 仲有隻手掌咁大嘅即炸脆皮雞髀，咬落肉汁橫流，免加一抵食到喊！",
         "多謝阿Wing專程入元朗捧場！我哋沙爹膽堅持每日朝早用花生碎、椰奶同十幾款香料慢火炒香，下次嚟試埋沙爹金錢肚一樣咁正！",
         ["assets/images/mvp-set-claypot-for-two.jpg", "assets/images/mvp-offer-hong-kong-lunch.jpg"], 7),
        (3, 5, 4, 5, ["瓦煲保溫夠滾熱", "絲襪奶茶夠滑", "掃碼秒過"],
         "單人瓦煲麵套餐 $62 跟埋脆炸一口西多士同凍奶茶，瓦煲上枱仲滾到卜卜聲，食到最後一啖麵都仲係熱辣辣！收銀阿姐好有人情味，掃 Coupon GO! 碼快手俐落。",
         "多謝 Derek 支持元朗小店！瓦煲滾住上最能帶出沙爹花生焦香，得閒入大西北記得再嚟醫肚！",
         ["assets/images/mvp-offer-hong-kong-lunch.jpg"], 5),
        (7, 5, 4, 4, ["街坊飯堂", "黑松露滑蛋厚多士正"],
         "住元朗廿年幫襯開，黑松露炒滑蛋厚多士炒得夠嫩滑多汁，用全日滿 $80 減 $15 券食下午茶加外賣炸髀返屋企好划算。",
         None, [], 3),
    ],
    "YOHO Ganbanyoku Wellness Spa": [
        (2, 5, 5, 5, ["爆汗祛濕超舒暢", "形點商場直達", "100%零硬銷"],
         "元朗站一出直入 YOHO Mall 形點完全唔使日曬雨淋！平時坐冷氣房極少出汗手腳冰冷，躺喺溫熱北海道神黑石上面 50 分鐘，爆出嚟啲汗係清爽唔黏笠嗰種，成個人濕氣散晒好輕盈！最讚係 $248 包晒浴衣淋浴同電解質飲品，由頭到尾零 hard sell！",
         "多謝 Mandy 詳細分享！北海道神黑石釋放嘅遠紅外線所排出嘅皮脂腺汗水天然清爽保濕，做完當晚會特別好瞓，歡迎隨時再預約排汗養生～",
         ["assets/images/mvp-offer-hot-stone-spa.jpg", "assets/images/mvp-shop-spa-room.jpg"], 6),
        (4, 5, 5, 5, ["雙人獨立岩盤套房", "肩頸指壓到位", "桃膠糖水清潤"],
         "同媽媽買咗 $648 雙人神黑石岩盤浴配肩頸芳療，獨立套房私隱度極高可以兩母女傾住偈排汗，之後師傅再按 30 分鐘肩頸背穴位鬆晒啲筋，出嚟仲有熱黑糖薑茶同桃膠雪燕糖水嘆，媽媽讚不絕口！",
         "多謝 Chloe 帶埋伯母過嚟放鬆！岩盤溫熱後肌肉微血管擴張，再配合肩頸指壓舒緩效果事半功倍，期待再為你哋服務！",
         ["assets/images/mvp-offer-couples-spa.jpg"], 5),
        (6, 5, 5, 5, ["首次減$80超抵", "洗護用品齊全"],
         "收工用首次體驗減 $80 券過嚟躺平，更衣室 Dyson 風筒同有機洗護用品一應俱全，兩手空空嚟就得，做完當晚一覺瞓到天光。",
         None, [], 3),
    ],
    "O'South Coast Tapas & Paella Bistro": [
        (3, 5, 5, 5, ["跨灣大橋海景日落", "鐵鍋海鮮飯有飯焦", "度假感爆棚"],
         "將軍澳澳南海岸海濱長廊真係好似去咗歐洲海邊咁 Chill！早一日留咗露天海景位同女朋友食 $398 二人西班牙海鮮飯晚餐，鐵鍋藏紅花 Paella 用生米焗到底部有薄薄一層金黃脆飯焦 Socarrat，吸晒大蝦青口精華；蒜片辣椒鐵板蝦配脆法包蘸橄欖油香到停唔到口！",
         "多謝 Derek 識食認證！正宗 Paella 靈魂就係鍋底嗰層金黃飯焦 Socarrat，配埋澳南海岸黃昏海風同冰凍 Sangria 最寫意，期待再見！",
         ["assets/images/mvp-set-steamed-family-dinner.jpg", "assets/images/mvp-shop-seafood-restaurant.jpg"], 7),
        (4, 5, 5, 5, ["寵物友善海濱餐廳", "黑毛豬火腿鹹香", "Sangria果香足"],
         "星期日約埋四個朋友帶埋柴犬嚟食 $788 四人海濱 Tapas 派對宴，露天位好闊落仲有狗狗水碗！36 個月伊比利亞黑毛豬火腿油脂甘香，墨魚汁海膽帶子海鮮飯足料大鍋，配埋成壺 1L 鮮果 Sangria 同即炸 Churros，將軍澳聚餐首選！",
         "多謝 Chloe 同朋友帶埋可愛柴犬光臨！澳南海岸海濱長廊最適合放假帶毛孩吹海風聚餐，歡迎隨時再嚟開 Party！",
         ["assets/images/mvp-set-hakka-family-table.jpg"], 6),
        (5, 5, 5, 4, ["黑毛豬可樂餅流心", "晚市減$50實用"],
         "踩完將軍澳跨灣大橋單車過嚟食晚飯，用滿 $350 減 $50 券單點慢煮八爪魚腳同黑毛豬火腿流心可樂餅，外脆內軟水準極高。",
         None, [], 3),
    ],
    "CoreFlow Reformer Pilates TKO": [
        (6, 5, 5, 5, ["BalancedBody原廠床", "4人小班逐個執姿態", "送防滑襪超貼心"],
         "將軍澳站天晉匯行三分鐘就到，全落地玻璃採光超好！以前上過大班普拉提導師根本睇唔晒，呢間堅持最多 4 人一班，導師先做 10 分鐘骨盆同脊柱評估，上 Reformer 時逐個幫我哋微調肋骨收合角度同核心發力，$258 仲送埋對全新防滑襪同零硬銷，大推！",
         "多謝 Rainie 用心分享！器械普拉提最講求精準核心控制同呼吸配合，4 人精品小班可以確保每位學員動作安全到位，下次課堂見！",
         ["assets/images/mvp-offer-cardio-membership.jpg", "assets/images/mvp-shop-fitness-loft.jpg"], 6),
        (2, 5, 5, 5, ["改善久坐腰背痛", "單次明碼實價", "導師溫柔專業"],
         "生完小朋友加日日返工久坐搞到盆骨前傾成日腰痛，上完 55 分鐘 Reformer 核心課覺得深層腹橫肌真係喚醒咗，條腰即刻無咁塌！最緊要落堂完全無顧問圍住 sell 幾萬蚊套票，清流小店值得支持！",
         "多謝 Mandy 信任！持續強化深層核心同臀肌對改善骨盆前傾同腰背壓力非常有幫助，我哋堅持專業教學零硬銷，放心按自己節奏練習～",
         ["assets/images/mvp-offer-cardio-membership.jpg"], 5),
        (4, 5, 5, 5, ["雙人同行85折抵", "器械新淨衛生"],
         "拉埋住日出康城嘅閨蜜用雙人同行 85 折券一齊上堂，每堂完都有專人消毒 Reformer 床墊同手環，乾淨企理好安心。",
         None, [], 3),
    ],
    "Hop Yik Bamboo Noodle Sham Shui Po": [
        (0, 5, 4, 5, ["竹昇麵爽彈無鹼水味", "蝦子香濃爆棚", "深水埗老字號"],
         "深水埗站行過汝州街三分鐘就到！師傅用大竹竿壓出嚟嘅全鴨蛋竹昇麵真係彈牙到震，完全無平價麵嗰陣鹼水苦味，上面鋪滿金黃色鹹香蝦子撈勻豬油蠔油香到暈！$56 包埋四粒原隻鮮蝦大地魚湯雲吞同夏枯草涼茶，仲免加一，深水埗搵食天花板！",
         "多謝阿Wing識食捧場！我哋竹昇麵每日清早堅持唔加一滴水全鴨蛋手壓，配埋炒香海蝦子最夾，得閒再過嚟汝州街食碗麵！",
         ["assets/images/mvp-offer-hong-kong-lunch.jpg", "assets/images/mvp-rice-yard.jpg"], 7),
        (7, 5, 4, 5, ["南乳炸豬手外脆內軟", "大地魚湯底鮮甜", "街坊價超抵"],
         "同老婆買咗 $118 二人竹昇麵豬手孖寶，碟南乳脆炸豬手啱啱炸起外皮脆卜卜、入面豬筋膠質又腍又入味！碗雲吞湯底飲得出濃濃烤大地魚乾鮮香，唔會食完口渴，用 Coupon GO! 一掃即過好方便。",
         "多謝陳生同太太支持！南乳豬手每日用秘製南乳汁炆腍再即叫生炸，所以皮脆肉嫩，歡迎常來！",
         ["assets/images/mvp-set-claypot-for-two.jpg"], 5),
        (4, 5, 4, 4, ["外賣分裝貼心", "竹蔗水清甜"],
         "去深水埗行完布街用滿 $80 減 $15 券外賣蝦子撈麵同炸鯪魚球，撈麵同大地魚湯分開裝返到屋企都唔會黐埋一嚿，抵讚！",
         None, [], 3),
    ],
    "Tai Nan Street Leathercraft Studio": [
        (6, 5, 5, 5, ["大南街文青必去", "意大利植鞣皮質感高", "免費燙金刻名"],
         "週末去深水埗大南街飲完啡上樓玩 $258 植鞣皮卡片套手作班，工作室木枱擺滿五顏六色意大利 Pueblo 磨砂植鞣牛皮超有職人感！導師手把手教雙針馬鞍縫同打磨封邊，零基礎都縫得好工整，最後自己動手壓埋燙金英文名，實物靚到唔捨得用！",
         "多謝 Rainie 分享超靚成品相！Pueblo 植鞣牛皮用耐咗吸收手部油脂後會養出獨一無二嘅焦糖包漿光澤，越用越靚㗎～",
         ["assets/images/mvp-set-handbuilt-mug.jpg", "assets/images/mvp-clay-day-studio.jpg"], 6),
        (3, 5, 5, 5, ["情侶拍拖紀念日推介", "送同色皮匙扣", "明碼實價零附加費"],
         "同女朋友週年紀念買咗 $598 雙人植鞣皮短銀包手作班，兩個半鐘一齊揀皮、打斬、手縫互相整銀包送俾對方超有意義！仲包埋一對同色皮匙扣、紀念日燙金刻字同牛皮禮盒，$598 兩個人全包零隱藏收費，大南街高質工作坊！",
         "祝 Derek 同女朋友週年快樂！親手一針一線縫製嘅銀包最有溫度，歡迎隨時帶回來免費保養上油！",
         ["assets/images/mvp-set-glazed-plates.jpg"], 5),
        (4, 5, 5, 5, ["導師細心唔催促", "二人同行85折抵"],
         "約埋閨蜜用二人同行 85 折券整 AirPods 皮套同護照夾，導師好有耐性幫我哋救返縫錯嗰針，仲請我哋飲大南街手沖掛耳啡，體驗滿分！",
         None, [], 3),
    ],
    "Hung Kiu Charcoal Skewers Izakaya": [
        (1, 5, 4, 5, ["備長炭直烤焦香", "月見雞肉棒必食", "屯門紅橋宵夜王"],
         "住大西北夜晚想食高質炭火串燒一定要去紅橋！$298 二人盛合用真正日本備長炭生烤，安格斯牛肋條燒到外焦內嫩油脂爆香，自家製月見免治雞肉棒混咗雞軟骨粒爽脆有咬口，蘸日本生蛋黃同甜醬油好食到癲！連埋兩杯冰凍生啤大滿足！",
         "多謝 Kenji 認證！我哋堅持每串即叫即上備長炭爐直烤唔經油炸，鎖住肉汁同炭香，放工宵夜隨時過嚟紅橋飲返杯！",
         ["assets/images/mvp-offer-beef-rib-slices.jpg", "assets/images/mvp-shop-sichuan-hotpot.jpg"], 7),
        (3, 5, 5, 5, ["一夜干花魚肥美", "明太子飯糰香脆", "份量夠四人飲酒"],
         "約齊屯門元朗四個兄弟食 $618 四人宵夜串燒清酒宴，十六串盛合有齊豚肉荔枝卷同厚切牛舌，原條北海道一夜干花魚燒到魚皮香脆魚肉嫩滑多油，配埋 300ml 冰鎮清酒同蜜汁燒菠蘿解膩，人均百五蚊食到捧住肚走！",
         "多謝 Derek 同班兄弟捧場！豚肉荔枝卷一咬爆甜汁配清酒係我哋紅橋熟客私藏食法，期待下次再聚！",
         ["assets/images/mvp-deal-hotpot-duo.jpg"], 5),
        (0, 5, 4, 4, ["免茶芥良心小店", "廣島蠔夠大隻"],
         "十點半後過嚟食宵夜用滿 $250 減 $40 券，蒜蓉牛油燒廣島蠔隻隻飽滿唔縮水，明太子燒飯糰外層燒到脆焦超香口。",
         None, [], 3),
    ],
    "Tuen Mun Herbal Foot & Body Spa": [
        (2, 5, 5, 5, ["屯門市廣場直達", "電動沙發超舒服", "100%零硬銷免小費"],
         "喺屯門市廣場行街行到腳斷，即刻買張 $238 皇牌 60 分鐘泰式足道券上二樓嘆下！獨立隔音房張電動沙發可以調到半躺，先浸清邁香茅暖足浴加草本熱敷袋敷住肩頸，泰籍師傅按足底穴位同推小腿水腫手勢超正，最感動係全程零 sell 套票連小費都免埋！",
         "多謝 Mandy 支持！我哋希望屯門街坊行完街有個完全零壓力嘅休息空間，嚴守單次明碼實價承諾，歡迎隨時再嚟鬆一鬆～",
         ["assets/images/mvp-offer-hot-stone-spa.jpg", "assets/images/mvp-shop-spa-room.jpg"], 6),
        (4, 5, 5, 5, ["雙人全身精油減壓", "紫米露糖水足料", "房間乾淨靜謐"],
         "禮拜日同老公買咗 $728 雙人 90 分鐘全身香薰精油水療，雙人房燈光柔和又有淡淡檸檬草精油香，師傅推背同拉肩胛骨好到位，按完仲有熱香茅薑茶同暖笠笠泰式椰汁紫米露，唔使出尖沙咀喺屯門都有五星級享受！",
         "多謝 Chloe 同先生光臨！好開心你哋鍾意我哋每日鮮煲嘅泰式紫米露，週末記得提前一日留雙人房呀！",
         ["assets/images/mvp-offer-couples-spa.jpg"], 5),
        (7, 5, 5, 5, ["首次減$80超抵", "按完隻腳輕晒"],
         "用首次體驗減 $80 券做足底按摩，師傅按湧泉穴同小腿腓腸肌力道夠透，按完行路成對腳輕晒，已推介俾屋企人。",
         None, [], 3),
    ],
    "Tai Wai Claypot Rice & Chicken Congee": [
        (7, 5, 4, 5, ["金黃脆飯焦無敵", "臘腸油香滲透飯粒", "大圍三十年老味道"],
         "大圍站 A 出口行過積存街三分鐘就聞到炭香煲仔飯味！$178 二人孖寶堅持原個砂煲用生米現煲，揭開蓋淋上頭抽甜豉油滋滋聲，煲底刮出一整片金黃薄脆飯焦完全唔燶苦，天然生曬臘腸同潤腸油脂滲晒落絲苗飯！再飲碗綿滑生滾走地雞粥，免加一抵食到極！",
         "多謝陳生識食力讚！煲仔飯要起靚飯焦全靠師傅睇火轉煲手藝，配埋我哋每日鮮熬瑤柱腐竹粥底生滾鮮雞，天涼食最暖胃！",
         ["assets/images/mvp-set-claypot-for-two.jpg", "assets/images/mvp-tide-steam-kitchen.jpg"], 7),
        (0, 5, 4, 5, ["豉汁白鱔肥美爽彈", "沙薑走地雞皮爽", "送山水豆腐花"],
         "同朋友踩完大圍單車夜晚食 $398 四人圍村煲仔家宴，臘味滑雞加豉汁白鱔雙煲齊上！白鱔厚切爽彈無泥味，沙薑蔥油浸走地雞皮爽肉滑有雞味，埋尾仲免費送四碗熱辣辣滑溜山水豆腐花加黃糖，人均唔使一百蚊食到超滿足！",
         "多謝阿Wing同朋友幫襯！游水白鱔每日黃昏新鮮返貨即劏即蒸煲，下次踩完車記得再過嚟積存街開餐！",
         ["assets/images/mvp-set-hakka-family-table.jpg"], 6),
        (5, 5, 4, 5, ["椒鹽九肚魚外脆內嫩", "宵夜減$35抵用"],
         "十點過嚟大圍食宵夜用滿 $200 減 $35 券，生滾貴妃雞粥加碟椒鹽脆炸九肚魚，外層薄脆入面滑到似豆腐，掃碼核銷兩秒搞掂。",
         None, [], 3),
    ],
    "The Wai Hot Yoga & Wellness Studio": [
        (6, 5, 5, 5, ["圍方上蓋超方便", "粉紅岩鹽牆發熱溫和", "包Manduka墊零硬銷"],
         "大圍站一出上圍方 4 樓就到，位置滿分！成塊喜馬拉雅粉紅岩鹽燈牆超靚，38°C 遠紅外線溫熱唔會好似傳統蒸氣熱瑜珈咁焗到抖唔到氣，做完 60 分鐘伸展全身排汗去水腫超暢快！$228 包埋 Manduka 瑜珈墊、毛巾淋浴同海鹽電解質飲，最重要係 100% 零硬銷會籍！",
         "多謝 Rainie 體驗分享！喜馬拉雅岩鹽牆配合遠紅外線能溫和促進深層排汗同時保持空氣負離子流通，隨時歡迎再上圍方練習～",
         ["assets/images/mvp-offer-gym-first-month.jpg", "assets/images/mvp-shop-fitness-loft.jpg"], 6),
        (4, 5, 5, 5, ["閨蜜空中瑜珈打卡一流", "導師細心保護零基礎", "肩背拉開超鬆"],
         "同好姊妹買咗 $498 雙人圍方空中瑜珈體驗班，本來驚自己手無力上唔到吊床，導師超溫柔逐個步驟扶住教低空倒立開肩，倒掛嗰下成條脊椎拉長晒超減壓！落堂導師仲好識搵角度幫我哋影懸浮仙氣打卡相，飲埋花草茶超開心！",
         "多謝 Chloe 同閨蜜過嚟玩！低空吊床倒立可以安全利用地心吸力舒緩椎間盤壓力，你哋兩個都做得好靚呀，下次見！",
         ["assets/images/mvp-offer-cardio-membership.jpg"], 5),
        (2, 5, 5, 5, ["雙人同行85折划算", "淋浴間Dyson風筒齊全"],
         "住大圍名城落樓就到，約鄰居媽媽用雙人同行 85 折券上早堂岩鹽伸展，更衣室乾淨企理備齊有機沐浴露同風筒，單次收費無壓力。",
         None, [], 3),
    ],
}


def _serialize_pkg_items(contents: list) -> list[dict]:
    out = []
    for entry in contents:
        if len(entry) >= 4:
            name, qty, unit_price, group = entry[0], entry[1], entry[2], entry[3]
            out.append({
                "name": name,
                "qty": int(qty),
                "unit_price": float(unit_price),
                "category": str(group),
            })
        elif len(entry) == 3:
            name, qty, unit_price = entry
            out.append({
                "name": name,
                "qty": int(qty),
                "unit_price": float(unit_price),
            })
        else:
            name, qty = entry[0], entry[1]
            out.append({"name": name, "qty": int(qty)})
    return out


def _build_pkg_rules(slot: str, booking: bool, includes: str, excludes: str, title: str) -> dict:
    extra = HK_PACKAGE_EXTRAS.get(title, {})
    rules = {
        "time_slots": [slot],
        "need_booking": booking,
        "weekday_only": ("星期一至五" in slot or "星期二至五" in slot),
        "holiday": "星期一至五" not in slot,
        "stackable": False,
        "per_user_limit": 3,
        "includes": [includes],
        "excludes": [excludes],
    }
    for k in ("booking_notice", "dining_duration", "per_table_limit"):
        if extra.get(k):
            rules[k] = extra[k]
    return rules


def seed_hk_showcase(db):
    """Idempotently seed & enrich authentic Hong Kong district merchants,
    structured 1/2/4-person packages, coupons, and verified Cantonese customer
    reviews (with food photos, helpful votes, and merchant replies)."""
    if config.APP_ENV != "dev":
        return
    vendor = db.query(models.User).filter_by(
        email="vendor@coupon-go.example", role="vendor"
    ).first()
    if not vendor:
        return
    lock_account(db, vendor.id)
    now = datetime.now(timezone.utc).replace(tzinfo=None)

    # 1. Seed or idempotently enrich HK district shops, branches, packages, and coupons
    for (name, en, category, area, district, address, lat, lng,
         shop_cover, intro, offers, coupon_spec) in HK_SHOWCASE_MERCHANTS:
        shop_extra = HK_SHOP_EXTRAS.get(en, {})
        phone_str = shop_extra.get("phone", "+852 2890 1234")
        hours_json = json.dumps(
            shop_extra.get("business_hours", {"每日": "11:00–22:00"}),
            ensure_ascii=False,
        )
        announcement_str = shop_extra.get("announcement", "")
        gallery_json = json.dumps(
            shop_extra.get("gallery", [shop_cover]), ensure_ascii=False
        )

        shop = db.query(models.Shop).filter_by(
            vendor_id=vendor.id, name_en=en
        ).first()
        cat_id = db.query(models.Category.id).filter_by(name=category).scalar()
        area_id = db.query(models.Area.id).filter_by(name=area).scalar()

        if shop is None:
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
                phone=phone_str,
                image=shop_cover,
                is_approved=True,
                business_hours=hours_json,
                announcement=announcement_str,
                gallery=gallery_json,
            )
            db.add(shop)
            db.flush()
            db.add(models.Branch(
                shop_id=shop.id,
                name=name,
                address=address,
                phone=phone_str,
                latitude=lat,
                longitude=lng,
            ))

            for (title, people, orig, price, slot, booking,
                 pkg_cover, contents, includes, excludes) in offers:
                pkg_extra = HK_PACKAGE_EXTRAS.get(title, {})
                pkg_imgs = pkg_extra.get("images") or [pkg_cover, shop_cover]
                rules_dict = _build_pkg_rules(slot, booking, includes, excludes, title)
                items_list = _serialize_pkg_items(contents)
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
                        items=[{"name": row["name"], "qty": row["qty"]} for row in items_list],
                        stock_total=30 if booking else 80,
                        refund_policy="anytime",
                        usage_rules=rules_dict,
                    ),
                )
                pkg.status = "active"
                pkg.items = json.dumps(items_list, ensure_ascii=False)
                pkg.usage_rules = json.dumps(rules_dict, ensure_ascii=False)
                pkg.images = json.dumps(pkg_imgs, ensure_ascii=False)
                coupon.status = "active"
                coupon.image = pkg_cover
                coupon.usage_rules = json.dumps(rules_dict, ensure_ascii=False)

            if coupon_spec:
                c_title, c_type, cash_amt, pct, min_spend, c_img = coupon_spec
                c_meta = HK_COUPON_DETAILS.get(c_title, {})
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
                    used_count=19,
                    per_user_limit=2,
                    status="active",
                    kind="coupon",
                    additional_terms=c_meta.get("terms", ""),
                    usage_rules=json.dumps(c_meta.get("rules", {}), ensure_ascii=False)
                    if c_meta.get("rules")
                    else None,
                ))
        else:
            # Idempotently enrich existing HK showcase shop, packages, and coupons
            shop.description = intro
            shop.phone = phone_str
            shop.business_hours = hours_json
            shop.announcement = announcement_str
            shop.gallery = gallery_json
            for br in db.query(models.Branch).filter_by(shop_id=shop.id).all():
                if not br.phone:
                    br.phone = phone_str

            for (title, people, orig, price, slot, booking,
                 pkg_cover, contents, includes, excludes) in offers:
                pkg = db.query(Package).filter_by(shop_id=shop.id, name=title).first()
                if pkg is not None:
                    pkg_extra = HK_PACKAGE_EXTRAS.get(title, {})
                    pkg_imgs = pkg_extra.get("images") or [pkg_cover, shop_cover]
                    rules_dict = _build_pkg_rules(slot, booking, includes, excludes, title)
                    items_list = _serialize_pkg_items(contents)
                    pkg.items = json.dumps(items_list, ensure_ascii=False)
                    pkg.usage_rules = json.dumps(rules_dict, ensure_ascii=False)
                    pkg.images = json.dumps(pkg_imgs, ensure_ascii=False)

            if coupon_spec:
                c_title, c_type, cash_amt, pct, min_spend, c_img = coupon_spec
                c_row = db.query(models.Coupon).filter_by(
                    shop_id=shop.id, coupon_name=c_title, kind="coupon"
                ).first()
                if c_row is not None:
                    c_meta = HK_COUPON_DETAILS.get(c_title, {})
                    if pct is not None:
                        c_row.percentage = pct
                    if c_meta.get("terms"):
                        c_row.additional_terms = c_meta["terms"]
                    if c_meta.get("rules"):
                        c_row.usage_rules = json.dumps(c_meta["rules"], ensure_ascii=False)

    # Also enrich core popular shops' metadata (hours, announcement, gallery) without adding rows
    for core_en, extra in HK_SHOP_EXTRAS.items():
        if any(m[1] == core_en for m in HK_SHOWCASE_MERCHANTS):
            continue
        c_shop = db.query(models.Shop).filter_by(vendor_id=vendor.id, name_en=core_en).first()
        if c_shop is None:
            continue
        if extra.get("phone") and not c_shop.phone:
            c_shop.phone = extra["phone"]
        if extra.get("business_hours"):
            c_shop.business_hours = json.dumps(extra["business_hours"], ensure_ascii=False)
        if extra.get("announcement"):
            c_shop.announcement = extra["announcement"]
        if extra.get("gallery"):
            c_shop.gallery = json.dumps(extra["gallery"], ensure_ascii=False)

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
        else:
            u.name = display_name
        reviewer_users.append(u)

    # 3. Seed or enrich verified reviews + photos + helpful votes + merchant replies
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
        for idx, row_spec in enumerate(review_rows):
            r_idx, taste, ambience, service, tags, content, reply = row_spec[:7]
            photos = list(row_spec[7]) if len(row_spec) > 7 and row_spec[7] else []
            helpful_target = int(row_spec[8]) if len(row_spec) > 8 and row_spec[8] else 0
            reviewer = reviewer_users[r_idx % len(reviewer_users)]
            scan_time = now - timedelta(days=14 + idx * 3, hours=(r_idx % 5) + 1)
            overall = round((taste + ambience + service) / 3.0, 2)

            existing_rev = db.query(Review).filter_by(
                shop_id=shop.id, user_id=reviewer.id
            ).first()
            if existing_rev is None:
                wi = models.WalletItem(
                    user_id=reviewer.id,
                    coupon_id=coupon.id,
                    source="claim",
                    status=2,
                    reviewed=True,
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
                    images=json.dumps(photos, ensure_ascii=False),
                    tags=json.dumps(tags, ensure_ascii=False),
                    status="visible",
                    counts_toward_rating=True,
                    reply_text=reply or "",
                    replied_at=(scan_time + timedelta(hours=5)) if reply else None,
                    replied_by=vendor.id if reply else None,
                    created_at=scan_time + timedelta(hours=1),
                )
                db.add(rev)
                db.flush()
            else:
                rev = existing_rev
                rev.taste = taste
                rev.ambience = ambience
                rev.service = service
                rev.overall = overall
                rev.content = content
                rev.images = json.dumps(photos, ensure_ascii=False)
                rev.tags = json.dumps(tags, ensure_ascii=False)
                rev.reply_text = reply or ""
                if reply and rev.replied_at is None:
                    rev.replied_at = scan_time + timedelta(hours=5)
                    rev.replied_by = vendor.id

            # Seed deterministic helpful votes from other reviewer accounts
            if helpful_target > 0:
                voters = [
                    u for u in reviewer_users if u.id != reviewer.id
                ][: min(helpful_target, len(reviewer_users) - 1)]
                for voter in voters:
                    vote_exists = db.query(ReviewHelpfulVote.id).filter_by(
                        review_id=rev.id, user_id=voter.id
                    ).first()
                    if vote_exists is None:
                        db.add(ReviewHelpfulVote(review_id=rev.id, user_id=voter.id))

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


def seed_mvp_demo_persona(db):
    """Idempotently populate demo@coupon-go.example with realistic HK active-user state:
    favorites (4 shops + 4 coupons), paid unused package orders (2), claimed unused
    coupons (2), redeemed vouchers (1 pending review + 2 reviewed with replies),
    1 refunded order, 1 Q Point Mall redemption, 4 notifications (2 unread), and
    authentic Q Point transaction history totaling 5,869 points.

    Strictly uses HK_SHOWCASE_MERCHANTS only so core unit-test shop_id=1 /
    coupon_id=1 / package_id=1 assertions remain completely untouched.
    """
    from decimal import Decimal

    from .deps import add_points, points_balance
    from .models_engagement import MallItem, MallOrder
    from .models_packages import Order, Package, Payment, Refund
    from .shared import issue_wallet_item

    demo = db.query(models.User).filter_by(email="demo@coupon-go.example").first()
    vendor = db.query(models.User).filter_by(
        email="vendor@coupon-go.example", role="vendor"
    ).first()
    if demo is None or vendor is None:
        return

    now = datetime.now(timezone.utc).replace(tzinfo=None)

    def _shop(name_en: str):
        return db.query(models.Shop).filter_by(name_en=name_en).first()

    def _free_coupon(shop_id: int):
        return (
            db.query(models.Coupon)
            .filter_by(shop_id=shop_id, kind="coupon", status="active")
            .order_by(models.Coupon.id.asc())
            .first()
        )

    def _pkg_and_coupon(shop_id: int, title_part: str):
        pkg = (
            db.query(Package)
            .filter(Package.shop_id == shop_id, Package.name.contains(title_part))
            .first()
        )
        if pkg is None:
            return None, None
        c = (
            db.query(models.Coupon)
            .filter_by(package_id=pkg.id, kind="package")
            .order_by(models.Coupon.id.desc())
            .first()
        )
        return pkg, c

    # 1. Favorites: 4 popular HK shops + their 4 coupons
    fav_shop_names = [
        "Golden Phoenix Bing Sutt",
        "Jade Garden Dim Sum CWB",
        "Slow Brew Mong Kok",
        "Serene Thai Spa Central",
    ]
    for s_en in fav_shop_names:
        shop = _shop(s_en)
        if shop is None:
            continue
        if (
            db.query(models.Favorite.id)
            .filter_by(user_id=demo.id, shop_id=shop.id)
            .first()
            is None
        ):
            db.add(models.Favorite(user_id=demo.id, shop_id=shop.id, created_at=now - timedelta(days=5)))
        c = _free_coupon(shop.id)
        if (
            c is not None
            and db.query(models.Favorite.id)
            .filter_by(user_id=demo.id, coupon_id=c.id)
            .first()
            is None
        ):
            db.add(models.Favorite(user_id=demo.id, coupon_id=c.id, created_at=now - timedelta(days=4)))

    # 2. Helper to create an idempotent paid package order + Payment + WalletItem
    def _ensure_package_order(
        client_ref: str,
        shop_en: str,
        title_part: str,
        method: str,
        days_ago: int,
        *,
        redeemed: bool = False,
        refunded: bool = False,
    ):
        existing = db.query(Order).filter_by(user_id=demo.id, client_ref=client_ref).first()
        if existing is not None:
            return existing
        shop = _shop(shop_en)
        if shop is None:
            return None
        pkg, pkg_coupon = _pkg_and_coupon(shop.id, title_part)
        if pkg is None or pkg_coupon is None:
            return None

        created = now - timedelta(days=days_ago, hours=2)
        price = Decimal(str(pkg.package_price))
        order = Order(
            user_id=demo.id,
            order_type="package",
            package_id=pkg.id,
            package_coupon_id=pkg_coupon.id,
            quantity=1,
            amount=price,
            paid_amount=price,
            payment_method=method,
            payment_status="paid",
            refund_status="refunded" if refunded else "none",
            settlement_status="void" if refunded else "pending",
            commission_amount=Decimal("0"),
            net_amount=Decimal("0") if refunded else price,
            client_ref=client_ref,
            created_at=created,
            paid_at=created + timedelta(minutes=1),
        )
        db.add(order)
        db.flush()

        db.add(Payment(
            order_id=order.id,
            gateway="stripe",
            gateway_ref=f"pi_test_{client_ref}",
            client_secret=f"pi_test_{client_ref}_secret",
            method=method,
            amount=price,
            currency="HKD",
            status="refunded" if refunded else "succeeded",
            created_at=created,
        ))
        wi = issue_wallet_item(db, demo.id, pkg_coupon.id, "purchase", order_id=order.id)
        wi.claimed_at = created + timedelta(minutes=1)

        if redeemed:
            scan_at = now - timedelta(days=max(1, days_ago - 1), hours=3)
            wi.status = 2
            wi.used_at = scan_at
            wi.reviewed = False
            db.add(models.Redemption(
                wallet_item_id=wi.id,
                coupon_id=pkg_coupon.id,
                shop_id=shop.id,
                scanned_by_vendor_id=vendor.id,
                scanned_at=scan_at,
                face_value=price,
            ))
        elif refunded:
            wi.status = 3
            db.add(Refund(
                order_id=order.id,
                user_id=demo.id,
                amount=price,
                reason="行程改期申請隨時退",
                status="refunded",
                gateway_ref=f"re_test_{client_ref}",
                created_at=created + timedelta(hours=5),
            ))
        db.flush()
        return order

    dim_sum_order = _ensure_package_order(
        "mvp_demo_cwb_dimsum", "Jade Garden Dim Sum CWB", "早午茶精選點心席", "fps", 1
    )
    _ensure_package_order(
        "mvp_demo_mk_coffee", "Slow Brew Mong Kok", "週末咖啡蛋糕雙人組", "card", 2
    )
    _ensure_package_order(
        "mvp_demo_wc_lunch_used", "Golden Phoenix Bing Sutt", "工作日招牌午市餐", "fps", 2,
        redeemed=True,
    )
    _ensure_package_order(
        "mvp_demo_central_refunded", "Central Bistro", "商務三道菜午市", "card", 6,
        refunded=True,
    )

    # 3. Claimed free coupons: 2 unused (status=1) ready to show QR or gift
    for s_en, days_ago in [("Sumibi Yakiniku Wan Chai", 1), ("Siam Aroma Causeway Bay", 2)]:
        shop = _shop(s_en)
        c = _free_coupon(shop.id) if shop else None
        if c is None:
            continue
        exists = db.query(models.WalletItem.id).filter_by(user_id=demo.id, coupon_id=c.id).first()
        if exists is None:
            wi = issue_wallet_item(db, demo.id, c.id, "claim")
            wi.claimed_at = now - timedelta(days=days_ago)

    # 4. 2 redeemed + reviewed free coupons (lights up "已使用" & "我的評價")
    reviewed_specs = [
        (
            "Harbour Hotpot TST", 4, 5, 5, 5,
            ["花膠濃雞湯", "核銷快手"],
            "花膠雞湯底好濃郁，手切肥牛新鮮，到店出示 Coupon GO! 二維碼兩秒核銷好方便！",
            "多謝你光臨尖沙咀店！下次約朋友打邊爐歡迎再嚟！",
            ["assets/images/mvp-offer-hotpot-buffet.jpg"],
        ),
        (
            "Heritage Roast Mong Kok", 7, 5, 4, 5,
            ["叉燒燶邊", "性價比高"],
            "旺角斬料減 $20 好抵，叉燒半肥瘦微焦香口，外賣返屋企仲熱辣辣。",
            "多謝支持老字號，日日新鮮出爐等你再嚟斬料！",
            ["assets/images/mvp-offer-barbecue-platter.jpg"],
        ),
    ]
    touched_shops = set()
    for s_en, days_ago, taste, ambience, service, tags, content, reply, imgs in reviewed_specs:
        shop = _shop(s_en)
        c = _free_coupon(shop.id) if shop else None
        if shop is None or c is None:
            continue
        exists = db.query(models.WalletItem.id).filter_by(user_id=demo.id, coupon_id=c.id).first()
        if exists is not None:
            continue
        scan_at = now - timedelta(days=days_ago, hours=2)
        wi = models.WalletItem(
            user_id=demo.id,
            coupon_id=c.id,
            source="claim",
            status=2,
            claimed_at=scan_at - timedelta(hours=3),
            used_at=scan_at,
            reviewed=True,
        )
        db.add(wi)
        db.flush()
        red = models.Redemption(
            wallet_item_id=wi.id,
            coupon_id=c.id,
            shop_id=shop.id,
            scanned_by_vendor_id=vendor.id,
            scanned_at=scan_at,
        )
        db.add(red)
        db.flush()
        overall = round((taste + ambience + service) / 3.0, 2)
        db.add(Review(
            user_id=demo.id,
            shop_id=shop.id,
            redemption_id=red.id,
            wallet_item_id=wi.id,
            taste=taste,
            ambience=ambience,
            service=service,
            overall=overall,
            content=content,
            images=json.dumps(imgs, ensure_ascii=False),
            tags=json.dumps(tags, ensure_ascii=False),
            status="visible",
            counts_toward_rating=True,
            reply_text=reply,
            replied_at=scan_at + timedelta(hours=4),
            replied_by=vendor.id,
            created_at=scan_at + timedelta(hours=1),
        ))
        touched_shops.add(shop.id)

    db.flush()
    for sid in touched_shops:
        recompute_rating(db, sid)

    # 5. 1 Q Point Mall redemption record (keeps 5,869 final spendable balance)
    voucher_item = db.query(MallItem).filter_by(title="精選餐飲 HK$50 禮券").first()
    if (
        voucher_item is not None
        and db.query(MallOrder.id).filter_by(user_id=demo.id, redemption_code="QP-HK8829A1").first() is None
    ):
        db.add(MallOrder(
            user_id=demo.id,
            item_id=voucher_item.id,
            points_spent=voucher_item.points_cost,
            status="redeemed",
            redemption_code="QP-HK8829A1",
            created_at=now - timedelta(days=3),
        ))
        tx_existing = db.query(models.PointTransaction.id).filter_by(
            user_id=demo.id, reason="mall_redeem", ref_id=voucher_item.id
        ).first()
        if tx_existing is None:
            for delta, reason, ref_id, d_ago in [
                (10, "claim", None, 7),
                (20, "redeem", None, 7),
                (15, "review", None, 6),
                (20, "redeem", None, 4),
                (15, "review", None, 4),
                (-voucher_item.points_cost, "mall_redeem", voucher_item.id, 3),
            ]:
                db.add(models.PointTransaction(
                    user_id=demo.id,
                    delta=delta,
                    reason=reason,
                    ref_id=ref_id,
                    created_at=now - timedelta(days=d_ago),
                ))
            db.flush()
            cur = points_balance(db, demo.id)
            if cur != 5869:
                add_points(db, demo.id, 5869 - cur, "welcome_bonus")

    # 6. Realistic HK notifications (2 unread + 2 read)
    cwb_shop = _shop("Jade Garden Dim Sum CWB")
    wc_shop = _shop("Golden Phoenix Bing Sutt")
    sakura_shop = _shop("Sakura Sushi")
    notif_specs = [
        (
            "套餐購買成功 · 待到店核銷",
            "你已成功購買《2 人早午茶精選點心席》（HK$218），到店出示 Q Wallet 二維碼即可核銷。",
            "order",
            cwb_shop.id if cwb_shop else None,
            False,
            1,
        ),
        (
            "印花卡進度提醒（3/5）",
            "《櫻花壽司印花卡》已集齊 3 枚印花，再集 2 枚即可免費換領 $50 優惠券！",
            "stamp",
            sakura_shop.id if sakura_shop else None,
            False,
            1,
        ),
        (
            "核銷完成 · 評價即賺積分",
            "你在《金鳳冰室・灣仔店》已完成核銷，撰寫真實食評即可獲得 Q Point 獎賞。",
            "review",
            wc_shop.id if wc_shop else None,
            True,
            2,
        ),
        (
            "歡迎使用 Coupon GO!",
            "已為你送上迎新 Q Point，立即前往 Q Point 商城換領珍珠奶茶、咖啡及品牌禮券。",
            "general",
            None,
            True,
            5,
        ),
    ]
    for title, body, ntype, target_shop_id, is_read, d_ago in notif_specs:
        if db.query(models.Notification.id).filter_by(user_id=demo.id, title=title).first() is None:
            db.add(models.Notification(
                user_id=demo.id,
                title=title,
                body=body,
                notification_type=ntype,
                target_shop_id=target_shop_id,
                is_read=is_read,
                created_at=now - timedelta(days=d_ago),
            ))

    db.flush()
    return dim_sum_order
