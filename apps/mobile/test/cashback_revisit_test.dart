import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/screens/cashback.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RevisitApi extends ApiClient {
  _RevisitApi({this.enabled = true});
  final bool enabled;
  @override
  Future<Map<String, dynamic>> cashback() async => {
        'cashback_enabled': enabled,
        'transactions': [
          {
            'id': 8,
            'merchant_id': 4,
            'shop_name': '同店',
            'amount': 6.2,
            'status': 'pending',
            'channel': 'dinein',
            'expires_at': '2030-12-31T16:05:00'
          },
          {
            'id': 9,
            'merchant_id': 5,
            'amount': 4,
            'status': 'void',
            'channel': 'dinein'
          },
        ],
      };
}

void main() {
  testWidgets(
      'only a pending dine-in reward offers a revisit, with HK deadline',
      (tester) async {
    await tester
        .pumpWidget(MaterialApp(home: CashbackScreen(api: _RevisitApi())));
    await tester.pumpAndSettle();
    final reminder = find.textContaining('2031-01-01 00:05（香港時間）');
    await tester.scrollUntilVisible(reminder, 180,
        scrollable: find.byType(Scrollable).first);
    expect(tester.widget<Text>(reminder).data, contains('同店再用券'));
    expect(find.text('查看同商戶優惠'), findsOneWidget);
  });
  testWidgets(
      'a closed cashback programme retains history and hides the revisit action',
      (tester) async {
    await tester.pumpWidget(
        MaterialApp(home: CashbackScreen(api: _RevisitApi(enabled: false))));
    await tester.pumpAndSettle();
    final merchant = find.text('同店');
    await tester.scrollUntilVisible(merchant, 180,
        scrollable: find.byType(Scrollable).first);
    expect(merchant, findsOneWidget);
    expect(find.text('查看同商戶優惠'), findsNothing);
    expect(find.textContaining('同店再用券'), findsNothing);
  });
}
