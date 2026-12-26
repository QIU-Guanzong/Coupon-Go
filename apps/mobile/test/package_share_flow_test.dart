import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/feature_flags.dart';
import 'package:coupon_go/language.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/packages.dart';
import 'package:coupon_go/share_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _PkgShareApi extends ApiClient {
  _PkgShareApi() : super(baseUrl: 'https://example.test/coupongo');
  String? lastPath;
  Map<String, String>? lastQuery;

  Map<String, dynamic> get _pkgPayload => {
        'id': 7,
        'name': '海膽和牛二人餐',
        'shop_id': 3,
        'shop_name': '櫻花壽司屋',
        'package_price': 388,
        'original_price': 520,
        'person_count': 2,
        'stock_left': 9,
        'status': 'active',
        'refund_policy': 'anytime',
        'valid_from': '2026-12-01T00:00:00Z',
        'valid_to': '2027-02-01T00:00:00Z',
        'usage_rules': {'need_booking': false},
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
  }) async {
    lastPath = path;
    lastQuery = query;
    return {
      if (publicTrial) 'share_key': '0123456789abcdef01234567',
      'package': _pkgPayload,
    };
  }
}

void main() {
  test('formatPackageSharePitch formats ZH and EN invite copy cleanly', () {
    final pkg = Package.fromJson({
      'id': 7,
      'name': '海膽和牛二人餐',
      'shop_name': '櫻花壽司屋',
      'package_price': 388,
      'original_price': 520,
      'person_count': 2,
    });
    final zh = formatPackageSharePitch(pkg, english: false);
    expect(zh, contains('櫻花壽司屋'));
    expect(zh, contains('海膽和牛二人餐'));
    expect(zh, contains('2人餐'));
    expect(zh, contains('HK\$388.00'));

    final en = formatPackageSharePitch(pkg, english: true);
    expect(en, contains('[Coupon!Go Dining Deal]'));
    expect(en, contains('For 2'));
    expect(en, contains('HK\$388.00'));
  });

  testWidgets('showCustomerShare shows pitch card, copy invite, and WhatsApp',
      (tester) async {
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

    await tester.pumpWidget(
      LanguageScope(
        language: AppLanguage()..english = false,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showCustomerShare(
                  context,
                  title: '分享套餐',
                  uri: Uri.parse('https://example.test/coupongo/#/package/7'),
                  badgeLabel: '2 人套餐',
                  sharePitch: '【Coupon!Go 套餐推介】櫻花壽司屋 — 海膽和牛二人餐',
                ),
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('share-pitch-card')), findsOneWidget);
    expect(find.text('2 人套餐'), findsOneWidget);
    expect(find.byKey(const ValueKey('share-whatsapp-btn')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('share-copy-pitch')));
    await tester.pumpAndSettle();
    expect(copied, contains('【Coupon!Go 套餐推介】櫻花壽司屋'));
    expect(copied, contains('https://example.test/coupongo/#/package/7'));
  });

  testWidgets('PackageDetailScreen.sharedLink loads public package endpoint',
      (tester) async {
    final api = _PkgShareApi();
    addTearDown(api.dispose);
    await tester.pumpWidget(
      LanguageScope(
        language: AppLanguage()..english = false,
        child: MaterialApp(
          home: PackageDetailScreen.sharedLink(
            api: api,
            packageId: 7,
            shareKey: publicTrial ? '0123456789abcdef01234567' : null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      api.lastPath,
      publicTrial ? '/trial/public-package-items/7' : '/public-packages/7',
    );
    expect(find.text('海膽和牛二人餐'), findsOneWidget);
    expect(find.byKey(const ValueKey('package-share-btn')), findsNothing);
    // Check that purchase CTA is omitted on read-only shared view
    expect(find.text('立即搶購'), findsNothing);
  });
}
