import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/screens/customer.dart';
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
  Future<List<dynamic>> packages({int? shopId}) async => [];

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
    expect(find.text('櫻花壽司屋'), findsOneWidget);
    expect(find.text('\$50 優惠券'), findsOneWidget);
  });
}
