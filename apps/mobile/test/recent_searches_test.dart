import 'dart:async';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/screens/customer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class SearchApi extends ApiClient {
  final history = <String>[];
  final suggestionsRequested = <String>[];
  final saved = <String>[];
  final saveResult = Completer<void>();
  int historyReads = 0;

  @override
  Future<List<dynamic>> suggestions(String keyword) async {
    suggestionsRequested.add(keyword);
    return [
      {'kind': 'shop', 'id': 3, 'title': 'Sushi House'},
    ];
  }

  @override
  Future<Map<String, dynamic>> get(String path,
      {Map<String, String>? query}) async {
    switch (path) {
      case '/get-search-history':
        historyReads++;
        return {
          'history': [
            for (final keyword in history) {'search_value': keyword}
          ],
        };
      case '/shop-details':
        return {
          'shop': {'id': 3, 'shop_name': 'Sushi House'},
        };
      default:
        throw StateError('Unexpected GET $path');
    }
  }

  @override
  Future<Map<String, dynamic>> post(String path,
      {Map<String, dynamic>? body, Map<String, String>? query}) async {
    switch (path) {
      case '/search-history':
        final keyword = body!['search_value'] as String;
        saved.add(keyword);
        await saveResult.future;
        history.insert(0, keyword);
      case '/delete-search-history':
        history.clear();
      default:
        throw StateError('Unexpected POST $path');
    }
    return {};
  }
}

void main() {
  testWidgets('result opens while saving and history can rerun and clear',
      (tester) async {
    final api = SearchApi()..activateTrialToken('member');
    final opened = <int>[];
    await tester.pumpWidget(MaterialApp(
      home: SearchScreen(
        api: api,
        onOpenCoupon: (_) => fail('Expected a shop'),
        onOpenShop: (shop) => opened.add(shop.id),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('沒有最近搜尋'), findsOneWidget);

    await tester.enterText(find.byType(TextField), ' sushi ');
    await tester.pumpAndSettle();
    expect(api.suggestionsRequested, ['sushi']);
    expect(api.saved, isEmpty);
    await tester.tap(find.text('Sushi House'));
    await tester.pump();
    expect(api.saved, ['sushi']);
    expect(opened, [3]);

    await tester.tap(find.byTooltip('清除搜尋文字'));
    await tester.pump();
    expect(api.historyReads, 1);
    api.saveResult.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'sushi'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'sushi');
    expect(api.suggestionsRequested, ['sushi', 'sushi']);
    expect(api.saved, ['sushi']);

    await tester.tap(find.byTooltip('清除搜尋文字'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除記錄'));
    await tester.pumpAndSettle();
    expect(api.history, isEmpty);
    expect(find.text('沒有最近搜尋'), findsOneWidget);
    expect(find.byType(ActionChip), findsNothing);
  });

  testWidgets('guests open search results without reading or saving history',
      (tester) async {
    final api = SearchApi();
    final opened = <int>[];
    await tester.pumpWidget(MaterialApp(
      home: SearchScreen(
        api: api,
        onOpenCoupon: (_) => fail('Expected a shop'),
        onOpenShop: (shop) => opened.add(shop.id),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'sushi');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sushi House'));
    await tester.pumpAndSettle();
    expect(opened, [3]);
    expect(api.saved, isEmpty);
    expect(api.historyReads, 0);
  });
}
