import 'dart:async';
import 'dart:convert';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/main.dart' show SplashScreen;
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/account.dart' show CouponGoAboutScreen;
import 'package:coupon_go/screens/admin_v2.dart' show OnboardingReviewScreen;
import 'package:coupon_go/screens/customer.dart' show HomeScreen;
import 'package:coupon_go/screens/nearby.dart' show NearbyScreen;
import 'package:coupon_go/widgets/shop_discovery_card.dart' show ShopDiscoveryCard;
import 'package:coupon_go/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _OnboardingPrecheckApi extends ApiClient {
  @override
  Future<Map<String, dynamic>> adminApplications({String? status, int page = 1}) async {
    return {
      'applications': [
        {
          'id': 101,
          'applicant_email': 'mk@cafe.hk',
          'shop_name': '旺角金華冰廳',
          'contact_name': '陳店長',
          'phone': '+852 61234567',
          'address': '九龍旺角弼街47號地下',
          'business_license': '12345678',
          'industry_license': 'FEHD-9981',
          'status': 'pending',
          'contract_signed': true,
          'connect_payouts_enabled': true,
          'shop_photos': <String>[],
          'ai_precheck': {
            'readiness_score': 100,
            'ready_to_approve': true,
            'br_format_valid': true,
            'hk_phone_valid': true,
            'detected_district': '旺角',
            'docs_uploaded_count': 4,
            'blockers': <String>[],
          },
        },
        {
          'id': 102,
          'applicant_email': 'ssp@noodle.hk',
          'shop_name': '深水埗合益竹昇麵',
          'contact_name': '李生',
          'phone': '+852 92345678',
          'address': '深水埗桂林街12號',
          'business_license': 'BR-PENDING',
          'industry_license': '',
          'status': 'pending',
          'contract_signed': false,
          'connect_payouts_enabled': false,
          'shop_photos': <String>[],
          'ai_precheck': {
            'readiness_score': 55,
            'ready_to_approve': false,
            'br_format_valid': false,
            'hk_phone_valid': true,
            'detected_district': '深水埗',
            'docs_uploaded_count': 2,
            'blockers': <String>['尚未簽署最新電子入駐協議', 'Stripe Connect 收款帳戶尚未就緒'],
          },
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> adminApplication(int id) async {
    final all = (await adminApplications())['applications'] as List<dynamic>;
    return Map<String, dynamic>.from(
      all.firstWhere((e) => (e as Map)['id'] == id) as Map,
    );
  }
}

class _NearbyShowcaseApi extends ApiClient {
  final queriedCoords = <(double, double)>[];

  @override
  Future<Map<String, dynamic>> nearbyShops({
    required double lat,
    required double lng,
    double radiusKm = 10,
    String sort = 'distance',
    bool byBranch = false,
  }) async {
    queriedCoords.add((lat, lng));
    return {
      'shops': [
        {
          'shop_id': 77,
          'shop_name': '深水埗維記咖啡粉麵',
          'address': '深水埗福榮街62號及66號地下',
          'distance_km': 0.3,
        },
      ],
    };
  }
}

void main() {
  test('ApiClient coalesces concurrent identical GET requests and isolates mutable maps', () async {
    var calls = 0;
    final gate = Completer<http.Response>();
    final mock = MockClient((req) {
      calls++;
      if (calls == 1) return gate.future;
      return Future.value(
        http.Response.bytes(
          utf8.encode(jsonEncode({'ok': true, 'seq': calls})),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
    });
    final api = ApiClient(baseUrl: 'http://example.test', httpClient: mock);
    addTearDown(api.dispose);

    final f1 = api.get('/home', query: {'lat': '22.3'});
    final f2 = api.get('/home', query: {'lat': '22.3'});
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);

    gate.complete(
      http.Response.bytes(
        utf8.encode(jsonEncode({'ok': true, 'seq': 1, 'items': ['a']})),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      ),
    );
    final res1 = await f1;
    final res2 = await f2;
    expect(calls, 1);
    expect(res1['seq'], 1);
    expect(res2['seq'], 1);

    // Mutating res1 must never corrupt res2.
    (res1['items'] as List).add('mutated');
    expect(res2['items'], ['a']);

    // Subsequent GET after completion performs a fresh network round-trip.
    final res3 = await api.get('/home', query: {'lat': '22.3'});
    expect(calls, 2);
    expect(res3['seq'], 2);
  });

  testWidgets('CgBrandWordmark, SplashScreen (pre-MaterialApp) and CouponGoAboutScreen render cleanly', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: SplashScreen(),
      ),
    );
    expect(find.byType(CgBrandWordmark), findsOneWidget);
    expect(find.text('HK'), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              CgBrandWordmark(tone: CgBrandTone.onCrimson),
              CgBrandWordmark(tone: CgBrandTone.onMerchantGold),
              CgBrandWordmark(tone: CgBrandTone.onSurface),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(CgBrandSeal), findsNWidgets(3));

    await tester.pumpWidget(const MaterialApp(home: CouponGoAboutScreen()));
    expect(find.byKey(const ValueKey('about-brand-hero')), findsOneWidget);
    expect(find.text('開源授權'), findsOneWidget);
  });

  testWidgets('OnboardingReviewScreen displays AI precheck pills, ready-only filter and drawer checklist', (tester) async {
    final api = _OnboardingPrecheckApi();
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(home: OnboardingReviewScreen(api: api)),
    );
    await tester.pumpAndSettle();

    expect(find.text('旺角金華冰廳'), findsOneWidget);
    expect(find.text('深水埗合益竹昇麵'), findsOneWidget);
    expect(find.text('100分 · 可即批'), findsOneWidget);
    expect(find.text('55分 · 待補件'), findsOneWidget);
    expect(find.text('旺角'), findsOneWidget);
    expect(find.text('深水埗'), findsOneWidget);

    // Filter to ready-to-approve applications only
    await tester.tap(find.byKey(const ValueKey('admin-onboarding-ready-only')));
    await tester.pumpAndSettle();
    expect(find.text('旺角金華冰廳'), findsOneWidget);
    expect(find.text('深水埗合益竹昇麵'), findsNothing);

    // Unfilter and inspect blocked application's AI precheck drawer card
    await tester.tap(find.byKey(const ValueKey('admin-onboarding-ready-only')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('深水埗合益竹昇麵'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深水埗合益竹昇麵'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-onboarding-precheck-card')), findsOneWidget);
    expect(find.textContaining('AI 入駐預審 55/100 分'), findsOneWidget);
    expect(find.textContaining('尚未簽署最新電子入駐協議'), findsOneWidget);
  });

  testWidgets('NearbyScreen exposes expanded 14-MTR showcase hubs and ShopDiscoveryCard 1-tap address copy', (tester) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>;
        copiedText = args['text'] as String?;
      }
      return null;
    });
    const geolocatorChannel = MethodChannel('flutter.baseflow.com/geolocator');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(geolocatorChannel, (call) async {
      if (call.method == 'isLocationServiceEnabled') return false;
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(geolocatorChannel, null);
    });

    final api = _NearbyShowcaseApi();
    addTearDown(api.dispose);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: NearbyScreen(api: api)));
    await tester.pumpAndSettle();

    // Scroll horizontal MTR station chip bar so index-7 '深水埗' is fully onscreen
    final chipBarScrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
    );
    await tester.scrollUntilVisible(
      find.text('深水埗'),
      160,
      scrollable: chipBarScrollable.first,
    );
    await tester.pumpAndSettle();
    expect(find.text('深水埗'), findsOneWidget);
    await tester.tap(find.text('深水埗'));
    await tester.pumpAndSettle();
    expect(api.queriedCoords.last.$1, closeTo(22.3307, 0.001));

    // 1-tap HK street address copy works directly on ShopDiscoveryCard
    final shop = Shop.fromJson({
      'shop_id': 88,
      'shop_name': '大圍金城小廚',
      'address': '沙田大圍積福街92號地下',
      'distance_km': 0.25,
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShopDiscoveryCard(
            shop: shop,
            apiBaseUrl: 'http://example.test',
            onOpen: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('copy-shop-address-88')));
    await tester.pump();
    expect(copiedText, '沙田大圍積福街92號地下');
  });

  test('ApiClient negotiates If-None-Match 304 Not Modified and flushes ETag cache on mutations', () async {
    final seenInm = <String?>[];
    var rev = 1;
    final mockHttp = MockClient((req) async {
      if (req.method == 'POST') {
        rev = 2;
        return http.Response(jsonEncode({'ok': true}), 200);
      }
      final inm = req.headers['If-None-Match'] ?? req.headers['if-none-match'];
      seenInm.add(inm);
      final currentTag = 'W/"home-v$rev"';
      if (inm == currentTag) {
        return http.Response('', 304, headers: {'etag': currentTag});
      }
      return http.Response(
        jsonEncode({'version': rev, 'banners': <dynamic>[]}),
        200,
        headers: {'content-type': 'application/json', 'etag': currentTag},
      );
    });

    final api = ApiClient(baseUrl: 'http://example.test', httpClient: mockHttp);
    addTearDown(api.dispose);

    final first = await api.get('/home');
    expect(first['version'], 1);
    expect(seenInm.last, isNull);

    // Mutate caller map to verify 304 returns a clean independent JSON decode
    first['version'] = 999;
    final second = await api.get('/home');
    expect(seenInm.last, 'W/"home-v1"');
    expect(second['version'], 1);

    // Any write flushes the ETag cache immediately
    await api.post('/notifications/read-all');
    final third = await api.get('/home');
    expect(seenInm.last, isNull);
    expect(third['version'], 2);
  });

  testWidgets('HomeScreen progressively paginates large package catalogs with 1-tap expand bar', (tester) async {
    final manyPackages = List.generate(
      14,
      (i) => {
        'id': 100 + i,
        'name': 'HK Set Meal #${i + 1}',
        'shop_name': 'HK Bistro',
        'package_price': 188,
        'original_price': 288,
        'person_count': 2,
        'stock_left': 10,
      },
    );
    final mockHttp = MockClient((req) async {
      final path = req.url.path;
      if (path.endsWith('/home')) {
        return http.Response(
          jsonEncode({'categories': <dynamic>[], 'popular_coupons': <dynamic>[]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/packages')) {
        return http.Response(
          jsonEncode({'packages': manyPackages}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/bargain-campaigns')) {
        return http.Response(
          jsonEncode({'campaigns': <dynamic>[]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 200, headers: {'content-type': 'application/json'});
    });
    final api = ApiClient(baseUrl: 'http://example.test', httpClient: mockHttp);
    addTearDown(api.dispose);
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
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
      ),
    );
    await tester.pumpAndSettle();

    // Initially caps at 8 packages to avoid mounting all 70 cards at once
    expect(find.text('HK Set Meal #1'), findsOneWidget);
    expect(find.text('HK Set Meal #8'), findsOneWidget);
    expect(find.text('HK Set Meal #14'), findsNothing);
    expect(find.byKey(const ValueKey('home-packages-expand-bar')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('home-packages-show-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-packages-show-more')));
    await tester.pumpAndSettle();

    expect(find.text('HK Set Meal #14'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-packages-expand-bar')), findsNothing);
  });
}
