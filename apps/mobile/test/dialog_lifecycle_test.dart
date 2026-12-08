import 'package:coupon_go/screens/reviews_admin.dart';
import 'package:coupon_go/screens/withdrawal_review.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin_finance_queues_test.dart' show FinanceQueuesApi;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('反覆開關燈箱可重設起始圖片並滑動', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => showReviewPhotoLightbox(context, ['', ''],
                        initialIndex: 1),
                    child: const Text('相片'))))));
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('相片'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.drag(find.byKey(const ValueKey('review-photo-pager')),
          const Offset(700, 0));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      await tester.tap(find.byTooltip('關閉'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('review-photo-pager')), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('審核確認時切號不提交原帳號單據', (tester) async {
    final api = FinanceQueuesApi();
    await tester
        .pumpWidget(MaterialApp(home: WithdrawalReviewScreen(api: api)));
    await tester.pumpAndSettle();
    final approve = find.text('批准申請');
    await tester.ensureVisible(approve);
    await tester.tap(approve);
    await tester.pumpAndSettle();
    await api.saveToken('different', persist: false);
    await tester.pump();
    await tester
        .tap(find.descendant(of: find.byType(AlertDialog), matching: approve));
    await tester.pumpAndSettle();
    expect(api.writes, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
