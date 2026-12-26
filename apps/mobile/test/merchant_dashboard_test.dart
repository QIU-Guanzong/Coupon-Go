import 'dart:async';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/language.dart';
import 'package:coupon_go/screens/merchant_dashboard.dart';
import 'package:coupon_go/screens/merchant_reviews.dart';
import 'package:coupon_go/screens/vendor_coupon_workspace.dart';
import 'package:coupon_go/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class DashboardApi extends ApiClient {
  bool fail = false;
  bool emptyDashboard = false;
  bool failDashboard = false;
  Completer<Map<String, dynamic>>? pendingDashboard;
  int balanceReads = 0;
  final weeklyRequests = <String>[];
  final requestedRanges = <int>[];
  final openedCoupons = <int>[];
  @override
  Future<Map<String, dynamic>> vendorCouponDetails(int id) async {
    openedCoupons.add(id);
    return {
      'coupon': {
        'id': id,
        'shop_id': 5,
        'coupon_name': '指定券管理',
        'status': 'active'
      }
    };
  }

  @override
  Future<Map<String, dynamic>> vendorPackageWorkspace() async => {
        'shops': [
          {'id': 5, 'name': '測試店'}
        ],
        'packages': [
          {'id': 12, 'shop_id': 5, 'name': '指定套餐管理', 'status': 'draft'},
          {'id': 13, 'shop_id': 5, 'name': '另一款套餐', 'status': 'draft'},
        ],
      };
  @override
  Future<Map<String, dynamic>> merchantBalance() async {
    balanceReads++;
    if (fail) throw ApiException(503, '無法讀取餘額');
    return {
      'balance_complete': false,
      'legacy_untracked_redemptions': 2,
      'unknown_transfer_count': 1,
      'unknown_transfer_amount': 90,
      'unknown_reversal_count': 1,
      'withdrawable': 0,
      'pending_settlement': 90,
      'reserved': 0,
      'withdrawn': 0,
      'shops': emptyDashboard
          ? []
          : [
              {'shop_id': 5}
            ]
    };
  }

  @override
  Future<Map<String, dynamic>> get(String path,
      {Map<String, String>? query}) async {
    weeklyRequests.add(path);
    if (path != '/merchant/shops/5/weekly-report') {
      throw StateError('Unexpected report path: $path');
    }
    return {
      'shop_id': 5,
      'currency': 'HKD',
      'timezone': 'UTC',
      'current': {
        'period': {'from': '2026-11-16', 'to': '2026-11-22', 'days': 7},
        'totals': {
          'claims': 2,
          'redemptions': 1,
          'gross_amount': 200,
          'commission': 40,
          'net_amount': 160,
          'conversion_rate': 0.5,
        },
      },
      'previous': {
        'period': {'from': '2026-11-09', 'to': '2026-11-15', 'days': 7},
        'totals': {
          'claims': 0,
          'redemptions': 0,
          'gross_amount': 0,
          'commission': 0,
          'net_amount': 0,
          'conversion_rate': null
        },
      },
      'changes': {
        'gross_amount': {'delta': 200, 'percent': null},
        'commission': {'delta': 40, 'percent': null},
        'net_amount': {'delta': 160, 'percent': null},
        'conversion_percentage_points': null,
      },
    };
  }

  @override
  Future<Map<String, dynamic>> merchantDashboard(int days) async {
    requestedRanges.add(days);
    if (pendingDashboard case final pending?) return pending.future;
    if (failDashboard) throw ApiException(503, '無法讀取報表');
    return {
      'period': {'from': '2026-11-01', 'to': '2026-11-22'},
      'totals': {
        'redemptions': 1,
        'gross_amount': 100,
        'commission': 10,
        'net_amount': 90,
        'redeemed_orders': 1,
        'avg_order_value': 100,
        'claims': 2,
        'conversion_rate': 0.5
      },
      'shops': emptyDashboard
          ? []
          : [
              {'shop_id': 5, 'shop_name': '測試店'}
            ],
    };
  }

  @override
  Future<Map<String, dynamic>> merchantShopBalance(int id) => merchantBalance();
  @override
  Future<Map<String, dynamic>> merchantShopDashboard(int id, int days) async =>
      {
        'totals': {
          'redemptions': 1,
          'gross_amount': 100,
          'claims': 2,
          'redeemed_claims': 1,
          'conversion_rate': 0.5,
          'estimated_savings': 30,
          'savings_redemptions': 1,
        },
        'trend': [
          {'date': '2026-11-21', 'redemptions': 1, 'gross_amount': 100}
        ],
        'weekly_trend': [
          {'date': '2026-11-16', 'to': '2026-11-22', 'redemptions': 1},
        ],
        'top_offers': [
          {
            'offer_name': '晚市套餐',
            'claims': 2,
            'redemptions': 3,
            'redeemed_claims': 1,
            'conversion_rate': 0.5,
            'gross_amount': 100,
          },
        ],
        'low_conversion_offers': [
          {
            'offer_type': 'coupon',
            'offer_id': 42,
            'offer_name': '待排查優惠券',
            'claims': 8,
            'redeemed_claims': 1,
            'conversion_rate': 0.125,
            'can_manage': true,
          },
          {
            'offer_type': 'package',
            'offer_id': 12,
            'offer_name': '待排查套餐',
            'claims': 5,
            'redeemed_claims': 1,
            'conversion_rate': 0.2,
            'can_manage': true,
          },
          {
            'offer_type': 'coupon',
            'offer_id': 99,
            'offer_name': '僅供查看的券',
            'claims': 5,
            'redeemed_claims': 0,
            'conversion_rate': 0,
            'can_manage': false,
          },
        ],
        'branches': [
          {'branch_name': '中環分店', 'redemptions': 1, 'net_amount': 90},
          {'branch_name': null, 'redemptions': 1, 'net_amount': 0},
        ],
      };
  @override
  Future<Map<String, dynamic>> merchantBalanceEntries(int id, int page) async =>
      {
        'entries': [
          {'coupon_name': '測試券', 'state': 'reversal_unknown', 'net_amount': 90}
        ],
        'total_pages': 1,
      };
}

void main() {
  testWidgets('empty balance stays empty while the report period changes',
      (tester) async {
    final api = DashboardApi()..emptyDashboard = true;
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: MerchantDashboardScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('暫無可查看餘額的店舖。'), findsOneWidget);

    api.pendingDashboard = Completer();
    await tester.tap(find.byKey(const ValueKey('merchant-report-date-range')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('近 7 日').last);
    await tester.pump();
    expect(find.text('暫無可查看餘額的店舖。'), findsOneWidget);
    expect(find.text('已接入流水可提取'), findsNothing);
    api.pendingDashboard!.complete({
      'period': {'from': '2026-11-16', 'to': '2026-11-22'},
      'totals': {},
      'shops': [],
    });
    await tester.pumpAndSettle();
    expect(find.text('暫無可查看餘額的店舖。'), findsOneWidget);
  });

  testWidgets('empty dashboard shows refresh failure and allows retry',
      (tester) async {
    final api = DashboardApi()..emptyDashboard = true;
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: MerchantDashboardScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('暫無可查看的店舖。'), findsOneWidget);

    api.failDashboard = true;
    await tester.tap(find.byTooltip('更新資料'));
    await tester.pumpAndSettle();
    expect(find.text('無法讀取報表'), findsOneWidget);
    expect(find.text('重試'), findsOneWidget);

    api.failDashboard = false;
    api.emptyDashboard = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.text('無法讀取報表'), findsNothing);
    expect(find.text('測試店'), findsOneWidget);
  });

  testWidgets('390px English at 130% shows the date filter and applies it',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final language = AppLanguage()..english = true;
    final api = DashboardApi();
    addTearDown(language.dispose);
    addTearDown(api.dispose);
    await tester.pumpWidget(
      LanguageScope(
        language: language,
        child: MaterialApp(
          theme: CgTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: MerchantDashboardScreen(api: api),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final heading = find.text('Business overview');
    await tester.scrollUntilVisible(heading, 240);
    final filter = find.byKey(const ValueKey('merchant-report-date-range'));
    await tester.ensureVisible(filter);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(filter).dx, greaterThanOrEqualTo(16));
    expect(tester.getBottomRight(filter).dx, lessThanOrEqualTo(374));
    expect(find.text('Last 30 days'), findsOneWidget);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last 7 days').last);
    await tester.pumpAndSettle();
    expect(api.requestedRanges, [30, 7]);
    expect(api.balanceReads, 1);
    expect(find.text('Last 7 days'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('缺歷史流水和未知轉帳均清楚標示，店舖流水與統計可查看', (tester) async {
    final api = DashboardApi();
    await tester
        .pumpWidget(MaterialApp(home: MerchantDashboardScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('有 2 筆歷史核銷待核對，金額僅包含已接入流水。'), findsOneWidget);
    expect(find.text('已接入流水可提取'), findsOneWidget);
    expect(find.textContaining('涉及 HK\$90.00'), findsOneWidget);
    expect(find.textContaining('待確認金額不代表已到帳'), findsOneWidget);
    await tester.dragUntilVisible(
        find.text('測試店'), find.byType(Scrollable).first, const Offset(0, -300));
    await tester.ensureVisible(find.text('測試店'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('測試店'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text('狀態：沖回待核對'),
        find.byType(Scrollable).first, const Offset(0, -250));
    expect(find.text('狀態：沖回待核對'), findsOneWidget);
    final ledgerLine = find
        .ancestor(
          of: find.text('狀態：沖回待核對'),
          matching: find.byType(Row),
        )
        .first;
    expect(find.descendant(of: ledgerLine, matching: find.text('HK\$90.00')),
        findsOneWidget);
  });
  testWidgets('餘額讀取失敗時可重試，沒有假零餘額', (tester) async {
    final api = DashboardApi()..fail = true;
    await tester
        .pumpWidget(MaterialApp(home: MerchantDashboardScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('無法讀取餘額'), findsOneWidget);
    expect(find.text('HK\$0.00'), findsNothing);
    api.fail = false;
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(find.text('已接入流水可提取'), findsOneWidget);
  });

  testWidgets(
      'weekly report is read on demand for this shop and preserves a missing percentage',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = DashboardApi();
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: CgTheme.light(merchant: true),
      home: MerchantShopDashboardScreen(
          api: api, shopId: 5, shopName: '測試店', days: 30),
    ));
    await tester.pumpAndSettle();
    expect(api.weeklyRequests, isEmpty);
    await tester.tap(find.text('經營週報'));
    await tester.pumpAndSettle();
    expect(api.weeklyRequests, ['/merchant/shops/5/weekly-report']);
    expect(find.text('最近一週  2026-11-16 – 2026-11-22 (UTC)'), findsOneWidget);
    expect(find.text('再前一週  2026-11-09 – 2026-11-15 (UTC)'), findsOneWidget);
    expect(find.text('+HK\$160.00'), findsOneWidget);
    expect(find.text('50.0%'), findsOneWidget);
    expect(find.text('0.0%'), findsNothing);
    expect(find.byKey(const ValueKey('merchant-weekly-copy')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shop report shows funnel, weekly trend, offers and branches',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = DashboardApi();
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
      home: MerchantShopDashboardScreen(
          api: api, shopId: 5, shopName: '測試店', days: 30),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('merchant-conversion-funnel')), findsOneWidget);
    expect(find.text('同批領券已核銷'), findsOneWidget);
    final scrollable = find.byType(Scrollable).first;
    Future<void> reveal(String label) async {
      await tester.dragUntilVisible(
          find.text(label), scrollable, const Offset(0, -240));
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
    }

    await reveal('按週');
    await tester.tap(find.text('按週'));
    await tester.pumpAndSettle();
    expect(find.text('2026-11-16 – 2026-11-22 · UTC'), findsOneWidget);
    await reveal('HK\$30.00（1/1 筆）');
    await reveal('晚市套餐');
    expect(find.text('領取 2 · 本期核銷 3\n同批領券已核銷 1 · 轉化 50.0%'), findsOneWidget);
    expect(find.text('本期核銷包括之前領取的券；轉化率只計本期領取並完成可對賬核銷的券。'), findsOneWidget);
    await reveal('中環分店');
    await reveal('未記錄分店');
    expect(tester.takeException(), isNull);

    api.activateTrialToken('another-account');
    await tester.pumpAndSettle();
    expect(find.text('測試店'), findsNothing);
    expect(find.text('晚市套餐'), findsNothing);
    expect(find.text('帳戶已切換，請返回並重新開啟報表。'), findsOneWidget);
  });

  testWidgets(
      'low-conversion rows show cohort counts and open exact management targets',
      (tester) async {
    final api = DashboardApi();
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
      home: MerchantShopDashboardScreen(
          api: api, shopId: 5, shopName: '測試店', days: 30),
    ));
    await tester.pumpAndSettle();
    Future<void> open(String label) async {
      final row = find.text(label);
      await tester.dragUntilVisible(
          row, find.byType(Scrollable).first, const Offset(0, -220));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    await open('僅供查看的券');
    expect(find.text('領取多、核銷少'), findsOneWidget);
    expect(api.openedCoupons, isEmpty);
    expect(find.text('同批領券 8 · 同批核銷 1'), findsOneWidget);
    await open('待排查優惠券');
    expect(find.byType(VendorCouponDetail), findsOneWidget);
    expect(api.openedCoupons, [42]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open('待排查套餐');
    expect(find.byKey(const ValueKey('managed-package-12')), findsOneWidget);
    expect(find.byKey(const ValueKey('managed-package-13')), findsNothing);
  });

  testWidgets('switching accounts clears the visible dashboard before reload',
      (tester) async {
    final api = DashboardApi();
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: MerchantDashboardScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('測試店'), findsOneWidget);
    api.pendingDashboard = Completer();
    api.activateTrialToken('another-account');
    await tester.pump();
    expect(find.text('測試店'), findsNothing);
    api.pendingDashboard!.complete({
      'period': {'from': '2026-11-01', 'to': '2026-11-22'},
      'totals': {},
      'shops': [],
    });
    await tester.pumpAndSettle();
    expect(find.text('暫無可查看的店舖。'), findsOneWidget);
  });

  testWidgets(
      'AI zero-compute diagnostics card renders 3D metrics and opens prefilled draft',
      (tester) async {
    final api = _DiagnosticsDashboardApi();
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: MerchantDashboardScreen(api: api)));
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('merchant-ai-diagnostics-card'));
    await tester.dragUntilVisible(
        card, find.byType(Scrollable).first, const Offset(0, -240));
    expect(card, findsOneWidget);
    expect(find.byKey(const ValueKey('merchant-ai-health-score')), findsOneWidget);
    expect(find.textContaining('健康度 74 分'), findsOneWidget);
    expect(find.textContaining('復購率 20.0% · 1/5 位熟客'), findsOneWidget);
    expect(find.textContaining('4.3 ★ (6 評)'), findsOneWidget);
    expect(find.textContaining('待回覆 2'), findsOneWidget);

    final draftBtn = find.byKey(const ValueKey('merchant-insight-draft-action'));
    await tester.dragUntilVisible(
        draftBtn, find.byType(Scrollable).first, const Offset(0, -180));
    await tester.ensureVisible(draftBtn);
    await tester.tap(draftBtn);
    await tester.pumpAndSettle();
    expect(find.text('閒時 75 折快閃堂食券'), findsWidgets);

    await tester.pageBack();
    await tester.pumpAndSettle();
    final replyBtn = find.byKey(const ValueKey('merchant-insight-open-reviews'));
    expect(replyBtn, findsOneWidget);
    expect(find.text('去回覆食評 (2)'), findsOneWidget);
    await tester.ensureVisible(replyBtn);
    await tester.tap(replyBtn);
    await tester.pumpAndSettle();
    expect(find.byType(MerchantReviewsScreen), findsOneWidget);
    expect(find.text('評價管理'), findsOneWidget);
    expect(find.text('待跟進港味真實食評'), findsOneWidget);
  });

  test('formatMerchantDigestText formats server metrics cleanly in ZH and EN',
      () {
    final report = {
      'period': {'from': '2026-12-01', 'to': '2026-12-26'},
      'totals': {
        'claims': 20,
        'redemptions': 8,
        'conversion_rate': 0.4,
        'gross_amount': 1600,
        'net_amount': 1440,
      },
      'shops': [
        {
          'shop_id': 5,
          'shop_name': '茶記冰室',
          'totals': {'redemptions': 8, 'gross_amount': 1600},
        },
      ],
      'top_offers': [
        {
          'offer_name': '雙人下午茶套餐',
          'redemptions': 5,
          'gross_amount': 1000,
        },
      ],
    };
    final zh = formatMerchantDigestText(
      report: report,
      days: 30,
      english: false,
    );
    expect(zh, contains('Coupon!Go 掌櫃經營簡報（近 30 日）'));
    expect(zh, contains('總領券：20 · 總核銷：8 · 核銷率：40.0%'));
    expect(zh, contains('總成交額：HK\$1600.00 · 淨額：HK\$1440.00'));
    expect(zh, contains('1. 茶記冰室 — 核銷 8 · 成交 HK\$1600.00'));
    expect(zh, contains('雙人下午茶套餐'));

    final en = formatMerchantDigestText(
      report: report,
      days: 7,
      english: true,
    );
    expect(en, contains('Coupon!Go Merchant Digest (Last 7 days)'));
    expect(en, contains('Claims: 20 · Redemptions: 8 · Conversion: 40.0%'));
    expect(en, contains('#1 Offer: 雙人下午茶套餐'));
  });

  testWidgets('copy digest button copies formatted report to clipboard',
      (tester) async {
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    final api = DashboardApi();
    addTearDown(api.dispose);
    await tester
        .pumpWidget(MaterialApp(home: MerchantDashboardScreen(api: api)));
    await tester.pumpAndSettle();

    final copyBtn = find.byKey(const ValueKey('merchant-copy-digest'));
    expect(copyBtn, findsOneWidget);
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pumpAndSettle();

    expect(copiedText, isNotNull);
    expect(copiedText, contains('Coupon!Go 掌櫃經營簡報'));
    expect(copiedText, contains('總成交額：HK\$100.00'));
    expect(copiedText, contains('1. 測試店'));
    expect(find.text('已複製經營簡報，可直接貼到群組。'), findsOneWidget);
    expect(find.byKey(const ValueKey('merchant-whatsapp-digest')), findsOneWidget);
  });
}

class _DiagnosticsDashboardApi extends DashboardApi {
  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? query,
  }) async {
    if (path == '/merchant/shops') {
      return {
        'shops': [
          {'id': 5, 'name': '測試店', 'is_owner': true}
        ]
      };
    }
    if (path == '/merchant/reviews') {
      return {
        'shop_id': 5,
        'current_page': 1,
        'total_pages': 1,
        'total': 2,
        'reviews': [
          {
            'id': 501,
            'shop_id': 5,
            'overall': 4.3,
            'taste': 5,
            'ambience': 4,
            'service': 4,
            'user_name': '阿Wing',
            'content': '待跟進港味真實食評',
            'status': 'visible',
            'reply_text': '',
          }
        ],
      };
    }
    if (path == '/merchant/reviews/pending-count') {
      return {'shop_id': 5, 'total': 2};
    }
    return super.get(path, query: query);
  }

  @override
  Future<Map<String, dynamic>> shopRating(int shopId) async =>
      {'overall': 4.3, 'review_count': 6};

  Future<Map<String, dynamic>> vendorShops() async => {
        'items': [
          {'id': 5, 'name': '測試店', 'category_id': 1}
        ],
      };

  @override
  Future<Map<String, dynamic>> merchantDashboard(int days) async {
    final base = await super.merchantDashboard(days);
    return {
      ...base,
      'diagnostics': {
        'engine': 'rule_v1_zero_compute',
        'health_score': 74,
        'health_band': 'steady',
        'dimensions': {
          'conversion': {
            'claims': 10,
            'redeemed_claims': 3,
            'redemptions': 3,
            'rate': 0.30,
            'low_conversion_count': 1,
            'status': 'steady',
          },
          'repeat': {
            'unique_customers': 5,
            'repeat_customers': 1,
            'rate': 0.20,
            'has_stamp_card': true,
            'status': 'steady',
          },
          'rating': {
            'overall': 4.3,
            'taste': 4.7,
            'ambience': 4.2,
            'service': 4.0,
            'review_count': 6,
            'unreplied_reviews': 2,
            'weakest_dimension': 'service',
            'status': 'steady',
          },
        },
        'suggestions': [
          {
            'code': 'boost_offpeak_conversion',
            'dimension': 'conversion',
            'priority': 'high',
            'title_zh': '核銷轉化待提振：增設下午茶／尾市快閃券',
            'title_en': 'Boost conversion with an off-peak flash deal',
            'detail_zh': '本期領券核銷率 30.0%（含 1 款高領低核優惠），建議加推免預約快閃折扣券。',
            'detail_en': 'Cohort conversion is 30.0%. Add a walk-in flash deal.',
            'action_kind': 'draft_coupon',
            'action_label_zh': '一鍵開立閒時 75 折閃購券',
            'action_label_en': 'Draft 25% off flash voucher',
            'draft_coupon': {
              'coupon_name': '閒時 75 折快閃堂食券',
              'name_en': 'Off-Peak 25% Off Flash Coupon',
              'coupon_type': 'Discount',
              'percentage': 75,
              'min_spend': 0,
              'per_user_limit': 1,
              'refund_policy': 'anytime',
              'additional_terms': '限 14:30–17:00 下午茶及 20:30 後尾市堂食使用，免預約。',
            },
          },
          {
            'code': 'improve_rating_and_replies',
            'dimension': 'rating',
            'priority': 'medium',
            'title_zh': '口碑精細化運營：跟進待回覆食評與體驗短板',
            'title_en': 'Reputation focus: reply to reviews',
            'detail_zh': '三維評分中以服務效率（4.0 分）最具提升空間；另有 2 條真實食評待店東回覆。',
            'detail_en': 'Service (4.0★) is your weakest dimension; 2 reviews await reply.',
            'action_kind': 'none',
          },
        ],
      },
    };
  }
}
