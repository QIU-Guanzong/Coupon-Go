import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/language.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/bargain.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _BargainDetailApi extends ApiClient {
  @override
  Future<Map<String, dynamic>> bargainSession(int sessionId) async => {
        'session_id': sessionId,
        'campaign_id': 1,
        'status': 'active',
        'current_price': 78,
        'floor_price': 50,
        'original_price': 100,
        'helper_count': 2,
        'helper_limit': 5,
        'seconds_left': 3600,
        'is_owner': true,
        'campaign': {
          'id': 1,
          'name': '雙人烤肉砍價',
          'shop_name': '炭火燒肉屋',
          'person_count': 2,
          'original_price': 100,
          'floor_price': 50,
        },
      };
}

void main() {
  testWidgets('bargain start stays actionable for in-stock offers', (tester) async {
    final language = AppLanguage();
    final api = ApiClient();
    final campaign = BargainCampaign.fromJson({
      'id': 1, 'name': '示例砍價', 'shop_name': '示例店',
      'stock_left': 5, 'original_price': 100, 'floor_price': 50,
    });
    await tester.pumpWidget(LanguageScope(language: language,
      child: MaterialApp(home: BargainCampaignScreen(api: api, campaign: campaign))));
    final action = find.widgetWithText(ElevatedButton,
      '立即發起砍價');
    await tester.scrollUntilVisible(action, 300);
    await tester.pumpAndSettle();
    expect(action, findsOneWidget);
    expect(tester.widget<ElevatedButton>(action).onPressed, isNotNull);
    expect(find.textContaining('不會扣款'), findsOneWidget);
    expect(find.byKey(const ValueKey('bargain-milestone-gauge')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    language.dispose();
    api.dispose();
  });

  testWidgets('bargain detail renders tactile session ticket and live seal',
      (tester) async {
    final language = AppLanguage();
    final api = _BargainDetailApi();
    await tester.pumpWidget(LanguageScope(
      language: language,
      child: MaterialApp(home: BargainDetailScreen(api: api, sessionId: 9)),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bargain-session-ticket')), findsOneWidget);
    expect(find.byKey(const ValueKey('bargain-status-seal')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    language.dispose();
    api.dispose();
  });
}
