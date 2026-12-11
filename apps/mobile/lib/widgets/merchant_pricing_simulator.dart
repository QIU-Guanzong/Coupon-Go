import 'package:flutter/material.dart';

import '../language.dart';
import '../theme.dart';

double _roundCent(double value) => (value * 100).roundToDouble() / 100.0;

/// Suggests an auspicious Hong Kong group-buy price ending in `8` (e.g. HK$68,
/// HK$148, HK$238) near `originalPrice * ratio`, strictly capped at
/// `originalPrice`.
double suggestHkAuspiciousPrice(double originalPrice, double ratio) {
  if (!originalPrice.isFinite || originalPrice <= 0) return 0;
  final clampedRatio = ratio.clamp(0.1, 0.98);
  if (originalPrice <= 25) {
    final small = (originalPrice * clampedRatio).roundToDouble();
    return small.clamp(1.0, originalPrice);
  }
  final raw = (originalPrice * clampedRatio).round();
  var candidate = (raw ~/ 10) * 10 + 8;
  if (candidate >= originalPrice) {
    candidate -= 10;
  }
  if (candidate < 8 || candidate >= originalPrice) {
    return raw.toDouble().clamp(1.0, originalPrice);
  }
  return candidate.toDouble();
}

String formatCompactHkdInput(double value) =>
    value == value.roundToDouble() ? '${value.round()}' : value.toStringAsFixed(2);

enum MarginHealthTier { healthy, thin, loss }

class PackageMarginEstimate {
  const PackageMarginEstimate({
    required this.originalPrice,
    required this.packagePrice,
    required this.personCount,
    required this.stockTotal,
    required this.commissionRate,
    required this.directCostRate,
    required this.inStoreServiceCharge,
    required this.serviceChargeBasisOriginal,
    required this.customerTotalPayable,
    required this.customerPerPerson,
    required this.platformCommission,
    required this.netOnlineSettlement,
    required this.merchantTakeHome,
    required this.estimatedDirectCost,
    required this.estimatedGrossProfit,
    required this.grossMarginPct,
    required this.batchNetTakeHome,
    required this.batchGrossProfit,
    required this.discountFold,
    required this.healthTier,
  });

  final double originalPrice;
  final double packagePrice;
  final int personCount;
  final int stockTotal;
  final double commissionRate;
  final double directCostRate;
  final double inStoreServiceCharge;
  final bool serviceChargeBasisOriginal;
  final double customerTotalPayable;
  final double customerPerPerson;
  final double platformCommission;
  final double netOnlineSettlement;
  final double merchantTakeHome;
  final double estimatedDirectCost;
  final double estimatedGrossProfit;
  final double grossMarginPct;
  final double batchNetTakeHome;
  final double batchGrossProfit;
  final double? discountFold;
  final MarginHealthTier healthTier;
}

PackageMarginEstimate computePackageMarginEstimate({
  required double originalPrice,
  required double packagePrice,
  int personCount = 2,
  int stockTotal = 0,
  double commissionRate = 0.10,
  double directCostRate = 0.30,
  Map<String, dynamic> usageRules = const {},
}) {
  final pax = personCount > 0 ? personCount : 1;
  final stock = stockTotal > 0 ? stockTotal : 0;
  final commRate = commissionRate.clamp(0.0, 0.50);
  final costRate = directCostRate.clamp(0.0, 0.90);

  Iterable<String> extractStrings(Object? raw) {
    if (raw is List) return raw.whereType<String>();
    if (raw is String && raw.trim().isNotEmpty) return [raw];
    return const [];
  }

  final includesText = extractStrings(usageRules['includes']).join(' ');
  final excludesText = [
    ...extractStrings(usageRules['excludes']),
    ...extractStrings(usageRules['service_charge_note']),
  ].join(' ');

  final waived = RegExp(r'免(?:收)?(?:加一|服務費)|已包(?:全數)?(?:加一|服務費)|單次明碼實價')
          .hasMatch(includesText) &&
      !RegExp(r'另收.*加一|按原價.*加一').hasMatch(excludesText);
  final chargesTenPct =
      !waived && RegExp(r'加一|10\s*%').hasMatch(excludesText);
  final basisOriginal =
      chargesTenPct && excludesText.contains('原價') && originalPrice > 0;

  final inStoreServiceCharge = chargesTenPct
      ? _roundCent((basisOriginal ? originalPrice : packagePrice) * 0.10)
      : 0.0;
  final customerTotal = _roundCent(packagePrice + inStoreServiceCharge);
  final customerPerPax = _roundCent(customerTotal / pax);
  final platformCommission = _roundCent(packagePrice * commRate);
  final netOnline = _roundCent(packagePrice - platformCommission);
  final merchantTakeHome = _roundCent(netOnline + inStoreServiceCharge);
  final costBasis = originalPrice > 0 ? originalPrice : packagePrice;
  final directCost = _roundCent(costBasis * costRate);
  final grossProfit = _roundCent(merchantTakeHome - directCost);
  final grossMarginPct =
      merchantTakeHome > 0 ? (grossProfit / merchantTakeHome) * 100.0 : 0.0;
  final fold = (originalPrice > 0 && packagePrice <= originalPrice)
      ? (packagePrice / originalPrice) * 10.0
      : null;

  final health = grossProfit < 0
      ? MarginHealthTier.loss
      : (grossMarginPct < 25.0
          ? MarginHealthTier.thin
          : MarginHealthTier.healthy);

  return PackageMarginEstimate(
    originalPrice: originalPrice,
    packagePrice: packagePrice,
    personCount: pax,
    stockTotal: stock,
    commissionRate: commRate,
    directCostRate: costRate,
    inStoreServiceCharge: inStoreServiceCharge,
    serviceChargeBasisOriginal: basisOriginal,
    customerTotalPayable: customerTotal,
    customerPerPerson: customerPerPax,
    platformCommission: platformCommission,
    netOnlineSettlement: netOnline,
    merchantTakeHome: merchantTakeHome,
    estimatedDirectCost: directCost,
    estimatedGrossProfit: grossProfit,
    grossMarginPct: grossMarginPct,
    batchNetTakeHome: _roundCent(merchantTakeHome * stock),
    batchGrossProfit: _roundCent(grossProfit * stock),
    discountFold: fold,
    healthTier: health,
  );
}

class CouponMarginEstimate {
  const CouponMarginEstimate({
    required this.couponType,
    required this.isOnlinePaid,
    required this.billBasis,
    required this.usingSampleBill,
    required this.customerPayable,
    required this.customerSavings,
    required this.platformCommission,
    required this.merchantTakeHome,
    required this.estimatedDirectCost,
    required this.estimatedGrossProfit,
    required this.grossMarginPct,
    required this.effectiveFold,
    required this.inStoreTopUp,
    required this.batchNetTakeHome,
    required this.healthTier,
  });

  final String couponType;
  final bool isOnlinePaid;
  final double billBasis;
  final bool usingSampleBill;
  final double customerPayable;
  final double customerSavings;
  final double platformCommission;
  final double merchantTakeHome;
  final double estimatedDirectCost;
  final double estimatedGrossProfit;
  final double grossMarginPct;
  final double? effectiveFold;
  final double inStoreTopUp;
  final double batchNetTakeHome;
  final MarginHealthTier healthTier;
}

CouponMarginEstimate? computeCouponMarginEstimate({
  required String couponType,
  double? salePrice,
  double? regularPrice,
  double? discountPrice,
  double? cashAmount,
  double? percentage,
  double minSpend = 0,
  int totalQuantity = 0,
  double commissionRate = 0.10,
  double directCostRate = 0.30,
  double sampleBillHkd = 200.0,
}) {
  final commRate = commissionRate.clamp(0.0, 0.50);
  final costRate = directCostRate.clamp(0.0, 0.90);
  final qty = totalQuantity > 0 ? totalQuantity : 0;

  switch (couponType) {
    case 'Price':
      final sale = salePrice;
      if (sale == null || sale <= 0) return null;
      final inStoreTopUp =
          (discountPrice != null && discountPrice > sale)
              ? _roundCent(discountPrice - sale)
              : 0.0;
      final customerPayable = _roundCent(sale + inStoreTopUp);
      final refOriginal = (regularPrice != null && regularPrice > 0)
          ? regularPrice
          : (discountPrice != null && discountPrice > 0 ? discountPrice : sale);
      final savings = refOriginal > customerPayable
          ? _roundCent(refOriginal - customerPayable)
          : 0.0;
      final platformComm = _roundCent(sale * commRate);
      final takeHome = _roundCent((sale - platformComm) + inStoreTopUp);
      final directCost = _roundCent(refOriginal * costRate);
      final grossProfit = _roundCent(takeHome - directCost);
      final marginPct = takeHome > 0 ? (grossProfit / takeHome) * 100.0 : 0.0;
      final fold = refOriginal > 0 && customerPayable <= refOriginal
          ? (customerPayable / refOriginal) * 10.0
          : null;
      return CouponMarginEstimate(
        couponType: couponType,
        isOnlinePaid: true,
        billBasis: refOriginal,
        usingSampleBill: false,
        customerPayable: customerPayable,
        customerSavings: savings,
        platformCommission: platformComm,
        merchantTakeHome: takeHome,
        estimatedDirectCost: directCost,
        estimatedGrossProfit: grossProfit,
        grossMarginPct: marginPct,
        effectiveFold: fold,
        inStoreTopUp: inStoreTopUp,
        batchNetTakeHome: _roundCent(takeHome * qty),
        healthTier: grossProfit < 0
            ? MarginHealthTier.loss
            : (marginPct < 25.0
                ? MarginHealthTier.thin
                : MarginHealthTier.healthy),
      );

    case 'Cash':
      final cash = cashAmount;
      if (cash == null || cash <= 0) return null;
      final usingSample = minSpend <= 0;
      final basis = !usingSample
          ? minSpend
          : (sampleBillHkd >= cash ? sampleBillHkd : _roundCent(cash * 4));
      final actualOff = cash > basis ? basis : cash;
      final payable = _roundCent(basis - actualOff);
      final directCost = _roundCent(basis * costRate);
      final grossProfit = _roundCent(payable - directCost);
      final marginPct = payable > 0 ? (grossProfit / payable) * 100.0 : -100.0;
      return CouponMarginEstimate(
        couponType: couponType,
        isOnlinePaid: false,
        billBasis: basis,
        usingSampleBill: usingSample,
        customerPayable: payable,
        customerSavings: _roundCent(actualOff),
        platformCommission: 0.0,
        merchantTakeHome: payable,
        estimatedDirectCost: directCost,
        estimatedGrossProfit: grossProfit,
        grossMarginPct: marginPct,
        effectiveFold: basis > 0 ? (payable / basis) * 10.0 : null,
        inStoreTopUp: 0.0,
        batchNetTakeHome: _roundCent(payable * qty),
        healthTier: grossProfit < 0
            ? MarginHealthTier.loss
            : (marginPct < 25.0
                ? MarginHealthTier.thin
                : MarginHealthTier.healthy),
      );

    case 'Discount':
      final pct = percentage;
      if (pct == null || !pct.isFinite || pct <= 0 || pct > 100) return null;
      final usingSample = minSpend <= 0;
      final basis = !usingSample ? minSpend : sampleBillHkd;
      final payable = _roundCent(basis * (pct / 100.0));
      final savings = _roundCent(basis - payable);
      final directCost = _roundCent(basis * costRate);
      final grossProfit = _roundCent(payable - directCost);
      final marginPct = payable > 0 ? (grossProfit / payable) * 100.0 : 0.0;
      return CouponMarginEstimate(
        couponType: couponType,
        isOnlinePaid: false,
        billBasis: basis,
        usingSampleBill: usingSample,
        customerPayable: payable,
        customerSavings: savings,
        platformCommission: 0.0,
        merchantTakeHome: payable,
        estimatedDirectCost: directCost,
        estimatedGrossProfit: grossProfit,
        grossMarginPct: marginPct,
        effectiveFold: pct / 10.0,
        inStoreTopUp: 0.0,
        batchNetTakeHome: _roundCent(payable * qty),
        healthTier: grossProfit < 0
            ? MarginHealthTier.loss
            : (marginPct < 25.0
                ? MarginHealthTier.thin
                : MarginHealthTier.healthy),
      );

    case 'Gift':
      const giftMenuRef = 38.0;
      final usingSample = minSpend <= 0;
      final basis = !usingSample ? minSpend : 0.0;
      final directCost = _roundCent((basis + giftMenuRef) * costRate);
      final grossProfit = _roundCent(basis - directCost);
      final marginPct = basis > 0 ? (grossProfit / basis) * 100.0 : -100.0;
      return CouponMarginEstimate(
        couponType: couponType,
        isOnlinePaid: false,
        billBasis: basis,
        usingSampleBill: usingSample,
        customerPayable: basis,
        customerSavings: giftMenuRef,
        platformCommission: 0.0,
        merchantTakeHome: basis,
        estimatedDirectCost: directCost,
        estimatedGrossProfit: grossProfit,
        grossMarginPct: marginPct,
        effectiveFold: null,
        inStoreTopUp: 0.0,
        batchNetTakeHome: _roundCent(basis * qty),
        healthTier: grossProfit < 0
            ? MarginHealthTier.loss
            : (marginPct < 25.0
                ? MarginHealthTier.thin
                : MarginHealthTier.healthy),
      );

    default:
      return null;
  }
}

/// Zero-compute HK group-buy pricing, platform commission & take-home gross
/// margin live simulator card for [VendorPackageEditor].
///
/// Intentionally uses zero TextField / TextFormField / ListTile widgets so all
/// existing form field index finders remain untouched.
class MerchantPackagePricingSimulatorCard extends StatefulWidget {
  const MerchantPackagePricingSimulatorCard({
    super.key,
    required this.originalController,
    required this.priceController,
    required this.peopleController,
    required this.stockController,
    required this.usageRules,
    required this.locked,
    required this.onApplySuggestedPrice,
  });

  final TextEditingController originalController;
  final TextEditingController priceController;
  final TextEditingController peopleController;
  final TextEditingController stockController;
  final Map<String, dynamic> usageRules;
  final bool locked;
  final ValueChanged<String> onApplySuggestedPrice;

  @override
  State<MerchantPackagePricingSimulatorCard> createState() =>
      _MerchantPackagePricingSimulatorCardState();
}

class _MerchantPackagePricingSimulatorCardState
    extends State<MerchantPackagePricingSimulatorCard> {
  double _commissionRate = 0.10;
  double _directCostRate = 0.30;

  double? _parsePositive(String raw) {
    final trimmed = raw.trim();
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(trimmed)) return null;
    final val = double.tryParse(trimmed);
    return val != null && val.isFinite && val > 0 && val <= 99999999.99
        ? val
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.originalController,
        widget.priceController,
        widget.peopleController,
        widget.stockController,
      ]),
      builder: (context, _) {
        final orig = _parsePositive(widget.originalController.text);
        final deal = _parsePositive(widget.priceController.text);
        final pax = int.tryParse(widget.peopleController.text.trim()) ?? 2;
        final stock = int.tryParse(widget.stockController.text.trim()) ?? 0;

        final estimate = deal != null
            ? computePackageMarginEstimate(
                originalPrice: orig ?? deal,
                packagePrice: deal,
                personCount: pax,
                stockTotal: stock,
                commissionRate: _commissionRate,
                directCostRate: _directCostRate,
                usageRules: widget.usageRules,
              )
            : null;

        final suggestions = orig != null && orig >= 20
            ? [
                (
                  keyId: '72',
                  label: t('爆單引流 72折', 'Traffic 28% off'),
                  price: suggestHkAuspiciousPrice(orig, 0.72),
                ),
                (
                  keyId: '78',
                  label: t('主流團購 78折', 'Balanced 22% off'),
                  price: suggestHkAuspiciousPrice(orig, 0.78),
                ),
                (
                  keyId: '85',
                  label: t('穩守毛利 85折', 'Margin 15% off'),
                  price: suggestHkAuspiciousPrice(orig, 0.85),
                ),
              ]
            : const <({String keyId, String label, double price})>[];

        return Container(
          key: const ValueKey('vendor-package-margin-card'),
          margin: const EdgeInsets.only(bottom: CgTheme.space12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFDFBF8),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE3D5C5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Icon(Icons.calculate_outlined,
                      size: 17, color: Color(0xFF7A4B00)),
                  Text(
                    t('零算力港式團購定價 · 扣佣與到店實收毛利試算',
                        'HK Group-Buy Pricing, Commission & Margin Simulator'),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF3F2A0C),
                    ),
                  ),
                  if (estimate != null) _HealthBadge(tier: estimate.healthTier),
                ],
              ),
              if (suggestions.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  t('港式「8」字尾吉數團購價一鍵試算套用：',
                      '1-tap HK auspicious "...8" group-buy pricing:'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: CgColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final s in suggestions)
                      InkWell(
                        key: ValueKey('pkg-suggest-price-${s.keyId}'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: widget.locked
                            ? null
                            : () => widget.onApplySuggestedPrice(
                                formatCompactHkdInput(s.price)),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: deal != null &&
                                    (deal - s.price).abs() < 0.01
                                ? const Color(0xFFFFEFEA)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: deal != null &&
                                      (deal - s.price).abs() < 0.01
                                  ? CgColors.primary
                                  : const Color(0xFFE0CDB5),
                            ),
                          ),
                          child: Text(
                            '${s.label} · ${formatHkd(s.price)}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: deal != null &&
                                      (deal - s.price).abs() < 0.01
                                  ? CgColors.primary
                                  : CgColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              _RateSelectorRow(
                label: t('平台扣佣檔位', 'Commission'),
                keyPrefix: 'pkg-comm-rate',
                selected: _commissionRate,
                options: [
                  (0.0, t('0% 免佣期', '0% Promo')),
                  (0.05, '5%'),
                  (0.08, '8%'),
                  (0.10, t('10% 預設', '10% Std')),
                  (0.12, '12%'),
                ],
                onChanged: (v) => setState(() => _commissionRate = v),
              ),
              const SizedBox(height: 6),
              _RateSelectorRow(
                label: t('估算食材／直接成本（按原價）', 'Est. direct cost (of orig.)'),
                keyPrefix: 'pkg-cost-rate',
                selected: _directCostRate,
                options: [
                  (0.0, t('0% 不計', '0% Off')),
                  (0.25, '25%'),
                  (0.30, t('30% 餐飲常規', '30% F&B')),
                  (0.35, '35%'),
                  (0.40, '40%'),
                ],
                onChanged: (v) => setState(() => _directCostRate = v),
              ),
              const SizedBox(height: 10),
              if (estimate == null)
                Text(
                  t('填寫原價與套餐價後，即時試算平台扣佣、每單到店實收淨額與預估毛利率。',
                      'Enter original and package prices to simulate commission, net settlement and gross margin.'),
                  style: const TextStyle(
                    fontSize: 12,
                    color: CgColors.textSecondary,
                  ),
                )
              else ...[
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFECE2D6)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          _SimMetricTile(
                            valueKey: const ValueKey('pkg-sim-net-takehome'),
                            label: t('每單商戶實收淨額', 'Net take-home / order'),
                            value:
                                '${t('實收', 'Net')} ${formatHkd(estimate.merchantTakeHome)}',
                            accent: const Color(0xFF176836),
                          ),
                          _SimMetricTile(
                            valueKey: const ValueKey('pkg-sim-commission'),
                            label: t(
                                '平台扣佣 (${(_commissionRate * 100).round()}%)',
                                'Commission (${(_commissionRate * 100).round()}%)'),
                            value:
                                '-${formatHkd(estimate.platformCommission)}',
                            accent: CgColors.textPrimary,
                          ),
                          _SimMetricTile(
                            valueKey: const ValueKey('pkg-sim-gross-profit'),
                            label: t('扣除成本預估毛利', 'Est. gross profit'),
                            value:
                                '${formatHkd(estimate.estimatedGrossProfit)} (${estimate.grossMarginPct.toStringAsFixed(1)}%)',
                            accent: estimate.estimatedGrossProfit < 0
                                ? const Color(0xFFB42318)
                                : CgColors.primary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Divider(height: 1, color: Color(0xFFF0E7DC)),
                      const SizedBox(height: 8),
                      Text(
                        estimate.inStoreServiceCharge > 0
                            ? t(
                                '顧客總支出 ${formatHkd(estimate.customerTotalPayable)}（含堂食${estimate.serviceChargeBasisOriginal ? "原價" : ""}加一 +${formatHkd(estimate.inStoreServiceCharge)} · 人均 ${formatHkd(estimate.customerPerPerson)}）｜食材成本估算 -${formatHkd(estimate.estimatedDirectCost)}',
                                'Customer pays ${formatHkd(estimate.customerTotalPayable)} (incl. +10% service ${formatHkd(estimate.inStoreServiceCharge)} · ${formatHkd(estimate.customerPerPerson)}/pax) | Est. cost -${formatHkd(estimate.estimatedDirectCost)}',
                              )
                            : t(
                                '顧客實付折數 ${estimate.discountFold != null ? "${estimate.discountFold!.toStringAsFixed(1)} 折" : "優惠價"}（免加一 · 人均 ${formatHkd(estimate.customerPerPerson)}）｜食材成本估算 -${formatHkd(estimate.estimatedDirectCost)}',
                                'Effective ${estimate.discountFold != null ? "${((10 - estimate.discountFold!) * 10).round()}% off" : "deal"} (no 10% fee · ${formatHkd(estimate.customerPerPerson)}/pax) | Est. cost -${formatHkd(estimate.estimatedDirectCost)}',
                              ),
                        style: const TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: CgColors.textSecondary,
                        ),
                      ),
                      if (estimate.stockTotal > 0) ...[
                        const SizedBox(height: 4),
                        Text(
                          t(
                            '全批 ${estimate.stockTotal} 份售罄預估總實收：${formatHkd(estimate.batchNetTakeHome)}（預估總毛利 ${formatHkd(estimate.batchGrossProfit)}）',
                            'Full batch (${estimate.stockTotal} sold) net revenue: ${formatHkd(estimate.batchNetTakeHome)} (est. gross profit ${formatHkd(estimate.batchGrossProfit)})',
                          ),
                          key: const ValueKey('pkg-sim-batch-summary'),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF4A3310),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Zero-compute pricing, platform commission & in-store take-home margin live
/// simulator card for [IssueCouponScreen].
class MerchantCouponPricingSimulatorCard extends StatefulWidget {
  const MerchantCouponPricingSimulatorCard({
    super.key,
    required this.couponType,
    required this.salePriceController,
    required this.regularPriceController,
    required this.discountPriceController,
    required this.cashController,
    required this.percentageController,
    required this.minSpendController,
    required this.totalController,
    required this.locked,
    required this.editing,
    required this.onApplySuggestedMinSpend,
  });

  final String couponType;
  final TextEditingController salePriceController;
  final TextEditingController regularPriceController;
  final TextEditingController discountPriceController;
  final TextEditingController cashController;
  final TextEditingController percentageController;
  final TextEditingController minSpendController;
  final TextEditingController totalController;
  final bool locked;
  final bool editing;
  final ValueChanged<String> onApplySuggestedMinSpend;

  @override
  State<MerchantCouponPricingSimulatorCard> createState() =>
      _MerchantCouponPricingSimulatorCardState();
}

class _MerchantCouponPricingSimulatorCardState
    extends State<MerchantCouponPricingSimulatorCard> {
  double _commissionRate = 0.10;
  double _directCostRate = 0.30;
  double _sampleBillHkd = 200.0;

  double? _parseMoney(String raw, {bool positive = false}) {
    final trimmed = raw.trim();
    if (!RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(trimmed)) return null;
    final val = double.tryParse(trimmed);
    return val != null &&
            val.isFinite &&
            (!positive || val > 0) &&
            val <= 99999999.99
        ? val
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.salePriceController,
        widget.regularPriceController,
        widget.discountPriceController,
        widget.cashController,
        widget.percentageController,
        widget.minSpendController,
        widget.totalController,
      ]),
      builder: (context, _) {
        final sale = _parseMoney(widget.salePriceController.text, positive: true);
        final reg = _parseMoney(widget.regularPriceController.text, positive: true);
        final disc =
            _parseMoney(widget.discountPriceController.text, positive: true);
        final cash = _parseMoney(widget.cashController.text, positive: true);
        final pct = double.tryParse(widget.percentageController.text.trim());
        final minSpend = _parseMoney(widget.minSpendController.text) ?? 0.0;
        final total = int.tryParse(widget.totalController.text.trim()) ?? 0;

        final estimate = computeCouponMarginEstimate(
          couponType: widget.couponType,
          salePrice: sale,
          regularPrice: reg,
          discountPrice: disc,
          cashAmount: cash,
          percentage: pct,
          minSpend: minSpend,
          totalQuantity: total,
          commissionRate: _commissionRate,
          directCostRate: _directCostRate,
          sampleBillHkd: _sampleBillHkd,
        );

        final suggestedMinSpend = switch (widget.couponType) {
          'Cash' when cash != null && cash > 0 && minSpend <= 0 =>
            _roundCent((cash * 4 / 10).ceil() * 10.0),
          'Gift' when minSpend <= 0 => 100.0,
          _ => null,
        };

        return Container(
          key: const ValueKey('vendor-coupon-margin-card'),
          margin: const EdgeInsets.only(top: CgTheme.space12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFDFBF8),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE3D5C5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Icon(Icons.account_balance_wallet_outlined,
                      size: 17, color: Color(0xFF7A4B00)),
                  Text(
                    t('零算力優惠券扣佣與堂食實收毛利試算',
                        'Coupon Commission & Take-Home Margin Simulator'),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF3F2A0C),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: widget.couponType == 'Price'
                          ? const Color(0xFFFFF1EC)
                          : const Color(0xFFEAF7EE),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      widget.couponType == 'Price'
                          ? t('線上收款 · 平台扣佣結算', 'Online paid · Commissioned')
                          : t('免費領券 · 堂食直收 0 線上扣佣',
                              'Free claim · 0% online commission'),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: widget.couponType == 'Price'
                            ? CgColors.primary
                            : const Color(0xFF176836),
                      ),
                    ),
                  ),
                  if (estimate != null) _HealthBadge(tier: estimate.healthTier),
                ],
              ),
              const SizedBox(height: 10),
              if (widget.couponType == 'Price')
                _RateSelectorRow(
                  label: t('平台扣佣檔位', 'Commission'),
                  keyPrefix: 'coupon-comm-rate',
                  selected: _commissionRate,
                  options: [
                    (0.0, t('0% 免佣期', '0% Promo')),
                    (0.05, '5%'),
                    (0.08, '8%'),
                    (0.10, t('10% 預設', '10% Std')),
                    (0.12, '12%'),
                  ],
                  onChanged: (v) => setState(() => _commissionRate = v),
                )
              else if (minSpend <= 0 &&
                  (widget.couponType == 'Cash' ||
                      widget.couponType == 'Discount'))
                _RateSelectorRow(
                  label: t('模擬堂食客單價（未設低消時）', 'Sample dine-in bill'),
                  keyPrefix: 'coupon-sample-bill',
                  selected: _sampleBillHkd,
                  options: const [
                    (100.0, r'HK$100'),
                    (200.0, r'HK$200'),
                    (400.0, r'HK$400'),
                  ],
                  onChanged: (v) => setState(() => _sampleBillHkd = v),
                ),
              const SizedBox(height: 6),
              _RateSelectorRow(
                label: t('估算食材／直接成本率', 'Est. direct cost %'),
                keyPrefix: 'coupon-cost-rate',
                selected: _directCostRate,
                options: [
                  (0.0, t('0% 不計', '0% Off')),
                  (0.25, '25%'),
                  (0.30, t('30% 餐飲常規', '30% F&B')),
                  (0.35, '35%'),
                ],
                onChanged: (v) => setState(() => _directCostRate = v),
              ),
              if (suggestedMinSpend != null && !widget.editing) ...[
                const SizedBox(height: 8),
                InkWell(
                  key: const ValueKey('coupon-suggest-min-spend'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: widget.locked
                      ? null
                      : () => widget.onApplySuggestedMinSpend(
                          formatCompactHkdInput(suggestedMinSpend)),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF4EC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE7C2B4)),
                    ),
                    child: Text(
                      t(
                        '💡 建議一鍵設定最低消費門檻 ${formatHkd(suggestedMinSpend)} 以鎖定客單毛利',
                        '💡 Tap to set recommended min. spend ${formatHkd(suggestedMinSpend)} to protect margin',
                      ),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: CgColors.primary,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              if (estimate == null)
                Text(
                  t('輸入券面金額或折扣比例後，即時試算顧客實付、平台扣佣與商戶每單實收毛利。',
                      'Enter coupon amount or discount to preview customer bill, commission and net margin.'),
                  style: const TextStyle(
                    fontSize: 12,
                    color: CgColors.textSecondary,
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFECE2D6)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          _SimMetricTile(
                            valueKey: const ValueKey('coupon-sim-net-takehome'),
                            label: t('每單商戶實收', 'Merchant take-home'),
                            value:
                                '${t('實收', 'Net')} ${formatHkd(estimate.merchantTakeHome)}',
                            accent: const Color(0xFF176836),
                          ),
                          _SimMetricTile(
                            valueKey: const ValueKey('coupon-sim-commission'),
                            label: estimate.isOnlinePaid
                                ? t('平台扣佣 (${(_commissionRate * 100).round()}%)',
                                    'Commission (${(_commissionRate * 100).round()}%)')
                                : t('平台線上扣佣', 'Online commission'),
                            value: estimate.isOnlinePaid
                                ? '-${formatHkd(estimate.platformCommission)}'
                                : t('免扣佣 HK\$0.00', 'HK\$0.00'),
                            accent: CgColors.textPrimary,
                          ),
                          _SimMetricTile(
                            valueKey: const ValueKey('coupon-sim-gross-profit'),
                            label: t('扣除成本預估毛利', 'Est. gross profit'),
                            value: estimate.merchantTakeHome > 0
                                ? '${formatHkd(estimate.estimatedGrossProfit)} (${estimate.grossMarginPct.toStringAsFixed(1)}%)'
                                : formatHkd(estimate.estimatedGrossProfit),
                            accent: estimate.estimatedGrossProfit < 0
                                ? const Color(0xFFB42318)
                                : CgColors.primary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Divider(height: 1, color: Color(0xFFF0E7DC)),
                      const SizedBox(height: 8),
                      Text(
                        estimate.isOnlinePaid
                            ? t(
                                '顧客實付 ${formatHkd(estimate.customerPayable)}${estimate.inStoreTopUp > 0 ? "（線上購券 + 到店補差 ${formatHkd(estimate.inStoreTopUp)}）" : ""} · 較參考原價慳 ${formatHkd(estimate.customerSavings)}｜估算成本 -${formatHkd(estimate.estimatedDirectCost)}',
                                'Customer pays ${formatHkd(estimate.customerPayable)} · Saves ${formatHkd(estimate.customerSavings)} vs regular | Est. cost -${formatHkd(estimate.estimatedDirectCost)}',
                              )
                            : t(
                                '按${estimate.usingSampleBill ? "模擬客單" : "最低消費"} ${formatHkd(estimate.billBasis)} 計：顧客折後埋單 ${formatHkd(estimate.customerPayable)}（慳 ${formatHkd(estimate.customerSavings)}${estimate.effectiveFold != null ? " · 約 ${estimate.effectiveFold!.toStringAsFixed(1)} 折" : ""}）｜估算成本 -${formatHkd(estimate.estimatedDirectCost)}',
                                'On ${estimate.usingSampleBill ? "sample bill" : "min. spend"} ${formatHkd(estimate.billBasis)}: customer pays ${formatHkd(estimate.customerPayable)} (saves ${formatHkd(estimate.customerSavings)}) | Est. cost -${formatHkd(estimate.estimatedDirectCost)}',
                              ),
                        style: const TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: CgColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _HealthBadge extends StatelessWidget {
  const _HealthBadge({required this.tier});
  final MarginHealthTier tier;

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final (bg, fg, text) = switch (tier) {
      MarginHealthTier.healthy => (
          const Color(0xFFE8F6EE),
          const Color(0xFF176836),
          t('毛利健康', 'Healthy margin'),
        ),
      MarginHealthTier.thin => (
          const Color(0xFFFFF4E5),
          const Color(0xFF9A5B00),
          t('薄利引流', 'Traffic leader'),
        ),
      MarginHealthTier.loss => (
          const Color(0xFFFEECEB),
          const Color(0xFFB42318),
          t('蝕本預警', 'Loss warning'),
        ),
    };
    return Container(
      key: ValueKey('margin-health-${tier.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }
}

class _RateSelectorRow extends StatelessWidget {
  const _RateSelectorRow({
    required this.label,
    required this.keyPrefix,
    required this.selected,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String keyPrefix;
  final double selected;
  final List<(double, String)> options;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '$label：',
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: CgColors.textSecondary,
          ),
        ),
        for (final (val, text) in options)
          InkWell(
            key: ValueKey('$keyPrefix-${(val * 100).round()}'),
            borderRadius: BorderRadius.circular(999),
            onTap: () => onChanged(val),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
              decoration: BoxDecoration(
                color: (selected - val).abs() < 0.001
                    ? const Color(0xFF3F2A0C)
                    : Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: (selected - val).abs() < 0.001
                      ? const Color(0xFF3F2A0C)
                      : const Color(0xFFDFD3C3),
                ),
              ),
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: (selected - val).abs() < 0.001
                      ? Colors.white
                      : CgColors.textPrimary,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SimMetricTile extends StatelessWidget {
  const _SimMetricTile({
    required this.valueKey,
    required this.label,
    required this.value,
    required this.accent,
  });

  final Key valueKey;
  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 96),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: CgColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            key: valueKey,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w900,
              color: accent,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
