import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/language.dart';
import 'package:coupon_go/main.dart';
import 'package:coupon_go/screens/account.dart';
import 'package:coupon_go/screens/customer.dart';
import 'package:coupon_go/screens/packages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GuestApi extends ApiClient {
  final calls = <String>[];
  bool fail = false;
  @override
  Future<Map<String, dynamic>> get(String path,
      {Map<String, String>? query}) async {
    calls.add(path);
    if (fail) throw ApiException(503, 'Offline');
    return switch (path) {
      '/get-nearest-branchs' => {
          'branches': [
            {
              'branch_id': 7,
              'branch_name': 'Central',
              'address': 'First Street'
            },
            {'branch_id': 8, 'branch_name': 'Kowloon'},
          ]
        },
      '/branch-details' when query?['branch_id'] == '7' => {
          'address': 'First Street',
          'phone': '1234',
          'coupons': [
            {
              'id': 9,
              'coupon_name': 'Central tea',
              'coupon_type': 'Gift',
              'gift': '紅茶',
            },
          ],
        },
      '/branch-details' when query?['branch_id'] == '8' => {'coupons': []},
      '/branch-details' => throw StateError('Unexpected branch: $query'),
      '/get-classification-coupons' || '/get-limited-time-coupons' => {
          'coupons': []
        },
      '/bargain-campaigns' => {'campaigns': []},
      '/new-filter-details' => {
          'categories': [
            {'id': 4, 'name': 'Coffee'}
          ]
        },
      _ => {},
    };
  }

  @override
  Future<List<dynamic>> packages({int? shopId}) async => [];
  @override
  Future<List<dynamic>> suggestions(String keyword) async => [
        {'id': 3, 'kind': 'branch', 'title': 'Three shops', 'has_branch': 1},
      ];
}

class _UseCouponApi extends GuestApi {
  final shown = <int>[];

  @override
  bool get isLoggedIn => true;

  @override
  Future<Map<String, dynamic>> wallet({int? status, int page = 1}) async {
    expect(status, 1);
    return {
      'items': [
        {'id': 11, 'status': 1, 'coupon_name': '已領茶飲券', 'source': 'claim'},
        {'id': 22, 'status': 1, 'coupon_name': '已購雙人券', 'source': 'purchase', 'is_package': true},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> generateQr(int walletItemId) async {
    shown.add(walletItemId);
    return {'qr_payload': 'coupon-qr', 'code': '123456', 'expires_in_seconds': 60};
  }
}

class _DeniedLocation extends GeolocatorPlatform {
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.denied;
}

void main() {
  setUp(() {
    final original = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = _DeniedLocation();
    addTearDown(() => GeolocatorPlatform.instance = original);
  });

  for (final (title, id) in [('已領茶飲券', 11), ('已購雙人券', 22)]) {
    testWidgets('Use tab and Show open the code for $title in two taps', (tester) async {
      SharedPreferences.setMockInitialValues({'home_qbot_hint_seen_v1': true});
      final api = _UseCouponApi();
      await tester.pumpWidget(MaterialApp(home: HomeShell(
        api: api,
        authed: true,
        vendorMode: false,
        onAuthed: () {},
        onLogout: () {},
        onToggleMode: () {},
      )));
      await tester.pumpAndSettle();
      expect(find.text('發現'), findsOneWidget);
      await tester.tap(find.text('用券'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.widgetWithText(ListTile, title),
        matching: find.text('出示'),
      ));
      await tester.pumpAndSettle();
      expect(api.shown, [id]);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('123456'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('guests can browse collection and wallet without private requests',
      (tester) async {
    final api = GuestApi();
    await tester.pumpWidget(LanguageScope(
        language: AppLanguage(),
        child: MaterialApp(
          home: HomeShell(
            api: api,
            authed: false,
            vendorMode: false,
            onAuthed: () {},
            onLogout: () {},
            onToggleMode: () {}),
          onGenerateRoute: (settings) => MaterialPageRoute(builder: (_) {
            switch (settings.name) {
              case '/notifications': return NotificationsScreen(api: api, guest: true);
              case '/orders': return OrdersScreen(api: api, guest: true);
              case '/settings': return SettingsScreen(api: api, onLogout: () {});
              default: return const SizedBox();
            }
          }),
        )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar)).items.length, 5);
    expect(find.text('以下商戶及優惠為範例資料，僅供瀏覽。'),
        findsNothing);

    await tester.tap(find.text('用券'));
    await tester.pumpAndSettle();
    expect(find.text('登入後可出示你的優惠券。'), findsOneWidget);
    expect(find.text('登入'), findsOneWidget);

    await tester.tap(find.text('收藏'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('登入後可查看收藏的優惠券。'), findsOneWidget);
    expect(find.text('登入後可查看收藏的商店。'), findsOneWidget);
    expect(tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar)).currentIndex, 1);

    await tester.tap(find.descendant(of: find.byType(BottomNavigationBar), matching: find.text('我的')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('未登入'), findsOneWidget);
    expect(tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar)).currentIndex, 4);
    expect(find.text('登入'), findsWidgets);
    expect(find.text('待使用'), findsOneWidget);
    expect(api.calls, isNot(contains('/favorite-coupon-list')));
    expect(api.calls, isNot(contains('/get-favorite-coupons-list')));
    expect(api.calls, isNot(contains('/wallet/revision')));

    await tester.tap(find.text('主頁'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('通知'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('登入後可查看你的通知。'), findsOneWidget);
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('我的訂單'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('登入後可查看你的訂單。'), findsOneWidget);
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('設置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('語言'), findsOneWidget);
    expect(api.calls, isNot(contains('/notifications')));
    expect(api.calls, isNot(contains('/orders')));
  });

  testWidgets('filters recover and cancellation keeps the applied query',
      (tester) async {
    final api = GuestApi()..fail = true;
    await tester.pumpWidget(MaterialApp(
        home: DiscoveryScreen(
            api: api, onOpenCoupon: (_) {}, onOpenSearch: () {})));
    await tester.pumpAndSettle();
    api.fail = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.text('找不到優惠券！'), findsOneWidget);
    final viewToggle = find.byKey(const ValueKey('discovery-view-toggle'));
    expect(viewToggle, findsOneWidget);
    expect(find.text('單列食誌'), findsOneWidget);
    await tester.tap(viewToggle);
    await tester.pumpAndSettle();
    expect(find.text('雙列票格'), findsOneWidget);
    await tester.tap(find.text('分類'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coffee'));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分類'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Coffee'))
            .selected,
        isFalse);
  });

  testWidgets('branch suggestion opens the selected branch and its coupon',
      (tester) async {
    final api = GuestApi();
    final opened = <int>[];
    await tester.pumpWidget(MaterialApp(
        home: SearchScreen(
            api: api,
            onOpenShop: (_) => fail('shop route'),
            onOpenCoupon: (coupon) => opened.add(coupon.id))));
    await tester.enterText(find.byType(TextField), 'shops');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Three shops'));
    await tester.pumpAndSettle();
    expect(find.text('shops'), findsOneWidget);
    await tester.tap(find.text('Central'));
    await tester.pumpAndSettle();
    expect(find.text('1234'), findsOneWidget);
    expect(find.text('此分店優惠券'), findsOneWidget);
    expect(find.text('商戶詳情及優惠'), findsOneWidget);
    await tester.tap(find.text('Central tea'));
    expect(opened, [9]);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kowloon'));
    await tester.pumpAndSettle();
    expect(find.text('此分店暫時沒有可用優惠。'), findsOneWidget);
    expect(find.text('Central tea'), findsNothing);
  });

  testWidgets('language draft commits on submit and survives relaunch',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final language = AppLanguage();
    await tester.pumpWidget(LanguageScope(
        language: language,
        child: MaterialApp(
            home: SettingsScreen(api: GuestApi(), onLogout: () {}))));
    await tester.tap(find.text('語言'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(language.english, isFalse);
    await tester.tap(find.text('提交'));
    await tester.pumpAndSettle();
    expect(find.text('Languages'), findsOneWidget);
    final next = AppLanguage();
    await next.load();
    expect(next.english, isTrue);
  });
}
