import 'package:coupon_go/api_client.dart';
import 'package:coupon_go/models.dart';
import 'package:coupon_go/screens/packages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Meals extends ApiClient {
  @override
  Future<List<dynamic>> packages({int? shopId}) async => [
        for (final (id, name, price, listed, free) in [
          (1, '午餐', 64, 88, true),
          (2, '燒肉', 138, 188, false),
        ])
          {
            'id': id,
            'name': name,
            'shop_name': '灣仔',
            'package_price': price,
            'original_price': listed,
            'person_count': 1,
            'stock_left': 2,
            'offer_decision': {
              'today': true,
              'walk_in': free,
              'no_service': free,
              'per_person_hkd': free ? 64 : 156.8,
              'fees_confirmed': true
            }
          },
      ];
}

void main() {
  test('legacy meal prices use listed-price service and explicit walk-in terms',
      () {
    Package meal(int price, int listed, Map rules) => Package.fromJson({
          'person_count': 1,
          'package_price': price,
          'original_price': listed,
          'usage_rules': rules,
        });
    final lunch = meal(64, 88, {
      'includes': ['免收加一'],
      'need_booking': false
    });
    final beef = meal(138, 188, {
      'excludes': ['按原價加一服務費']
    });
    expect(lunch.payablePerPerson, 64);
    expect(beef.payablePerPerson, closeTo(156.8, .001));
    expect(meal(64, 88, {'includes': ['飲品享 10% 折扣']}).decision.feesConfirmed, isFalse);
    expect(meal(64, 88, {'includes': ['假期需預約'], 'excludes': ['按原價加一']}).decision.requiredExtra, 8.8);
    expect(meal(64, 88, {'service_charge_note': '平日免加一，假期按原價加一'}).decision.noService, isFalse);
    final fri = DateTime.utc(2026, 12, 11);
    final sun = DateTime.utc(2026, 12, 13);
    final xmas = DateTime.utc(2026, 12, 25);
    final condRules = {'excludes': ['星期日及公眾假期按原價另收加一服務費']};
    final friDimSum = Package.fromJson({
      'person_count': 4, 'package_price': 468, 'original_price': 628, 'usage_rules': condRules,
    }, at: fri);
    final sunDimSum = Package.fromJson({
      'person_count': 4, 'package_price': 468, 'original_price': 628, 'usage_rules': condRules,
    }, at: sun);
    final xmasDimSum = Package.fromJson({
      'person_count': 4, 'package_price': 468, 'original_price': 628, 'usage_rules': condRules,
    }, at: xmas);
    expect(friDimSum.decision.noService, isFalse);
    expect(friDimSum.decision.feesConfirmed, isTrue);
    expect(friDimSum.payablePerPerson, closeTo(117.0, .001));
    expect(sunDimSum.decision.requiredExtra, closeTo(62.8, .001));
    expect(sunDimSum.payablePerPerson, closeTo(132.7, .001));
    expect(xmasDimSum.decision.requiredExtra, closeTo(62.8, .001));
    final spa = meal(328, 480, {'includes': ['全程零硬銷保證、獨立私密房間、免收小費']});
    expect(spa.decision.noService, isTrue);
    expect(spa.decision.feesConfirmed, isTrue);
    expect(spa.payablePerPerson, 328);
    expect(lunch.decision.walkIn, isTrue);
    expect(beef.decision.walkIn, isFalse);
  });
  test(
      'legacy time slots distinguish later today, the weekend and overnight carry',
      () {
    OfferDecision decide(String slot, DateTime at) => OfferDecision.fromJson({
          'remaining': 2,
          'usage_rules': {
            'time_slots': [slot]
          },
        }, at: at);
    final morning = DateTime.utc(2026, 12, 11); // Fri 08:00 HK.
    final friday = decide('星期一至五 11:30–14:30', morning);
    expect(friday.today, isTrue);
    expect(friday.availableNow, isFalse);
    expect(
        decide('星期一至五 11:30–14:30', morning.add(const Duration(days: 1))).today,
        isFalse);
    expect(
        decide('星期五 22:00–02:00', morning.add(const Duration(hours: 17)))
            .availableNow,
        isTrue);
    expect(decide('星期三及六 10:00–12:00', morning.add(const Duration(days: 1))).today, isTrue);
    expect(decide('星期三及六 10:00–12:00', morning).today, isFalse);
    final christmas = DateTime.utc(2026, 12, 25);
    expect(decide('星期一至五 11:00–14:30（公眾假期除外）', christmas).today, isFalse);
    expect(decide('星期一至五 11:00–14:30', christmas).today, isTrue);
    expect(decide('須向門店查詢', morning).today, isFalse);
  });
  testWidgets('relax just the budget and retain keyword and today',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(980, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester
        .pumpWidget(MaterialApp(home: PackageListScreen(api: _Meals())));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '燒肉');
    await tester.pump();
    Future<void> tap(String key) async {
      final button = find.byKey(ValueKey(key));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tap('offer-filter-today');
    await tap('offer-filter-budget');
    await tap('offer-relax-one');
    expect(
        tester
            .widget<FilterChip>(
                find.byKey(const ValueKey('offer-filter-today')))
            .selected,
        isTrue);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '燒肉');
    expect(find.textContaining('156.80'), findsOneWidget);
  });
}
