import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/language.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/account.dart';
import 'package:coupon_go/screens/merchant_dashboard.dart';
import 'package:coupon_go/screens/vendor.dart';
import 'package:coupon_go/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _V61MerchantApi extends ApiClient {
  @override
  Future<Map<String, dynamic>> merchantDashboard(int days) async => {
        'period': {'from': '2026-12-04', 'to': '2027-01-02'},
        'totals': {
          'claims': 40,
          'redemptions': 25,
          'conversion_rate': 0.625,
          'gross_amount': 8800,
          'commission': 880,
          'net_amount': 7920,
          'redeemed_orders': 25,
          'avg_order_value': 352,
        },
        'shops': [
          {
            'shop_id': 1,
            'shop_name': '翠苑點心茶樓・銅鑼灣店',
            'totals': {'redemptions': 25, 'gross_amount': 8800},
          },
        ],
        'top_offers': [
          {
            'offer_name': '晚市二人點心套餐',
            'redemptions': 15,
            'gross_amount': 5820,
          },
        ],
      };

  @override
  Future<Map<String, dynamic>> merchantBalance() async => {
        'balance_complete': true,
        'unknown_transfer_count': 0,
        'unknown_reversal_count': 0,
        'withdrawable': 5400.5,
        'pending_settlement': 2519.5,
        'reserved': 0,
        'withdrawn': 1200,
        'shops': [
          {'shop_id': 1},
        ],
      };
}

class _V61WalletApi extends ApiClient {
  @override
  bool get isLoggedIn => true;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? query,
  }) async {
    if (path == '/points') {
      return {'balance': 120, 'expiring_soon': 0, 'transactions': const []};
    }
    if (path == '/get-favorite-coupons-list') {
      final now = DateTime.now().toUtc();
      return {
        'total': 2,
        'total_pages': 1,
        'items': [
          {
            'id': 101,
            'coupon_id': 1,
            'status': 1,
            'coupon_name': '急用午市 HK\$30 券',
            'shop_name': '中環冰室',
            'valid_to': now.add(const Duration(days: 2)).toIso8601String(),
            'gift_eligible': true,
          },
          {
            'id': 102,
            'coupon_id': 2,
            'status': 1,
            'coupon_name': '長效晚餐 9 折券',
            'shop_name': '灣仔小館',
            'valid_to': now.add(const Duration(days: 45)).toIso8601String(),
            'gift_eligible': false,
          },
        ],
      };
    }
    return {};
  }
}

void main() {
  test('buildMerchantClosingTicketSpec formats zh/en Z-report without AI slop', () {
    final report = {
      'period': {'from': '2026-12-04', 'to': '2027-01-02'},
      'totals': {
        'claims': 40,
        'redemptions': 25,
        'conversion_rate': 0.625,
        'gross_amount': 8800,
        'net_amount': 7920,
      },
      'shops': [
        {
          'shop_id': 1,
          'shop_name': '翠苑點心茶樓',
          'totals': {'redemptions': 25, 'gross_amount': 8800},
        },
      ],
      'top_offers': [
        {'offer_name': '晚市二人餐', 'redemptions': 15, 'gross_amount': 5820},
      ],
    };
    final balance = {'withdrawable': 5400.5, 'pending_settlement': 2519.5};
    final fixedUtc = DateTime.utc(2027, 1, 2, 14, 5);

    final zh = buildMerchantClosingTicketSpec(
      report: report,
      balance: balance,
      days: 30,
      nowUtc: fixedUtc,
      english: false,
    );
    expect(zh.hkStamp, '2027-01-02 22:05 HKT');
    expect(zh.conversionText, '62.5%');
    expect(zh.bossReportText, contains('【Coupon!Go 掌櫃打烊交班日報 · 近 30 日】'));
    expect(zh.bossReportText, contains('HK\$5400.50'));
    expect(zh.bossReportText.contains('✨'), isFalse);

    final en = buildMerchantClosingTicketSpec(
      report: report,
      balance: balance,
      days: 30,
      nowUtc: fixedUtc,
      english: true,
    );
    expect(en.bossReportText, contains('[Coupon!Go Boss Closing Z-Report'));
    expect(en.bossReportText, contains('Withdrawable HK\$5400.50'));
  });

  testWidgets('MerchantDashboardScreen opens perforated Z-report & copies at 320x740@1.6x',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    final api = _V61MerchantApi();
    addTearDown(api.dispose);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 740),
          textScaler: TextScaler.linear(1.6),
        ),
        child: MaterialApp(
          theme: CgTheme.light(),
          home: MerchantDashboardScreen(api: api),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final openBtn = find.byKey(const ValueKey('merchant-open-closing-ticket'));
    await tester.ensureVisible(openBtn);
    await tester.tap(openBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('merchant-closing-z-ticket')), findsOneWidget);
    final copyBtn = find.byKey(const ValueKey('merchant-closing-copy-btn'));
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pumpAndSettle();
    expect(copied, contains('【Coupon!Go 掌櫃打烊交班日報 · 近 30 日】'));
    expect(copied, contains('HK\$8800.00'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('showShiftHandoverTicketSheet renders and copies at 320x740@1.6x',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    final summary = buildShiftHandoverSummary(
      [
        {'coupon_name': '午市套餐券', 'shop_name': '銅鑼灣店', 'revoked': false},
        {'coupon_name': '午市套餐券', 'shop_name': '銅鑼灣店', 'revoked': false},
        {'coupon_name': '糖水券', 'shop_name': '銅鑼灣店', 'revoked': true},
      ],
      scopeLabel: '今日',
      english: false,
    )!;

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 740),
          textScaler: TextScaler.linear(1.6),
        ),
        child: MaterialApp(
          theme: CgTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showShiftHandoverTicketSheet(
                  context,
                  summary,
                  scopeLabel: '今日',
                ),
                child: const Text('OPEN_SHIFT'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_SHIFT'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vendor-shift-handover-ticket')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('vendor-shift-ticket-copy')));
    await tester.pumpAndSettle();
    expect(copied, summary.clipboardText);
    expect(tester.takeException(), isNull);
  });

  test('buildWalletExpiryAlertSpec handles none, 14d, 72h & giftable counts', () {
    final now = DateTime.utc(2027, 1, 2, 12, 0);
    WalletItem mkItem(int id, int? daysOffset, {bool gift = false}) =>
        WalletItem.fromJson({
          'id': id,
          'coupon_id': id,
          'status': 1,
          'coupon_name': '券 $id',
          'shop_name': '店 $id',
          if (daysOffset != null)
            'valid_to': now.add(Duration(days: daysOffset)).toIso8601String(),
          'gift_eligible': gift,
        });

    expect(
      buildWalletExpiryAlertSpec(items: [mkItem(1, null)], now: now, english: false),
      isNull,
    );
    expect(
      buildWalletExpiryAlertSpec(items: [mkItem(1, 30)], now: now, english: false),
      isNull,
    );
    final soon14 = buildWalletExpiryAlertSpec(
      items: [mkItem(1, 9, gift: true), mkItem(2, 20)],
      now: now,
      english: false,
    )!;
    expect(soon14.isUrgent72h, isFalse);
    expect(soon14.totalSoonCount, 1);
    expect(soon14.giftableExpiringCount, 1);
    expect(soon14.headline, contains('14 日內到期'));

    final urgent = buildWalletExpiryAlertSpec(
      items: [mkItem(1, 2, gift: true), mkItem(2, 8)],
      now: now,
      english: true,
    )!;
    expect(urgent.isUrgent72h, isTrue);
    expect(urgent.urgent3dCount, 1);
    expect(urgent.headline, contains('72h'));
  });

  testWidgets('WalletScreen expiry strip filters down to expiring items at 320x740@1.6x',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final api = _V61WalletApi();
    addTearDown(api.dispose);
    final language = AppLanguage()..english = false;
    addTearDown(language.dispose);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 740),
          textScaler: TextScaler.linear(1.6),
        ),
        child: LanguageScope(
          language: language,
          child: MaterialApp(
            theme: CgTheme.light(),
            home: Scaffold(
              body: WalletScreen(
                api: api,
                showForUse: true,
                onShowQr: (_) async {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final strip = find.byKey(const ValueKey('wallet-expiry-priority-strip'));
    expect(strip, findsOneWidget);
    final longCoupon = find.text('長效晚餐 9 折券');
    await tester.scrollUntilVisible(
      longCoupon,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(longCoupon, findsOneWidget);

    final filterBtn = find.byKey(const ValueKey('wallet-expiry-strip-filter'));
    await tester.scrollUntilVisible(
      filterBtn,
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(filterBtn);
    await tester.pumpAndSettle();
    expect(find.text('急用午市 HK\$30 券'), findsWidgets);
    expect(find.text('長效晚餐 9 折券', skipOffstage: false), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
