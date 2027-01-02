import 'dart:io';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/feature_flags.dart';
import 'package:coupon_go/language.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/packages.dart';
import 'package:coupon_go/screens/qbot.dart';
import 'package:coupon_go/theme.dart' show formatHkd;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _AaSplitApi extends ApiClient {
  _AaSplitApi() : super(baseUrl: 'https://example.test/coupongo');

  Map<String, dynamic> get _pkgPayload => {
        'id': 88,
        'name': '海膽和牛二人餐',
        'shop_id': 9,
        'shop_name': '櫻花壽司屋',
        'package_price': 388,
        'original_price': 520,
        'person_count': 2,
        'stock_left': 10,
        'status': 'active',
        'refund_policy': 'anytime',
        'valid_from': '2026-12-01T00:00:00Z',
        'valid_to': '2028-12-01T00:00:00Z',
        'usage_rules': {
          'need_booking': false,
          'service_charge_note': '免加一服務費',
        },
        'offer_decision': {
          'today': true,
          'available_now': true,
          'walk_in': true,
          'no_service': true,
          'fees_confirmed': true,
          'required_extra': 0,
          'service_charge': 0,
          'total_hkd': 388,
          'per_person_hkd': 194,
          'optional_extras': [],
        },
        'items': [
          {'name': '海膽刺身拼盤', 'qty': 1},
        ],
        'branches': [
          {'branch_name': '銅鑼灣旗艦店', 'address': '軒尼詩道 500 號'},
        ],
      };

  @override
  Future<Map<String, dynamic>> packageDetails(int id) async => _pkgPayload;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? query,
  }) async =>
      {
        if (publicTrial) 'share_key': '0123456789abcdef01234567',
        'package': _pkgPayload,
      };
}

class _TwelveTurnQBotApi extends ApiClient {
  int _turn = 0;

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    _turn++;
    return {
      'answer': '第 $_turn 則回覆：銅鑼灣推薦好店。',
      'offers': const [],
    };
  }
}

void main() {
  test('buildPackageAaSplitSpec covers waived, surcharge, multi-set & bilingual', () {
    final waivedPkg = Package.fromJson({
      'id': 1,
      'name': '免加一二人餐',
      'shop_name': '港式小廚',
      'package_price': 388,
      'original_price': 520,
      'person_count': 2,
      'offer_decision': {
        'today': true,
        'walk_in': true,
        'no_service': true,
        'fees_confirmed': true,
        'required_extra': 0,
        'service_charge': 0,
        'total_hkd': 388,
        'per_person_hkd': 194,
      },
    });
    final zhWaived = buildPackageAaSplitSpec(
      pkg: waivedPkg,
      diners: 2,
      shareLink: Uri.parse('https://gavin.astock.top/coupongo/#/package/1'),
      english: false,
    );
    expect(zhWaived.totalBillHkd, 388);
    expect(zhWaived.perDinerHkd, 194);
    expect(zhWaived.feeBasisNote, contains('已包免加一'));
    expect(zhWaived.collectMessage, contains('PayMe / FPS'));
    expect(zhWaived.collectMessage, contains('https://gavin.astock.top/coupongo/#/package/1'));
    expect(zhWaived.collectMessage.contains('✨'), isFalse);

    final surchargePkg = Package.fromJson({
      'id': 2,
      'name': '豪華火鍋二人餐',
      'shop_name': '老香港打邊爐',
      'package_price': 388,
      'original_price': 500,
      'person_count': 2,
      'offer_decision': {
        'today': true,
        'walk_in': false,
        'no_service': false,
        'fees_confirmed': true,
        'required_extra': 38.80,
        'service_charge': 38.80,
        'total_hkd': 426.80,
        'per_person_hkd': 213.40,
      },
    });
    final zhSurcharge = buildPackageAaSplitSpec(
      pkg: surchargePkg,
      diners: 2,
      english: false,
    );
    expect(zhSurcharge.totalBillHkd, closeTo(426.80, 0.001));
    expect(zhSurcharge.perDinerHkd, closeTo(213.40, 0.001));
    expect(zhSurcharge.feeBasisNote, contains(formatHkd(38.80)));

    final multiSetExtra = buildPackageAaSplitSpec(
      pkg: surchargePkg,
      diners: 5,
      sets: 2,
      english: true,
    );
    expect(multiSetExtra.totalBillHkd, closeTo(853.60, 0.001));
    expect(multiSetExtra.perDinerHkd, closeTo(170.72, 0.001));
    expect(multiSetExtra.feeBasisNote, contains('extra headcount tea/add-ons'));
    expect(multiSetExtra.collectMessage, contains('[Coupon!Go AA Bill Split]'));
    expect(multiSetExtra.collectMessage, contains('Sets: 2 (serves 4) · Split 5 ways'));
  });

  testWidgets('PackageDetailScreen AA split works at 320x740 @ 1.6x zoom and copies slip',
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

    final api = _AaSplitApi();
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
            home: PackageDetailScreen(api: api, packageId: 88),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final card = find.byKey(const ValueKey('package-aa-split-card'));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('package-aa-per-diner'))).data,
      formatHkd(194),
    );

    final plus = find.byKey(const ValueKey('package-aa-plus'));
    await tester.ensureVisible(plus);
    await tester.tap(plus);
    await tester.pumpAndSettle();
    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('package-aa-per-diner'))).data,
      formatHkd(97),
    );

    final sets2 = find.byKey(const ValueKey('package-aa-sets-2'));
    await tester.ensureVisible(sets2);
    await tester.tap(sets2);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('package-aa-per-diner'))).data,
      formatHkd(194),
    );

    final copyBtn = find.byKey(const ValueKey('package-aa-copy-btn'));
    await tester.ensureVisible(copyBtn);
    await tester.tap(copyBtn);
    await tester.pumpAndSettle();
    expect(copied, contains('【Coupon!Go 飯局 AA 夾錢單】'));
    expect(copied, contains('櫻花壽司屋 — 海膽和牛二人餐'));
    expect(copied, contains('份數：2 份'));
    expect(copied, contains(formatHkd(776)));
    expect(copied, contains('PayMe / FPS'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('QBotScreen uses lazy ListView.builder with RepaintBoundary across 12 turns',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final api = _TwelveTurnQBotApi();
    addTearDown(api.dispose);
    final language = AppLanguage()..english = false;
    addTearDown(language.dispose);

    await tester.pumpWidget(
      LanguageScope(
        language: language,
        child: MaterialApp(home: QBotScreen(api: api)),
      ),
    );
    await tester.pumpAndSettle();

    final listFinder = find.byKey(const ValueKey('qbot-chat-list'));
    expect(listFinder, findsOneWidget);
    final listWidget = tester.widget<ListView>(listFinder);
    expect(listWidget.childrenDelegate, isA<SliverChildBuilderDelegate>());

    for (var i = 1; i <= 6; i++) {
      await tester.enterText(find.byType(TextField), '查詢 $i');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('qbot-send')));
      await tester.pumpAndSettle();
      if (i == 1) {
        await tester.tap(find.text('同意並送出'));
        await tester.pumpAndSettle();
      }
    }

    // After scrolling down across 6 turns (12 messages), ListView.builder lazily
    // unmounts header item 0 (ActionChips) beyond cacheExtent, proving virtualization.
    expect(find.byType(ActionChip), findsNothing);
    expect(
      find.descendant(of: listFinder, matching: find.byType(RepaintBoundary)),
      findsWidgets,
    );
    final delegate =
        tester.widget<ListView>(listFinder).childrenDelegate as SliverChildBuilderDelegate;
    expect(delegate.childCount, 14);
    expect(find.text('第 6 則回覆：銅鑼灣推薦好店。'), findsOneWidget);

    await tester.drag(listFinder, const Offset(0, 1200));
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsNWidgets(4));
  });

  test('every IconButton in lib/ declares a non-empty tooltip', () {
    final libDir = Directory('lib');
    expect(libDir.existsSync(), isTrue);
    final missing = <String>[];
    final iconBtnRe = RegExp(r'\bIconButton\s*\(');
    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      for (final match in iconBtnRe.allMatches(source)) {
        var depth = 0;
        var end = match.end - 1;
        for (var i = match.end - 1; i < source.length; i++) {
          final ch = source[i];
          if (ch == '(') {
            depth++;
          } else if (ch == ')') {
            depth--;
            if (depth == 0) {
              end = i;
              break;
            }
          }
        }
        final call = source.substring(match.start, end + 1);
        if (!RegExp(r'\btooltip\s*:').hasMatch(call)) {
          final line = '\n'.allMatches(source.substring(0, match.start)).length + 1;
          missing.add('${entity.path}:$line');
        }
      }
    }
    expect(missing, isEmpty, reason: 'IconButtons missing tooltip: $missing');
  });
}
