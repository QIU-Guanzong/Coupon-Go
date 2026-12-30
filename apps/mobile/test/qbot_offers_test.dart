import 'dart:async';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/language.dart';
import 'package:coupon_go/main.dart' show HomeShell, buildFavoritesAiPrompt;
import 'package:coupon_go/merchant_usage_data.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/qbot_offers.dart';
import 'package:coupon_go/screens/bargain.dart';
import 'package:coupon_go/screens/coupon_gift.dart' show buildGiftShareMessage;
import 'package:coupon_go/screens/customer.dart';
import 'package:coupon_go/screens/merchant_reviews.dart' show buildMerchantReviewRadar;
import 'package:coupon_go/screens/packages.dart';
import 'package:coupon_go/screens/personal_activity.dart'
    show RecentVisit, VisitKind, buildBrowsingHistoryPrompt;
import 'package:coupon_go/screens/qbot.dart';
import 'package:coupon_go/screens/scan_batch.dart' show extractDistinctBatchCodes, sanitizeBatchCode;
import 'package:coupon_go/screens/vendor.dart' show buildShiftHandoverSummary;
import 'package:coupon_go/screens/vendor_coupon_workspace.dart'
    show buildVendorCouponDiagnostics, isUrgentCoupon;
import 'package:coupon_go/screens/vendor_packages.dart' show buildVendorPackageDiagnostics;
import 'package:coupon_go/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BotApi extends ApiClient {
  Object? offers;
  Map<String, dynamic> lookup = {};
  final reads = <String>[];
  final posts = <String>[];
  final postBodies = <Map<String, dynamic>?>[];
  String answer = 'Here are three offers.';
  double packageTotal = 25;
  int packageStock = 5;
  Map<String, dynamic>? loadedCoupon;

  @override
  Future<Map<String, dynamic>> home({double? lat, double? lng}) async => {};

  @override
  Future<List<dynamic>> packages({int? shopId}) async => [];
  Completer<Map<String, dynamic>>? waitingCoupon;

  @override
  Future<Map<String, dynamic>> post(String path,
      {Map<String, dynamic>? body, Map<String, String>? query}) async {
    posts.add(path);
    postBodies.add(body);
    expect(path, '/qbot/chat');
    return {
      ...lookup,
      'answer': answer,
      if (offers != null) 'offers': offers,
    };
  }

  @override
  Future<Map<String, dynamic>> couponDetails(int id) async {
    reads.add('coupon:$id');
    return waitingCoupon?.future ??
        loadedCoupon ??
        {
          'coupon': {'id': id, 'name': 'Tea coupon', 'shop_name': 'Central Tea', 'remaining': 5}
        };
  }

  @override
  Future<Map<String, dynamic>> packageDetails(int id) async {
    reads.add('package:$id');
    return {
      'package_id': id,
      'name': 'Lunch package',
      'shop_name': 'Bistro',
      'stock_left': packageStock,
      'package_price': packageTotal,
      'original_price': 300,
    };
  }

  @override
  Future<List<dynamic>> bargainCampaigns() async {
    reads.add('campaigns');
    return [
      {
        'id': 68,
        'name': 'Same title',
        'status': 'active',
        'stock_left': 2,
        'expires_at': '2099-01-01T00:00:00Z'
      },
      {
        'id': 69,
        'name': 'Same title',
        'status': 'active',
        'stock_left': 2,
        'expires_at': '2099-01-01T00:00:00Z'
      },
      {
        'id': 70,
        'name': 'Expired event',
        'status': 'active',
        'stock_left': 2,
        'expires_at': '2000-01-01T00:00:00Z'
      },
    ];
  }
}

Map<String, Object> _offer(String kind, int id, String name) => {
      'type': kind,
      'id': id,
      'name': name,
      'shop': 'Shop for $id',
    };
Finder _tile(String kind, int id) =>
    find.byKey(ValueKey('qbot-offer-$kind-$id'));

Future<void> _ask(WidgetTester tester, _BotApi api) async {
  await tester.pumpWidget(LanguageScope(
      language: AppLanguage()..english = true,
      child: MaterialApp(home: QBotScreen(api: api))));
  await tester.enterText(find.byType(TextField), 'What can I browse?');
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Agree and send'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('relaxing a chat lookup keeps district and food exclusions', (tester) async {
    final original = {'package': true, 'district': '旺角', 'walk_in': true,
      'today': true, 'dislikes': ['seafood'], 'people': 2};
    final api = _BotApi()..offers = []..lookup = {
      'shopping_context': original, 'result_kind': 'package', 'relax_one': 'walk_in'};
    await _ask(tester, api);
    final relax = find.byKey(const ValueKey('offer-relax-one'));
    await tester.ensureVisible(relax);
    await tester.tap(relax);
    await tester.pumpAndSettle();
    expect(api.postBodies.last?['shopping_context'], {...original, 'walk_in': false});
  });

  test('offer cards retain the payable amount including cents', () {
    final offers = QBotOffer.parse([for (final (id, price) in [(1, '64.00'), (2, '156.80')])
      {'type': 'package', 'id': id, 'name': 'Lunch', 'shop': '灣仔',
       'price_hkd': '60', 'payable_hkd': price, 'per_person_hkd': price}]);
    expect(offers.map((o) => o.perPerson), [64.0, 156.8]);
    expect(offers.map((o) => o.price), [64.0, 156.8]);
  });

  test('only bounded typed entries are accepted, deduplicated by type and id',
      () {
    final offers = QBotOffer.parse([
      _offer('coupon', 1, 'A'),
      _offer('coupon', 1, 'duplicate'),
      _offer('package', 1, 'same category ID'),
      _offer('unknown', 2, 'bad'),
      {..._offer('bargain', 2, 'bad'), 'id': '2'},
      {'type': 'coupon', 'id': 3, 'name': 'no shop'},
      {},
      4,
      _offer('bargain', 5, 'beyond upper bound'),
    ]);
    expect(offers.map((row) => row.kind),
        [QBotOfferKind.coupon, QBotOfferKind.package]);
    expect(QBotOffer.parse(null), isEmpty);
    expect(QBotOffer.parse([]), isEmpty);
  });

  testWidgets(
      'three cards navigate using exact types and IDs without buying or starting',
      (tester) async {
    final api = _BotApi()
      ..offers = [
        _offer('coupon', 11, 'Tea coupon'),
        _offer('package', 42, 'Lunch package'),
        _offer('bargain', 69, 'Same title'),
      ];
    await _ask(tester, api);
    Future<void> open(String kind, int id) async {
      await tester.ensureVisible(_tile(kind, id));
      await tester.tap(_tile(kind, id));
      await tester.pumpAndSettle();
    }

    Future<void> close() async {
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
    }

    await open('coupon', 11);
    expect(
        tester
            .widget<CouponDetailScreen>(find.byType(CouponDetailScreen))
            .coupon
            .id,
        11);
    await close();
    await open('package', 42);
    expect(
        tester
            .widget<PackageDetailScreen>(find.byType(PackageDetailScreen))
            .packageId,
        42);
    await close();
    await open('bargain', 69);
    expect(
        tester
            .widget<BargainCampaignScreen>(find.byType(BargainCampaignScreen))
            .campaign
            .id,
        69);
    expect(api.reads, ['coupon:11', 'package:42', 'campaigns']);
    expect(api.posts, ['/qbot/chat']);
  });

  testWidgets('signed-in Q仔 passes the loaded wallet item to a sold-out coupon',
      (tester) async {
    final api = _BotApi()
      ..activateTrialToken('customer')
      ..offers = [_offer('coupon', 11, 'Tea coupon')]
      ..loadedCoupon = {
        'coupon': {
          'id': 11,
          'name': 'Tea coupon',
          'remaining': 0,
          'status': 'sold_out'
        },
        'is_claimed': true,
        'presentable_wallet_item': {'id': 80, 'coupon_id': 11, 'status': 1},
      };
    addTearDown(api.dispose);
    await _ask(tester, api);
    await tester.tap(_tile('coupon', 11));
    await tester.pumpAndSettle();
    expect(
        find.widgetWithText(ElevatedButton, 'Show coupon now'), findsOneWidget);
    expect(api.reads, ['coupon:11']);
    expect(api.posts, ['/qbot/chat']);
  });

  testWidgets(
      'comparison card rereads changed price and stock and back keeps chat',
      (tester) async {
    final api = _BotApi()
      ..offers = [_offer('package', 42, 'Lunch package')]
      ..answer = r'Lunch package · HK$199 total, about HK$99.50 per person.';
    final language = AppLanguage()..english = true;
    addTearDown(language.dispose);
    addTearDown(api.dispose);
    await tester.pumpWidget(LanguageScope(
        language: language, child: MaterialApp(home: QBotScreen(api: api))));
    await tester.enterText(find.byType(TextField), 'My dinner draft');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('qbot-compare-packages')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('qbot-compare-budget')), '200');
    await tester.tap(find.byKey(const ValueKey('qbot-compare-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agree and send'));
    await tester.pumpAndSettle();
    expect(api.postBodies.single?['message'],
        r'Compare packages for 2, total budget HK$200');
    expect(find.text(api.answer), findsOneWidget);

    Future<void> openCard() async {
      await tester.ensureVisible(_tile('package', 42));
      await tester.tap(_tile('package', 42));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<PackageDetailScreen>(find.byType(PackageDetailScreen))
              .packageId,
          42);
    }

    api.packageTotal = 220;
    await openCard();
    expect(find.text(formatHkd(220)), findsWidgets);
    expect(find.text(formatHkd(199)), findsNothing);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text(api.answer), findsOneWidget);
    expect(_tile('package', 42), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'My dinner draft');

    api.packageStock = 0;
    await openCard();
    final soldOut = find.widgetWithText(ElevatedButton, 'Sold out');
    expect(tester.widget<ElevatedButton>(soldOut).onPressed, isNull);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text(api.answer), findsOneWidget);
    expect(api.reads, ['package:42', 'package:42']);
    expect(api.posts, ['/qbot/chat']);
  });

  testWidgets('opening in-stock offers shows available actions without sending writes',
      (tester) async {
    final api = _BotApi()..offers = [
      _offer('coupon', 11, 'Tea coupon'),
      _offer('package', 42, 'Lunch package'),
      _offer('bargain', 69, 'Same title'),
    ];
    await _ask(tester, api);
    for (final item in [
      ('coupon', 11, 'Claim now'),
      ('package', 42, 'Buy now'),
      ('bargain', 69, 'Start bargain'),
    ]) {
      await tester.ensureVisible(_tile(item.$1, item.$2));
      await tester.tap(_tile(item.$1, item.$2));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(item.$3, skipOffstage: false));
      await tester.pumpAndSettle();
      final button = find.widgetWithText(ElevatedButton, item.$3);
      expect(button, findsOneWidget);
      expect(tester.widget<ElevatedButton>(button).onPressed, isNotNull);
      expect(api.isLoggedIn, isFalse);
      expect(api.posts, ['/qbot/chat']);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('guest home opens Q仔 and reads an offer without a login wall',
      (tester) async {
    SharedPreferences.setMockInitialValues({'home_qbot_hint_seen_v1': true});
    final api = _BotApi()..offers = [_offer('coupon', 11, 'Tea coupon')];
    expect(api.isLoggedIn, isFalse);
    await tester.pumpWidget(LanguageScope(
      language: AppLanguage()..english = true,
      child: MaterialApp(
        home: HomeShell(
            api: api,
            authed: false,
            vendorMode: false,
            onAuthed: () => fail('must not log in'),
            onLogout: () {},
            onToggleMode: () {}),
        routes: {
          '/qbot': (_) => QBotScreen(api: api),
          '/login': (_) => throw StateError('must not open login'),
        },
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('The shops and offers below are sample data for browsing only.'), findsNothing);
    await tester.tap(find.text('Q仔'));
    await tester.pumpAndSettle();
    expect(find.byType(QBotScreen), findsOneWidget);
    expect(find.text('The shops and offers below are sample data for browsing only.'), findsNothing);
    await tester.enterText(find.byType(TextField), 'What can I browse?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.posts, isEmpty);
    await tester.tap(find.text('Agree and send'));
    await tester.pumpAndSettle();
    expect(find.text('Here are three offers.'), findsOneWidget);
    await tester.tap(_tile('coupon', 11));
    await tester.pumpAndSettle();
    expect(find.byType(CouponDetailScreen), findsOneWidget);
    expect(api.isLoggedIn, isFalse);
    expect(api.posts, ['/qbot/chat']);
  });

  testWidgets('missing and malformed offers preserve plain reply',
      (tester) async {
    for (final offers in [
      null,
      [],
      [
        {'type': 'coupon', 'name': 'no id'}
      ]
    ]) {
      final api = _BotApi()..offers = offers;
      await _ask(tester, api);
      expect(find.text('Here are three offers.'), findsOneWidget);
      expect(find.byType(Card), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('expired bargain does not open or start anything',
      (tester) async {
    final api = _BotApi()..offers = [_offer('bargain', 70, 'Expired event')];
    await _ask(tester, api);
    await tester.tap(_tile('bargain', 70));
    await tester.pumpAndSettle();
    expect(find.byType(BargainCampaignScreen), findsNothing);
    expect(api.posts, ['/qbot/chat']);
  });

  testWidgets('clearing a chat cancels pending card navigation',
      (tester) async {
    final api = _BotApi()
      ..waitingCoupon = Completer<Map<String, dynamic>>()
      ..offers = [_offer('coupon', 11, 'Tea coupon')];
    await _ask(tester, api);
    await tester.tap(_tile('coupon', 11));
    await tester.pump();
    await tester.tap(find.byTooltip('Clear chat'));
    api.waitingCoupon!.complete({
      'coupon': {'id': 11}
    });
    await tester.pumpAndSettle();
    expect(find.byType(CouponDetailScreen), findsNothing);
    expect(find.text('Tea coupon'), findsNothing);
  });

  testWidgets('follow_ups render tactile pills and submit follow-up query on tap',
      (tester) async {
    final api = _BotApi()
      ..lookup = {
        'follow_ups': ['Causeway Bay walk-in', 'Flash deals today'],
      };
    await _ask(tester, api);
    final pill = find.byKey(const ValueKey('qbot-followup-0'));
    expect(pill, findsOneWidget);
    expect(find.text('Causeway Bay walk-in'), findsOneWidget);
    await tester.ensureVisible(pill);
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(api.postBodies.last?['message'], 'Causeway Bay walk-in');
  });

  testWidgets(
      'rich offer decision badges, context origin banner, and mixer slot sync work end-to-end',
      (tester) async {
    final api = _BotApi()
      ..offers = [
        {
          'type': 'package',
          'id': 88,
          'name': 'Harbour Wagyu Lunch Set',
          'shop': 'Central Grill',
          'payable_hkd': '148.00',
          'per_person_hkd': '74.00',
          'original_hkd': '240.00',
          'saving_pct': '38.3',
          'need_booking': false,
          'refund_policy': 'anytime',
          'stock_left': 3,
        }
      ]
      ..lookup = {
        'shopping_context': {
          'package': true,
          'district': '中環',
          'slot': 'lunch',
          'people': 2,
        },
      };

    await tester.pumpWidget(
      LanguageScope(
        language: AppLanguage()..english = true,
        child: MaterialApp(
          home: QBotScreen(
            api: api,
            initialPrompt: 'Compare packages for 2, total budget HK\$200',
            initialLocalLookup: true,
            initialContextLabel: 'Central Grill · Wagyu Set',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('qbot-context-origin-banner')), findsOneWidget);
    expect(api.posts, ['/qbot/chat']);
    expect(find.text('Save 38%'), findsOneWidget);
    expect(find.text('Walk-in'), findsWidgets);
    expect(find.text('Refundable'), findsWidgets);
    expect(find.text('3 left'), findsOneWidget);
    expect(find.text('Lunch'), findsWidgets);
  });

  testWidgets(
      'single filter chip dismiss, odd-party relax button, and deep-action route pill work',
      (tester) async {
    String? pushedRoute;
    final api = _BotApi()
      ..offers = []
      ..lookup = {
        'shopping_context': {
          'package': true,
          'district': '旺角',
          'slot': 'dinner',
          'people': 3,
          'refundable': true,
        },
        'result_kind': 'package',
        'relax_one': 'people',
        'action_route': '/stamps',
      };

    await tester.pumpWidget(
      LanguageScope(
        language: AppLanguage()..english = true,
        child: MaterialApp(
          home: QBotScreen(
            api: api,
            initialPrompt: 'Compare packages for 3',
            initialLocalLookup: true,
          ),
          onGenerateRoute: (settings) {
            pushedRoute = settings.name;
            return MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Navigated')),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1) Flexible party-size relax button appears & clears people on tap
    final relaxBtn = find.byKey(const ValueKey('offer-relax-one'));
    expect(relaxBtn, findsOneWidget);
    expect(find.text('Flexible party size'), findsOneWidget);

    // 2) Single-filter X button removes just the slot filter and re-queries
    final clearSlot = find.byKey(const ValueKey('qbot-clear-ctx-slot'));
    expect(clearSlot, findsOneWidget);
    await tester.tap(clearSlot);
    await tester.pumpAndSettle();
    expect(api.postBodies.last?['shopping_context']?['slot'], isNull);

    // 3) Actionable deep-link navigation pill pushes /stamps
    final deepAction = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('qbot-deep-action-')).last;
    expect(deepAction, findsOneWidget);
    await tester.ensureVisible(deepAction);
    await tester.tap(deepAction);
    await tester.pumpAndSettle();
    expect(pushedRoute, '/stamps');
  });

  test('batch POS code extractor ignores 8-digit HK phones/dates and deduplicates 6-digit codes', () {
    expect(sanitizeBatchCode('123 - 456'), '123456');
    final extracted = extractDistinctBatchCodes(
      'WhatsApp 電話 91234567 訂單 20261229 核銷碼：123-456、234 567、123456 同 345678',
      existingCodes: {'999888'},
      maxCount: 20,
    );
    expect(extracted, ['123456', '234567', '345678']);
  });

  test('merchant review radar computes 3D sub-scores, weakest focus, and unreplied <4-star count', () {
    final reviews = [
      Review.fromJson({
        'id': 1,
        'taste': 5,
        'ambience': 4,
        'service': 3,
        'overall': 3.5,
        'tags': ['牛魔王必試', '湯底濃郁'],
        'reply_text': '',
      }),
      Review.fromJson({
        'id': 2,
        'taste': 5,
        'ambience': 5,
        'service': 4,
        'overall': 4.8,
        'tags': ['牛魔王必試'],
        'reply_text': '多謝支持',
      }),
    ];
    final radar = buildMerchantReviewRadar(reviews, english: false);
    expect(radar, isNotNull);
    expect(radar!.totalCount, 2);
    expect(radar.avgTaste, 5.0);
    expect(radar.avgService, 3.5);
    expect(radar.topPraiseLabel, '牛魔王必試');
    expect(radar.weakestDimensionLabel, '樓面核銷服務');
    expect(radar.pendingUrgentCount, 1);
  });

  testWidgets('walk_in chip dismiss and /wallet deep-action route pill work', (tester) async {
    String? pushedRoute;
    final api = _BotApi()
      ..offers = []
      ..lookup = {
        'shopping_context': {
          'package': true,
          'district': '尖沙咀',
          'walk_in': true,
        },
        'action_route': '/wallet',
      };

    await tester.pumpWidget(
      LanguageScope(
        language: AppLanguage()..english = true,
        child: MaterialApp(
          home: QBotScreen(
            api: api,
            initialPrompt: 'Which of my coupons are expiring soon?',
            initialLocalLookup: true,
          ),
          onGenerateRoute: (settings) {
            pushedRoute = settings.name;
            return MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Wallet opened')),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final clearWalkIn = find.byKey(const ValueKey('qbot-clear-ctx-walk_in'));
    expect(clearWalkIn, findsOneWidget);
    await tester.tap(clearWalkIn);
    await tester.pumpAndSettle();
    expect(api.postBodies.last?['shopping_context']?['walk_in'], isFalse);

    final deepWallet = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('qbot-deep-action-')).last;
    expect(deepWallet, findsOneWidget);
    await tester.ensureVisible(deepWallet);
    await tester.tap(deepWallet);
    await tester.pumpAndSettle();
    expect(pushedRoute, '/wallet');
  });

  test('package filter prompt serializer, vendor package diagnostics, and HK gift greeting formatter work', () {
    final promptZh = buildPackageFilterPrompt(
      areaFilter: '銅鑼灣',
      partyFilter: 2,
      refundableOnly: true,
      mealFilters: {MealFilter.walkIn},
      english: false,
    );
    expect(promptZh, '比較銅鑼灣2人免預約隨時退套餐');

    final diag = buildVendorPackageDiagnostics(
      [
        {
          'id': 1,
          'name': '雙人和牛燒肉餐',
          'status': 'active',
          'stock_left': 2,
          'stock_total': 20,
          'sold_count': 18,
          'original_price': '400',
          'package_price': '360',
          'refund_policy': 'non_refundable',
        },
        {
          'id': 2,
          'name': '午市定食',
          'status': 'sold_out',
          'stock_left': 0,
          'stock_total': 10,
          'original_price': 200,
          'package_price': 150,
        },
        {
          'id': 3,
          'name': '新草稿套餐',
          'status': 'draft',
          'stock_left': 10,
        },
      ],
      english: false,
    );
    expect(diag, isNotNull);
    expect(diag!.lowStockActiveCount, 1);
    expect(diag.soldOutCount, 1);
    expect(diag.draftCount, 1);
    expect(diag.restockAlertCount, 2);
    expect(diag.hasLowAvgDiscount, isTrue);
    expect(diag.bestSellerName, '雙人和牛燒肉餐');

    final giftMsg = buildGiftShareMessage(
      greeting: '生日快樂請食好西',
      offerTitle: '雙人和牛燒肉餐',
      claimUrl: '/#/gift/abc123',
      english: false,
    );
    expect(giftMsg, contains('生日快樂請食好西'));
    expect(giftMsg, contains('雙人和牛燒肉餐'));
    expect(giftMsg, contains('24 小時內'));
  });

  testWidgets('15-cuisine BBQ context chip and /orders/refunds deep-action pill navigate cleanly', (tester) async {
    String? pushedRoute;
    final api = _BotApi()
      ..offers = []
      ..lookup = {
        'shopping_context': {
          'package': true,
          'likes': ['bbq'],
        },
        'action_route': '/orders/refunds',
      };

    await tester.pumpWidget(
      LanguageScope(
        language: AppLanguage()..english = true,
        child: MaterialApp(
          home: QBotScreen(
            api: api,
            initialPrompt: 'Check my orders',
            initialLocalLookup: true,
          ),
          onGenerateRoute: (settings) {
            pushedRoute = settings.name;
            return MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Refunds opened')),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('BBQ'), findsWidgets);
    final deepRefunds = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('qbot-deep-action-')).last;
    expect(deepRefunds, findsOneWidget);
    await tester.ensureVisible(deepRefunds);
    await tester.tap(deepRefunds);
    await tester.pumpAndSettle();
    expect(pushedRoute, '/orders/refunds');
  });

  test(
      'V52-V54 lifecycle prompts, bargain rally presets, vendor coupon diagnostics, and shift handover slip work',
      () {
    final historyPrompt = buildBrowsingHistoryPrompt(
      const [
        RecentVisit(VisitKind.shop, 1, '銅鑼灣和牛燒肉'),
        RecentVisit(VisitKind.coupon, 2, '午市半價現金券'),
      ],
      english: false,
    );
    expect(historyPrompt, contains('「銅鑼灣和牛燒肉」'));
    expect(historyPrompt, contains('「午市半價現金券」'));

    final favPrompt = buildFavoritesAiPrompt(
      shopNames: const ['尖沙咀壽司屋'],
      couponNames: const ['晚市85折券'],
      english: false,
    );
    expect(favPrompt, contains('「尖沙咀壽司屋」'));
    expect(favPrompt, contains('「晚市85折券」'));

    expect(kBargainRallyPresets.length, 4);
    final rallyMsg = buildBargainInviteMessage(
      presetId: 'dinner',
      campaignName: '雙人極上火鍋餐',
      shopName: '旺角火鍋館',
      originalPrice: 398,
      currentPrice: 268,
      floorPrice: 198,
      remainingToFloor: 70,
      shareLink: '/#/bargain/9',
      english: false,
    );
    expect(rallyMsg, contains('約飯夾單開餐'));
    expect(rallyMsg, contains('雙人極上火鍋餐'));
    expect(rallyMsg, contains('/#/bargain/9'));

    final nowUtc = DateTime.utc(2026, 12, 29, 4, 0);
    final couponRows = [
      {
        'id': 10,
        'status': 'active',
        'remaining': 3,
        'downloads': 20,
        'used_count': 8,
        'valid_to': '2026-12-30T10:00:00Z',
      },
      {
        'id': 11,
        'status': 'sold_out',
        'remaining': 0,
        'downloads': 15,
        'used_count': 7,
        'valid_to': '2027-02-01T00:00:00Z',
      },
      {
        'id': 12,
        'status': 'draft',
        'remaining': 50,
        'downloads': 0,
        'used_count': 0,
      },
    ];
    expect(isUrgentCoupon(couponRows[0], nowUtc: nowUtc), isTrue);
    expect(isUrgentCoupon(couponRows[1], nowUtc: nowUtc), isTrue);
    expect(isUrgentCoupon(couponRows[2], nowUtc: nowUtc), isFalse);
    final cDiag = buildVendorCouponDiagnostics(
      couponRows,
      english: false,
      nowUtc: nowUtc,
    );
    expect(cDiag, isNotNull);
    expect(cDiag!.activeCount, 1);
    expect(cDiag.lowStockActiveCount, 1);
    expect(cDiag.soldOutCount, 1);
    expect(cDiag.expiring72hCount, 1);
    expect(cDiag.urgentCount, 2);
    expect(cDiag.redemptionRatePct, 43);

    final handover = buildShiftHandoverSummary(
      [
        {
          'coupon_name': '門市午餐',
          'shop_name': '中環總店',
          'revoked': false,
        },
        {
          'coupon_name': '門市午餐',
          'shop_name': '中環總店',
          'revoked': false,
        },
        {
          'coupon_name': '晚市現金券',
          'shop_name': '銅鑼灣分店',
          'revoked': true,
        },
      ],
      scopeLabel: '2026-12-29 至 2026-12-29',
      english: false,
    );
    expect(handover, isNotNull);
    expect(handover!.activeCount, 2);
    expect(handover.revokedCount, 1);
    expect(handover.shopCount, 2);
    expect(handover.topCouponName, '門市午餐');
    expect(handover.clipboardText, contains('收銀交班核銷摘要'));
  });

  test('V57-V59 area normalization, detail/category/limited prompts, recovery sanitizer, usage funnel & settlement ledger', () {
    // V57: HK macro-region & address district normalization aligned with qbot_places.py
    expect(normalizeHkAreaForQBot('香港'), '香港島');
    expect(normalizeHkAreaForQBot('香港', english: true), 'Hong Kong Island');
    expect(
      normalizeHkAreaForQBot('香港', address: '銅鑼灣軒尼詩道 500 號希慎廣場'),
      '銅鑼灣',
    );
    expect(
      normalizeHkAreaForQBot('九龍', address: 'Harbour City, Canton Rd', english: true),
      'Tsim Sha Tsui',
    );

    expect(
      buildCouponDetailQBotPrompt(
        couponName: '午市特選',
        areaName: '香港',
        categoryName: '日本菜',
        address: '銅鑼灣駱克道',
        isLimitedTime: false,
        english: false,
      ),
      '銅鑼灣日本菜有咩精選優惠？',
    );
    expect(
      buildCouponDetailQBotPrompt(
        couponName: '限時搶購券',
        areaName: '香港',
        address: '中環皇后大道中',
        isLimitedTime: true,
        english: true,
      ),
      'Flash deals in Central',
    );
    expect(
      buildCategoryQBotPrompt('火鍋', 'Hotpot', english: false),
      '附近火鍋有咩精選優惠？',
    );
    expect(
      buildCategoryQBotPrompt(
        '飲食',
        'Food & Drink',
        sampleArea: '香港',
        sampleAddress: '灣仔利東街',
        english: true,
      ),
      'Offers for Food & Drink in Wan Chai?',
    );
    expect(buildLimitedTimeQBotPrompt('offpeak', english: false), '下午茶限時優惠');
    expect(buildLimitedTimeQBotPrompt('late', english: true), 'Flash deals ending today');

    // V58: Merchant POS recovery query sanitizer
    expect(sanitizeRecoveryQuery('+852 9123-4567', 'phone'), '91234567');
    expect(sanitizeRecoveryQuery('00852 6123 4567', 'phone'), '61234567');
    expect(sanitizeRecoveryQuery('91234567', 'phone'), '91234567');
    expect(sanitizeRecoveryQuery('Order #1024', 'order_id'), '1024');
    expect(sanitizeRecoveryQuery('ORD-88', 'order_id'), '88');
    expect(sanitizeRecoveryQuery('0', 'order_id'), '');
    expect(sanitizeRecoveryQuery('兌換碼 043 987', 'code_suffix'), '043987');
    expect(sanitizeRecoveryQuery('AB-1234-5678', 'code_suffix'), '345678');

    // V58: Zero-HTTP MerchantUsageData funnel advisor (strictly avoids duplicate row phrases)
    const usageData = MerchantUsageData(
      '2026-12-01',
      '2026-12-30',
      UsageCounts(60, 15),
      [
        ShopUsage(1, '中環總店', UsageCounts(40, 15)),
        ShopUsage(2, '旺角分店', UsageCounts(20, 0)),
      ],
    );
    final funnel = buildMerchantUsageFunnelSummary(usageData, days: 30, english: false);
    expect(funnel.conversionPct, closeTo(25.0, 0.01));
    expect(funnel.topShopName, '中環總店');
    expect(funnel.topShopRedemptions, 15);
    expect(funnel.zeroRedemptionShops, 1);
    expect(funnel.headline.contains('領券次數:'), isFalse);
    expect(funnel.headline.contains('可對賬核銷:'), isFalse);

    // V59: Admin backlog digest & SettlementsScreen page financial ledger
    final digest = buildAdminOverviewDigest(
      role: 'finance',
      invoicesPending: 2,
      discrepanciesOpen: 3,
      reviewsDisputed: 1,
      settlementsByStatus: {'pending': 4, 'paid': 9},
      english: false,
    );
    expect(digest, contains('待處理總數：6 項'));
    expect(digest, contains('paid=9, pending=4'));

    final ledger = summarizeSettlementRows(
      [
        {
          'id': 11,
          'gross_amount': 1200.0,
          'commission': 120.0,
          'net_amount': 1080.0,
          'outstanding_net': 1080.0,
          'status': 'pending',
          'period': '2026-12',
        },
        {
          'id': 12,
          'gross_amount': 800.0,
          'commission': 80.0,
          'net_amount': 720.0,
          'outstanding_net': 0.0,
          'status': 'paid',
          'period': '2026-12',
        },
      ],
      merchantView: false,
      english: false,
    );
    expect(ledger.count, 2);
    expect(ledger.grossTotal, 2000.0);
    expect(ledger.commissionTotal, 200.0);
    expect(ledger.netTotal, 1800.0);
    expect(ledger.pendingCount, 1);
    expect(ledger.copySlip, contains(r'HK$1800.00'));
  });
}
