"""Authentic Hong Kong district showcase dataset (Wan Chai, Causeway Bay,
Tsim Sha Tsui, Mong Kok, Central, Jordan) for internal & public showcase
environments.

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
             "免收茶芥及花生前菜費", "啤酒汽水及酒水單點"),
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
             "包免費卸除舊 Soft Gel、7 日免費修補保養、絕不硬銷套票", "複雜立體雕花、貼鑽及延長甲另議"),
        ],
        ("手腳 Gel 甲同行 85 折", "Discount", None, 85, 250, "assets/images/mvp-offer-manicure.jpg"),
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
