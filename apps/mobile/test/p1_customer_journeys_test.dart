import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/app_config.dart';
import 'package:coupon_go/feature_flags.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/account.dart';
import 'package:coupon_go/screens/cashback.dart';
import 'package:coupon_go/screens/customer.dart';
import 'package:coupon_go/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _CustomerApi extends ApiClient {
  _CustomerApi() {
    appConfig.value = const AppConfig(cashbackUnlockDays: 45);
  }

  int? openedShop;
  bool unlocked = false;
  String? reviewText;

  @override
  Future<Map<String, dynamic>> get(String path,
      {Map<String, String>? query}) async {
    if (path == '/cashback') {
      return {
        'pending_balance': unlocked ? 0 : 75,
        'withdrawable_balance': unlocked ? 75 : 0,
        'transactions': [
          {
            'id': 1,
            'merchant_id': 8,
            'shop_name': '灣仔咖啡室',
            'amount': 75,
            'channel': 'dinein',
            'status': unlocked ? 'withdrawable' : 'pending',
            'expires_at': '2030-12-31T18:30:00+00:00',
          },
          {
            'id': 2,
            'merchant_id': 9,
            'shop_name': '網店',
            'amount': 10,
            'channel': 'online',
            'status': 'pending',
            'expected_confirm_at': '2031-01-03T18:30:00Z',
          },
        ],
      };
    }
    if (path == '/shop-details') {
      openedShop = int.parse(query!['shop_id']!);
      return {
        'shop': {
          'id': openedShop,
          'shop_name': '灣仔咖啡室',
          if (reviewText != null) ...{'rating': 5.0, 'review_count': 1},
        },
        'coupons': [
          {'id': 7, 'coupon_name': '咖啡券', 'shop_name': '灣仔咖啡室'},
        ],
        'latest_reviews': [
          if (reviewText != null)
            {'overall': 5, 'content': reviewText, 'verified_use': true},
        ],
      };
    }
    throw StateError('Unexpected request $path');
  }

  @override
  Future<Map<String, dynamic>> post(String path,
      {Map<String, dynamic>? body, Map<String, String>? query}) async {
    expect(path, '/reviews');
    expect(body?['redemption_id'], 24);
    expect(body?['wallet_item_id'], 12);
    expect(body?['images'], isEmpty);
    reviewText = body?['content'] as String?;
    return {
      'review': {'id': 32, 'shop_id': 8}
    };
  }
}

void main() {
  testWidgets(
      'only eligible prices show the badge when the build switch is enabled',
      (tester) async {
    final api = _CustomerApi();
    final eligible = Coupon.fromJson({
      'id': 1,
      'coupon_name': '半價套餐',
      'sale_price': 50,
      'cashback_eligible': true,
    });
    final free = Coupon.fromJson({'id': 2, 'coupon_name': '贈飲券'});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: ListView(children: [
        CouponCard(coupon: eligible, compact: true),
        CouponCard(coupon: free, compact: true),
      ]),
    )));
    const badge = cashbackEnabled ? findsOneWidget : findsNothing;
    expect(find.text('合資格回贈'), badge);

    await tester.pumpWidget(
        MaterialApp(home: CouponDetailScreen(api: api, coupon: eligible)));
    expect(find.text('合資格回贈'), badge);
    expect(find.textContaining('用券後 45 天內'), badge);
  });

  testWidgets(
      'cashback deadline and same-merchant link lead back to the updated balance',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _CustomerApi();
    await tester.pumpWidget(MaterialApp(home: CashbackScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cashback-vault-ticket')), findsOneWidget);
    final cta = find.text('查看同商戶優惠');
    await tester.scrollUntilVisible(cta, 120,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.widgetWithText(TextButton, '查看同商戶優惠'));
    expect(find.text('待解鎖'), findsOneWidget);
    expect(find.textContaining('2031-01-01 02:30（香港時間）'), findsOneWidget);
    expect(find.textContaining('2031-01-04 確認後可提現'), findsOneWidget);
    await tester.tap(cta);
    await tester.pumpAndSettle();
    expect(api.openedShop, 8);
    expect(find.text('咖啡券'), findsOneWidget);
    api.unlocked = true;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(cta, findsNothing);
    expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '提現'))
            .onPressed,
        isNotNull);
  });

  testWidgets(
      'a receipt review refreshes the merchant rating and verified preview',
      (tester) async {
    final api = _CustomerApi();
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => ShopDetailScreen(
                  api: api,
                  shop: Shop.fromJson({'id': 8, 'shop_name': '灣仔咖啡室'}),
                  onOpenCoupon: (_) =>
                      Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => RedemptionSuccessScreen(
                      api: api,
                      redemptionId: 24,
                      item: WalletItem.fromJson({
                        'id': 12,
                        'shop_id': 8,
                        'shop_name': '灣仔咖啡室',
                        'coupon_name': '咖啡券',
                      }),
                    ),
                  )),
                ))));
    await tester.pumpAndSettle();
    expect(find.text('暫無評價'), findsOneWidget);
    final allInToggle = find.byKey(const ValueKey('shop-allin-toggle'));
    await tester.ensureVisible(allInToggle);
    await tester.tap(allInToggle);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('咖啡券'));
    await tester.tap(find.text('咖啡券'));
    await tester.pumpAndSettle();
    expect(find.byType(VerifiedUseBadge), findsOneWidget);
    expect(find.byKey(const ValueKey('redemption-receipt-ticket')), findsOneWidget);
    expect(find.byKey(const ValueKey('redemption-verified-seal')), findsOneWidget);
    await tester.tap(find.text('去評價'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('review-form-ticket')), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '咖啡夠香');
    final submit = find.text('提交評價');
    await tester.scrollUntilVisible(submit, 160,
        scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.widgetWithText(ElevatedButton, '提交評價'));
    await tester.tap(submit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();
    expect(find.text('查看商戶評價'), findsOneWidget);
    expect(find.text('去評價'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('5.0 / 5 · 1 則評價'), findsOneWidget);
    expect(find.text('咖啡夠香'), findsOneWidget);
    expect(find.byType(VerifiedUseBadge), findsOneWidget);
  });
}
