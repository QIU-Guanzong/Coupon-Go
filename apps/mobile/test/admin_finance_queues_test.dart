import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/screens/admin_v2.dart';
import 'package:coupon_go/screens/withdrawal_review.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const paymentReference = 'FPS-2026-HK-West-00000000000000051';

class FinanceQueuesApi extends ApiClient {
  final reads = <Map<String, String>>[];
  final writes = <String>[];
  final bodies = <Map<String, dynamic>>[];
  bool resolved = false;

  @override
  Future<Map<String, dynamic>> get(String path,
      {Map<String, String>? query}) async {
    reads.add({'path': path, ...?query});
    if (path.endsWith('/withdrawals')) {
      return {
        'withdrawals': [
          {
            'id': 51,
            'amount': 19.25,
            'events': [
              {'status': 'paid', 'detail': paymentReference}
            ]
          },
        ],
        'summary': {
          'paid': {'count': 51, 'amount': 1000.50}
        }
      };
    }
    if (path.endsWith('/disputes')) {
      final filtered = query?['review_id'] != null;
      return {
        'reviews': [
          if (!filtered || !resolved)
            {
              'id': filtered || query?['page'] == '2' ? 51 : 52,
              'content': '服務評價',
              'dispute_reason': '核對內容'
            }
        ],
        'total_pages': filtered ? 1 : 2
      };
    }
    if (path.endsWith('/reports')) {
      return {
        'reports': [
          {
            'id': 8,
            'shop_name': '灣仔店',
            'period': '2026-12',
            'discrepancy_count': 2,
            'redemption_count': 2,
            'settlement_line_count': 0
          }
        ]
      };
    }
    if (path.endsWith('/reports/8')) {
      return {
        'report': {
          'settlement_id': 123456789,
          'discrepancies': [
            {
              'redemption_id': 51,
              'status': 'open',
              'expected_amount': 20,
              'actual_amount': 0
            },
            {
              'redemption_id': 512,
              'status': 'resolved',
              'expected_amount': 40,
              'actual_amount': 40
            },
          ]
              .where((row) =>
                  (query?['status'] == null ||
                      row['status'] == query!['status']) &&
                  (query?['redemption_id'] == null ||
                      '${row['redemption_id']}' == query!['redemption_id']))
              .toList()
        }
      };
    }
    throw StateError(path);
  }

  @override
  Future<Map<String, dynamic>> post(String path,
      {Map<String, dynamic>? body, Map<String, String>? query}) async {
    writes.add(path);
    bodies.add({...?body});
    resolved = true;
    return {'message': '已處理'};
  }
}

void main() {
  String? copied;
  setUp(() {
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      },
    );
  });
  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));

  testWidgets('提现查詢由 API 處理並能複製完整申請及付款參考號', (tester) async {
    final api = FinanceQueuesApi();
    await tester
        .pumpWidget(MaterialApp(home: WithdrawalReviewScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('withdrawal-queue-search')), 'West-000');
    await tester.pumpAndSettle();
    expect(api.reads.last['q'], 'West-000');
    expect(find.textContaining('51 筆 · HK\$1000.50'), findsOneWidget);
    for (final entry in {
      'withdrawal-copy-id-51': '51',
      'withdrawal-copy-ref-51': paymentReference
    }.entries) {
      final button = find.byKey(ValueKey(entry.key));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      expect(copied, entry.value);
    }
  });

  testWidgets('批准、登記付款及解除預留均須確認', (tester) async {
    final api = FinanceQueuesApi();
    await tester
        .pumpWidget(MaterialApp(home: WithdrawalReviewScreen(api: api)));
    await tester.pumpAndSettle();
    for (final action in [
      ('批准申請', '批准申請', 'approved', ''),
      ('記錄失敗', '解除提現預留', 'failed', '銀行退回'),
      ('登記已付款', '登記已付款', 'paid', paymentReference),
    ]) {
      if (action.$3 == 'paid') {
        await tester.ensureVisible(find.widgetWithText(ChoiceChip, '待付款'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, '待付款'));
        await tester.pumpAndSettle();
      }
      final before = api.writes.length;
      final button = find.text(action.$1);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(api.writes.length, before);
      final dialog = find.byType(AlertDialog);
      if (action.$4.isNotEmpty) {
        final confirm = find.descendant(
            of: dialog, matching: find.widgetWithText(FilledButton, action.$2));
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        await tester.enterText(
            find.descendant(of: dialog, matching: find.byType(TextField)),
            action.$4);
        await tester.pump();
      }
      await tester
          .tap(find.descendant(of: dialog, matching: find.text(action.$2)));
      await tester.pumpAndSettle();
      expect(api.writes.length, before + 1);
      expect(api.writes.last, '/admin/withdrawals/51');
      expect(api.bodies.last, {'status': action.$3, 'detail': action.$4});
    }
  });

  testWidgets('按商戶和期間進報告，核銷號與處理狀態可合用', (tester) async {
    final api = FinanceQueuesApi();
    await tester.pumpWidget(MaterialApp(home: ReconciliationScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '3');
    await tester.enterText(find.byType(TextField).last, '2026-12');
    await tester.tap(find.text('查找報告'));
    await tester.pumpAndSettle();
    expect(api.reads.last, containsPair('period', '2026-12'));
    expect(api.reads.last, containsPair('shop_id', '3'));
    await tester.tap(find.textContaining('#8 · 灣仔店'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('結算 #123456789'));
    await tester.pump();
    expect(copied, '123456789');
    await tester.tap(find.byKey(const ValueKey('recon-open-only')));
    await tester.pumpAndSettle();
    expect(find.textContaining('核銷 #512'), findsNothing);
    await tester.enterText(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextField)),
        '512');
    await tester.pumpAndSettle();
    expect(find.text('沒有符合的差異'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '已處理'));
    await tester.pumpAndSettle();
    expect(api.reads.last, containsPair('status', 'resolved'));
    expect(api.reads.last, containsPair('redemption_id', '512'));
    expect(find.textContaining('核銷 #512'), findsOneWidget);
  });

  testWidgets('申訴翻頁、按評價號搜尋及處理後保留查詢', (tester) async {
    final api = FinanceQueuesApi();
    await tester.pumpWidget(MaterialApp(home: ReviewDisputesScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一頁'));
    await tester.pumpAndSettle();
    expect(api.reads.last['page'], '2');
    await tester.enterText(find.byKey(const ValueKey('dispute-search')), '51');
    await tester.pumpAndSettle();
    expect(api.reads.last['page'], '1');
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('申訴成立（隱藏）'));
    await tester.pumpAndSettle();
    expect(api.writes.single, '/reviews/51/resolve');
    expect(api.reads.last['review_id'], '51');
    expect(find.text('暫時沒有申訴中的評價'), findsOneWidget);
  });
}
