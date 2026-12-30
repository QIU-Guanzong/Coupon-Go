/// Read-only DTO for the settlement-scoped, UTC-dated shop dashboard.
class UsageCounts {
  const UsageCounts(this.claims, this.redemptions);

  static UsageCounts parse(Object? raw) {
    if (raw is! Map) throw const FormatException();
    final claims = raw['claims'];
    final redemptions = raw['redemptions'];
    if (claims is! int ||
        claims < 0 ||
        redemptions is! int ||
        redemptions < 0) {
      throw const FormatException();
    }
    return UsageCounts(claims, redemptions);
  }

  final int claims;
  final int redemptions;
}

class ShopUsage {
  const ShopUsage(this.id, this.name, this.counts);

  final int id;
  final String name;
  final UsageCounts counts;
}

class MerchantUsageData {
  const MerchantUsageData(this.from, this.to, this.totals, this.shops);

  final String from;
  final String to;
  final UsageCounts totals;
  final List<ShopUsage> shops;

  static DateTime? _date(Object? value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      return null;
    }
    final date = DateTime.tryParse('${value}T00:00:00Z');
    return date != null && date.toIso8601String().substring(0, 10) == value
        ? date
        : null;
  }

  static MerchantUsageData parse(Map<String, dynamic> json, int days) {
    final period = json['period'];
    final rows = json['shops'];
    if (period is! Map || period['days'] != days || rows is! List) {
      throw const FormatException();
    }
    final from = _date(period['from']);
    final to = _date(period['to']);
    if (from == null ||
        to == null ||
        days < 1 ||
        to.difference(from).inDays != days - 1) {
      throw const FormatException();
    }
    final seen = <int>{};
    final shops = <ShopUsage>[];
    for (final row in rows) {
      if (row is! Map) throw const FormatException();
      final id = row['shop_id'];
      final name = row['shop_name'];
      if (id is! int ||
          id <= 0 ||
          !seen.add(id) ||
          name is! String ||
          name.trim().isEmpty) {
        throw const FormatException();
      }
      shops.add(ShopUsage(id, name, UsageCounts.parse(row['totals'])));
    }
    return MerchantUsageData(
      period['from'] as String,
      period['to'] as String,
      UsageCounts.parse(json['totals']),
      shops,
    );
  }

  static String _cell(String value, {bool untrusted = false}) {
    final formula = RegExp(r'^[=+\-@\t\r\n＝＋－＠]');
    final safe =
        untrusted &&
            (formula.hasMatch(value) || formula.hasMatch(value.trimLeft()))
        ? "'$value"
        : value;
    return '"${safe.replaceAll('"', '""')}"';
  }

  String csv(List<String> fields) {
    final lines = [fields.map(_cell).join(',')];
    for (final shop in shops) {
      lines.add(
        [
          _cell('${shop.id}'),
          _cell(shop.name, untrusted: true),
          _cell(from),
          _cell(to),
          _cell('${shop.counts.claims}'),
          _cell('${shop.counts.redemptions}'),
        ].join(','),
      );
    }
    return '${lines.join('\r\n')}\r\n';
  }
}

/// Computes zero-HTTP conversion funnel & top-branch advisor metrics strictly
/// from [MerchantUsageData] (never reading raw JSON or duplicating row strings).
({
  double conversionPct,
  String topShopName,
  int topShopRedemptions,
  int zeroRedemptionShops,
  String headline,
  String copySlip,
}) buildMerchantUsageFunnelSummary(
  MerchantUsageData data, {
  required int days,
  required bool english,
}) {
  final claims = data.totals.claims;
  final redemptions = data.totals.redemptions;
  final conversionPct = claims > 0
      ? (redemptions / claims * 100.0)
      : (redemptions > 0 ? 100.0 : 0.0);

  var topShopName = '';
  var topShopRedemptions = -1;
  var zeroRedemptionShops = 0;

  for (final shop in data.shops) {
    if (shop.counts.claims > 0 && shop.counts.redemptions == 0) {
      zeroRedemptionShops++;
    }
    if (shop.counts.redemptions > topShopRedemptions) {
      topShopRedemptions = shop.counts.redemptions;
      topShopName = shop.name;
    }
  }
  if (topShopRedemptions < 0) topShopRedemptions = 0;

  final pctLabel = conversionPct.toStringAsFixed(1);
  final headline = english
      ? '${days}d conversion $pctLabel% · Top: $topShopName ($topShopRedemptions)'
      : '近 $days 日核銷轉化率 $pctLabel% · 最佳門店：$topShopName（$topShopRedemptions 單）';

  final copySlip = english
      ? [
          '[Coupon!Go Ops · ${days}d Usage Summary]',
          'Period: ${data.from} to ${data.to} (UTC)',
          'Claimed: $claims | Redeemed: $redemptions | Conversion: $pctLabel%',
          'Top branch: $topShopName ($topShopRedemptions redeemed)',
          'Branches with claims but 0 redemptions: $zeroRedemptionShops',
        ].join('\n')
      : [
          '【Coupon!Go 近 $days 日門店使用摘要】',
          '統計週期：${data.from} 至 ${data.to} (UTC)',
          '已領總計：$claims｜已核總計：$redemptions｜轉化率：$pctLabel%',
          '表現最佳：$topShopName（$topShopRedemptions 單）',
          '有領未核門店：$zeroRedemptionShops 間',
        ].join('\n');

  return (
    conversionPct: conversionPct,
    topShopName: topShopName,
    topShopRedemptions: topShopRedemptions,
    zeroRedemptionShops: zeroRedemptionShops,
    headline: headline,
    copySlip: copySlip,
  );
}
