import 'dart:async';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/screens/nearby.dart';
import 'package:coupon_go/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _NearbyApi extends ApiClient {
  final requests = <Completer<Map<String, dynamic>>>[];

  @override
  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) async {
    return switch (path) {
      '/get-nearest-branchs' when query?['shop_id'] == '1' => {
        'branches': [
          {'branch_id': 5, 'branch_name': '中環店', 'address': '皇后大道中'},
        ],
      },
      '/branch-details' when query?['branch_id'] == '5' => {
        'coupons': [
          {'coupon_id': 6, 'coupon_name': '中環店茶飲券'},
        ],
      },
      _ => throw StateError('Unexpected request: $path $query'),
    };
  }

  @override
  Future<Map<String, dynamic>> nearbyShops({
    required double lat,
    required double lng,
    double radiusKm = 10,
    String sort = 'distance',
    bool byBranch = false,
  }) {
    expect(byBranch, isTrue);
    final request = Completer<Map<String, dynamic>>();
    requests.add(request);
    return request.future;
  }
}

Map<String, dynamic> _shops(String name) => {
      'shops': [
        {'shop_id': 1, 'shop_name': name, 'distance_km': 0.5},
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const locationChannel = MethodChannel('flutter.baseflow.com/geolocator');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locationChannel, (call) async {
      if (call.method == 'checkPermission') return 2; // already granted
      throw PlatformException(code: 'unexpected_location_call');
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locationChannel, null);
  });

  Future<_NearbyApi> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _NearbyApi();
    await tester.pumpWidget(MaterialApp(home: NearbyScreen(api: api)));
    await tester.pump();
    expect(api.requests, hasLength(1));
    return api;
  }

  testWidgets('late area result cannot replace the latest area',
      (tester) async {
    final api = await open(tester);
    await tester.tap(find.text('旺角'));
    await tester.pump();
    expect(api.requests, hasLength(2));
    api.requests[1].complete(_shops('旺角商戶'));
    await tester.pump();
    expect(find.text('旺角商戶'), findsOneWidget);

    api.requests[0].complete(_shops('中環商戶'));
    await tester.pump();
    expect(find.text('旺角商戶'), findsOneWidget);
    expect(find.text('中環商戶'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('old request completion does not end newer loading',
      (tester) async {
    final api = await open(tester);
    await tester.tap(find.byType(DropdownButton<double>));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('1 公里').last);
    await tester.pump(const Duration(milliseconds: 300));
    api.requests[0].complete(_shops('舊結果'));
    await tester.pump();
    expect(find.byType(SkeletonBox), findsNWidgets(3));
    expect(find.text('舊結果'), findsNothing);

    api.requests[1].complete(_shops('最新附近商戶'));
    await tester.pump();
    expect(find.byType(SkeletonBox), findsNothing);
    expect(find.text('最新附近商戶'), findsOneWidget);
    expect(find.byKey(const ValueKey('nearby-radar-summary')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late error cannot hide latest sorted results', (tester) async {
    final api = await open(tester);
    await tester.tap(find.text('距離最近'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('評分最高').last);
    await tester.pump(const Duration(milliseconds: 300));
    api.requests[1].complete(_shops('最新結果'));
    await tester.pump();

    api.requests[0].completeError(ApiException(503, 'unavailable'));
    await tester.pump();
    expect(find.text('最新結果'), findsOneWidget);
    expect(find.text('網絡不穩定，請重試'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('current failure still offers a working retry', (tester) async {
    final api = await open(tester);
    api.requests[0].completeError(ApiException(503, 'unavailable'));
    await tester.pump();
    expect(find.text('網絡不穩定，請重試'), findsOneWidget);
    await tester.tap(find.text('重試'));
    await tester.pump();
    expect(api.requests, hasLength(2));
    api.requests[1].complete(_shops('重試結果'));
    await tester.pump();
    expect(find.text('重試結果'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('completing after leaving does not update disposed screen',
      (tester) async {
    final api = await open(tester);
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    api.requests[0].complete(_shops('過期結果'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
  testWidgets('nearby cards show shop photos, reviews and a route to branch coupons', (tester) async {
    final api = await open(tester);
    api.requests[0].complete({
      'shops': [
        {
          'shop_id': 1,
          'shop_name': '附近商戶',
          'distance_km': 0.5,
          'image': 'assets/images/mvp-shop-sushi-bar.jpg',
          'branch_count': 1,
          'rating': 4.9,
          'review_count': 12,
          'address': '皇后大道中',
        },
      ],
    });
    await tester.pump();
    final photo = tester.widget<CatalogPhoto>(find.byType(CatalogPhoto));
    expect(photo.url, 'assets/images/mvp-shop-sushi-bar.jpg');
    expect(tester.widget<Image>(find.byType(Image)).image, isA<AssetImage>());
    expect(find.textContaining('4.9 (12 則評價)'), findsOneWidget);
    expect(find.byTooltip('在地圖查看附近商戶'), findsOneWidget);
    await tester.tap(find.text('分店優惠'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('中環店'));
    await tester.pumpAndSettle();
    expect(find.text('中環店茶飲券'), findsOneWidget);
  });

  testWidgets('the area anchor remains explicit without permission and the filter selects eligible branches',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locationChannel, (call) async {
      expect(call.method, 'checkPermission');
      return 1; // deniedForever
    });
    final api = await open(tester);
    api.requests.single.complete({
      'shops': [
        {
          'shop_id': 1, 'shop_name': '茶室', 'distance_km': 0.5, 'has_coupons': true,
          'branch': {'branch_id': 5, 'branch_name': '中環店', 'address': '皇后大道中'},
        },
        {
          'shop_id': 1, 'shop_name': '茶室', 'distance_km': 0.7,
          'branch': {'branch_id': 6, 'branch_name': '上環店'},
        },
      ],
    });
    await tester.pumpAndSettle();
    expect(find.text('上環店'), findsOneWidget);
    expect(find.textContaining('分店直線距離 500 米'), findsOneWidget);
    await tester.tap(find.byTooltip('使用我的位置'));
    await tester.pumpAndSettle();
    expect(find.text('距離以所選地區 中環 為起點'), findsOneWidget);
    expect(api.requests, hasLength(1));

    await tester.tap(find.text('有可用優惠'));
    await tester.pumpAndSettle();
    expect(find.text('上環店'), findsNothing);
    await tester.tap(find.text('中環店'));
    await tester.pumpAndSettle();
    expect(find.text('中環店茶飲券'), findsOneWidget);
  });

  testWidgets('harbour MTR star map replaces schematic notice in map mode',
      (tester) async {
    final api = await open(tester);
    api.requests.single.complete({
      'shops': [
        {
          'shop_id': 1,
          'shop_name': '海港茶記',
          'distance_km': 0.4,
          'has_coupons': true,
          'latitude': 22.281,
          'longitude': 114.185,
        },
      ],
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('位置圖'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nearby-harbour-star-map')), findsOneWidget);
    expect(find.text('位置示意圖（非實景地圖）'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
