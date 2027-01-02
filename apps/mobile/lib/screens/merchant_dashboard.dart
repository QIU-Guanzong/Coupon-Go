import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback;
import 'package:url_launcher/url_launcher.dart';

import '../api_client.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../theme.dart';
import '../widgets/merchant_layout.dart';
import '../widgets/merchant_trend.dart';
import '../widgets/widgets.dart';
import 'merchant_payout.dart';
import 'merchant_reviews.dart' show MerchantReviewsScreen;
import 'vendor_coupon_form.dart' show IssueCouponScreen;
import 'vendor_coupon_workspace.dart' show VendorCouponDetail;
import 'vendor_packages.dart' show VendorPackagesScreen;

const _paper = Color(0xFFFAF7F1);
const _ink = Color(0xFF26221B);
const _rule = Color(0xFFE5DED0);

String _money(Object? value) =>
    value is num ? 'HK\$${value.toStringAsFixed(2)}' : '—';
String _count(Object? value) => value is num ? '${value.toInt()}' : '—';
String _rate(Object? value, Object? claims) =>
    value is num && claims is num && claims > 0
        ? '${(value * 100).toStringAsFixed(1)}%'
        : '—';
Map _map(Object? value) => value is Map ? value : const {};
Iterable<Map> _rows(Object? value) =>
    value is List ? value.whereType<Map>() : const [];
String _period(Map period) {
  final from = period['from'];
  final to = period['to'];
  return from is String && to is String ? '$from – $to (UTC)' : '—';
}

String? _unresolved(BuildContext context, Map balance) {
  final transfers = balance['unknown_transfer_count'];
  final reversals = balance['unknown_reversal_count'];
  if (transfers is! num || reversals is! num) {
    return context.tr(
        '待核對流水狀態暫不可用，請先核對。', 'Review the ledger to confirm pending entries.');
  }
  if (transfers == 0 && reversals == 0) return null;
  final amount = balance['unknown_transfer_amount'];
  final amountText = amount is num && transfers > 0
      ? context.tr('（涉及 ${_money(amount)}）', ' (${_money(amount)})')
      : '';
  return context.tr(
    '有 ${_count(transfers)} 筆轉帳$amountText及 ${_count(reversals)} 筆沖回待核對；待確認金額不代表已到帳。',
    '${_count(transfers)} transfers$amountText and ${_count(reversals)} reversals are under review. These amounts have not been confirmed as received.',
  );
}

String _mode(BuildContext context, Object? mode) => switch (mode) {
      'stripe_live' => context.tr('已開通正式收款', 'Live payments enabled'),
      'simulated' ||
      'stripe_test' =>
        context.tr('未開通正式收款', 'Live payments are not enabled'),
      'unavailable' => context.tr('未設定收款帳戶', 'Payments account not set up'),
      _ => context.tr('收款狀態待確認', 'Payments status unconfirmed'),
    };

String _errorText(BuildContext context, Object error) => error is ApiException
    ? error.message
    : context.tr('暫時無法讀取資料，請重試', 'Could not load the data. Try again.');

/// Formats server-provided merchant report metrics for WhatsApp/WeChat sharing.
String formatMerchantDigestText({
  required Map report,
  required int days,
  required bool english,
}) {
  final totals = _map(report['totals']);
  final shops = _rows(report['shops'])
      .where((s) => s['shop_id'] is int)
      .take(3)
      .toList();
  final topOffers = _rows(report['top_offers']).toList();
  final period = _map(report['period']);
  final lines = <String>[
    english
        ? 'Coupon!Go Merchant Digest (Last $days days)'
        : 'Coupon!Go 掌櫃經營簡報（近 $days 日）',
    if (period['from'] is String && period['to'] is String)
      english
          ? 'Period: ${_period(period)}'
          : '統計週期：${_period(period)}',
    english
        ? 'Claims: ${_count(totals['claims'])} · Redemptions: ${_count(totals['redemptions'])} · Conversion: ${_rate(totals['conversion_rate'], totals['claims'])}'
        : '總領券：${_count(totals['claims'])} · 總核銷：${_count(totals['redemptions'])} · 核銷率：${_rate(totals['conversion_rate'], totals['claims'])}',
    english
        ? 'Gross sales: ${_money(totals['gross_amount'])} · Net: ${_money(totals['net_amount'])}'
        : '總成交額：${_money(totals['gross_amount'])} · 淨額：${_money(totals['net_amount'])}',
  ];
  if (shops.isNotEmpty) {
    lines.add(english ? '\nTop shops:' : '\n重點店舖表現：');
    for (var i = 0; i < shops.length; i++) {
      final shop = shops[i];
      final st = _map(shop['totals']);
      final name = '${shop['shop_name'] ?? (english ? 'Shop' : '店舖')}';
      lines.add(
        english
            ? '${i + 1}. $name — ${_count(st['redemptions'])} redeemed · ${_money(st['gross_amount'])}'
            : '${i + 1}. $name — 核銷 ${_count(st['redemptions'])} · 成交 ${_money(st['gross_amount'])}',
      );
    }
  }
  if (topOffers.isNotEmpty) {
    final top = topOffers.first;
    final offerName = '${top['offer_name'] ?? (english ? 'Top offer' : '熱門優惠')}';
    lines.add(
      english
          ? '\n#1 Offer: $offerName (${_count(top['redemptions'])} redeemed · ${_money(top['gross_amount'])})'
          : '\nTop 1 熱門優惠：$offerName（核銷 ${_count(top['redemptions'])} · ${_money(top['gross_amount'])}）',
    );
  }
  return lines.join('\n');
}

/// Deterministic, zero-hallucination AI operational insights grounded strictly
/// in the merchant's live funnel and settlement figures.
List<({IconData icon, String title, String detail, Color tone})>
    buildMerchantAiInsights({
  required BuildContext context,
  required Map report,
  required Map? balance,
  required int days,
}) {
  final totals = _map(report['totals']);
  final claims = (totals['claims'] as num?)?.toInt() ?? 0;
  final redemptions = (totals['redemptions'] as num?)?.toInt() ?? 0;
  final rate = (totals['conversion_rate'] as num?)?.toDouble() ??
      (claims > 0 ? redemptions / claims : 0.0);
  final lowRows = _rows(report['low_conversion_offers']).toList();
  final topRows = _rows(report['top_offers']).toList();
  final insights =
      <({IconData icon, String title, String detail, Color tone})>[];

  if (claims == 0) {
    insights.add((
      icon: Icons.campaign_outlined,
      title: context.tr('冷啟動引流建議', 'Traffic Kickstart'),
      detail: context.tr(
        '近 $days 日暫未有領券記錄，建議先發佈 1 張免門檻引流優惠券或雙人午市套餐吸引周邊新客。',
        'No claims in the last $days days. Launch a free entry coupon or 2-person lunch set to attract nearby diners.',
      ),
      tone: const Color(0xFF9A5400),
    ));
  } else if (rate < 0.25) {
    insights.add((
      icon: Icons.trending_down_rounded,
      title: context.tr(
        '領券到店轉化偏低（${(rate * 100).toStringAsFixed(1)}%）',
        'Low Claim-to-Visit Conversion (${(rate * 100).toStringAsFixed(1)}%)',
      ),
      detail: context.tr(
        '已領 $claims 張但僅核銷 $redemptions 張；建議縮短限時券有效期營造緊迫感，並提醒收銀員主動詢問顧客出示 Q Wallet 動態碼。',
        '$claims claimed vs $redemptions redeemed. Consider shorter flash windows and cashier prompts at checkout.',
      ),
      tone: const Color(0xFFB42318),
    ));
  } else if (rate >= 0.50) {
    insights.add((
      icon: Icons.workspace_premium_outlined,
      title: context.tr(
        '高核銷健康漏斗（${(rate * 100).toStringAsFixed(1)}%）',
        'Strong Funnel Conversion (${(rate * 100).toStringAsFixed(1)}%)',
      ),
      detail: context.tr(
        '到店核銷率表現優異！建議加推高客單價 2–4 人精選套餐或開啟商戶印花卡鎖定回頭熟客。',
        'High visit conversion! Add a 2–4 person set meal or stamp card to lift average ticket size and repeat visits.',
      ),
      tone: const Color(0xFF1E6B43),
    ));
  } else {
    insights.add((
      icon: Icons.insights_rounded,
      title: context.tr(
        '穩健到店轉化（${(rate * 100).toStringAsFixed(1)}%）',
        'Steady Visit Funnel (${(rate * 100).toStringAsFixed(1)}%)',
      ),
      detail: context.tr(
        '近 $days 日共錄得 $claims 次領券、$redemptions 次核銷；可針對下午茶或晚市離峰時段增設專屬優惠提升翻枱率。',
        '$claims claims and $redemptions redemptions over $days days. Target off-peak tea or late-dinner slots to lift table turns.',
      ),
      tone: const Color(0xFF7D4900),
    ));
  }

  if (lowRows.isNotEmpty) {
    final firstLow = '${lowRows.first['offer_name'] ?? ''}';
    if (firstLow.isNotEmpty) {
      insights.add((
        icon: Icons.tune_rounded,
        title: context.tr('待優化優惠提示', 'Offer Tuning Candidate'),
        detail: context.tr(
          '「$firstLow」領取後核銷率偏低，建議檢查最低消費門檻或改為免預約條款提升到店意願。',
          '"$firstLow" has low post-claim redemption. Consider lowering minimum spend or enabling walk-in terms.',
        ),
        tone: const Color(0xFF8A5300),
      ));
    }
  } else if (topRows.isNotEmpty) {
    final bestName = '${topRows.first['offer_name'] ?? ''}';
    if (bestName.isNotEmpty) {
      insights.add((
        icon: Icons.local_fire_department_outlined,
        title: context.tr('爆款複製建議', 'Top Performer Playbook'),
        detail: context.tr(
          '「$bestName」帶動最多到店核銷，可一鍵複製同結構發佈週末或雙人升級版。',
          '"$bestName" leads redemptions. Clone its structure into a weekend or 2-person upgrade deal.',
        ),
        tone: const Color(0xFF1E6B43),
      ));
    }
  }
  return insights;
}

class MerchantClosingTicketSpec {
  const MerchantClosingTicketSpec({
    required this.hkStamp,
    required this.claimsText,
    required this.redemptionsText,
    required this.conversionText,
    required this.grossText,
    required this.netText,
    required this.withdrawableText,
    required this.pendingText,
    required this.topShopLine,
    required this.topOfferLine,
    required this.bossReportText,
  });

  final String hkStamp;
  final String claimsText;
  final String redemptionsText;
  final String conversionText;
  final String grossText;
  final String netText;
  final String? withdrawableText;
  final String? pendingText;
  final String? topShopLine;
  final String? topOfferLine;
  final String bossReportText;
}

MerchantClosingTicketSpec buildMerchantClosingTicketSpec({
  required Map report,
  Map? balance,
  required int days,
  DateTime? nowUtc,
  required bool english,
}) {
  final hk = (nowUtc ?? DateTime.now()).toUtc().add(const Duration(hours: 8));
  String p2(int n) => n.toString().padLeft(2, '0');
  final hkStamp =
      '${hk.year}-${p2(hk.month)}-${p2(hk.day)} ${p2(hk.hour)}:${p2(hk.minute)} HKT';
  final totals = _map(report['totals']);
  final claimsText = _count(totals['claims']);
  final redemptionsText = _count(totals['redemptions']);
  final conversionText = _rate(totals['conversion_rate'], totals['claims']);
  final grossText = _money(totals['gross_amount']);
  final netText = _money(totals['net_amount']);
  final withdrawableText = balance != null && balance['withdrawable'] is num
      ? _money(balance['withdrawable'])
      : null;
  final pendingText = balance != null && balance['pending_settlement'] is num
      ? _money(balance['pending_settlement'])
      : null;

  final shops = _rows(report['shops']).where((s) => s['shop_id'] is int);
  String? topShopLine;
  if (shops.isNotEmpty) {
    final s = shops.first;
    final st = _map(s['totals']);
    final sname = '${s['shop_name'] ?? (english ? 'Shop' : '店舖')}';
    topShopLine = english
        ? '$sname (${_count(st['redemptions'])} redeemed · ${_money(st['gross_amount'])})'
        : '$sname（核銷 ${_count(st['redemptions'])} · 成交 ${_money(st['gross_amount'])}）';
  }
  final topOffers = _rows(report['top_offers']);
  String? topOfferLine;
  if (topOffers.isNotEmpty) {
    final o = topOffers.first;
    final oname = '${o['offer_name'] ?? (english ? 'Top offer' : '熱門優惠')}';
    topOfferLine = english
        ? '$oname (${_count(o['redemptions'])} redeemed · ${_money(o['gross_amount'])})'
        : '$oname（核銷 ${_count(o['redemptions'])} · 成交 ${_money(o['gross_amount'])}）';
  }

  final lines = <String>[
    english
        ? '[Coupon!Go Boss Closing Z-Report · Last $days days]'
        : '【Coupon!Go 掌櫃打烊交班日報 · 近 $days 日】',
    english ? 'Printed: $hkStamp' : '打印時間：$hkStamp',
    english
        ? 'Redemptions: $redemptionsText (Claims $claimsText · Conversion $conversionText)'
        : '核銷筆數：$redemptionsText 筆（領券 $claimsText · 到店轉化 $conversionText）',
    english
        ? 'Gross sales: $grossText | Net settlement: $netText'
        : '總成交額：$grossText｜商戶淨額：$netText',
    if (withdrawableText != null || pendingText != null)
      english
          ? 'Balance: Withdrawable ${withdrawableText ?? '—'} · Pending ${pendingText ?? '—'}'
          : '結算帳戶：可提現 ${withdrawableText ?? '—'} · 待結算 ${pendingText ?? '—'}',
    if (topShopLine != null)
      english ? 'Top shop: $topShopLine' : '主力店舖：$topShopLine',
    if (topOfferLine != null)
      english ? 'Top offer: $topOfferLine' : '爆款項目：$topOfferLine',
  ];

  return MerchantClosingTicketSpec(
    hkStamp: hkStamp,
    claimsText: claimsText,
    redemptionsText: redemptionsText,
    conversionText: conversionText,
    grossText: grossText,
    netText: netText,
    withdrawableText: withdrawableText,
    pendingText: pendingText,
    topShopLine: topShopLine,
    topOfferLine: topOfferLine,
    bossReportText: lines.join('\n'),
  );
}

Future<void> showMerchantClosingTicketSheet(
  BuildContext context, {
  required Map report,
  Map? balance,
  required int days,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) {
      final english = sheetCtx.tr('zh', 'en') == 'en';
      final spec = buildMerchantClosingTicketSpec(
        report: report,
        balance: balance,
        days: days,
        english: english,
      );
      Widget kpiTile(String label, String value, {bool highlight = false}) =>
          Container(
            width: 128,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: highlight ? const Color(0xFFFFF3EE) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: highlight
                    ? const Color(0xFFF0C7C0)
                    : const Color(0xFFE7DDD0),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: CgColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w900,
                    color: highlight ? CgColors.primary : _ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          );

      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: ClipPath(
                key: const ValueKey('merchant-closing-z-ticket'),
                clipper: const CgTicketClipper(
                  borderRadius: 18,
                  notchRadius: 9,
                  verticalSplitFraction: 0.70,
                ),
                child: CustomPaint(
                  foregroundPainter: const CgTicketBorderPainter(
                    borderColor: Color(0xFFE2D4BC),
                    perforationColor: Color(0xFFD5B7AC),
                    borderRadius: 18,
                    notchRadius: 9,
                    verticalSplitFraction: 0.70,
                  ),
                  child: Material(
                    color: const Color(0xFFFFFCF6),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  sheetCtx.tr(
                                    'Z-REPORT · 掌櫃打烊交班票根',
                                    'Z-REPORT · CLOSING SETTLEMENT TICKET',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.9,
                                    color: CgColors.brassGold,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: sheetCtx.tr('關閉票根', 'Close ticket'),
                                visualDensity: VisualDensity.compact,
                                onPressed: () => Navigator.of(sheetCtx).pop(),
                                icon: const Icon(Icons.close_rounded, size: 19),
                              ),
                            ],
                          ),
                          Text(
                            sheetCtx.tr(
                              '打烊結算對數單（近 $days 日）',
                              'Closing Z-Report (Last $days days)',
                            ),
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                              color: _ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${spec.hkStamp} · ${_period(_map(report['period']))}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: CgColors.textSecondary,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              kpiTile(
                                sheetCtx.tr('總核銷', 'Redemptions'),
                                spec.redemptionsText,
                                highlight: true,
                              ),
                              kpiTile(
                                sheetCtx.tr('到店轉化', 'Conversion'),
                                spec.conversionText,
                              ),
                              kpiTile(
                                sheetCtx.tr('成交總額', 'Gross sales'),
                                spec.grossText,
                              ),
                              kpiTile(
                                sheetCtx.tr('商戶淨額', 'Net settlement'),
                                spec.netText,
                                highlight: true,
                              ),
                            ],
                          ),
                          if (spec.withdrawableText != null ||
                              spec.pendingText != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              sheetCtx.tr(
                                '結算帳戶：可提現 ${spec.withdrawableText ?? '—'} · 待結算 ${spec.pendingText ?? '—'}',
                                'Balance: Withdrawable ${spec.withdrawableText ?? '—'} · Pending ${spec.pendingText ?? '—'}',
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _ink,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                          if (spec.topShopLine != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              sheetCtx.tr(
                                '主力店舖：${spec.topShopLine}',
                                'Top shop: ${spec.topShopLine}',
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                color: CgColors.textSecondary,
                              ),
                            ),
                          ],
                          if (spec.topOfferLine != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              sheetCtx.tr(
                                '爆款項目：${spec.topOfferLine}',
                                'Top offer: ${spec.topOfferLine}',
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                color: CgColors.textSecondary,
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          Transform.rotate(
                            angle: -0.04,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF4F2),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color:
                                      CgColors.primary.withValues(alpha: 0.72),
                                  width: 1.2,
                                ),
                              ),
                              child: Text(
                                sheetCtx.tr(
                                  '核對無誤 · Z-VERIFIED',
                                  'AUDITED · Z-VERIFIED',
                                ),
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                  color: CgColors.primary,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                key: const ValueKey('merchant-closing-copy-btn'),
                                onPressed: () async {
                                  final msg = sheetCtx.tr(
                                    '已複製掌櫃打烊老闆日報',
                                    'Boss closing report copied',
                                  );
                                  await Clipboard.setData(
                                      ClipboardData(text: spec.bossReportText));
                                  HapticFeedback.selectionClick();
                                  if (!context.mounted) return;
                                  showCgToast(context, msg);
                                },
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: _ink,
                                  side: const BorderSide(
                                      color: Color(0xFFDCC7AA)),
                                  backgroundColor: Colors.white,
                                  minimumSize: const Size(0, 42),
                                  shape: const StadiumBorder(),
                                ),
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: Text(
                                  sheetCtx.tr('複製老闆日報', 'Copy boss slip'),
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800),
                                ),
                              ),
                              FilledButton.icon(
                                key: const ValueKey(
                                    'merchant-closing-whatsapp-btn'),
                                onPressed: () async {
                                  final fallbackMsg = sheetCtx.tr(
                                    '已複製老闆日報，可直接貼到 WhatsApp 傳送。',
                                    'Boss closing report copied for WhatsApp.',
                                  );
                                  final waUri = Uri.parse(
                                    'https://wa.me/?text=${Uri.encodeComponent(spec.bossReportText)}',
                                  );
                                  final opened = await launchUrl(
                                    waUri,
                                    mode: LaunchMode.externalApplication,
                                  ).catchError((_) => false);
                                  if (!opened) {
                                    await Clipboard.setData(ClipboardData(
                                        text: spec.bossReportText));
                                    HapticFeedback.selectionClick();
                                    if (!context.mounted) return;
                                    showCgToast(context, fallbackMsg);
                                  }
                                },
                                style: FilledButton.styleFrom(
                                  backgroundColor: CgColors.primary,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size(0, 42),
                                  shape: const StadiumBorder(),
                                ),
                                icon: const Icon(Icons.send_rounded, size: 16),
                                label: Text(
                                  sheetCtx.tr('WhatsApp 報數', 'WhatsApp boss'),
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Overview of the accounts and shops this merchant may view.
class MerchantDashboardScreen extends StatefulWidget {
  const MerchantDashboardScreen({super.key, required this.api});
  final ApiClient api;

  @override
  State<MerchantDashboardScreen> createState() =>
      _MerchantDashboardScreenState();
}

class _MerchantDashboardScreenState extends State<MerchantDashboardScreen> {
  Map? _balance, _dashboard;
  String? _balanceError, _dashboardError;
  int _days = 30;
  int _metricsRequest = 0, _balanceRequest = 0;
  late int _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.sessionRevision;
    widget.api.addListener(_onSession);
    _refresh();
  }

  @override
  void didUpdateWidget(covariant MerchantDashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api == widget.api) return;
    oldWidget.api.removeListener(_onSession);
    widget.api.addListener(_onSession);
    _resetSession();
  }

  @override
  void dispose() {
    widget.api.removeListener(_onSession);
    super.dispose();
  }

  void _onSession() {
    if (_session != widget.api.sessionRevision) _resetSession();
  }

  void _resetSession() {
    _session = widget.api.sessionRevision;
    _dashboard = null;
    _refresh();
  }

  Future<void> _refresh() async {
    await Future.wait([_loadMetrics(), _loadBalance()]);
  }

  bool _metricsLoading = false;

  Future<void> _loadMetrics({int? days}) async {
    final request = ++_metricsRequest;
    setState(() {
      if (days != null && days != _days) _dashboard = null;
      _days = days ?? _days;
      _dashboardError = null;
      _metricsLoading = true;
    });
    try {
      final report = await widget.api.merchantDashboard(_days);
      if (report['shops'] is! List || report['totals'] is! Map) {
        throw const FormatException('Invalid merchant dashboard');
      }
      if (mounted && request == _metricsRequest) {
        setState(() => _dashboard = report);
      }
    } catch (error) {
      if (mounted && request == _metricsRequest) {
        setState(() {
          if (error is ApiException &&
              (error.status == 401 || error.status == 403)) {
            _dashboard = null;
          }
          _dashboardError = _errorText(context, error);
        });
      }
    } finally {
      if (mounted && request == _metricsRequest) {
        setState(() => _metricsLoading = false);
      }
    }
  }

  Future<void> _loadBalance() async {
    final request = ++_balanceRequest;
    setState(() {
      _balance = null;
      _balanceError = null;
    });
    try {
      final balance = await widget.api.merchantBalance();
      if (mounted && request == _balanceRequest) {
        setState(() => _balance = balance);
      }
    } catch (error) {
      if (mounted && request == _balanceRequest) {
        setState(() => _balanceError = _errorText(context, error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _dashboard;
    final shops =
        _rows(report?['shops']).where((s) => s['shop_id'] is int).toList();
    final balanceShops = _balance?['shops'];
    final hasNoShops = balanceShops is List && balanceShops.isEmpty;
    return _ReportPage(
      title: context.tr('經營報表與餘額', 'Reports and balance'),
      onRefresh: _refresh,
      children: [
        _ReportHero(
          icon: Icons.query_stats_outlined,
          title: context.tr('經營概覽', 'Business overview'),
          subtitle:
              context.tr('所有可查看的店舖 · 港幣 HKD', 'All accessible shops · HKD'),
        ),
        if (report != null && shops.isNotEmpty) ...[
          const SizedBox(height: 16),
          Builder(builder: (context) {
            final insights = buildMerchantAiInsights(
              context: context,
              report: report,
              balance: _balance,
              days: _days,
            );
            if (insights.isEmpty) return const SizedBox.shrink();
            return Container(
              key: const ValueKey('merchant-ai-advisor-card'),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFCF6),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE6D5B8)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFEFE0),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFE5C49F)),
                          ),
                          child: Text(
                            context.tr('Q仔掌櫃 AI 診斷', 'Q仔 Merchant AI Advisor'),
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF7D4900),
                            ),
                          ),
                        ),
                        TextButton.icon(
                          key: const ValueKey('merchant-copy-ai-advice'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                          ),
                          onPressed: () async {
                            HapticFeedback.lightImpact();
                            final buf = StringBuffer()
                              ..writeln(context.tr(
                                '【Coupon!Go Q仔掌櫃經營診斷（近 $_days 日）】',
                                '[Coupon!Go Merchant AI Diagnosis (Last $_days days)]',
                              ));
                            for (final item in insights) {
                              buf.writeln('• ${item.title}：${item.detail}');
                            }
                            await Clipboard.setData(
                                ClipboardData(text: buf.toString().trim()));
                            if (!context.mounted) return;
                            showCgToast(
                              context,
                              context.tr('已複製 AI 經營診斷建議',
                                  'AI operational diagnosis copied'),
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 14),
                          label: Text(
                            context.tr('複製建議', 'Copy advice'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (var idx = 0; idx < insights.length; idx++) ...[
                    if (idx > 0) const Divider(height: 16, color: _rule),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(insights[idx].icon,
                            size: 18, color: insights[idx].tone),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                insights[idx].title,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: insights[idx].tone,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                insights[idx].detail,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  height: 1.4,
                                  color: _ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          }),
        ],
        const SizedBox(height: 20),
        _ReportColumns(
          lead: _ReportPanel(
            title: context.tr('經營數據', 'Operating results'),
            action: Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (report != null && shops.isNotEmpty) ...[
                  TextButton.icon(
                    key: const ValueKey('merchant-open-closing-ticket'),
                    onPressed: () => showMerchantClosingTicketSheet(
                      context,
                      report: report,
                      balance: _balance,
                      days: _days,
                    ),
                    icon: const Icon(Icons.confirmation_number_outlined,
                        size: 16),
                    label: Text(context.tr('打烊交班票根', 'Closing ticket')),
                  ),
                  TextButton.icon(
                    key: const ValueKey('merchant-copy-digest'),
                    onPressed: () async {
                      final english = context.tr('zh', 'en') == 'en';
                      final copiedMsg = context.tr(
                        '已複製經營簡報，可直接貼到群組。',
                        'Digest copied for sharing.',
                      );
                      final digest = formatMerchantDigestText(
                        report: report,
                        days: _days,
                        english: english,
                      );
                      await Clipboard.setData(ClipboardData(text: digest));
                      if (!context.mounted) return;
                      showCgToast(context, copiedMsg);
                    },
                    icon: const Icon(Icons.content_copy_outlined, size: 16),
                    label: Text(context.tr('複製經營簡報', 'Copy digest')),
                  ),
                  TextButton.icon(
                    key: const ValueKey('merchant-whatsapp-digest'),
                    onPressed: () async {
                      final english = context.tr('zh', 'en') == 'en';
                      final fallbackMsg = context.tr(
                        '已複製經營簡報，請貼到 WhatsApp 傳送。',
                        'Digest copied for WhatsApp.',
                      );
                      final digest = formatMerchantDigestText(
                        report: report,
                        days: _days,
                        english: english,
                      );
                      final uri = Uri.parse(
                        'https://wa.me/?text=${Uri.encodeComponent(digest)}',
                      );
                      final opened = await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      ).catchError((_) => false);
                      if (!opened) {
                        await Clipboard.setData(ClipboardData(text: digest));
                        if (!context.mounted) return;
                        showCgToast(context, fallbackMsg);
                      }
                    },
                    icon: const Icon(Icons.send_rounded, size: 16),
                    label: Text(context.tr('WhatsApp 傳送', 'WhatsApp')),
                  ),
                ],
                DropdownButtonHideUnderline(
                  child: DropdownButton<int>(
                    key: const ValueKey('merchant-report-date-range'),
                    value: _days,
                    borderRadius: BorderRadius.circular(12),
                    onChanged: (days) {
                      if (days != null && days != _days) _loadMetrics(days: days);
                    },
                    items: [
                      for (final days in const [7, 30, 90])
                        DropdownMenuItem(
                          value: days,
                          child: Text(context.tr('近 $days 日', 'Last $days days')),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            children: [
              if (report == null)
                _ReportState(error: _dashboardError, retry: _loadMetrics)
              else ...[
                if (_metricsLoading) const LinearProgressIndicator(),
                if (_dashboardError != null)
                  _ReportState(error: _dashboardError, retry: _loadMetrics),
                if (shops.isEmpty)
                  Text(context.tr('暫無可查看的店舖。', 'No shops to show.'))
                else
                  _OperatingResults(
                    report: report,
                    onCreateDraft: (draft) => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => IssueCouponScreen(
                          api: widget.api,
                          copyCoupon: draft,
                        ),
                      ),
                    ),
                    onOpenPackages: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => VendorPackagesScreen(api: widget.api),
                      ),
                    ),
                    onOpenReviews: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MerchantReviewsScreen(api: widget.api),
                      ),
                    ),
                  ),
              ],
            ],
          ),
          side: _ReportPanel(
            title: context.tr('商戶餘額', 'Merchant balance'),
            children: [
              if (_balance == null)
                _ReportState(error: _balanceError, retry: _loadBalance)
              else if (hasNoShops)
                Text(context.tr(
                    '暫無可查看餘額的店舖。', 'No shops with balances to show.'))
              else
                _BalanceBreakdown(
                  balance: _balance!,
                  onReview: () =>
                      Navigator.of(context).pushNamed('/vendor/settlements'),
                  actionLabel: context.tr('查看結算單', 'View statements'),
                ),
            ],
          ),
        ),
        if (report != null && shops.isNotEmpty) ...[
          const SizedBox(height: 16),
          _ReportPanel(
            title: context.tr('各店表現', 'Shop performance'),
            action: TextButton.icon(
              onPressed: () => Navigator.of(context)
                  .pushNamed('/vendor/usage', arguments: _days),
              icon: const Icon(Icons.download_outlined),
              label:
                  Text(context.tr('領券與核銷 CSV', 'Claims and redemptions CSV')),
            ),
            children: [
              for (final shop in shops)
                _ShopLink(
                  name: '${shop['shop_name'] ?? context.tr('店舖', 'Shop')}',
                  totals: _map(shop['totals']),
                  onTap: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => MerchantShopDashboardScreen(
                      api: widget.api,
                      shopId: shop['shop_id'] as int,
                      shopName:
                          '${shop['shop_name'] ?? context.tr('店舖', 'Shop')}',
                      days: _days,
                    ),
                  )),
                ),
            ],
          ),
        ],
        if (report != null && shops.isNotEmpty) ...[
          const SizedBox(height: 16),
          _RankedOffers(
              api: widget.api,
              rows: _reportRows(report['top_offers']),
              showShop: shops.length > 1),
          const SizedBox(height: 16),
          _RankedOffers(
            api: widget.api,
            rows: _reportRows(report['low_conversion_offers']),
            showShop: shops.length > 1,
            lowConversion: true,
          ),
        ],
      ],
    );
  }
}

class MerchantShopDashboardScreen extends StatefulWidget {
  const MerchantShopDashboardScreen({
    super.key,
    required this.api,
    required this.shopId,
    required this.shopName,
    required this.days,
  });
  final ApiClient api;
  final int shopId;
  final String shopName;
  final int days;

  @override
  State<MerchantShopDashboardScreen> createState() =>
      _MerchantShopDashboardScreenState();
}

class _MerchantShopDashboardScreenState
    extends State<MerchantShopDashboardScreen> {
  final _ledgerKey = GlobalKey();
  final _ledgerFocus = FocusNode(skipTraversal: true);
  Map? _dashboard, _entries, _balance;
  String? _dashboardError, _entriesError, _balanceError;
  int _page = 1, _overviewRequest = 0, _ledgerRequest = 0;
  late final ApiClient _ownerApi;
  late final int _session;

  bool get _sameSession =>
      identical(widget.api, _ownerApi) && _ownerApi.sessionRevision == _session;

  @override
  void initState() {
    super.initState();
    _ownerApi = widget.api;
    _session = _ownerApi.sessionRevision;
    _ownerApi.addListener(_onSession);
    _refresh();
  }

  @override
  void didUpdateWidget(covariant MerchantShopDashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _onSession();
  }

  @override
  void dispose() {
    _ownerApi.removeListener(_onSession);
    _ledgerFocus.dispose();
    super.dispose();
  }

  void _onSession() {
    if (_sameSession) return;
    ++_overviewRequest;
    ++_ledgerRequest;
    setState(() => _dashboard = _balance = _entries = null);
  }

  Future<void> _refresh() async {
    await Future.wait([_loadOverview(), _loadEntries()]);
  }

  Future<void> _loadOverview() async {
    if (!_sameSession) return;
    final request = ++_overviewRequest;
    setState(() {
      _dashboard = _balance = null;
      _dashboardError = _balanceError = null;
    });
    Future<void> load(
      Future<Map<String, dynamic>> Function() requestData,
      void Function(Map) applyData,
      void Function(String) applyError,
    ) async {
      try {
        final data = await requestData();
        if (mounted && request == _overviewRequest) {
          setState(() => applyData(data));
        }
      } catch (error) {
        if (mounted && request == _overviewRequest) {
          setState(() => applyError(_errorText(context, error)));
        }
      }
    }

    await Future.wait([
      load(() => widget.api.merchantShopDashboard(widget.shopId, widget.days),
          (data) => _dashboard = data, (error) => _dashboardError = error),
      load(() => widget.api.merchantShopBalance(widget.shopId),
          (data) => _balance = data, (error) => _balanceError = error),
    ]);
  }

  Future<void> _loadEntries({int? page}) async {
    if (!_sameSession) return;
    final request = ++_ledgerRequest;
    setState(() {
      _page = page ?? _page;
      _entries = null;
      _entriesError = null;
    });
    try {
      final entries =
          await widget.api.merchantBalanceEntries(widget.shopId, _page);
      if (mounted && request == _ledgerRequest) {
        setState(() => _entries = entries);
      }
    } catch (error) {
      if (mounted && request == _ledgerRequest) {
        setState(() => _entriesError = _errorText(context, error));
      }
    }
  }

  void _openWeekly() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _WeeklyReportScreen(
          api: widget.api, shopId: widget.shopId, shopName: widget.shopName),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (!_sameSession) return const _ExpiredReport();
    final dashboard = _dashboard;
    final entries = _rows(_entries?['entries']).toList();
    final canViewShop = dashboard != null || _balance != null;
    return _ReportPage(
      title: context.tr('店舖報告', 'Shop report'),
      onRefresh: _refresh,
      children: [
        _ReportHero(
          icon: Icons.storefront_outlined,
          title: widget.shopName,
          subtitle: context.tr(
              '單店經營與對帳 · 港幣 HKD', 'Shop reporting and reconciliation · HKD'),
          actions: [
            if (dashboard != null)
              FilledButton.tonalIcon(
                onPressed: _openWeekly,
                icon: const Icon(Icons.date_range_outlined),
                label: Text(context.tr('經營週報', 'Weekly report')),
              ),
            if (canViewShop && !publicTrial)
              FilledButton.tonalIcon(
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => MerchantPayoutScreen(
                      api: widget.api,
                      shopId: widget.shopId,
                      shopName: widget.shopName),
                )),
                icon: const Icon(Icons.account_balance_wallet_outlined),
                label: Text(context.tr('提款紀錄', 'Withdrawal history')),
              ),
          ],
        ),
        const SizedBox(height: 20),
        _ReportColumns(
          lead: _ReportPanel(
            title: context.tr('近 ${widget.days} 日', 'Last ${widget.days} days'),
            children: [
              if (dashboard == null)
                _ReportState(error: _dashboardError, retry: _loadOverview)
              else ...[
                _OperatingResults(
                  report: dashboard,
                  onCreateDraft: (draft) => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => IssueCouponScreen(
                        api: widget.api,
                        copyCoupon: draft,
                      ),
                    ),
                  ),
                  onOpenPackages: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => VendorPackagesScreen(api: widget.api),
                    ),
                  ),
                  onOpenReviews: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MerchantReviewsScreen(
                        api: widget.api,
                        initialShopId: widget.shopId,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          side: _ReportPanel(
            title: context.tr('店舖餘額', 'Shop balance'),
            children: [
              if (_balance == null)
                _ReportState(error: _balanceError, retry: _loadOverview)
              else
                _BalanceBreakdown(
                  balance: _balance!,
                  onReview: () {
                    final anchor = _ledgerKey.currentContext;
                    if (anchor != null) {
                      _ledgerFocus.requestFocus();
                      Scrollable.ensureVisible(anchor, alignment: .04);
                    }
                  },
                  actionLabel: context.tr('查看轉帳流水', 'View transfer history'),
                ),
            ],
          ),
        ),
        if (dashboard != null) ...[
          const SizedBox(height: 16),
          _RankedOffers(
              api: widget.api, rows: _reportRows(dashboard['top_offers'])),
          const SizedBox(height: 16),
          _RankedOffers(
            api: widget.api,
            rows: _reportRows(dashboard['low_conversion_offers']),
            lowConversion: true,
          ),
          const SizedBox(height: 16),
          _BranchPerformance(rows: _reportRows(dashboard['branches'])),
        ],
        const SizedBox(height: 16),
        Focus(
            focusNode: _ledgerFocus,
            child: _ReportPanel(
              key: _ledgerKey,
              title: context.tr('轉帳流水', 'Transfer history'),
              children: [
                Text(context.tr('所有日期的流水 · 金額為扣佣後金額',
                    'All ledger dates · Amounts are after commission')),
                const SizedBox(height: 12),
                if (_entries == null)
                  _ReportState(error: _entriesError, retry: _loadEntries)
                else ...[
                  if (entries.isEmpty)
                    Text(context.tr('暫無流水。', 'No ledger entries.')),
                  for (final entry in entries)
                    _ReportLine(
                      title:
                          '${entry['coupon_name'] ?? context.tr('優惠券', 'Coupon')}',
                      detail: entry['scanned_at'] is String
                          ? '${entry['scanned_at']}'.split('T').first
                          : null,
                      value: _money(entry['net_amount']),
                      status: MerchantStatusPill(
                        label: context.tr(
                            '狀態：${_entryState(context, entry['state'])}',
                            'Status: ${_entryState(context, entry['state'])}'),
                        active: entry['state'] == 'transferred',
                      ),
                    ),
                  if ((_entries?['total_pages'] as num? ?? 1) > 1 || _page > 1)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      children: [
                        TextButton(
                            onPressed: _page > 1
                                ? () => _loadEntries(page: _page - 1)
                                : null,
                            child: Text(context.tr('上一頁', 'Previous'))),
                        Text(context.tr('第 $_page 頁', 'Page $_page')),
                        TextButton(
                          onPressed:
                              _page < (_entries?['total_pages'] as num? ?? 1)
                                  ? () => _loadEntries(page: _page + 1)
                                  : null,
                          child: Text(context.tr('下一頁', 'Next')),
                        ),
                      ],
                    ),
                ],
              ],
            )),
      ],
    );
  }
}

class _WeeklyReportScreen extends StatefulWidget {
  const _WeeklyReportScreen(
      {required this.api, required this.shopId, required this.shopName});
  final ApiClient api;
  final int shopId;
  final String shopName;

  @override
  State<_WeeklyReportScreen> createState() => _WeeklyReportScreenState();
}

class _WeeklyReportScreenState extends State<_WeeklyReportScreen> {
  Map? _report;
  String? _error;
  int _request = 0;
  late final int _session;

  bool get _sameSession => widget.api.sessionRevision == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.sessionRevision;
    widget.api.addListener(_onSession);
    _load();
  }

  @override
  void dispose() {
    widget.api.removeListener(_onSession);
    super.dispose();
  }

  void _onSession() {
    if (_sameSession) return;
    ++_request;
    setState(() => _report = null);
  }

  Future<void> _load() async {
    if (!_sameSession) return;
    final request = ++_request;
    setState(() {
      _report = null;
      _error = null;
    });
    try {
      final report = await widget.api.merchantWeeklyReport(widget.shopId);
      if (report['shop_id'] != widget.shopId ||
          report['currency'] != 'HKD' ||
          report['timezone'] != 'UTC' ||
          _period(_map(_map(report['current'])['period'])) == '—' ||
          _period(_map(_map(report['previous'])['period'])) == '—') {
        throw const FormatException('Invalid weekly report');
      }
      if (mounted && request == _request) setState(() => _report = report);
    } catch (error) {
      if (mounted && request == _request) {
        setState(() => _error = _errorText(context, error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_sameSession) return const _ExpiredReport();
    final report = _report;
    final current = _map(report?['current']);
    final previous = _map(report?['previous']);
    final currentTotals = _map(current['totals']);
    final previousTotals = _map(previous['totals']);
    final changes = _map(report?['changes']);
    String delta(String key, bool money) {
      final value = _map(changes[key])['delta'];
      if (value is! num) return '—';
      return '${value > 0 ? '+' : ''}${money ? _money(value) : _count(value)}';
    }

    final shift = changes['conversion_percentage_points'];
    return _ReportPage(
      title: context.tr('經營週報', 'Weekly report'),
      onRefresh: _load,
      children: [
        _ReportHero(
          icon: Icons.date_range_outlined,
          title: widget.shopName,
          subtitle: context.tr('最近兩個完整星期 · 週一至週日 (UTC)',
              'Latest two completed weeks · Monday to Sunday (UTC)'),
        ),
        const SizedBox(height: 20),
        _ReportPanel(
          title: context.tr('週度比較', 'Week comparison'),
          action: report == null
              ? null
              : TextButton.icon(
                  key: const ValueKey('merchant-weekly-copy'),
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: Text(context.tr('複製簡報', 'Copy')),
                  onPressed: () {
                    final period = _period(_map(current['period']));
                    final claims = _count(currentTotals['claims']);
                    final redemptions = _count(currentTotals['redemptions']);
                    final net = _money(currentTotals['net_amount']);
                    final text = context.tr(
                      '【${widget.shopName} 經營週報】\n週期：$period\n領券 $claims · 核銷 $redemptions\n扣佣後淨額：$net',
                      '[${widget.shopName} Weekly Summary]\nPeriod: $period\nClaims $claims · Redemptions $redemptions\nNet: $net',
                    );
                    Clipboard.setData(ClipboardData(text: text));
                    showCgToast(
                      context,
                      context.tr('已複製經營週報摘要', 'Weekly summary copied'),
                    );
                  },
                ),
          children: [
            if (report == null)
              _ReportState(error: _error, retry: _load)
            else ...[
              Text(
                  '${context.tr('最近一週', 'Latest week')}  ${_period(_map(current['period']))}'),
              Text(
                  '${context.tr('再前一週', 'Previous week')}  ${_period(_map(previous['period']))}'),
              const SizedBox(height: 12),
              for (final (key, label, money) in [
                ('claims', context.tr('領券', 'Claims'), false),
                (
                  'redeemed_claims',
                  context.tr('同批領券已核銷', 'Claims redeemed'),
                  false
                ),
                (
                  'redemptions',
                  context.tr('期間核銷', 'Period redemptions'),
                  false
                ),
                ('gross_amount', context.tr('已核銷金額', 'Redeemed amount'), true),
                ('commission', context.tr('佣金', 'Commission'), true),
                ('net_amount', context.tr('扣佣後金額', 'After commission'), true),
              ])
                _WeekLine(
                  label: label,
                  current: money
                      ? _money(currentTotals[key])
                      : _count(currentTotals[key]),
                  previous: money
                      ? _money(previousTotals[key])
                      : _count(previousTotals[key]),
                  delta: delta(key, money),
                ),
              _WeekLine(
                label: context.tr('本期領券核銷率', 'Claim-to-redemption rate'),
                current: _rate(
                    currentTotals['conversion_rate'], currentTotals['claims']),
                previous: _rate(previousTotals['conversion_rate'],
                    previousTotals['claims']),
                delta: shift is num
                    ? context.tr(
                        '${shift > 0 ? '+' : ''}${shift.toStringAsFixed(1)} 個百分點',
                        '${shift > 0 ? '+' : ''}${shift.toStringAsFixed(1)} pp')
                    : '—',
              ),
              _WeekLine(
                label: context.tr('顧客節省估算', 'Estimated customer savings'),
                current: _savings(context, currentTotals),
                previous: _savings(context, previousTotals),
              ),
              const SizedBox(height: 10),
              Text(context.tr('撤銷及已退款的核銷不計入。到帳情況可查閱轉帳流水。',
                  'Reversed and refunded redemptions are excluded. See the transfer ledger for payment status.')),
            ],
          ],
        ),
      ],
    );
  }
}

class _ExpiredReport extends StatelessWidget {
  const _ExpiredReport();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('經營報表', 'Business report'))),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(context.tr('帳戶已切換，請返回並重新開啟報表。',
              'Your account changed. Go back and reopen the report.')),
        ),
      );
}

class _ReportPage extends StatelessWidget {
  const _ReportPage(
      {required this.title, required this.onRefresh, required this.children});
  final String title;
  final Future<void> Function() onRefresh;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: _paper,
        appBar: AppBar(
          title: Text(title),
          actions: [
            IconButton(
                onPressed: onRefresh,
                icon: const Icon(Icons.refresh),
                tooltip: context.tr('更新資料', 'Refresh data')),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: onRefresh,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Center(
                child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children),
            )),
          ),
        ),
      );
}

class _ReportHero extends StatelessWidget {
  const _ReportHero(
      {required this.icon,
      required this.title,
      required this.subtitle,
      this.actions = const []});
  final IconData icon;
  final String title, subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF33291E), Color(0xFF1E1913)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFF5A482A)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F1E1913),
              blurRadius: 18,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0x2EFFB025),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: const Color(0x66E2C491)),
                ),
                child: Icon(icon, color: CgColors.vendorGold, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title,
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(height: 4),
                  Text(subtitle,
                      style: TextStyle(
                          fontSize: 13.5,
                          color: Colors.white.withValues(alpha: .84))),
                ],
              )),
            ]),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 14),
              Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ]),
        ),
      );
}

class _ReportColumns extends StatelessWidget {
  const _ReportColumns({required this.lead, required this.side});
  final Widget lead, side;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        if (constraints.maxWidth < 760) {
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [lead, const SizedBox(height: 16), side]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: lead),
          const SizedBox(width: 16),
          Expanded(flex: 2, child: side),
        ]);
      });
}

class _ReportPanel extends StatelessWidget {
  const _ReportPanel(
      {super.key, required this.title, this.action, required this.children});
  final String title;
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final heading = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(
            color: CgColors.vendorGold,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800, color: _ink),
            ),
          ),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _rule),
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0826221B),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (action == null)
          heading
        else
          Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [heading, action!]),
        const SizedBox(height: 14),
        ...children,
      ]),
    );
  }
}

class _ReportState extends StatelessWidget {
  const _ReportState({required this.error, required this.retry});
  final String? error;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => error == null
      ? LinearProgressIndicator(
          semanticsLabel: context.tr('正在載入資料', 'Loading data'))
      : Semantics(
          liveRegion: true,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(error!),
            TextButton(
                onPressed: retry, child: Text(context.tr('重試', 'Retry'))),
          ]));
}

class _OperatingResults extends StatelessWidget {
  const _OperatingResults({
    required this.report,
    this.onCreateDraft,
    this.onOpenPackages,
    this.onOpenReviews,
  });
  final Map report;
  final void Function(Map<String, dynamic>)? onCreateDraft;
  final VoidCallback? onOpenPackages;
  final VoidCallback? onOpenReviews;
  @override
  Widget build(BuildContext context) {
    final totals = _map(report['totals']);
    final trend = _rows(report['trend']).toList();
    final claims = totals['claims'];
    final redemptions = totals['redemptions'];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(_period(_map(report['period'])),
          style: Theme.of(context).textTheme.labelMedium),
      const SizedBox(height: 12),
      if (claims is! num || redemptions is! num)
        Text(context.tr('未能讀取這段期間的經營數據。', 'Operating results are unavailable.'))
      else if (claims == 0 && redemptions == 0)
        Text(context.tr(
            '這段期間未有領券或核銷。', 'No claims or redemptions in this period.'))
      else ...[
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFFFFF8E5), Color(0xFFFFEFC2)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFEAD29A)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                context.tr('扣佣後金額', 'After commission'),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF6B5322),
                ),
              ),
              const SizedBox(height: 4),
              Text(_money(totals['net_amount']),
                  style: Theme.of(context)
                      .textTheme
                      .headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w800, color: _ink)),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        _ReportNumbers(values: [
          (context.tr('領券', 'Claims'), _count(totals['claims'])),
          (
            context.tr('同批領券已核銷', 'Claims redeemed'),
            _count(totals['redeemed_claims'])
          ),
          (
            context.tr('本期領券核銷率', 'Claim-to-redemption rate'),
            _rate(totals['conversion_rate'], totals['claims'])
          ),
        ]),
        const SizedBox(height: 10),
        _MerchantConversionFunnelBar(
          claims: claims.toInt(),
          redeemed: ((totals['redeemed_claims'] as num?) ?? redemptions).toInt(),
        ),
        const SizedBox(height: 8),
        Text(context.tr('轉化率按期內領取並在同一期間完成可對賬核銷的券計算。',
            'Conversion counts vouchers claimed and reconciled within the selected period.')),
        if (trend.isNotEmpty)
          MerchantTrend(
              days: trend, weeks: _rows(report['weekly_trend']).toList()),
        const Divider(height: 28),
        MerchantAmountRow(
            label: context.tr('期間核銷', 'Period redemptions'),
            value: _count(totals['redemptions'])),
        MerchantAmountRow(
            label: context.tr('已核銷金額', 'Redeemed amount'),
            value: _money(totals['gross_amount'])),
        MerchantAmountRow(
            label: context.tr('佣金', 'Commission'),
            value: _money(totals['commission'])),
        MerchantAmountRow(
            label: context.tr('顧客節省估算', 'Estimated customer savings'),
            value: _savings(context, totals)),
        if (totals['estimated_savings'] is num)
          Text(context.tr('依優惠條款估算，只涵蓋可計算金額的核銷。',
              'Estimated from offer terms for redemptions with calculable savings.')),
        MerchantAmountRow(
            label: context.tr('已核銷訂單平均金額', 'Average redeemed order'),
            value: (totals['redeemed_orders'] as num? ?? 0) > 0
                ? _money(totals['avg_order_value'])
                : '—'),
        if (onCreateDraft != null ||
            onOpenPackages != null ||
            onOpenReviews != null ||
            report['diagnostics'] is Map)
          _MerchantAiDiagnosticsCard(
            report: report,
            claims: claims.toInt(),
            redemptions: redemptions.toInt(),
            totals: totals,
            onCreateDraft: onCreateDraft,
            onOpenPackages: onOpenPackages,
            onOpenReviews: onOpenReviews,
          ),
      ],
    ]);
  }
}

class _MerchantConversionFunnelBar extends StatelessWidget {
  const _MerchantConversionFunnelBar({
    required this.claims,
    required this.redeemed,
  });

  final int claims;
  final int redeemed;

  @override
  Widget build(BuildContext context) {
    final safeClaims = claims > 0 ? claims : 1;
    final ratio = (redeemed / safeClaims).clamp(0.0, 1.0);
    final healthy = ratio >= 0.40;
    final steady = ratio >= 0.20;
    final statusBg = healthy
        ? const Color(0xFFE7F6EE)
        : steady
            ? const Color(0xFFFFF6DE)
            : const Color(0xFFFFEFEA);
    final statusFg = healthy
        ? const Color(0xFF146C3B)
        : steady
            ? const Color(0xFF8A5600)
            : CgColors.primary;
    final statusText = healthy
        ? context.tr('高效轉化', 'High conversion')
        : steady
            ? context.tr('穩健轉化', 'Steady')
            : context.tr('待提振', 'Needs boost');

    return Container(
      key: const ValueKey('merchant-conversion-funnel'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _paper,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _rule),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.filter_alt_outlined,
                      size: 15, color: Color(0xFF9A640A)),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      context.tr('領券 → 到店轉化漏斗', 'Claim → Visit Funnel'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: _ink,
                      ),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusText,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: statusFg,
                  ),
                ),
              ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.tr('派券基數', 'Claims pool'),
                  style: const TextStyle(
                      fontSize: 11.5, color: CgColors.textSecondary),
                ),
              ),
              Text(
                '$claims',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: claims > 0 ? 1.0 : 0.0,
              minHeight: 6,
              backgroundColor: const Color(0xFFECE4D5),
              valueColor: const AlwaysStoppedAnimation<Color>(
                  Color(0xFFC8922A)),
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.tr('到店核銷', 'Redeemed visits'),
                  style: const TextStyle(
                      fontSize: 11.5, color: CgColors.textSecondary),
                ),
              ),
              Text(
                '$redeemed / $claims',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: statusFg,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 6,
              backgroundColor: const Color(0xFFECE4D5),
              valueColor: AlwaysStoppedAnimation<Color>(statusFg),
            ),
          ),
        ],
      ),
    );
  }
}

class _MerchantAiDiagnosticsCard extends StatelessWidget {
  const _MerchantAiDiagnosticsCard({
    required this.report,
    required this.claims,
    required this.redemptions,
    required this.totals,
    this.onCreateDraft,
    this.onOpenPackages,
    this.onOpenReviews,
  });

  final Map report;
  final int claims;
  final int redemptions;
  final Map totals;
  final void Function(Map<String, dynamic>)? onCreateDraft;
  final VoidCallback? onOpenPackages;
  final VoidCallback? onOpenReviews;

  static const Map<String, dynamic> _flashDraft = {
    'coupon_name': '閒時 75 折快閃堂食券',
    'name_en': 'Off-Peak 25% Off Flash Coupon',
    'coupon_type': 'Discount',
    'percentage': 75,
    'min_spend': 0,
    'per_user_limit': 1,
    'refund_policy': 'anytime',
    'additional_terms': '限 14:30–17:00 下午茶及 20:30 後尾市堂食使用，免預約。',
  };

  static const Map<String, dynamic> _welcomeDraft = {
    'coupon_name': '迎新滿 HK\$120 減 HK\$25',
    'name_en': 'Welcome Spend HK\$120 Save HK\$25',
    'coupon_type': 'Cash',
    'cash_amount': 25,
    'min_spend': 120,
    'per_user_limit': 1,
    'refund_policy': 'anytime',
    'additional_terms': '堂食消費滿 HK\$120 立減 HK\$25，免預約即領即用。',
  };

  static const Map<String, dynamic> _duoDraft = {
    'coupon_name': '人氣雙人堂食分享套餐券',
    'name_en': 'Signature 2-Person Dine-In Deal',
    'coupon_type': 'Price',
    'regular_price': 298,
    'discount_price': 198,
    'min_spend': 0,
    'per_user_limit': 2,
    'refund_policy': 'anytime',
    'additional_terms': '適用平日午市及晚市堂食，免收加一服務費。',
  };

  @override
  Widget build(BuildContext context) {
    final diag = _map(report['diagnostics']);
    final dims = _map(diag['dimensions']);
    final convDim = _map(dims['conversion']);
    final repeatDim = _map(dims['repeat']);
    final ratingDim = _map(dims['rating']);

    final redeemedClaims =
        (convDim['redeemed_claims'] as num?)?.toInt() ??
            (totals['redeemed_claims'] as num?)?.toInt() ??
            redemptions;
    final convRate = (convDim['rate'] as num?)?.toDouble() ??
        (totals['conversion_rate'] as num?)?.toDouble() ??
        (claims > 0 ? redeemedClaims / claims : null);
    final lowConvCount = (convDim['low_conversion_count'] as num?)?.toInt() ??
        _rows(report['low_conversion_offers']).length;

    final uniqueCustomers = (repeatDim['unique_customers'] as num?)?.toInt() ?? 0;
    final repeatCustomers = (repeatDim['repeat_customers'] as num?)?.toInt() ?? 0;
    final repeatRate = (repeatDim['rate'] as num?)?.toDouble() ??
        (uniqueCustomers > 0 ? repeatCustomers / uniqueCustomers : null);
    final hasStampCard = repeatDim['has_stamp_card'] == true;

    final ratingOverall = (ratingDim['overall'] as num?)?.toDouble();
    final taste = (ratingDim['taste'] as num?)?.toDouble();
    final ambience = (ratingDim['ambience'] as num?)?.toDouble();
    final service = (ratingDim['service'] as num?)?.toDouble();
    final reviewCount = (ratingDim['review_count'] as num?)?.toInt() ?? 0;
    final unrepliedReviews =
        (ratingDim['unreplied_reviews'] as num?)?.toInt() ?? 0;

    final healthScore = (diag['health_score'] as num?)?.toInt();
    final healthBand = diag['health_band'] as String?;

    final serverSuggestions = _rows(diag['suggestions']).toList();
    final suggestions = serverSuggestions.isNotEmpty
        ? serverSuggestions
        : _fallbackSuggestions(
            claims: claims,
            convRate: convRate,
            lowConvCount: lowConvCount,
            totals: totals,
          );

    Map<String, dynamic> primaryDraft = _welcomeDraft;
    String primaryActionLabel = context.tr(
        '一鍵開立滿 HK\$120 減 HK\$25 迎新券', 'Draft Spend HK\$120 Save HK\$25');
    if (claims > 0 && (convRate ?? 0) < 0.35 || lowConvCount > 0) {
      primaryDraft = _flashDraft;
      primaryActionLabel =
          context.tr('一鍵開立閒時 75 折閃購券', 'Draft 25% off flash voucher');
    } else if (claims >= 10) {
      primaryDraft = _duoDraft;
      primaryActionLabel =
          context.tr('一鍵複製雙人分享套餐券', 'Draft 2-person shareable deal');
    }
    for (final s in suggestions) {
      final rawDraft = s['draft_coupon'];
      if (rawDraft is Map) {
        primaryDraft = Map<String, dynamic>.from(rawDraft);
        final zh = s['action_label_zh'];
        final en = s['action_label_en'];
        if (zh is String && zh.isNotEmpty && en is String && en.isNotEmpty) {
          primaryActionLabel = context.tr(zh, en);
        }
        break;
      }
    }

    final (bandBg, bandFg, bandText) = switch (healthBand) {
      'excellent' => (
          const Color(0xFFE7F6EE),
          const Color(0xFF146C3B),
          context.tr('優秀', 'Excellent'),
        ),
      'steady' => (
          const Color(0xFFFFF4D8),
          const Color(0xFF8A5600),
          context.tr('穩健', 'Steady'),
        ),
      'attention' => (
          const Color(0xFFFFEFEA),
          CgColors.primary,
          context.tr('待優化', 'Needs focus'),
        ),
      _ => (
          const Color(0xFFF3EFE6),
          const Color(0xFF6B5322),
          context.tr('本地規則', 'Rule engine'),
        ),
    };

    final convSummary = claims > 0 && convRate != null
        ? context.tr(
            '核銷率 ${(convRate * 100).toStringAsFixed(1)}% · $redeemedClaims/$claims 張',
            'Conv. ${(convRate * 100).toStringAsFixed(1)}% · $redeemedClaims/$claims',
          )
        : context.tr('待累積領券樣本', 'Awaiting claim cohort');
    final repeatSummary = uniqueCustomers > 0 && repeatRate != null
        ? context.tr(
            '復購率 ${(repeatRate * 100).toStringAsFixed(1)}% · $repeatCustomers/$uniqueCustomers 位熟客${hasStampCard ? ' · 印花卡生效' : ''}',
            'Repeat ${(repeatRate * 100).toStringAsFixed(1)}% · $repeatCustomers/$uniqueCustomers guests${hasStampCard ? ' · Stamp active' : ''}',
          )
        : context.tr('待累積復購客群', 'Awaiting repeat cohort');
    final ratingSummary = reviewCount > 0 && ratingOverall != null
        ? context.tr(
            '${ratingOverall.toStringAsFixed(1)} ★ ($reviewCount 評)${taste != null && ambience != null && service != null ? ' · 味${taste.toStringAsFixed(1)}/環${ambience.toStringAsFixed(1)}/服${service.toStringAsFixed(1)}' : ''}${unrepliedReviews > 0 ? ' · 待回覆 $unrepliedReviews' : ''}',
            '${ratingOverall.toStringAsFixed(1)} ★ ($reviewCount rev)${taste != null && ambience != null && service != null ? ' · T${taste.toStringAsFixed(1)}/A${ambience.toStringAsFixed(1)}/S${service.toStringAsFixed(1)}' : ''}${unrepliedReviews > 0 ? ' · $unrepliedReviews unreplied' : ''}',
          )
        : context.tr('暫無食評紀錄', 'No reviews yet');

    return Container(
      key: const ValueKey('merchant-ai-diagnostics-card'),
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFFFCF5), Color(0xFFFFF6E4)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE7CE92)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.auto_awesome_rounded,
                      size: 17, color: Color(0xFF9A640A)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      context.tr('AI 智能經營診斷', 'AI Operating Diagnostics'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                        color: _ink,
                      ),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3ECE0),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      context.tr('零算力本地診斷', 'Zero-compute'),
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF6B5322),
                      ),
                    ),
                  ),
                  if (healthScore != null)
                    Container(
                      key: const ValueKey('merchant-ai-health-score'),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: bandBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        context.tr('健康度 $healthScore 分 · $bandText',
                            'Health $healthScore · $bandText'),
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: bandFg,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          _DiagnosticDimensionRow(
            key: const ValueKey('merchant-ai-dim-conversion'),
            icon: Icons.qr_code_scanner_rounded,
            label: context.tr('核銷轉化', 'Conversion'),
            summary: convSummary,
            alert: lowConvCount > 0
                ? context.tr('$lowConvCount 款低轉化', '$lowConvCount low conv.')
                : null,
          ),
          const SizedBox(height: 6),
          _DiagnosticDimensionRow(
            key: const ValueKey('merchant-ai-dim-repeat'),
            icon: Icons.repeat_rounded,
            label: context.tr('復購客群', 'Repeat'),
            summary: repeatSummary,
          ),
          const SizedBox(height: 6),
          _DiagnosticDimensionRow(
            key: const ValueKey('merchant-ai-dim-rating'),
            icon: Icons.star_rounded,
            label: context.tr('口碑評分', 'Rating'),
            summary: ratingSummary,
            alert: unrepliedReviews > 0
                ? context.tr('待回評', 'Reply due')
                : null,
            onTapAlert: unrepliedReviews > 0 ? onOpenReviews : null,
          ),
          const SizedBox(height: 10),
          for (final item in suggestions.take(3)) ...[
            _DiagnosticSuggestionTile(
              suggestion: item,
              onOpenReviews:
                  item['dimension'] == 'rating' && unrepliedReviews > 0
                      ? onOpenReviews
                      : null,
            ),
            const SizedBox(height: 6),
          ],
          if (onCreateDraft != null ||
              onOpenPackages != null ||
              (onOpenReviews != null && unrepliedReviews > 0)) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (onCreateDraft != null)
                  OutlinedButton(
                    key: const ValueKey('merchant-insight-draft-action'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                    ),
                    onPressed: () => onCreateDraft!(primaryDraft),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.bolt_rounded, size: 16),
                        const SizedBox(width: 6),
                        Flexible(child: Text(primaryActionLabel)),
                      ],
                    ),
                  ),
                if (onOpenReviews != null && unrepliedReviews > 0)
                  FilledButton.tonalIcon(
                    key: const ValueKey('merchant-insight-open-reviews'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      backgroundColor: const Color(0xFFFFEFEA),
                      foregroundColor: CgColors.primary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                    ),
                    onPressed: onOpenReviews,
                    icon: const Icon(Icons.rate_review_outlined, size: 16),
                    label: Text(context.tr(
                      '去回覆食評 ($unrepliedReviews)',
                      'Reply to reviews ($unrepliedReviews)',
                    )),
                  ),
                if (onOpenPackages != null)
                  TextButton.icon(
                    key: const ValueKey('merchant-insight-open-packages'),
                    onPressed: onOpenPackages,
                    icon: const Icon(Icons.restaurant_menu_rounded, size: 16),
                    label: Text(context.tr('套餐工作台', 'Package Studio')),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<Map> _fallbackSuggestions({
    required int claims,
    required double? convRate,
    required int lowConvCount,
    required Map totals,
  }) {
    final items = <Map>[];
    final rate = convRate ?? 0.0;
    if ((claims > 0 && rate < 0.35) || lowConvCount > 0) {
      items.add({
        'dimension': 'conversion',
        'priority': 'high',
        'title_zh': '核銷轉化待提振：增設下午茶／尾市快閃券',
        'title_en': 'Boost conversion with an off-peak flash deal',
        'detail_zh':
            '建議增設 14:30–17:00 免預約快閃折扣券，縮短顧客領券後的到店猶豫期。',
        'detail_en':
            'Add a walk-in off-peak flash deal to convert unredeemed claims into visits.',
        'draft_coupon': _flashDraft,
      });
    } else if (claims < 10) {
      items.add({
        'dimension': 'conversion',
        'priority': 'medium',
        'title_zh': '擴大派券基數：上架港鐵商圈迎新滿減券',
        'title_en': 'Grow claim volume with a commuter welcome voucher',
        'detail_zh':
            '期內累計領券 $claims 張，建議上架低門檻滿減券吸納附近港鐵站新客。',
        'detail_en':
            '$claims claims recorded in this period. Launch a welcome cash voucher for nearby commuters.',
        'draft_coupon': _welcomeDraft,
      });
    } else {
      items.add({
        'dimension': 'conversion',
        'priority': 'low',
        'title_zh': '核銷效率理想：趁勢加推雙人分享套餐拉升客單',
        'title_en': 'Strong conversion: launch a 2-person set to grow basket',
        'detail_zh': '現有派券核銷順暢，可搭配雙人套餐券進一步拉高整桌客單價。',
        'detail_en':
            'Healthy claim-to-visit velocity. Add a 2-person bundle to grow ticket size.',
        'draft_coupon': _duoDraft,
      });
    }
    final redeemedOrders = (totals['redeemed_orders'] as num?)?.toInt() ?? 0;
    final avgOrder = totals['avg_order_value'];
    if (redeemedOrders > 0 && avgOrder is num && avgOrder > 0) {
      items.add({
        'dimension': 'repeat',
        'priority': 'medium',
        'title_zh': '熟客復購留存：配合核銷後 14 日回訪券鎖定回頭客',
        'title_en': 'Repeat retention: pair visits with a 14-day return offer',
        'detail_zh':
            '平均核銷客單 ${_money(avgOrder)}，可於核銷後搭配飲品甜品續攤券或印花卡提升二訪率。',
        'detail_en':
            'Average order is ${_money(avgOrder)}. Pair with beverage add-ons or stamp cards for repeat visits.',
      });
    }
    return items;
  }
}

class _DiagnosticDimensionRow extends StatelessWidget {
  const _DiagnosticDimensionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.summary,
    this.alert,
    this.onTapAlert,
  });

  final IconData icon;
  final String label;
  final String summary;
  final String? alert;
  final VoidCallback? onTapAlert;

  @override
  Widget build(BuildContext context) {
    final badge = alert == null
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
            decoration: BoxDecoration(
              color: const Color(0xFFFFEFEA),
              borderRadius: BorderRadius.circular(999),
              border: onTapAlert != null
                  ? Border.all(color: const Color(0xFFF3C3B7))
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  alert!,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: CgColors.primary,
                  ),
                ),
                if (onTapAlert != null) ...[
                  const SizedBox(width: 2),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 13,
                    color: CgColors.primary,
                  ),
                ],
              ],
            ),
          );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFEDE3CC)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: const Color(0xFF9A640A)),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                summary,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: CgColors.textSecondary,
                ),
              ),
              if (badge != null)
                onTapAlert == null
                    ? badge
                    : InkWell(
                        key: const ValueKey('merchant-ai-rating-reply-alert'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: onTapAlert,
                        child: badge,
                      ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DiagnosticSuggestionTile extends StatelessWidget {
  const _DiagnosticSuggestionTile({
    required this.suggestion,
    this.onOpenReviews,
  });
  final Map suggestion;
  final VoidCallback? onOpenReviews;

  @override
  Widget build(BuildContext context) {
    final dim = '${suggestion['dimension'] ?? 'conversion'}';
    final priority = '${suggestion['priority'] ?? 'medium'}';
    final (dimTag, tagBg, tagFg) = switch (dim) {
      'repeat' => (
          context.tr('復購', 'Repeat'),
          const Color(0xFFEAF3FF),
          const Color(0xFF1756A9),
        ),
      'rating' => (
          context.tr('口碑', 'Rating'),
          const Color(0xFFFFF3DC),
          const Color(0xFF8A5600),
        ),
      _ => (
          context.tr('轉化', 'Conv.'),
          priority == 'high'
              ? const Color(0xFFFFEFEA)
              : const Color(0xFFE7F6EE),
          priority == 'high' ? CgColors.primary : const Color(0xFF146C3B),
        ),
    };
    final title = context.tr(
      '${suggestion['title_zh'] ?? ''}',
      '${suggestion['title_en'] ?? suggestion['title_zh'] ?? ''}',
    );
    final detail = context.tr(
      '${suggestion['detail_zh'] ?? ''}',
      '${suggestion['detail_en'] ?? suggestion['detail_zh'] ?? ''}',
    );
    final card = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFEDE4D2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                decoration: BoxDecoration(
                  color: tagBg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  dimTag,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: tagFg,
                  ),
                ),
              ),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              if (onOpenReviews != null)
                const Icon(
                  Icons.open_in_new_rounded,
                  size: 13,
                  color: CgColors.primary,
                ),
            ],
          ),
          if (detail.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              detail,
              style: const TextStyle(
                fontSize: 12,
                height: 1.42,
                color: CgColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
    return onOpenReviews == null
        ? card
        : InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onOpenReviews,
            child: card,
          );
  }
}

String _savings(BuildContext context, Map row) {
  final amount = row['estimated_savings'];
  if (amount is! num) return '—';
  final coverage =
      '${_count(row['savings_redemptions'])}/${_count(row['redemptions'])}';
  return context.tr('${_money(amount)}（$coverage 筆）',
      '${_money(amount)} ($coverage redemptions)');
}

List<Map>? _reportRows(Object? value) =>
    value is List && value.every((row) => row is Map)
        ? value.cast<Map>()
        : null;

class _RankedOffers extends StatelessWidget {
  const _RankedOffers({
    required this.api,
    required this.rows,
    this.showShop = false,
    this.lowConversion = false,
  });
  final ApiClient api;
  final List<Map>? rows;
  final bool showShop, lowConversion;

  VoidCallback? _manage(BuildContext context, Map row) {
    final id = row['offer_id'];
    if (row['can_manage'] != true || id is! int || id <= 0) return null;
    final page = switch (row['offer_type']) {
      'coupon' => VendorCouponDetail(api: api, couponId: id),
      'package' => VendorPackagesScreen(api: api, packageId: id),
      _ => null,
    };
    if (page == null) return null;
    return () =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) => _ReportPanel(
        title: lowConversion
            ? context.tr('領取多、核銷少', 'High claims, low redemption')
            : context.tr('熱門優惠', 'Top offers'),
        children: [
          if (rows == null)
            Text(context.tr('暫未能讀取優惠數據。', 'Offer data is unavailable.'))
          else if (rows!.isEmpty)
            Text(lowConversion
                ? context.tr('這段期間沒有符合條件的優惠。',
                    'No offers meet the criteria in this period.')
                : context.tr(
                    '這段期間未有優惠活動。', 'No offer activity in this period.'))
          else ...[
            if (lowConversion)
              Text(context.tr('期內領券至少 5 張、同批核銷率不高於 20%，按未核銷張數列出首五項。',
                  'At least 5 claims and a same-cohort redemption rate of 20% or less. Top five by unredeemed claims.'))
            else ...[
              Text(context.tr('按核銷數列出首五項，右側為已核銷金額。',
                  'Top five by redemptions. Values show redeemed amounts.')),
              Text(context.tr('本期核銷包括之前領取的券；轉化率只計本期領取並完成可對賬核銷的券。',
                  'Period redemptions include earlier claims; conversion counts vouchers claimed and reconciled in this period.')),
            ],
            for (final row in rows!)
              _ReportLine(
                title: (row['offer_name'] as String?) ??
                    context.tr(
                        '優惠 #${row['offer_id']}', 'Offer #${row['offer_id']}'),
                detail: [
                  if (showShop) row['shop_name'],
                  if (lowConversion)
                    context.tr(
                      '同批領券 ${_count(row['claims'])} · 同批核銷 ${_count(row['redeemed_claims'])}',
                      '${_count(row['claims'])} cohort claims · ${_count(row['redeemed_claims'])} cohort redemptions',
                    )
                  else
                    context.tr(
                      '領取 ${_count(row['claims'])} · 本期核銷 ${_count(row['redemptions'])}\n同批領券已核銷 ${_count(row['redeemed_claims'])} · 轉化 ${_rate(row['conversion_rate'], row['claims'])}',
                      '${_count(row['claims'])} claims · ${_count(row['redemptions'])} period redemptions\n${_count(row['redeemed_claims'])} claims redeemed · ${_rate(row['conversion_rate'], row['claims'])} conversion',
                    ),
                ].whereType<String>().join('\n'),
                value: lowConversion
                    ? _rate(row['conversion_rate'], row['claims'])
                    : _money(row['gross_amount']),
                onTap: _manage(context, row),
              ),
          ],
        ],
      );
}

class _BranchPerformance extends StatelessWidget {
  const _BranchPerformance({required this.rows});
  final List<Map>? rows;

  @override
  Widget build(BuildContext context) => _ReportPanel(
        title: context.tr('分店表現', 'Branch performance'),
        children: [
          if (rows == null)
            Text(context.tr('暫未能讀取分店表現。', 'Branch performance is unavailable.'))
          else if (rows!.isEmpty)
            Text(context.tr('暫無分店核銷資料。', 'No branch redemption data.'))
          else ...[
            Text(context.tr('按核銷地點比較。金額為扣佣後金額。',
                'Compared by redemption location. Amounts are after commission.')),
            for (final row in rows!)
              _ReportLine(
                title: row['branch_name'] as String? ??
                    context.tr('未記錄分店', 'Branch not recorded'),
                detail: context.tr(
                  '核銷 ${_count(row['redemptions'])} · 節省估算 ${_savings(context, row)}',
                  '${_count(row['redemptions'])} redemptions · ${_savings(context, row)} estimated savings',
                ),
                value: _money(row['net_amount']),
              ),
          ],
        ],
      );
}

class _BalanceBreakdown extends StatelessWidget {
  const _BalanceBreakdown(
      {required this.balance,
      required this.onReview,
      required this.actionLabel});
  final Map balance;
  final VoidCallback onReview;
  final String actionLabel;

  @override
  Widget build(BuildContext context) {
    final mode = _mode(context, balance['connect_mode']);
    final unresolved = _unresolved(context, balance);
    final complete = balance['balance_complete'];
    final coverage = complete == true
        ? null
        : complete == false
            ? context.tr(
                '有 ${_count(balance['legacy_untracked_redemptions'])} 筆歷史核銷待核對，金額僅包含已接入流水。',
                '${_count(balance['legacy_untracked_redemptions'])} past redemptions require review. The amount covers linked ledger entries only.')
            : context.tr('餘額完整性待確認，請先核對流水。',
                'Check the ledger to confirm the complete balance.');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFFFF8E5), Color(0xFFFFEFC2)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFEAD29A)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              complete == true
                  ? context.tr('可提取', 'Available')
                  : context.tr('已接入流水可提取', 'Available in the ledger'),
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF6B5322),
              ),
            ),
            const SizedBox(height: 4),
            MerchantAmountValue(
                value: _money(balance['withdrawable']), emphasized: true),
            const SizedBox(height: 6),
            Text(
              mode,
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFF6B5322),
              ),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      MerchantAmountRow(
          label: context.tr('待轉帳', 'Pending transfer'),
          value: _money(balance['pending_settlement'])),
      MerchantAmountRow(
          label: context.tr('提款處理中', 'Payout in progress'),
          value: _money(balance['reserved'])),
      MerchantAmountRow(
          label: context.tr('已提款', 'Paid out'),
          value: _money(balance['withdrawn'])),
      if (coverage != null || unresolved != null) ...[
        const Divider(height: 24),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF9F0),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFEFDEC0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const Icon(Icons.info_outline,
                    size: 18, color: CgColors.vendorLink),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(context.tr('待核對', 'Needs reconciliation'),
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700))),
              ]),
              const SizedBox(height: 6),
              if (coverage != null) Text(coverage),
              if (unresolved != null) Text(unresolved),
            ],
          ),
        ),
      ],
      Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
              onPressed: onReview,
              icon: const Icon(Icons.receipt_long_outlined),
              label: Text(actionLabel))),
    ]);
  }
}

class _ReportNumbers extends StatelessWidget {
  const _ReportNumbers({required this.values});
  final List<(String, String)> values;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final columns = constraints.maxWidth >= 300
            ? values.length
            : (constraints.maxWidth >= 240 ? 2 : 1);
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, value) in values)
              SizedBox(
                width: (constraints.maxWidth - (columns - 1) * 8) / columns,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _paper,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFEDE6D8)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MerchantAmountValue(value: value),
                          const SizedBox(height: 4),
                          Text(
                            label,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: CgColors.textSecondary),
                          ),
                        ]),
                  ),
                ),
              ),
          ],
        );
      });
}

class _WeekLine extends StatelessWidget {
  const _WeekLine(
      {required this.label,
      required this.current,
      required this.previous,
      this.delta});
  final String label, current, previous;
  final String? delta;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 24),
          Text(label,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          _ReportNumbers(values: [
            (context.tr('最近一週', 'Latest week'), current),
            (context.tr('再前一週', 'Previous week'), previous),
            if (delta != null) (context.tr('變化', 'Change'), delta!),
          ]),
        ],
      );
}

class _ShopLink extends StatelessWidget {
  const _ShopLink(
      {required this.name, required this.totals, required this.onTap});
  final String name;
  final Map totals;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: const Color(0xFFFCFBF8),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFEDE6D8)),
        ),
        child: ListTile(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          leading: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFFFFF4DC),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.storefront_outlined,
                size: 20, color: CgColors.vendorLink),
          ),
          title: Text(name,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(context.tr(
              '核銷 ${_count(totals['redemptions'])} · 扣佣後 ${_money(totals['net_amount'])}',
              '${_count(totals['redemptions'])} redemptions · ${_money(totals['net_amount'])} after commission')),
          trailing: const Icon(Icons.chevron_right_rounded,
              color: CgColors.textSecondary),
          onTap: onTap,
        ),
      );
}

class _ReportLine extends StatelessWidget {
  const _ReportLine(
      {required this.title,
      required this.value,
      this.detail,
      this.status,
      this.onTap});
  final String title, value;
  final String? detail;
  final Widget? status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            title,
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          if (detail != null) ...[
            const SizedBox(height: 2),
            Text(
              detail!,
              style: const TextStyle(
                fontSize: 12.5,
                color: CgColors.textSecondary,
                height: 1.35,
              ),
            ),
          ],
          if (status != null) ...[const SizedBox(height: 6), status!],
        ])),
        const SizedBox(width: 12),
        Flexible(child: MerchantAmountValue(value: value)),
        if (onTap != null)
          const Padding(
            padding: EdgeInsets.only(left: 4),
            child: Icon(Icons.chevron_right_rounded,
                size: 18, color: CgColors.textSecondary),
          ),
      ]),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFCFBF8),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFEDE6D8)),
      ),
      child: onTap == null
          ? content
          : Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onTap,
                child: content,
              ),
            ),
    );
  }
}

String _entryState(BuildContext context, Object? value) => switch (value) {
      'pending_settlement' ||
      'pending' =>
        context.tr('待轉帳', 'Pending transfer'),
      'transferred' => context.tr('已轉帳', 'Transferred'),
      'transfer_unknown' ||
      'transferring' =>
        context.tr('轉帳待核對', 'Transfer under review'),
      'reversal_pending' ||
      'reversal_unknown' =>
        context.tr('沖回待核對', 'Reversal under review'),
      'reversed' => context.tr('已沖回', 'Reversed'),
      'unavailable' => context.tr('缺少流水，待核對', 'Ledger entry under review'),
      _ => context.tr('狀態待確認', 'Status pending confirmation'),
    };
