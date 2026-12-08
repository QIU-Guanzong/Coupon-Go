import 'dart:async';

import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/customer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _ClaimApi extends ApiClient {
  int claims = 0;
  final pages = <int>[];
  final qrRequests = <int>[];
  bool alreadyClaimed = false;
  bool supportsDirectPresentation = true;
  int? availableItem;
  bool redeemed = false;
  bool detailFails = false;
  int remaining = 3;
  String? claimError;
  Completer<Map<String, dynamic>>? pendingClaim;

  @override
  Future<Map<String, dynamic>> couponDetails(int id) async {
    if (detailFails) throw Exception('offline');
    return {
      'is_claimed': alreadyClaimed,
      'coupon': {'remaining': remaining},
      if (supportsDirectPresentation)
        'presentable_wallet_item': availableItem == null
            ? null
            : _row(availableItem!, id, 'Already in wallet'),
    };
  }

  @override
  Future<Map<String, dynamic>> claimCoupon(int couponId) async {
    claims++;
    if (claimError case final code?) {
      if (code == 'coupon_already_claimed') {
        alreadyClaimed = true;
        availableItem = 80;
      }
      throw ApiException(409, 'Claim conflict', code: code);
    }
    if (pendingClaim case final pending?) return pending.future;
    alreadyClaimed = true;
    availableItem = 81;
    return {
      'wallet_item_id': 81,
      'coupon': {'remaining': 2},
      if (supportsDirectPresentation)
        'wallet_item': _row(81, couponId, 'Just claimed'),
    };
  }

  @override
  Future<Map<String, dynamic>> wallet({int? status, int page = 1}) async {
    expect(status, 1);
    pages.add(page);
    return {
      'total_pages': 2,
      'items': page == 1
          ? [_row(82, 32, 'Unrelated offer'), _row(80, 42, 'Older claim')]
          : [_row(81, 42, 'Just claimed')],
    };
  }

  @override
  Future<Map<String, dynamic>> generateQr(int walletItemId) async {
    qrRequests.add(walletItemId);
    return {
      'code': '043987',
      'qr_payload': 'test-issued-coupon-81',
      'expires_in_seconds': 60,
    };
  }

  @override
  Future<Map<String, dynamic>> get(String path,
      {Map<String, String>? query}) async {
    expect(path, '/wallet/items/80/status');
    return {
      'status': redeemed ? 2 : 1,
      'has_code': !redeemed,
      'redemption_id': redeemed ? 22 : null,
    };
  }
}

Map<String, dynamic> _row(int id, int couponId, String name) => {
      'id': id,
      'coupon_id': couponId,
      'coupon_name': name,
      'shop_name': 'Fixture store',
      'status': 1,
    };

Future<void> _open(WidgetTester tester, _ClaimApi api) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  api.activateTrialToken('test-account');
  await tester.pumpWidget(MaterialApp(
    home: CouponDetailScreen(
      api: api,
      coupon: Coupon.fromJson({
        'id': 42,
        'coupon_name': 'Original offer',
        'total': 3,
        'remaining': 3,
      }),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('claim shows the issued item directly and hides it on account change',
      (tester) async {
    final api = _ClaimApi();
    await _open(tester, api);
    await tester.tap(find.text('立即領取'));
    await tester.pumpAndSettle();
    expect(find.text('立即出示'), findsOneWidget);
    expect(api.qrRequests, isEmpty);
    await tester.tap(find.text('立即出示'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('出示優惠券'), findsOneWidget);
    expect(find.text('Just claimed'), findsOneWidget);
    expect(api.pages, isEmpty);
    expect(api.claims, 1);
    expect(api.qrRequests, [81]);
    expect(find.text('043987'), findsOneWidget);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final copy = find.byKey(const ValueKey('qr-copy-live-code'));
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    expect(copied, '043987');
    api.activateTrialToken('replacement-account');
    await tester.pumpAndSettle();
    expect(find.text('043987'), findsNothing);
    expect(copy, findsNothing);
    expect(find.text('帳戶已切換，請返回。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'a sold-out owned coupon shows its receipt and refreshes on return',
      (tester) async {
    final api = _ClaimApi()
      ..alreadyClaimed = true
      ..remaining = 0
      ..availableItem = 80;
    await _open(tester, api);
    await tester.tap(find.text('立即出示'));
    await tester.pumpAndSettle();
    expect(api.qrRequests, [80]);
    expect(api.pages, isEmpty);
    expect(api.claims, 0);

    api.redeemed = true;
    api.availableItem = null;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('核銷成功'), findsOneWidget);
    expect(find.text('043987'), findsNothing);
    await tester.tap(find.text('返回優惠券'));
    await tester.pumpAndSettle();
    expect(find.text('優惠券詳情'), findsOneWidget);
    expect(find.text('立即出示'), findsNothing);
    final claimed = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, '已領取'));
    expect(claimed.onPressed, isNull);
  });

  testWidgets(
      'an unowned coupon with zero stock disables the fixed footer action',
      (tester) async {
    final api = _ClaimApi()..remaining = 0;
    await _open(tester, api);
    final footer =
        tester.widget<Scaffold>(find.byType(Scaffold)).bottomNavigationBar;
    expect(footer, isA<SafeArea>());
    final action = find.descendant(
      of: find.byWidget(footer!),
      matching: find.widgetWithText(ElevatedButton, '已售罄'),
    );
    expect(tester.widget<ElevatedButton>(action).onPressed, isNull);
    await tester.tap(action);
    await tester.pump();
    expect(api.claims, 0);
    expect(api.qrRequests, isEmpty);
  });

  testWidgets('an older API can still focus the exact claimed wallet item',
      (tester) async {
    final api = _ClaimApi()..supportsDirectPresentation = false;
    await _open(tester, api);
    await tester.tap(find.text('立即領取'));
    await tester.pumpAndSettle();
    expect(find.text('去錢包出示'), findsOneWidget);
    await tester.tap(find.text('去錢包出示'));
    await tester.pumpAndSettle();
    expect(find.text('Just claimed'), findsOneWidget);
    expect(find.text('Older claim'), findsNothing);
    expect(find.text('Unrelated offer'), findsNothing);
    expect(api.pages, [1, 2]);
    expect(api.qrRequests, isEmpty);
    api.supportsDirectPresentation = true;
    api.availableItem = null;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('去錢包出示'), findsNothing);
    expect(find.text('已領取'), findsOneWidget);
  });

  testWidgets('failed refresh after showing a coupon does not retain its QR action',
      (tester) async {
    final api = _ClaimApi()
      ..alreadyClaimed = true
      ..availableItem = 80;
    await _open(tester, api);
    await tester.tap(find.text('立即出示'));
    await tester.pumpAndSettle();
    api.detailFails = true;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('立即出示'), findsNothing);
    expect(find.text('去錢包出示'), findsOneWidget);
  });

  testWidgets('a duplicate claim loads the owned item for direct presentation',
      (tester) async {
    final api = _ClaimApi()..claimError = 'coupon_unavailable';
    await _open(tester, api);
    await tester.tap(find.text('立即領取'));
    await tester.pumpAndSettle();
    expect(find.text('立即出示'), findsNothing);
    expect(api.pages, isEmpty);
    api.claimError = 'coupon_already_claimed';
    await tester.tap(find.text('立即領取'));
    await tester.pumpAndSettle();
    expect(find.text('立即出示'), findsOneWidget);
  });

  testWidgets('late claim after changing account never exposes the old item',
      (tester) async {
    final api = _ClaimApi()..pendingClaim = Completer<Map<String, dynamic>>();
    await _open(tester, api);
    await tester.tap(find.text('立即領取'));
    await tester.pump();
    api.activateTrialToken('another-account');
    api.pendingClaim!.complete({'wallet_item_id': 81});
    await tester.pumpAndSettle();
    expect(find.text('立即出示'), findsNothing);
    expect(find.text('立即領取'), findsOneWidget);
    expect(api.pages, isEmpty);
    expect(api.qrRequests, isEmpty);
  });
}
