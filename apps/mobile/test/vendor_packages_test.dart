import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/language.dart';
import 'package:coupon_go/screens/vendor.dart';
import 'package:coupon_go/screens/vendor_packages.dart';
import 'package:coupon_go/theme.dart';
import 'package:coupon_go/widgets/merchant_pricing_simulator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class MerchantPackageApi extends ApiClient {
  MerchantPackageApi({this.nextStatus = 'active', this.noShop = false});
  final String nextStatus;
  final bool noShop;
  bool failUncertain = false;
  int submissions = 0;
  Map<String, dynamic>? lastBody;
  final List<Map<String, dynamic>> entries = [];

  @override
  Future<Map<String, dynamic>> get(String path,
      {Map<String, String>? query}) async {
    if (path == '/merchant/shops') {
      return {
        'shops': [
          {
            'id': 8,
            'name': '灣仔店',
            'is_owner': true,
            'can_manage_branches': true,
            'can_manage_members': true,
            'can_manage_coupons': true,
            'can_view_settlement': true,
            'can_redeem': true
          }
        ]
      };
    }
    throw ApiException(404, '找不到');
  }

  @override
  Future<Map<String, dynamic>> usageData() async => {};
  @override
  Future<List<dynamic>> vendorCoupons({String? status}) async => [];
  @override
  Future<Map<String, dynamic>> vendorPackageWorkspace() async => {
        'shops': noShop
            ? []
            : [
                {'id': 8, 'name': '灣仔店'},
                {'id': 12, 'name': '中環店'}
              ],
        'packages': entries,
      };
  @override
  Future<Map<String, dynamic>> createVendorPackage(
      Map<String, dynamic> body) async {
    submissions++;
    lastBody = body;
    if (failUncertain) throw Exception('connection dropped');
    final row = {
      ...body,
      'id': 22,
      'shop_name': '灣仔店',
      'status': nextStatus,
      'stock_left': body['stock_total'],
      'sold_count': 0
    };
    entries.add(row);
    return {'package': row};
  }

  @override
  Future<Map<String, dynamic>> editVendorPackage(
      int id, Map<String, dynamic> body) async {
    lastBody = body;
    final index = entries.indexWhere((e) => e['id'] == id);
    entries[index] = {...entries[index], ...body, 'status': nextStatus};
    return {'package': entries[index]};
  }

  @override
  Future<Map<String, dynamic>> vendorPackageAction(
      int id, String action) async {
    final index = entries.indexWhere((e) => e['id'] == id);
    entries[index] = {
      ...entries[index],
      'status': action == 'pause' ? 'paused' : 'active'
    };
    return {'status': entries[index]['status']};
  }
}

Widget app(Widget screen) => LanguageScope(
    language: AppLanguage(),
    child: MaterialApp(theme: CgTheme.light(), home: screen));

Future<void> fillForm(WidgetTester tester) async {
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), '雙人午餐');
  await tester.enterText(fields.at(1), '主菜 ×2\n茶');
  await tester.enterText(fields.at(2), '200');
  await tester.enterText(fields.at(3), '150');
  await tester.enterText(fields.at(4), '20');
  await tester.ensureVisible(find.text('儲存套餐'));
  await tester.pumpAndSettle();
}

class CashierHomeApi extends MerchantPackageApi {
  int usageCalls = 0;
  int couponCalls = 0;
  @override
  Future<Map<String, dynamic>> get(String path,
          {Map<String, String>? query}) async =>
      {
        'shops': [
          {
            'id': 8,
            'name': '灣仔店',
            'is_owner': false,
            'can_manage_branches': false,
            'can_manage_members': false,
            'can_manage_coupons': false,
            'can_view_settlement': false,
            'can_redeem': true
          }
        ]
      };
  @override
  Future<Map<String, dynamic>> usageData() async {
    usageCalls++;
    return {};
  }

  @override
  Future<List<dynamic>> vendorCoupons({String? status}) async {
    couponCalls++;
    return [];
  }
}

void main() {
  testWidgets('cashier home does not call or show owner-only functions',
      (tester) async {
    final api = CashierHomeApi();
    await tester.pumpWidget(app(VendorHomeScreen(api: api)));
    await tester.pumpAndSettle();
    expect(api.usageCalls, 0);
    expect(api.couponCalls, 0);
    expect(find.text('發券'), findsNothing);
    expect(find.text('套餐管理'), findsNothing);
    expect(find.text('商店與分店'), findsOneWidget);
  });
  testWidgets('merchant navigation opens an honest empty workspace',
      (tester) async {
    final api = MerchantPackageApi();
    await tester.pumpWidget(app(VendorHomeScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('套餐管理'));
    await tester.tap(find.text('套餐管理'));
    await tester.pumpAndSettle();
    expect(find.text('尚未建立套餐'), findsOneWidget);
    expect(find.text('建立套餐'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final status in ['active', 'pending_review']) {
    testWidgets('creation displays authoritative $status status',
        (tester) async {
      final api = MerchantPackageApi(nextStatus: status);
      tester.view.resetPhysicalSize();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(app(VendorPackagesScreen(api: api)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('建立套餐'));
      await tester.pumpAndSettle();
      await fillForm(tester);
      await tester.tap(find.text('儲存套餐'));
      await tester.pumpAndSettle();
      expect(api.lastBody?['shop_id'], 8);
      expect(api.lastBody?['items'], [
        {'name': '主菜', 'qty': 2},
        {'name': '茶', 'qty': 1}
      ]);
      expect(find.text(status == 'active' ? '上架中' : '待審核'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('uncertain create cannot be blindly repeated', (tester) async {
    final api = MerchantPackageApi()..failUncertain = true;
    await tester.pumpWidget(app(VendorPackagesScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('建立套餐'));
    await tester.pumpAndSettle();
    await fillForm(tester);
    await tester.tap(find.text('儲存套餐'));
    await tester.pumpAndSettle();
    expect(find.textContaining('無法確認是否已儲存'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '儲存套餐'))
            .onPressed,
        isNull);
    expect(api.submissions, 1);
    await tester.tap(find.text('返回並重新載入'));
    await tester.pumpAndSettle();
    expect(find.text('尚未建立套餐'), findsOneWidget);
  });

  testWidgets('account with no store cannot create', (tester) async {
    await tester.pumpWidget(
        app(VendorPackagesScreen(api: MerchantPackageApi(noShop: true))));
    await tester.pumpAndSettle();
    expect(find.textContaining('尚未有可管理的商店'), findsOneWidget);
    expect(
        tester
            .widget<ButtonStyleButton>(find.ancestor(
                of: find.text('建立套餐'),
                matching:
                    find.byWidgetPredicate((w) => w is ButtonStyleButton)))
            .onPressed,
        isNull);
  });

  testWidgets('edit retains existing rules and unchanged date values',
      (tester) async {
    final api = MerchantPackageApi();
    api.entries.add({
      'id': 9,
      'shop_id': 8,
      'shop_name': '灣仔店',
      'name': '舊套餐',
      'items': [
        {'name': '主菜', 'qty': 2}
      ],
      'person_count': 2,
      'original_price': 200.0,
      'package_price': 150.0,
      'stock_total': 20,
      'stock_left': 18,
      'sold_count': 2,
      'status': 'active',
      'valid_from': '2026-11-01T00:00:00',
      'valid_to': '2030-12-31T15:59:59',
      'refund_policy': 'anytime',
      'usage_rules': {
        'need_booking': true,
        'includes': ['茶']
      },
    });
    await tester.pumpWidget(app(VendorPackagesScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('編輯'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '更新套餐');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('儲存套餐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('儲存套餐'));
    await tester.pumpAndSettle();
    expect(api.lastBody?['name'], '更新套餐');
    expect(api.lastBody?.containsKey('valid_from'), isFalse);
    expect(api.lastBody?.containsKey('valid_to'), isFalse);
    expect(api.lastBody?.containsKey('items'), isFalse);
    expect(api.lastBody?.containsKey('usage_rules'), isFalse);
    expect(find.text('更新套餐'), findsOneWidget);
  });

  testWidgets('pause uses server status and draft is protected on back',
      (tester) async {
    final api = MerchantPackageApi();
    api.entries.add({
      'id': 9,
      'shop_id': 8,
      'shop_name': '灣仔店',
      'name': '套餐',
      'package_price': 150,
      'stock_left': 5,
      'sold_count': 0,
      'status': 'active'
    });
    await tester.pumpWidget(app(VendorPackagesScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('暫停上架'));
    await tester.pumpAndSettle();
    expect(find.text('已暫停'), findsOneWidget);
    await tester.tap(find.text('建立套餐'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '未儲存');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放棄尚未儲存的內容？'), findsOneWidget);
    await tester.tap(find.text('繼續編輯'));
    await tester.pumpAndSettle();
    expect(find.text('未儲存'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放棄'));
    await tester.pumpAndSettle();
    expect(find.text('我的套餐'), findsOneWidget);
  });

  testWidgets('merchant selects the correct store', (tester) async {
    final api = MerchantPackageApi();
    await tester.pumpWidget(app(VendorPackagesScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('建立套餐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('灣仔店').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('中環店').last);
    await tester.pumpAndSettle();
    await fillForm(tester);
    await tester.tap(find.text('儲存套餐'));
    await tester.pumpAndSettle();
    expect(api.lastBody?['shop_id'], 12);
  });

  for (final width in [390.0, 1220.0]) {
    testWidgets('package filters combine and clear at width $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = MerchantPackageApi();
      api.entries.addAll([
        {
          'id': 31,
          'shop_id': 8,
          'shop_name': '灣仔店',
          'name': 'Harbour breakfast set',
          'package_price': 79,
          'stock_left': 5,
          'sold_count': 6,
          'status': 'active',
        },
        {
          'id': 32,
          'shop_id': 12,
          'shop_name': '中環店',
          'name': 'Harbour evening menu',
          'package_price': 289,
          'stock_left': 11,
          'sold_count': 0,
          'status': 'pending_review',
        },
      ]);
      await tester.pumpWidget(LanguageScope(
        language: AppLanguage()..english = true,
        child: MaterialApp(
          theme: CgTheme.light(merchant: true),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: VendorPackagesScreen(api: api),
        ),
      ));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('package-search'));
      await tester.enterText(search, 'HARBOUR');
      await tester.pumpAndSettle();
      expect(find.text('2 packages'), findsOneWidget);
      await tester.tap(find.text('All statuses'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pending review').last);
      await tester.pumpAndSettle();
      expect(find.text('1 package'), findsOneWidget);
      expect(find.text('Harbour evening menu'), findsOneWidget);
      await tester.tap(find.text('All stores'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('灣仔店').last);
      await tester.pumpAndSettle();
      expect(find.text('No packages match these filters.'), findsOneWidget);
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(find.text('2 packages'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'package draft cannot be saved after the merchant account changes',
      (tester) async {
    final api = MerchantPackageApi()..activateTrialToken('first-merchant');
    await tester.pumpWidget(app(VendorPackagesScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('建立套餐'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '私密草稿');
    api.activateTrialToken('replacement-merchant');
    await tester.pumpAndSettle();
    expect(find.text('私密草稿'), findsNothing);
    expect(find.text('儲存套餐'), findsNothing);
    expect(api.submissions, 0);
  });

  testWidgets('keyboard opens creation with reduced motion', (tester) async {
    final api = MerchantPackageApi();
    await tester.pumpWidget(LanguageScope(
      language: AppLanguage(),
      child: MaterialApp(
        theme: CgTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: VendorPackagesScreen(api: api),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('套餐內容'), findsOneWidget);
    expect(find.byKey(const ValueKey('vendor-package-templates')), findsOneWidget);
    expect(find.byKey(const ValueKey('vendor-package-live-preview')), findsOneWidget);
    await tester.tap(find.text('2人精選組合餐'));
    await tester.pumpAndSettle();
    expect(find.textContaining('人氣雙人堂食精選套餐'), findsWidgets);
    expect(find.text(r'人均 HK$99.00 / 位 · 堂食團購票聯'), findsOneWidget);
    final price = find.widgetWithText(TextFormField, r'套餐價（HK$）');
    await tester.enterText(price, '128.50');
    await tester.pump();
    expect(find.text(r'HK$128.50'), findsOneWidget);
    expect(find.text(r'人均 HK$64.25 / 位 · 堂食團購票聯'), findsOneWidget);
    await tester.enterText(price, 'Infinity');
    await tester.pump();
    expect(find.text(r'HK$—'), findsOneWidget);
  });

  testWidgets('smart menu parser extracts dishes, subtotal, rules and promo copy',
      (tester) async {
    final api = MerchantPackageApi();
    await tester.pumpWidget(app(VendorPackagesScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('建立套餐'));
    await tester.pumpAndSettle();

    final toggle = find.byKey(const ValueKey('vendor-smart-menu-toggle'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('vendor-smart-menu-input')),
      '【雙人炭火和牛燒肉餐】鹿兒島A4和牛盛合 x1 \$428；厚切鹽燒牛舌芯 \$128；黑松露凱撒沙律 \$68；日本柚子梳打 x2 \$32；團購價 \$498，晚市需提前預約，另收原價加一，限量 30 份',
    );
    await tester.tap(find.byKey(const ValueKey('vendor-smart-menu-apply')));
    await tester.pumpAndSettle();

    final promoBtn = find.byKey(const ValueKey('vendor-package-promo-copy'));
    await tester.ensureVisible(promoBtn);
    await tester.tap(promoBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vendor-package-promo-dialog')), findsOneWidget);
    expect(find.textContaining('雙人炭火和牛燒肉餐'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('vendor-package-promo-copy-confirm')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('儲存套餐'));
    await tester.tap(find.text('儲存套餐'));
    await tester.pumpAndSettle();

    expect(api.lastBody?['name'], '雙人炭火和牛燒肉餐');
    expect(api.lastBody?['original_price'], 688.0);
    expect(api.lastBody?['package_price'], 498.0);
    expect(api.lastBody?['person_count'], 2);
    expect(api.lastBody?['stock_total'], 30);
    expect((api.lastBody?['items'] as List).length, 4);
    expect((api.lastBody?['usage_rules'] as Map)['need_booking'], isTrue);
    expect(tester.takeException(), isNull);
  });

  test('zero-compute package margin engine computes HK auspicious prices, commission and +10% fee', () {
    expect(suggestHkAuspiciousPrice(300, 0.72), 218.0);
    expect(suggestHkAuspiciousPrice(300, 0.78), 238.0);
    expect(suggestHkAuspiciousPrice(300, 0.85), 258.0);

    final est = computePackageMarginEstimate(
      originalPrice: 300,
      packagePrice: 200,
      personCount: 2,
      stockTotal: 25,
      commissionRate: 0.10,
      directCostRate: 0.30,
      usageRules: const {
        'excludes': ['堂食按原價另收加一服務費'],
      },
    );
    expect(est.inStoreServiceCharge, 30.0);
    expect(est.customerTotalPayable, 230.0);
    expect(est.customerPerPerson, 115.0);
    expect(est.platformCommission, 20.0);
    expect(est.netOnlineSettlement, 180.0);
    expect(est.merchantTakeHome, 210.0);
    expect(est.estimatedDirectCost, 90.0);
    expect(est.estimatedGrossProfit, 120.0);
    expect(est.batchNetTakeHome, 5250.0);
    expect(est.healthTier, MarginHealthTier.healthy);
  });

  testWidgets('package pricing simulator applies auspicious HK price and updates commission tiers', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = MerchantPackageApi();
    await tester.pumpWidget(app(VendorPackagesScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('建立套餐'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), '深水埗雙人竹昇麵餐');
    await tester.enterText(fields.at(1), '竹昇蝦子撈麵 ×2\n炸豬手 ×1');
    await tester.enterText(fields.at(2), '200');
    await tester.enterText(fields.at(4), '10');
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('vendor-package-margin-card')), findsOneWidget);
    final suggest78 = find.byKey(const ValueKey('pkg-suggest-price-78'));
    await tester.ensureVisible(suggest78);
    await tester.tap(suggest78);
    await tester.pumpAndSettle();

    // 200 * 0.78 = 156 -> auspicious HK$158; 10% commission = HK$15.80 -> net HK$142.20
    expect(find.textContaining(r'實收 HK$142.20'), findsOneWidget);

    final comm5 = find.byKey(const ValueKey('pkg-comm-rate-5'));
    await tester.ensureVisible(comm5);
    await tester.tap(comm5);
    await tester.pumpAndSettle();
    // 5% of 158 = 7.90 -> net HK$150.10
    expect(find.textContaining(r'實收 HK$150.10'), findsOneWidget);
    expect(find.byKey(const ValueKey('pkg-sim-batch-summary')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('smart HK package cover matcher routes dining and lifestyle categories', () {
    expect(
      recommendHkPackageCover('雙人炭火和牛燒肉盛宴', 'A4和牛 ×1\n厚切牛舌 ×1').id,
      'bbq',
    );
    expect(
      recommendHkPackageCover('四川麻辣雞煲火鍋四人餐', '手切肥牛 ×2').id,
      'hotpot',
    );
    expect(
      recommendHkPackageCover('泰式古法熱石水療按摩', '肩頸舒緩 90 分鐘 ×1').id,
      'spa',
    );
    expect(
      recommendHkPackageCover('器械普拉提雙人體驗課', 'Reformer 私教 ×2').id,
      'studio',
    );
  });

  testWidgets('smart cover matcher sets builtin cover and previews HK POP flash-deal poster', (tester) async {
    final api = MerchantPackageApi();
    await tester.pumpWidget(app(VendorPackagesScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('建立套餐'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), '雙人炭火和牛燒肉餐');
    await tester.enterText(fields.at(1), 'A4和牛盛合 ×1\n牛舌芯 ×1');
    await tester.enterText(fields.at(2), '688');
    await tester.enterText(fields.at(3), '498');
    await tester.enterText(fields.at(4), '25');
    await tester.pumpAndSettle();

    final autoCover = find.byKey(const ValueKey('vendor-package-cover-auto'));
    await tester.ensureVisible(autoCover);
    await tester.tap(autoCover);
    await tester.pumpAndSettle();

    final promoBtn = find.byKey(const ValueKey('vendor-package-promo-copy'));
    await tester.ensureVisible(promoBtn);
    await tester.tap(promoBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vendor-package-pop-poster')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('vendor-package-pop-poster')),
        matching: find.textContaining('激慳 28%'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('關閉'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('儲存套餐'));
    await tester.tap(find.text('儲存套餐'));
    await tester.pumpAndSettle();

    expect(api.lastBody?['images'], ['assets/images/mvp-offer-barbecue-platter.jpg']);
    expect(tester.takeException(), isNull);
  });
}
