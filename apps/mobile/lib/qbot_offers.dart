/// A typed reference supplied by the existing Q仔 public catalog API.
/// Never resolve an offer by title or interpret answer text as a route.
enum QBotOfferKind { coupon, package, bargain }

class QBotOffer {
  const QBotOffer(
    this.kind,
    this.id,
    this.name,
    this.shop, {
    this.price,
    this.perPerson,
    this.feesConfirmed,
    this.originalPrice,
    this.savingPct,
    this.personCount,
    this.needBooking,
    this.refundPolicy,
    this.stockLeft,
  });

  final QBotOfferKind kind;
  final int id;
  final String name, shop;
  final double? price, perPerson, originalPrice, savingPct;
  final bool? feesConfirmed, needBooking;
  final int? personCount, stockLeft;
  final String? refundPolicy;

  static double? _amount(Object? value) {
    final parsed = value is num ? value.toDouble() : double.tryParse('$value');
    return parsed != null && parsed.isFinite && parsed >= 0 ? parsed : null;
  }

  static int? _positiveInt(Object? value) {
    final parsed = value is int ? value : int.tryParse('$value');
    return parsed != null && parsed > 0 ? parsed : null;
  }

  static List<QBotOffer> parse(Object? value) {
    if (value is! List) return const [];
    final seen = <(QBotOfferKind, int)>{};
    return [
      for (final entry in value.take(8))
        if (_parseOne(entry) case final offer?)
          if (seen.add((offer.kind, offer.id))) offer,
    ];
  }

  static QBotOffer? _parseOne(Object? entry) {
    if (entry is! Map) return null;
    final kind = switch (entry['type']) {
      'coupon' => QBotOfferKind.coupon,
      'package' => QBotOfferKind.package,
      'bargain' => QBotOfferKind.bargain,
      _ => null,
    };
    final id = entry['id'], name = entry['name'], shop = entry['shop'];
    if (kind == null ||
        id is! int ||
        id <= 0 ||
        name is! String ||
        name.trim().isEmpty ||
        shop is! String ||
        shop.trim().isEmpty) {
      return null;
    }
    final rawRefund = entry['refund_policy'];
    return QBotOffer(
      kind,
      id,
      name.trim(),
      shop.trim(),
      price: _amount(entry['payable_hkd']) ?? _amount(entry['price_hkd']),
      feesConfirmed:
          entry['fees_confirmed'] is bool ? entry['fees_confirmed'] as bool : null,
      perPerson: _amount(entry['per_person_hkd']),
      originalPrice: _amount(entry['original_hkd']),
      savingPct: _amount(entry['saving_pct']),
      personCount: _positiveInt(entry['person_count']),
      needBooking:
          entry['need_booking'] is bool ? entry['need_booking'] as bool : null,
      refundPolicy: rawRefund is String && rawRefund.trim().isNotEmpty
          ? rawRefund.trim()
          : null,
      stockLeft: _positiveInt(entry['stock_left']),
    );
  }
}

/// Ordered HK districts & landmark aliases aligned 1:1 with backend `qbot_places.py`.
const List<({String zh, String en, List<String> aliases})> _kHkDistricts = [
  (zh: '銅鑼灣', en: 'Causeway Bay', aliases: ['銅鑼灣', '铜锣湾', 'causeway bay', '時代廣場', 'times square', '希慎', 'hysan', '崇光', 'sogo', '皇室堡']),
  (zh: '中環', en: 'Central', aliases: ['中環', '中环', 'central', 'ifc', '國金', '蘭桂坊', '蘇豪', 'soho', 'pmq', '置地']),
  (zh: '金鐘', en: 'Admiralty', aliases: ['金鐘', '金钟', 'admiralty', '太古廣場', 'pacific place']),
  (zh: '上環', en: 'Sheung Wan', aliases: ['上環', '上环', 'sheung wan']),
  (zh: '灣仔', en: 'Wan Chai', aliases: ['灣仔', '湾仔', 'wan chai', 'wanchai', '利東街']),
  (zh: '天后', en: 'Tin Hau', aliases: ['天后', 'tin hau', '炮台山', 'fortress hill']),
  (zh: '北角', en: 'North Point', aliases: ['北角', 'north point']),
  (zh: '太古', en: 'Taikoo', aliases: ['太古城', 'cityplaza', '鰂魚涌', 'quarry bay', '太古', 'taikoo', 'tai koo']),
  (zh: '堅尼地城', en: 'Kennedy Town', aliases: ['堅尼地城', '坚尼地城', 'kennedy town', '西環', '西环', 'sai wan']),
  (zh: '尖沙咀', en: 'Tsim Sha Tsui', aliases: ['尖沙咀', '尖沙嘴', 'tsim sha tsui', '海港城', 'harbour city', 'k11', '美麗華', '尖東']),
  (zh: '佐敦', en: 'Jordan', aliases: ['佐敦', 'jordan']),
  (zh: '西九龍', en: 'West Kowloon', aliases: ['西九龍', '西九', 'west kowloon', '圓方', 'elements']),
  (zh: '油麻地', en: 'Yau Ma Tei', aliases: ['油麻地', 'yau ma tei']),
  (zh: '旺角', en: 'Mong Kok', aliases: ['旺角', 'mong kok', 'mongkok', '朗豪坊', 'langham place', 'moko', '新世紀廣場']),
  (zh: '太子', en: 'Prince Edward', aliases: ['太子', 'prince edward']),
  (zh: '深水埗', en: 'Sham Shui Po', aliases: ['深水埗', '深水埔', 'sham shui po']),
  (zh: '紅磡', en: 'Hung Hom', aliases: ['紅磡', '红磡', 'hung hom', '黃埔', 'whampoa']),
  (zh: '九龍塘', en: 'Kowloon Tong', aliases: ['九龍塘', 'kowloon tong', '又一城', 'festival walk']),
  (zh: '九龍灣', en: 'Kowloon Bay', aliases: ['九龍灣', 'kowloon bay', '德福', 'telford', 'megabox']),
  (zh: '九龍城', en: 'Kowloon City', aliases: ['九龍城', 'kowloon city']),
  (zh: '觀塘', en: 'Kwun Tong', aliases: ['觀塘', '观塘', 'kwun tong', 'apm']),
  (zh: '將軍澳', en: 'Tseung Kwan O', aliases: ['將軍澳', '将军澳', 'tseung kwan o']),
  (zh: '沙田', en: 'Sha Tin', aliases: ['沙田', 'sha tin', 'shatin', '新城市廣場', 'new town plaza']),
  (zh: '大埔', en: 'Tai Po', aliases: ['大埔', 'tai po']),
  (zh: '葵芳', en: 'Kwai Fong', aliases: ['葵芳', 'kwai fong', '新都會廣場', 'metroplaza']),
  (zh: '荃灣', en: 'Tsuen Wan', aliases: ['荃灣', '荃湾', 'tsuen wan', '荃新天地', 'citywalk', '如心廣場']),
  (zh: '屯門', en: 'Tuen Mun', aliases: ['屯門', '屯门', 'tuen mun']),
  (zh: '元朗', en: 'Yuen Long', aliases: ['元朗', 'yuen long', 'yoho', '形點']),
  (zh: '東涌', en: 'Tung Chung', aliases: ['東涌', '东涌', 'tung chung', '東薈城', 'citygate']),
];

/// Normalizes a DB macro region ('香港' -> '香港島') or extracts a specific HK
/// district from [address] so QBot's deterministic `place_lookup` hits in <15ms.
String normalizeHkAreaForQBot(
  String area, {
  String address = '',
  bool english = false,
}) {
  final rawAddr = address.trim();
  if (rawAddr.isNotEmpty) {
    final lowerAddr = rawAddr.toLowerCase();
    for (final d in _kHkDistricts) {
      for (final alias in d.aliases) {
        if (lowerAddr.contains(alias)) {
          return english ? d.en : d.zh;
        }
      }
    }
  }
  final rawArea = area.trim();
  if (rawArea.isEmpty) return '';
  final lowerArea = rawArea.toLowerCase();
  for (final d in _kHkDistricts) {
    for (final alias in d.aliases) {
      if (lowerArea == alias || lowerArea.contains(alias)) {
        return english ? d.en : d.zh;
      }
    }
  }
  if (rawArea == '香港' ||
      rawArea == '香港島' ||
      rawArea == '港島' ||
      lowerArea == 'hong kong' ||
      lowerArea == 'hong kong island') {
    return english ? 'Hong Kong Island' : '香港島';
  }
  if (rawArea == '九龍' || rawArea == '九龙' || lowerArea == 'kowloon') {
    return english ? 'Kowloon' : '九龍';
  }
  if (rawArea == '新界' || lowerArea == 'new territories') {
    return english ? 'New Territories' : '新界';
  }
  return rawArea;
}

/// Builds a deterministic <15ms local-mode QBot prompt for [CouponDetailScreen].
String buildCouponDetailQBotPrompt({
  required String couponName,
  String areaName = '',
  String categoryName = '',
  String address = '',
  bool isLimitedTime = false,
  required bool english,
}) {
  final normArea = normalizeHkAreaForQBot(
    areaName,
    address: address,
    english: english,
  );
  final cat = categoryName.trim();
  if (isLimitedTime && normArea.isNotEmpty) {
    return english ? 'Flash deals in $normArea' : '$normArea限時優惠券';
  }
  if (normArea.isNotEmpty && cat.isNotEmpty) {
    return english
        ? 'Offers for $cat in $normArea?'
        : '$normArea$cat有咩精選優惠？';
  }
  if (normArea.isNotEmpty) {
    return english ? 'Offers in $normArea?' : '$normArea有咩精選優惠？';
  }
  return english ? 'Flash deals' : '限時秒殺';
}

/// Builds a deterministic <15ms local-mode QBot prompt for [CategoryScreen].
String buildCategoryQBotPrompt(
  String categoryZh,
  String? categoryEn, {
  String sampleArea = '',
  String sampleAddress = '',
  required bool english,
}) {
  final normArea = normalizeHkAreaForQBot(
    sampleArea,
    address: sampleAddress,
    english: english,
  );
  final zh = categoryZh.trim();
  final en = (categoryEn ?? '').trim();
  if (normArea.isNotEmpty) {
    if (english) {
      return en.isNotEmpty
          ? 'Offers for $en in $normArea?'
          : 'Offers in $normArea?';
    }
    return zh.isNotEmpty ? '$normArea$zh有咩精選優惠？' : '$normArea有咩精選優惠？';
  }
  if (english) {
    return en.isNotEmpty ? 'Nearby $en offers?' : 'What offers are near me?';
  }
  return zh.isNotEmpty ? '附近$zh有咩精選優惠？' : '我附近有咩優惠？';
}

/// Builds a wave-aware <15ms local-mode QBot prompt for [LimitedTimeScreen].
String buildLimitedTimeQBotPrompt(
  String waveTab, {
  required bool english,
}) {
  return switch (waveTab.trim()) {
    'offpeak' => english ? 'Afternoon tea flash deals' : '下午茶限時優惠',
    'late' => english ? 'Flash deals ending today' : '今日到期限時優惠',
    _ => english ? 'Flash deals' : '限時秒殺',
  };
}

/// Pure sanitizer for MerchantRedemptionRecoveryScreen POS inputs.
String sanitizeRecoveryQuery(String raw, String kind) {
  switch (kind) {
    case 'phone':
      final digits = raw.replaceAll(RegExp(r'\D'), '');
      final hk00852 = RegExp(r'^00852([2-9]\d{7})$').firstMatch(digits);
      if (hk00852 != null) return hk00852.group(1)!;
      final hk852 = RegExp(r'^852([2-9]\d{7})$').firstMatch(digits);
      if (hk852 != null) return hk852.group(1)!;
      return digits;
    case 'order_id':
      var cleaned = raw.trim().replaceFirst(
            RegExp(
              r'^(?:order[-_:\s#]*|ord[-_:\s#]*|訂單(?:編號)?[-_:\s#：]*|#|\s|[:：])+',
              caseSensitive: false,
            ),
            '',
          );
      cleaned = cleaned.trim();
      if (!RegExp(r'^\d+$').hasMatch(cleaned)) return '';
      final parsed = int.tryParse(cleaned);
      if (parsed == null || parsed <= 0) return '';
      return parsed.toString();
    case 'code_suffix':
      final digits = raw.replaceAll(RegExp(r'\D'), '');
      if (digits.isEmpty) return '';
      return digits.length > 6 ? digits.substring(digits.length - 6) : digits;
    default:
      return raw.trim();
  }
}

/// Builds a concise bilingual admin operations backlog digest for clipboard sharing.
String buildAdminOverviewDigest({
  required String role,
  required int invoicesPending,
  required int discrepanciesOpen,
  required int reviewsDisputed,
  required Map<String, dynamic> settlementsByStatus,
  required bool english,
}) {
  int safeInt(Object? v) =>
      v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim()) ?? 0);
  final sortedKeys = settlementsByStatus.keys.toList()..sort();
  final statusParts = <String>[
    for (final k in sortedKeys) '$k=${safeInt(settlementsByStatus[k])}',
  ];
  final totalBacklog = invoicesPending + discrepanciesOpen + reviewsDisputed;
  final statusText =
      statusParts.isEmpty ? (english ? 'none' : '無') : statusParts.join(', ');
  return english
      ? [
          '[Coupon!Go Admin Backlog · role=${role.toUpperCase()}]',
          'Action queue total: $totalBacklog',
          'Pending invoices: $invoicesPending | Open discrepancies: $discrepanciesOpen | Disputed reviews: $reviewsDisputed',
          'Settlements by status: $statusText',
        ].join('\n')
      : [
          '【Coupon!Go 管理待辦摘要｜${role.toUpperCase()}】',
          '待處理總數：$totalBacklog 項',
          '待審核發票：$invoicesPending｜未處理差異：$discrepanciesOpen｜評價申訴：$reviewsDisputed',
          '結算單狀態：$statusText',
        ].join('\n');
}

/// Aggregates page-level financial metrics for [SettlementsScreen] (Merchant & Admin views).
({
  int count,
  double grossTotal,
  double commissionTotal,
  double netTotal,
  double outstandingTotal,
  int pendingCount,
  String summaryLine,
  String copySlip,
}) summarizeSettlementRows(
  List<dynamic> items, {
  required bool merchantView,
  required bool english,
}) {
  const pendingStatuses = {
    'pending',
    'draft',
    'ready',
    'open',
    'processing',
    'disputed',
  };
  double safeDouble(Object? v) =>
      v is num ? v.toDouble() : (double.tryParse('${v ?? 0}'.trim()) ?? 0.0);
  String fmtHkd(double amount) => 'HK\$${amount.toStringAsFixed(2)}';

  var count = 0;
  var grossTotal = 0.0;
  var commissionTotal = 0.0;
  var netTotal = 0.0;
  var outstandingTotal = 0.0;
  var pendingCount = 0;
  final periods = <String>{};

  for (final raw in items) {
    if (raw is! Map) continue;
    count++;
    grossTotal += safeDouble(raw['gross_amount']);
    commissionTotal +=
        safeDouble(raw['commission'] ?? raw['commission_amount']);
    netTotal += safeDouble(raw['net_amount']);
    outstandingTotal += safeDouble(raw['outstanding_net']);
    final st = '${raw['status'] ?? ''}'.trim().toLowerCase();
    if (pendingStatuses.contains(st)) pendingCount++;
    final period = '${raw['period'] ?? ''}'.trim();
    if (period.isNotEmpty) periods.add(period);
  }

  final periodLabel = periods.isEmpty
      ? ''
      : (english ? ' (${periods.join(', ')})' : '（${periods.join('、')}）');
  final summaryLine = merchantView
      ? (english
          ? '$count statement(s) · Net ${fmtHkd(netTotal)} · Outstanding ${fmtHkd(outstandingTotal.abs())} · Pending $pendingCount'
          : '本頁 $count 筆結算 · 商戶淨額 ${fmtHkd(netTotal)} · 待結算 ${fmtHkd(outstandingTotal.abs())} · 待跟進 $pendingCount 筆')
      : (english
          ? '$count row(s) · Gross ${fmtHkd(grossTotal)} · Comm ${fmtHkd(commissionTotal)} · Net ${fmtHkd(netTotal)}'
          : '本頁 $count 筆 · 毛額 ${fmtHkd(grossTotal)} · 佣金 ${fmtHkd(commissionTotal)} · 淨額 ${fmtHkd(netTotal)}');
  final roleTag = merchantView
      ? (english ? 'Merchant' : '商戶對賬')
      : (english ? 'Admin Finance' : '平台財務');
  final copySlip = english
      ? [
          '[Coupon!Go Settlements · $roleTag$periodLabel]',
          'Rows: $count | Pending/Open: $pendingCount',
          'Gross: ${fmtHkd(grossTotal)} | Commission: ${fmtHkd(commissionTotal)} | Net: ${fmtHkd(netTotal)} | Outstanding: ${fmtHkd(outstandingTotal)}',
        ].join('\n')
      : [
          '【Coupon!Go 結算單匯總｜$roleTag$periodLabel】',
          '本頁筆數：$count 筆｜待跟進：$pendingCount 筆',
          '核銷毛額：${fmtHkd(grossTotal)}｜佣金：${fmtHkd(commissionTotal)}｜商戶淨額：${fmtHkd(netTotal)}｜未結餘額：${fmtHkd(outstandingTotal)}',
        ].join('\n');

  return (
    count: count,
    grossTotal: grossTotal,
    commissionTotal: commissionTotal,
    netTotal: netTotal,
    outstandingTotal: outstandingTotal,
    pendingCount: pendingCount,
    summaryLine: summaryLine,
    copySlip: copySlip,
  );
}
