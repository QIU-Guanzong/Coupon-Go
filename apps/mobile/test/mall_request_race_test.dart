import 'dart:async';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/screens/points_mall.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MallRaceApi extends ApiClient {
  final reads = <Completer<Map<String, dynamic>>>[];
  final categories = <String?>[];
  final redemption = Completer<Map<String, dynamic>>();
  int writes = 0;

  @override
  bool get isLoggedIn => true;

  @override
  Future<Map<String, dynamic>> pointsMall(
      {String? category, String? q, String sort = 'recommended'}) {
    categories.add(category);
    final read = Completer<Map<String, dynamic>>();
    reads.add(read);
    return read.future;
  }

  @override
  Future<Map<String, dynamic>> redeemMallItem(int itemId) {
    writes++;
    return redemption.future;
  }

  void finish(int index, String title) => reads[index].complete({
        'balance': 200,
        'items': [
          {'id': index + 1, 'title': title, 'points_cost': 20, 'stock_left': 3},
        ],
      });
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('舊搜尋不覆蓋新分類，等待期間保留商品', (tester) async {
    final api = MallRaceApi();
    await tester.pumpWidget(MaterialApp(home: PointsMallScreen(api: api)));
    api.finish(0, '原有商品');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '茶');
    await tester.pump(const Duration(milliseconds: 310));
    expect(find.text('原有商品'), findsOneWidget);
    await tester.tap(find.text('美食飲品'));
    await tester.pump();
    expect(api.categories, ['all', 'all', 'food']);
    api.finish(2, '新分類商品');
    await tester.pump();
    api.finish(1, '過時搜尋');
    await tester.pumpAndSettle();
    expect(find.text('新分類商品'), findsOneWidget);
    expect(find.text('過時搜尋'), findsNothing);
  });

  testWidgets('切換 API 及同一 API 切號後忽略延遲結果', (tester) async {
    final old = MallRaceApi();
    final api = MallRaceApi();
    await tester.pumpWidget(MaterialApp(home: PointsMallScreen(api: old)));
    await tester.pumpWidget(MaterialApp(home: PointsMallScreen(api: api)));
    await api.saveToken('second', persist: false);
    await tester.pump();
    api.finish(1, '本人商品');
    await tester.pump();
    api.finish(0, '上一帳號商品');
    old.finish(0, '舊站商品');
    await tester.pumpAndSettle();
    expect(find.text('本人商品'), findsOneWidget);
    expect(find.text('上一帳號商品'), findsNothing);
    expect(find.text('舊站商品'), findsNothing);
  });

  testWidgets('兌換彈層中切號會移除舊帳號的商品和操作', (tester) async {
    final api = MallRaceApi();
    await tester.pumpWidget(MaterialApp(home: PointsMallScreen(api: api)));
    api.finish(0, '舊帳號禮品');
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text('舊帳號禮品').hitTestable(),
        find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('舊帳號禮品'));
    await tester.pumpAndSettle();
    await api.saveToken('another', persist: false);
    await tester.pump();
    api.finish(1, '新帳號禮品');
    await tester.pumpAndSettle();
    expect(find.text('立即兌換'), findsNothing);
    expect(find.text('舊帳號禮品'), findsNothing);
    await tester.tap(find.text('登入狀態已變更，關閉'));
    await tester.pumpAndSettle();
    expect(api.writes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('提交後關閉彈層，延遲失敗不回寫已關閉的彈層', (tester) async {
    final api = MallRaceApi();
    await tester.pumpWidget(MaterialApp(home: PointsMallScreen(api: api)));
    api.finish(0, '兌換商品');
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text('兌換商品').hitTestable(),
        find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('兌換商品'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('立即兌換'));
    await tester.pump();
    expect(api.writes, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    api.redemption.completeError(ApiException(502, '連線中斷'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('連線中斷'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
