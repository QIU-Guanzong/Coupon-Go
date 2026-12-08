import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/customer.dart';
import 'package:coupon_go/screens/packages.dart';
import 'package:coupon_go/screens/points_mall.dart';
import 'package:coupon_go/screens/stamp_cards.dart';

class _FakeEngagementApi extends ApiClient {
  _FakeEngagementApi() : super();

  @override
  bool get isLoggedIn => true;

  @override
  Future<Map<String, dynamic>> home({double? lat, double? lng}) async => {
        'popular_coupons': [],
        'categories': [],
      };

  @override
  Future<List<dynamic>> packages({int? shopId}) async => [
        {
          'id': 101,
          'shop_id': 1,
          'shop_name': '櫻花壽司屋',
          'name': '雙人極上刺身套餐',
          'person_count': 2,
          'package_price': 260,
          'original_price': 420,
          'save_amount': 160,
          'save_percent': 38,
          'stock_left': 10,
          'sold_count': 42,
          'refund_policy': 'anytime',
          'usage_rules': {'need_booking': false},
          'items': [
            {'name': '三文魚腩刺身', 'qty': 1},
            {'name': '炙燒左口魚壽司', 'qty': 2},
          ],
        },
        {
          'id': 102,
          'shop_id': 2,
          'shop_name': '蜀香麻辣火鍋城',
          'name': '四人任食火鍋套餐',
          'person_count': 4,
          'package_price': 480,
          'original_price': 680,
          'save_amount': 200,
          'save_percent': 29,
          'stock_left': 8,
          'sold_count': 55,
          'refund_policy': 'non_refundable',
          'usage_rules': {'need_booking': true},
          'items': [
            {'name': '手切肥牛', 'qty': 2},
          ],
        },
      ];

  @override
  Future<Map<String, dynamic>> shopDetails(int id) async => {
        'shop': {
          'id': id,
          'shop_name': '櫻花壽司屋',
          'area_name': '灣仔',
          'category_name': '餐飲美食',
          'rating': 4.8,
          'review_count': 12,
        },
        'branches': [],
        'coupons': [],
        'packages': await packages(shopId: id),
        'stamp_card': {
          'campaign_id': 1,
          'shop_id': id,
          'shop_name': '櫻花壽司屋',
          'title': '堂食集印賞',
          'target_stamps': 5,
          'stamps_collected': 3,
          'reward_title': '\$50 優惠券',
          'status': 'in_progress',
        },
        'latest_reviews': [],
      };

  @override
  Future<List<dynamic>> bargainCampaigns() async => [];

  @override
  Future<Map<String, dynamic>> points() async => {'balance': 5869};

  @override
  Future<Map<String, dynamic>> pointsMall({
    String? category,
    String? q,
    String sort = 'recommended',
  }) async =>
      {
        'balance': 5869,
        'featured': [
          {
            'id': 1,
            'title': 'Apple AirPods 4',
            'title_en': 'Apple AirPods 4',
            'subtitle': '原廠行貨',
            'category': 'digital',
            'points_cost': 28000,
            'stock_left': 10,
            'badge': '精選',
            'image': 'assets/images/mvp-offer-amber-sunglasses.jpg',
          }
        ],
        'items': [
          {
            'id': 2,
            'title': '珍珠奶茶（大杯）',
            'title_en': 'Bubble Milk Tea',
            'subtitle': '門市換領',
            'category': 'food',
            'points_cost': 1200,
            'stock_left': 50,
            'badge': '熱門',
            'image': 'assets/images/mvp-offer-iced-lemon-tea.jpg',
          }
        ],
      };

  @override
  Future<Map<String, dynamic>> stampCards() async => {
        'in_progress': [
          {
            'id': 1,
            'campaign_id': 1,
            'shop_id': 1,
            'shop_name': '櫻花壽司屋',
            'shop_image': 'assets/images/mvp-shop-sushi-bar.jpg',
            'cover_image': 'assets/images/mvp-offer-nigiri-selection.jpg',
            'title': '櫻花壽司印花卡',
            'rule_text': '消費滿 \$100 可獲 1 個印花',
            'target_stamps': 5,
            'stamps_collected': 3,
            'reward_title': '\$50 優惠券',
            'status': 'in_progress',
            'days_left': 12,
            'valid_to': '2026-12-31T00:00:00',
          }
        ],
        'completed': [],
      };
}

const longRewardTitle = '限量版咖啡禮盒與手工陶瓷濾杯套裝，可於指定分店換領';

class _LongReward extends _FakeEngagementApi {
  @override
  Future<Map<String, dynamic>> pointsMall(
      {String? category, String? q, String sort = 'recommended'}) async {
    final data = await super.pointsMall();
    (data['items'] as List).first['title'] = longRewardTitle;
    return data;
  }
}

class _ShortOne extends _FakeEngagementApi {
  @override
  Future<Map<String, dynamic>> pointsMall(
          {String? category, String? q, String sort = 'recommended'}) async =>
      {...await super.pointsMall(), 'balance': 1199};
}

class _Orders extends _FakeEngagementApi {
  @override
  Future<Map<String, dynamic>> redeemMallItem(int itemId) async =>
      {'order': {'id': 51, 'item_id': itemId, 'redemption_code': 'QP-0051'}, 'balance': 4669};
  @override
  Future<Map<String, dynamic>> mallOrders() async => {'orders': [
    for (final id in [52, 51]) {'id': id, 'title': '奶茶 $id', 'redemption_code': 'QP-00$id', 'points_spent': 1200},
  ]};
}

class _ClaimedCard extends _FakeEngagementApi {
  @override
  Future<Map<String, dynamic>> stampCards() async => {
    'in_progress': [], 'completed': [],
    'claimed': [{'campaign_id': 11, 'status': 'claimed', 'title': '迎新禮',
                 'target_stamps': 2, 'stamps_collected': 2, 'reward_title': '咖啡'}],
  };
}

class _DeniedLocation extends GeolocatorPlatform {
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.denied;
}

void main() {
  setUp(() {
    final original = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = _DeniedLocation();
    addTearDown(() => GeolocatorPlatform.instance = original);
  });
  testWidgets('320px 與兩倍字級時長標題使用單列並可打開', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!),
        home: PointsMallScreen(api: _LongReward())));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text(longRewardTitle).hitTestable(),
        find.byType(CustomScrollView), const Offset(0, -220));
    await tester.pumpAndSettle();
    final grid = tester.widget<SliverGrid>(find.descendant(
        of: find.byKey(const ValueKey('mall-results')),
        matching: find.byType(SliverGrid)));
    expect(
        (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        1);
    await tester.tap(find.text(longRewardTitle));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('立即兌換'));
    await tester.pumpAndSettle();
    expect(find.text('立即兌換').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mall detail disables redemption when short one point',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(home: PointsMallScreen(api: _ShortOne())));
    await tester.pumpAndSettle();
    final item = find.text('珍珠奶茶（大杯）');
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '尚差 1 分')).onPressed, isNull);
  });
  testWidgets('success receipt keeps the code and opens the exact order', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(home: PointsMallScreen(api: _Orders())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('珍珠奶茶（大杯）'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, '立即兌換'));
    await tester.pumpAndSettle();
    expect(find.text('複製兌換碼'), findsOneWidget);
    expect(find.textContaining('QP-0051'), findsOneWidget);
    await tester.tap(find.text('查看這筆兌換'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mall-order-51')), findsOneWidget);
    expect(find.byKey(const ValueKey('mall-order-52')), findsNothing);
  });

  testWidgets('claimed stamp rewards do not prompt another claim', (tester) async {
    await tester.pumpWidget(MaterialApp(home: StampCardsScreen(api: _ClaimedCard())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('換領記錄'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('stamp-next-action-11')), findsOneWidget);
    expect(find.text('已換領'), findsOneWidget);
    expect(find.text('可換領'), findsNothing);
  });
  testWidgets('Home shows Q Point Mall & Stamps without merchant join/location',
      (tester) async {
    final api = _FakeEngagementApi();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh', 'Hant'),
      home: Scaffold(
        body: HomeScreen(
          api: api,
          onOpenCoupon: (_) {},
          onOpenShop: (_) {},
          onOpenSearch: () {},
          onOpenLimited: () {},
          onNotifications: () {},
        ),
      ),
    ));
    await tester.idle();
    await tester.pump();
    await tester.idle();
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));

    expect(find.text('Q Point'), findsOneWidget);
    expect(find.text('5,869'), findsOneWidget);
    expect(find.text('印花卡'), findsOneWidget);
    expect(find.text('Q Point 商城'), findsOneWidget);
    expect(find.text('商戶加盟'), findsNothing);
    expect(find.text('定位'), findsNothing);
  });

  testWidgets('PointsMallScreen renders balance, featured banner & items',
      (tester) async {
    final api = _FakeEngagementApi();
    await tester.pumpWidget(MaterialApp(home: PointsMallScreen(api: api)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 5));

    expect(find.text('Q Point 商城'), findsOneWidget);
    expect(find.text('5,869'), findsOneWidget);
    expect(find.byKey(const ValueKey('mall-unlock-meter')), findsOneWidget);
    expect(find.text('珍珠奶茶（大杯）'), findsOneWidget);
    expect(find.text('1,200'), findsOneWidget);
  });

  testWidgets('StampCardsScreen renders active stamp card progress',
      (tester) async {
    final api = _FakeEngagementApi();
    await tester.pumpWidget(MaterialApp(home: StampCardsScreen(api: api)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 5));

    expect(find.text('印花卡'), findsOneWidget);
    expect(find.text('進行中 (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('stamp-next-action-1')), findsOneWidget);
    expect(find.text('櫻花壽司屋'), findsOneWidget);
    expect(find.text('\$50 優惠券'), findsOneWidget);
  });

  testWidgets('PackageListScreen side-by-side compare PK highlights lowest per-person',
      (tester) async {
    final api = _FakeEngagementApi();
    await tester.pumpWidget(MaterialApp(
      home: PackageListScreen(api: api, initialCompareMode: true),
    ));
    await tester.pumpAndSettle();

    expect(find.text('開始比價 PK'), findsOneWidget);
    await tester.tap(find.text('開始比價 PK'));
    await tester.pumpAndSettle();

    expect(find.text('套餐並排比價 PK'), findsOneWidget);
    expect(find.text('最低人均'), findsOneWidget);
    expect(find.text('HK\$120 / 位'), findsOneWidget);
    expect(find.text('HK\$130 / 位'), findsOneWidget);
    expect(find.byKey(const ValueKey('package-pk-allin-bar')), findsOneWidget);
    expect(find.text('計及已知收費的人均金額'), findsOneWidget);
    expect(find.byKey(const ValueKey('package-pk-whatsapp-poll')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('package-pk-toggle-tea')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(PackageCompareSheet),
        matching: find.textContaining('附加費待確認')), findsNWidgets(2));
  });

  testWidgets('ShopDetailScreen renders unified stamp card banner and inline packages',
      (tester) async {
    final api = _FakeEngagementApi();
    await tester.pumpWidget(MaterialApp(
      home: ShopDetailScreen(
        api: api,
        shop: Shop.fromJson({'id': 1, 'shop_name': '櫻花壽司屋'}),
        onOpenCoupon: (_) {},
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('堂食集印賞'), findsOneWidget);
    expect(find.text('去集印'), findsOneWidget);
    expect(find.text('本店堂食套餐'), findsOneWidget);
    expect(find.text('雙人極上刺身套餐'), findsOneWidget);
  });
}
