import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/language.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/customer.dart';
import 'package:coupon_go/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoLocation extends GeolocatorPlatform {
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.denied;
}

class _PulseHomeApi extends ApiClient {
  @override
  bool get isLoggedIn => false;

  @override
  Future<Map<String, dynamic>> home({double? lat, double? lng}) async => {
        'categories': [
          {'id': 1, 'name': '港式茶記', 'name_en': 'Cha Chaan Teng'},
        ],
        'popular_coupons': [
          {
            'id': 101,
            'coupon_name': '午市免加一燒味飯券',
            'shop_name': '銅鑼灣燒味冰室',
            'area_name': '銅鑼灣',
            'remaining': 8,
            'total': 20,
            'refund_policy': 'anytime',
            'offer_decision': {
              'today': true,
              'available_now': true,
              'walk_in': true,
              'no_service': true,
            },
          },
        ],
      };

  @override
  Future<List<dynamic>> packages({int? shopId}) async => [
        {
          'id': 201,
          'name': '雙人點心精選餐',
          'shop_name': '翠苑茶樓',
          'package_price': 168,
          'original_price': 238,
          'stock_left': 6,
          'refund_policy': 'anytime',
          'offer_decision': {
            'today': true,
            'available_now': true,
            'walk_in': true,
            'no_service': false,
          },
        },
      ];

  @override
  Future<List<dynamic>> bargainCampaigns() async => const [];
}

void main() {
  test('buildHkDiningPulseSpec maps all 5 HK meal waves and scopes MTR/region prompts', () {
    final coupon = Coupon.fromJson({
      'id': 1,
      'coupon_name': 'Test Coupon',
      'remaining': 5,
      'total': 10,
      'refund_policy': 'anytime',
      'offer_decision': {
        'today': true,
        'available_now': true,
        'walk_in': true,
        'no_service': true,
      },
    });
    final pkg = Package.fromJson({
      'id': 2,
      'name': 'Test Package',
      'package_price': 128,
      'original_price': 188,
      'stock_left': 4,
      'refund_policy': 'non_refundable',
      'offer_decision': {
        'today': true,
        'available_now': true,
        'walk_in': false,
        'no_service': false,
      },
    });

    // 08:30 HKT = 00:30 UTC -> morning
    final morning = buildHkDiningPulseSpec(
      nowUtc: DateTime.utc(2028, 1, 5, 0, 30),
      coupons: [coupon],
      packages: [pkg],
      english: false,
    );
    expect(morning.waveId, 'morning');
    expect(morning.sealLabel, '早茶點心');
    expect(morning.liveNowCount, 2);
    expect(morning.assuredCount, 1);
    expect(morning.qbotPrompt, '推薦現在即食早茶點心優惠');

    // 15:15 HKT = 07:15 UTC -> 3:15 tea break scoped to Causeway Bay
    final tea = buildHkDiningPulseSpec(
      nowUtc: DateTime.utc(2028, 1, 5, 7, 15),
      coupons: [coupon],
      packages: [pkg],
      station: '銅鑼灣',
      english: false,
    );
    expect(tea.waveId, 'tea');
    expect(tea.sealLabel, '三點三下午茶');
    expect(tea.qbotPrompt, '推薦銅鑼灣下午茶精選優惠');

    // 19:00 HKT = 11:00 UTC -> dinner English scoped to Kowloon
    final dinnerEn = buildHkDiningPulseSpec(
      nowUtc: DateTime.utc(2028, 1, 5, 11, 0),
      coupons: [coupon],
      packages: [pkg],
      area: '九龍',
      english: true,
    );
    expect(dinnerEn.waveId, 'dinner');
    expect(dinnerEn.sealLabel, 'Dinner Tonight');
    expect(dinnerEn.qbotPrompt, 'Best walk-in dinner sets for 2 in Kowloon');

    // 22:30 HKT = 14:30 UTC -> supper
    final supper = buildHkDiningPulseSpec(
      nowUtc: DateTime.utc(2028, 1, 5, 14, 30),
      coupons: const [],
      packages: const [],
      english: false,
    );
    expect(supper.waveId, 'supper');
    expect(supper.sealLabel, '宵夜糖水');
  });

  test('2028 HK public holidays and >2028 graceful weekday fallback work', () {
    // 2028-01-26 is Lunar New Year's Day (Wed) -> holiday: false offer unavailable
    final holidayCoupon = Coupon.fromJson({
      'id': 9,
      'coupon_name': '平日午市券',
      'remaining': 5,
      'total': 10,
      'usage_rules': {'holiday': false},
      'valid_from': '2027-01-01T00:00:00Z',
      'valid_to': '2030-12-31T00:00:00Z',
    });
    expect(
      isCouponAvailableNowHk(holidayCoupon, DateTime.utc(2028, 1, 26, 4, 0)),
      isFalse,
    );
    // 2029-03-07 is an unmapped future Wednesday -> falls back gracefully to available!
    expect(
      isCouponAvailableNowHk(holidayCoupon, DateTime.utc(2029, 3, 7, 4, 0)),
      isTrue,
    );
  });

  testWidgets('HomeHkLivePulseBar renders at 320px/200% zoom, toggles live filter & routes to QBot',
      (tester) async {
    final prevGeo = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = _NoLocation();
    addTearDown(() => GeolocatorPlatform.instance = prevGeo);
    SharedPreferences.setMockInitialValues({'home_qbot_hint_seen_v1': true});

    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? qbotArgs;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
        child: LanguageScope(
          language: AppLanguage(),
          child: MaterialApp(
            theme: CgTheme.light(),
            onGenerateRoute: (settings) {
              if (settings.name == '/qbot') {
                qbotArgs = settings.arguments as Map<String, dynamic>?;
                return MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('QBot Target')),
                );
              }
              return null;
            },
            home: Scaffold(
              body: HomeScreen(
                api: _PulseHomeApi(),
                onOpenCoupon: (_) {},
                onOpenShop: (_) {},
                onOpenSearch: () {},
                onOpenLimited: () {},
                onNotifications: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.byKey(const ValueKey('home-hk-live-pulse')), findsOneWidget);
    expect(tester.takeException(), isNull);

    final toggle = find.byKey(const ValueKey('home-hk-pulse-now-toggle'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('即食中 ✓'), findsOneWidget);

    final askBtn = find.byKey(const ValueKey('home-hk-pulse-ask-qbot'));
    await tester.ensureVisible(askBtn);
    await tester.tap(askBtn);
    await tester.pumpAndSettle();
    expect(find.text('QBot Target'), findsOneWidget);
    expect(qbotArgs?['local'], isTrue);
    expect((qbotArgs?['prompt'] as String?)?.isNotEmpty, isTrue);
  });
}
