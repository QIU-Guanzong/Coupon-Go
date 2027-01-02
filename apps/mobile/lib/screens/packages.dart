import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api_client.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../models.dart';
import '../offer_decision.dart';
import '../share_links.dart';
import '../stripe_test_bridge.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import '../widgets/wallet_updates.dart';
import 'account.dart';
import 'coupon_gift.dart';
import 'customer.dart' show CouponDetailScreen, ShopDetailScreen;
import 'discovery.dart' show OfferBranchTile;
import 'reviews_admin.dart';

/// Line C (套餐 2A): package list, package detail (§3.1), checkout (§3.2),
/// payment polling (§3.3, PaymentResultScreen),
/// my orders + refund (§3.4).
///
/// 支付结果（UI_SPEC §3.3）：客户端不再向服务端传支付结果。支付页完成
/// 后，[PaymentResultScreen] 每 2 秒轮询 GET /orders/{id}，最多 60 秒，
/// 直到 payment_status 为 paid / failed / timeout。金额一律以服务端
/// 返回为准，客户端不自己算钱。
///
/// 未登录可浏览套餐详情（只读）；点「立即抢购」时先登录，登录后回原界面。
String _displayRefundRule(BuildContext context, Package package) {
  if (!const bool.fromEnvironment('PUBLIC_TRIAL') || package.isNonRefundable) {
    return package.refundRuleText;
  }
  if (package.refundPolicy == 'anytime') {
    return context.tr('未使用可申請退款；過期不會自動退款。', 'Unused vouchers can be refunded on request. Expiry does not trigger an automatic refund.');
  }
  if (package.refundPolicy == 'expiry_only') {
    return context.tr('不設手動退款；過期不會自動退款。', 'Refunds cannot be requested manually. Expiry does not trigger an automatic refund.');
  }
  return context.tr('過期不會自動退款，詳情以商品規則為準。', 'Expiry does not trigger an automatic refund. See the offer terms.');
}

Future<bool> requirePackageLogin(BuildContext context, ApiClient api) async {
  if (api.isLoggedIn) return true;
  final result = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => AuthScreen(
        api: api,
        onAuthed: () => Navigator.of(context).pop(true),
      ),
    ),
  );
  return result == true && api.isLoggedIn;
}

String buildPackageFilterPrompt({
  String areaFilter = '',
  int partyFilter = 0,
  bool refundableOnly = false,
  Set<MealFilter> mealFilters = const {},
  required bool english,
}) {
  final area = areaFilter.trim();
  if (english) {
    final parts = <String>[
      if (area.isNotEmpty) area,
      if (partyFilter > 0) 'for $partyFilter',
      if (mealFilters.contains(MealFilter.walkIn)) 'walk-in',
      if (mealFilters.contains(MealFilter.noService)) 'no service fee',
      if (mealFilters.contains(MealFilter.today)) 'available today',
      if (refundableOnly) 'refundable',
    ];
    return parts.isEmpty
        ? 'Compare packages for 2'
        : 'Compare packages ${parts.join(', ')}';
  }
  final buf = StringBuffer('比較');
  if (area.isNotEmpty) buf.write(area);
  if (partyFilter > 0) {
    buf.write('$partyFilter人');
  } else if (area.isEmpty && !refundableOnly && mealFilters.isEmpty) {
    buf.write('2人');
  }
  if (mealFilters.contains(MealFilter.walkIn)) buf.write('免預約');
  if (mealFilters.contains(MealFilter.noService)) buf.write('免加一');
  if (mealFilters.contains(MealFilter.today)) buf.write('今日可用');
  if (refundableOnly) buf.write('隨時退');
  buf.write('套餐');
  return buf.toString();
}

class PackageListScreen extends StatefulWidget {
  const PackageListScreen({
    super.key,
    required this.api,
    this.shopId,
    this.initialParty = 0,
    this.initialScene = '',
    this.initialCompareMode = false,
  });

  final ApiClient api;
  final int? shopId;
  final int initialParty;
  final String initialScene;
  final bool initialCompareMode;

  @override
  State<PackageListScreen> createState() => _PackageListScreenState();
}

class _PackageListScreenState extends State<PackageListScreen> {
  List<Package> _items = [];
  bool _loading = true;
  bool _error = false;
  late int _partyFilter = widget.initialParty; // 0=all, 1=1人, 2=2人, 4=4人+
  late Set<MealFilter> _mealFilters = {
    if (widget.initialScene == 'no_booking') MealFilter.walkIn,
    if (widget.initialScene == 'under_150_pp') MealFilter.budget,
  };
  void _toggleMeal(MealFilter field) => setState(() => _mealFilters = toggleMealFilter(_mealFilters, field));

  late bool _refundableOnly = widget.initialScene == 'refundable';
  bool _cashbackOnly = false;
  String _areaFilter = '';
  String _sortBy = 'recommended'; // recommended | per_person | save_pct
  final List<int> _compareIds = [];
  bool _autoCompareSeeded = false;
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final list = await widget.api.packages(shopId: widget.shopId);
      if (!mounted) return;
      final parsed = list.map((e) => Package.fromJson(e)).toList();
      setState(() {
        _items = parsed;
        _loading = false;
        _error = false;
        if (widget.initialCompareMode &&
            !_autoCompareSeeded &&
            _compareIds.isEmpty &&
            parsed.length >= 2) {
          _autoCompareSeeded = true;
          _compareIds.addAll([parsed[0].id, parsed[1].id]);
        }
      });
    } on ApiException catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  double _perPerson(Package p) => p.payablePerPerson;

  List<Package> _candidates({
    bool anyParty = false,
    bool anyRefund = false,
    bool anyCashback = false,
    bool anyArea = false,
  }) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final res = _items.where((p) {
      if (!anyArea && _areaFilter.isNotEmpty && p.shopArea != _areaFilter) {
        return false;
      }
      if (!anyParty && _partyFilter == 1 && p.personCount != 1) return false;
      if (!anyParty && _partyFilter == 2 && p.personCount != 2) return false;
      if (!anyParty && _partyFilter == 4 && p.personCount < 4) return false;
      if (!anyRefund && _refundableOnly && p.isNonRefundable) return false;
      if (!anyCashback && _cashbackOnly && !p.cashbackEligible) return false;
      if (q.isNotEmpty) {
        final hay = '${p.name} ${p.shopName}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
    if (_sortBy == 'per_person') {
      res.sort((a, b) => _perPerson(a).compareTo(_perPerson(b)));
    } else if (_sortBy == 'save_pct') {
      res.sort((a, b) => b.savePercent.compareTo(a.savePercent));
    }
    return res;
  }

  void _toggleCompare(Package p) {
    setState(() {
      if (_compareIds.contains(p.id)) {
        _compareIds.remove(p.id);
      } else if (_compareIds.length >= 3) {
        showCgToast(context, context.tr('最多同時比較 3 款套餐', 'Compare up to 3 packages'));
      } else {
        _compareIds.add(p.id);
      }
    });
  }

  List<Package> get _selectedComparePackages {
    final byId = {for (final p in _items) p.id: p};
    return [for (final id in _compareIds) if (byId[id] != null) byId[id]!];
  }

  void _smartPairAndCompare() {
    final selected = _selectedComparePackages;
    if (selected.isEmpty) return;
    if (selected.length == 1) {
      final first = selected.first;
      final peers = _items.where((p) => p.id != first.id).toList();
      if (peers.isEmpty) {
        showCgToast(context, context.tr('暫無其他套餐可供比價', 'No other package to compare'));
        return;
      }
      peers.sort((a, b) {
        final samePartyA = a.personCount == first.personCount ? 0 : 1;
        final samePartyB = b.personCount == first.personCount ? 0 : 1;
        if (samePartyA != samePartyB) return samePartyA.compareTo(samePartyB);
        return (_perPerson(a) - _perPerson(first))
            .abs()
            .compareTo((_perPerson(b) - _perPerson(first)).abs());
      });
      setState(() => _compareIds.add(peers.first.id));
    }
    _openCompareSheet();
  }

  void _openCompareSheet() {
    final selected = _selectedComparePackages;
    if (selected.length < 2) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PackageCompareSheet(
        packages: selected,
        onOpenPackage: (pkg) {
          Navigator.of(context).pop();
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) =>
                PackageDetailScreen(api: widget.api, packageId: pkg.id),
          ));
        },
      ),
    );
  }

  Widget _buildPackageCard(Package p) {
    final inCompare = _compareIds.contains(p.id);
    final pp = p.decision.priceLabel(context.tr) ?? formatHkd(_perPerson(p));
    final totalStock = p.soldCount + p.stockLeft;
    final heatRatio =
        totalStock > 0 ? (p.soldCount / totalStock).clamp(0.05, 0.98) : 0.0;
    return RepaintBoundary(
      child: CgHoverSurface(
        borderRadius: BorderRadius.circular(18),
        child: Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: inCompare ? const Color(0xFFFFFAF9) : Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: inCompare ? CgColors.primary : const Color(0xFFEDE2DF),
              width: inCompare ? 1.6 : 1,
            ),
          ),
          child: InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) =>
                    PackageDetailScreen(api: widget.api, packageId: p.id))),
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: SizedBox(
                      width: 88,
                      height: 84,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          p.images.isEmpty
                              ? const ColoredBox(
                                  color: CgColors.statusAttentionBg,
                                  child: Icon(Icons.restaurant_menu_rounded,
                                      color: CgColors.primary))
                              : CatalogPhoto(url: p.images.first),
                          Positioned(
                            left: 5,
                            bottom: 5,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.62),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${p.personCount}人餐',
                                style: const TextStyle(
                                  color: Color(0xFFFFE082),
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(p.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800)),
                            ),
                            const SizedBox(width: 6),
                            InkWell(
                              onTap: () => _toggleCompare(p),
                              borderRadius: BorderRadius.circular(999),
                              child: AnimatedContainer(
                                duration: MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 160),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  gradient: inCompare
                                      ? const LinearGradient(
                                          colors: [
                                            Color(0xFFD93440),
                                            Color(0xFFB3222D)
                                          ],
                                        )
                                      : null,
                                  color: inCompare
                                      ? null
                                      : const Color(0xFFFFF4F2),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: inCompare
                                        ? CgColors.primary
                                        : const Color(0xFFF0C9C4),
                                  ),
                                ),
                                child: Text(
                                  inCompare
                                      ? context.tr('✓ 已選', '✓ Added')
                                      : context.tr('+ 比價', '+ Compare'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: inCompare
                                        ? Colors.white
                                        : CgColors.primary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${p.shopName} · ${p.personCount} 人用 · $pp',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: CgColors.textSecondary, fontSize: 12),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              formatHkd(p.packagePrice),
                              style: const TextStyle(
                                color: CgColors.primary,
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            Text(
                              formatHkd(p.originalPrice),
                              style: const TextStyle(
                                decoration: TextDecoration.lineThrough,
                                color: CgColors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                            if (p.savePercent >= 1)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFECEA),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '省 ${p.savePercent.toStringAsFixed(0)}%',
                                  style: const TextStyle(
                                      color: CgColors.primary,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                            if (cashbackEnabled && p.cashbackEligible)
                              const EligibleCashbackBadge(),
                            if (p.decision.walkIn)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE6F5EC),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  context.tr('免預約', 'Walk-in'),
                                  style: const TextStyle(
                                    color: Color(0xFF176836),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        if (p.soldCount > 0 || p.stockLeft > 0) ...[
                          const SizedBox(height: 7),
                          Row(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    value: heatRatio,
                                    minHeight: 3.5,
                                    backgroundColor: const Color(0xFFF3E7E4),
                                    valueColor:
                                        const AlwaysStoppedAnimation<Color>(
                                            Color(0xFFE85A24)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                p.soldCount > 0
                                    ? context.tr('已售 ${p.soldCount}',
                                        '${p.soldCount} sold')
                                    : context.tr('剩 ${p.stockLeft} 份',
                                        '${p.stockLeft} left'),
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: CgColors.textSecondary,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickArea() async {
    final counts = <String, int>{};
    for (final p in _items) {
      final area = p.shopArea.trim();
      if (area.isNotEmpty) {
        counts[area] = (counts[area] ?? 0) + 1;
      }
    }
    final areas = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value) != 0
          ? b.value.compareTo(a.value)
          : a.key.compareTo(b.key));
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (sheet) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(
              sheet.tr('按香港地區篩選套餐', 'Filter packages by HK district'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  label: Text(sheet.tr('全港地區 (${_items.length})',
                      'All HK (${_items.length})')),
                  backgroundColor: _areaFilter.isEmpty
                      ? const Color(0xFFFFECEA)
                      : const Color(0xFFFAF7F2),
                  side: BorderSide(
                    color: _areaFilter.isEmpty
                        ? CgColors.primary
                        : CgColors.warmBorder,
                  ),
                  onPressed: () => Navigator.pop(sheet, ''),
                ),
                for (final entry in areas)
                  ActionChip(
                    label: Text('${entry.key} (${entry.value})'),
                    backgroundColor: _areaFilter == entry.key
                        ? const Color(0xFFFFECEA)
                        : const Color(0xFFFAF7F2),
                    side: BorderSide(
                      color: _areaFilter == entry.key
                          ? CgColors.primary
                          : CgColors.warmBorder,
                    ),
                    onPressed: () => Navigator.pop(sheet, entry.key),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (!mounted || picked == null) return;
    setState(() => _areaFilter = picked);
  }

  Widget _scenePill(String label, bool active, VoidCallback onTap, {Key? key}) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Material(
          key: key,
          color: active ? const Color(0xFFFFECEA) : Colors.white,
          shape: StadiumBorder(
            side: BorderSide(
              color: active ? CgColors.primary : const Color(0xFFEDE2DF),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? CgColors.primary : CgColors.textPrimary,
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final candidates = _candidates();
    final visible = candidates.where((p) => p.decision.matches(_mealFilters)).toList();
    final relax = visible.isEmpty ? relaxation(_mealFilters, candidates.map((p) => p.decision)) : null;
    (String, VoidCallback)? alternative;
    if (visible.isEmpty && relax == null) {
      bool matchesMeal(Package p) => p.decision.matches(_mealFilters);
      if (_areaFilter.isNotEmpty && _candidates(anyArea: true).any(matchesMeal)) {
        alternative = (context.tr('查看全港地區', 'Show all HK areas'), () => setState(() => _areaFilter = ''));
      } else if (_partyFilter != 0 && _candidates(anyParty: true).any(matchesMeal)) {
        alternative = (context.tr('放寬用餐人數', 'Any party size'), () => setState(() => _partyFilter = 0));
      } else if (_refundableOnly && _candidates(anyRefund: true).any(matchesMeal)) {
        alternative = (context.tr('包括不可退款套餐', 'Include non-refundable packages'), () => setState(() => _refundableOnly = false));
      } else if (_cashbackOnly && _candidates(anyCashback: true).any(matchesMeal)) {
        alternative = (context.tr('包括無回贈套餐', 'Include packages without cashback'), () => setState(() => _cashbackOnly = false));
      }
    }
    final selectedCount = _compareIds.length;
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFD93440), Color(0xFFB3222D)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.restaurant_menu_rounded,
                size: 19, color: Color(0xFFFFE082)),
            const SizedBox(width: 6),
            Text(
              context.tr('套餐', 'Packages'),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const ValueKey('packages-list-ask-qbot-btn'),
            tooltip: context.tr('問 Q仔比較套餐', 'Ask Q仔 to compare packages'),
            onPressed: () {
              final prompt = buildPackageFilterPrompt(
                areaFilter: _areaFilter,
                partyFilter: _partyFilter,
                refundableOnly: _refundableOnly,
                mealFilters: _mealFilters,
                english: Localizations.localeOf(context).languageCode == 'en',
              );
              Navigator.of(context).pushNamed(
                '/qbot',
                arguments: {
                  'prompt': prompt,
                  'local': true,
                  if (_areaFilter.trim().isNotEmpty)
                    'contextLabel': _areaFilter.trim(),
                },
              );
            },
            icon: const Icon(Icons.smart_toy_outlined, color: Colors.white, size: 21),
          ),
        ],
      ),
      bottomNavigationBar: selectedCount > 0
          ? SafeArea(
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFEDE2DF))),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x18000000),
                      blurRadius: 14,
                      offset: Offset(0, -4),
                    ),
                  ],
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 880),
                    child: Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Color(0xFFD93440), Color(0xFFB3222D)],
                            ),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '$selectedCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            selectedCount == 1
                                ? context.tr(
                                    '已選 1 款 · 再選 1 款或一鍵智能配對比價',
                                    '1 selected · pick 1 more or auto-pair')
                                : context.tr(
                                    '已選 $selectedCount/3 款套餐，可並排比價',
                                    '$selectedCount/3 selected for comparison'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => setState(() => _compareIds.clear()),
                          child: Text(context.tr('清空', 'Clear')),
                        ),
                        const SizedBox(width: 4),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: CgColors.primary,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: selectedCount == 1
                              ? _smartPairAndCompare
                              : _openCompareSheet,
                          icon: const Icon(Icons.compare_arrows_rounded,
                              size: 16),
                          label: Text(
                            selectedCount == 1
                                ? context.tr('智能配對比價', 'Auto-pair')
                                : context.tr('開始比價 PK', 'Compare now'),
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          : null,
      body: _loading
          ? const _LoadingList()
          : _error
              ? _ErrorView(onRetry: _load)
              : _items.isEmpty
                  ? _EmptyView(
                      message: '暫時沒有套餐。',
                      actionLabel: '重新整理',
                      onAction: _load,
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 880),
                          child: Column(
                            children: [
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 10, 12, 6),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                        color: const Color(0xFFEDE2DF)),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x0A1A1A1A),
                                        blurRadius: 8,
                                        offset: Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: TextField(
                                    controller: _searchCtrl,
                                    onChanged: (_) => setState(() {}),
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(Icons.search,
                                          size: 20, color: CgColors.primary),
                                      suffixIcon: _searchCtrl.text.isNotEmpty
                                          ? IconButton(
                                              tooltip: context.tr(
                                                  '清除搜尋', 'Clear search'),
                                              icon: const Icon(Icons.close,
                                                  size: 18),
                                              onPressed: () {
                                                _searchCtrl.clear();
                                                setState(() {});
                                              },
                                            )
                                          : null,
                                      hintText: '搜尋套餐或商戶名稱',
                                      isDense: true,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 14, vertical: 11),
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                height: 40,
                                child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                  children: [
                                    for (final (code, label) in const [
                                      (0, '全部'),
                                      (1, '1人餐'),
                                      (2, '2人餐'),
                                      (4, '4人聚餐'),
                                    ])
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(right: 6),
                                        child: ChoiceChip(
                                          label: Text(label),
                                          selected: _partyFilter == code,
                                          showCheckmark: false,
                                          backgroundColor: Colors.white,
                                          selectedColor: CgColors.primary,
                                          shape: StadiumBorder(
                                            side: BorderSide(
                                              color: _partyFilter == code
                                                  ? CgColors.primary
                                                  : const Color(0xFFEDE2DF),
                                            ),
                                          ),
                                          labelStyle: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: _partyFilter == code
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: _partyFilter == code
                                                ? Colors.white
                                                : CgColors.textPrimary,
                                          ),
                                          onSelected: (_) => setState(
                                              () => _partyFilter = code),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                height: 36,
                                child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.fromLTRB(
                                      12, 2, 12, 4),
                                  children: [
                                    _scenePill(
                                      _areaFilter.isEmpty
                                          ? context.tr('全港地區 ▾', 'All HK areas ▾')
                                          : '$_areaFilter ▾',
                                      _areaFilter.isNotEmpty,
                                      _pickArea,
                                      key: const ValueKey('packages-area-filter'),
                                    ),
                                    MealFilterChips(_mealFilters, _toggleMeal),
                                    _scenePill(
                                      context.tr('隨時退', 'Refundable'),
                                      _refundableOnly,
                                      () => setState(() =>
                                          _refundableOnly = !_refundableOnly),
                                    ),
                                    if (cashbackEnabled)
                                      _scenePill(
                                        context.tr('可賺返現', 'Cashback'),
                                        _cashbackOnly,
                                        () => setState(() =>
                                            _cashbackOnly = !_cashbackOnly),
                                      ),
                                    _scenePill(
                                      _sortBy == 'per_person'
                                          ? context.tr('↓ 人均最低', '↓ Lowest/pp')
                                          : _sortBy == 'save_pct'
                                              ? context.tr(
                                                  '↓ 省幅最高', '↓ Best savings')
                                              : context.tr(
                                                  '排序：推薦', 'Sort: Featured'),
                                      _sortBy != 'recommended',
                                      () => setState(() {
                                        _sortBy = switch (_sortBy) {
                                          'recommended' => 'per_person',
                                          'per_person' => 'save_pct',
                                          _ => 'recommended',
                                        };
                                      }),
                                    ),
                                  ],
                                ),
                              ),
                              if (visible.isNotEmpty)
                                Builder(builder: (context) {
                                  final maxSave = visible.fold<double>(
                                      0,
                                      (best, p) => p.saveAmount > best
                                          ? p.saveAmount
                                          : best);
                                  return Container(
                                    key: const ValueKey('packages-savings-strip'),
                                    margin: const EdgeInsets.fromLTRB(
                                        12, 4, 12, 2),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFFBF2),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                          color: const Color(0xFFEAD7AE)),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.savings_outlined,
                                            size: 15, color: Color(0xFF9A640A)),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            maxSave > 0
                                                ? context.tr(
                                                    '找到 ${visible.length} 款堂食套餐 · 最高立省 ${formatHkd(maxSave)}',
                                                    '${visible.length} packages · Save up to ${formatHkd(maxSave)}',
                                                  )
                                                : context.tr(
                                                    '找到 ${visible.length} 款堂食套餐',
                                                    '${visible.length} dine-in packages',
                                                  ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF6B4700),
                                            ),
                                          ),
                                        ),
                                        if (_sortBy != 'save_pct')
                                          InkWell(
                                            onTap: () => setState(
                                                () => _sortBy = 'save_pct'),
                                            child: Text(
                                              context.tr('省最多', 'Top save'),
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: CgColors.primary,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                }),
                              Expanded(
                                child: visible.isEmpty
                                    ? Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Text('暫無符合條件的套餐',
                                                style: TextStyle(
                                                    color: CgColors
                                                        .textSecondary)),
                                            const SizedBox(height: 8),
                                            if (relax != null) RelaxMealFilter(relax, _toggleMeal),
                                            if (alternative case final action?)
                                              TextButton(
                                                key: const ValueKey('offer-relax-one'),
                                                onPressed: action.$2,
                                                child: Text(action.$1),
                                              ),
                                          ],
                                        ),
                                      )
                                    : LayoutBuilder(
                                        builder: (context, constraints) {
                                          final wide =
                                              constraints.maxWidth >= 760;
                                          if (!wide) {
                                            return ListView.separated(
                                              padding: const EdgeInsets.all(12),
                                              itemCount: visible.length,
                                              separatorBuilder: (_, __) =>
                                                  const SizedBox(height: 10),
                                              itemBuilder: (_, i) =>
                                                  _buildPackageCard(visible[i]),
                                            );
                                          }
                                          final textScale =
                                              MediaQuery.textScalerOf(context)
                                                      .scale(14) /
                                                  14;
                                          final rowExtent = (156 *
                                                  textScale.clamp(1.0, 1.3))
                                              .ceilToDouble();
                                          return GridView.builder(
                                            padding: const EdgeInsets.all(12),
                                            gridDelegate:
                                                SliverGridDelegateWithFixedCrossAxisCount(
                                              crossAxisCount: 2,
                                              mainAxisSpacing: 10,
                                              crossAxisSpacing: 10,
                                              mainAxisExtent: rowExtent,
                                            ),
                                            itemCount: visible.length,
                                            itemBuilder: (_, i) =>
                                                _buildPackageCard(visible[i]),
                                          );
                                        },
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
    );
  }
}

/// 套餐並排比價 PK 表（2–3 款並排，自動高亮最低人均、含「加一／茶芥」全包試算開關與 WhatsApp 投票卡）。
class PackageCompareSheet extends StatefulWidget {
  const PackageCompareSheet({
    super.key,
    required this.packages,
    required this.onOpenPackage,
  });

  final List<Package> packages;
  final void Function(Package) onOpenPackage;

  @override
  State<PackageCompareSheet> createState() => _PackageCompareSheetState();
}

class _PackageCompareSheetState extends State<PackageCompareSheet> {
  bool _includeServiceCharge = true;
  bool _includeTeaCharge = false;

  double _pp(Package p) =>
      p.personCount > 0 ? p.packagePrice / p.personCount : p.packagePrice;

  bool _isServiceFree(Package p) => p.decision.noService;
  double _allInPp(Package p) => p.payablePerPerson;

  String _buildComparisonShareText(BuildContext context, {bool pollMode = false}) {
    final t = context.tr;
    final buffer = StringBuffer()
      ..writeln(pollMode
          ? t('🍽️ 【Coupon GO! 約飯 PK 投票卡】', '🍽️ [Coupon GO! Dining PK Poll]')
          : t('🍽️ 【Coupon GO! 套餐並排比價 PK】',
              '🍽️ [Coupon GO! Package Comparison]'));
    for (var i = 0; i < widget.packages.length; i++) {
      final p = widget.packages[i];
      final pp = formatHkd(_pp(p));
      final price = p.decision.priceLabel(t) ?? formatHkd(_allInPp(p));
      final saveText =
          p.savePercent >= 1 ? ' · 省 ${p.savePercent.toStringAsFixed(0)}%' : '';
      final bookText = p.needBooking ? t('需預約', 'Booking req.') : p.decision.walkIn ? t('免預約', 'Walk-in') : t('預約待確認', 'Check booking');
      buffer.writeln(
          t('${i + 1}. ${p.name}（${p.shopName}）｜票面人均 $pp｜$price｜$bookText$saveText',
            '${i + 1}. ${p.name} (${p.shopName}) · Listed $pp/pp · $price · $bookText'));
    }
    if (pollMode) {
      buffer.writeln(t(
          '👉 回覆 1 / 2${widget.packages.length > 2 ? ' / 3' : ''} 投票拍板！',
          '👉 Reply 1 / 2${widget.packages.length > 2 ? ' / 3' : ''} to vote!'));
    }
    buffer.write(publicPortalLink());
    return buffer.toString();
  }

  Future<void> _copyComparison(BuildContext context, {bool pollMode = false}) async {
    final t = context.tr;
    final text = _buildComparisonShareText(context, pollMode: pollMode);
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    showCgToast(
      context,
      pollMode
          ? t('已生成 WhatsApp 約飯 PK 投票卡，貼到群組即投！',
              'WhatsApp dining PK poll copied!')
          : t('已複製套餐比價清單，貼到群組一齊揀！',
              'Comparison copied! Share it with friends.'),
    );
  }

  Future<void> _shareComparisonNative(BuildContext context) async {
    final text = _buildComparisonShareText(context, pollMode: true);
    try {
      final res = await SharePlus.instance.share(
        ShareParams(
          text: text,
          subject: context.tr('Coupon GO! 套餐並排比價 PK', 'Coupon GO! Package Comparison'),
        ),
      );
      if (res.status == ShareResultStatus.unavailable && context.mounted) {
        await _copyComparison(context, pollMode: true);
      }
    } catch (_) {
      if (context.mounted) {
        await _copyComparison(context, pollMode: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final packages = widget.packages;
    if (packages.isEmpty) {
      return SafeArea(child: Padding(padding: const EdgeInsets.all(16),
          child: Text(t('沒有可比較的套餐', 'No packages to compare'))));
    }
    final minPp = packages.map(_pp).reduce((a, b) => a < b ? a : b);
    final minAllInPp = packages.map(_allInPp).reduce((a, b) => a < b ? a : b);
    final maxSave =
        packages.map((p) => p.savePercent).reduce((a, b) => a > b ? a : b);

    Widget rowBand(String label, List<Widget> cells, {bool shaded = false}) {
      return Container(
        decoration: BoxDecoration(
          color: shaded ? const Color(0xFFFAF6F5) : Colors.white,
          border: const Border(
            bottom: BorderSide(color: Color(0xFFF1E8E6), width: 0.8),
          ),
        ),
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 78,
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: CgColors.textSecondary,
                ),
              ),
            ),
            for (final c in cells)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: c,
                ),
              ),
          ],
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 920,
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFFD93440), Color(0xFFB3222D)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.compare_arrows_rounded,
                          color: Color(0xFFFFE082), size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.tr('套餐並排比價 PK', 'Side-by-side comparison'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('package-compare-share-btn'),
                      tooltip: context.tr('一鍵分享比價給飯友', 'Share comparison'),
                      onPressed: () => _shareComparisonNative(context),
                      icon: const Icon(Icons.ios_share_rounded,
                          color: Colors.white, size: 20),
                    ),
                    IconButton(
                      key: const ValueKey('package-compare-copy'),
                      tooltip: context.tr('複製對比清單', 'Copy comparison'),
                      onPressed: () => _copyComparison(context),
                      icon: const Icon(Icons.copy_rounded,
                          color: Colors.white, size: 20),
                    ),
                    IconButton(
                      tooltip: context.tr('關閉比價表', 'Close comparison'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFEDE2DF)),
              // V15.0 絕無隱形消費 · 全包試算開關條
              Container(
                key: const ValueKey('package-pk-allin-bar'),
                width: double.infinity,
                color: CgColors.warmSurface,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.calculate_outlined,
                            size: 14, color: CgColors.primary),
                        const SizedBox(width: 4),
                        Text(
                          t('透明試算：', 'All-in calc:'),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: CgColors.editorialInk,
                          ),
                        ),
                      ],
                    ),
                    InkWell(
                      key: const ValueKey('package-pk-toggle-sc'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => setState(() =>
                          _includeServiceCharge = !_includeServiceCharge),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: _includeServiceCharge
                              ? const Color(0xFFFFECEA)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _includeServiceCharge
                                ? CgColors.primary
                                : CgColors.warmBorder,
                          ),
                        ),
                        child: Text(
                          t('必付費用', 'Required charges'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _includeServiceCharge
                                ? CgColors.primary
                                : CgColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    InkWell(
                      key: const ValueKey('package-pk-toggle-tea'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => setState(
                          () => _includeTeaCharge = !_includeTeaCharge),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: _includeTeaCharge
                              ? const Color(0xFFFFECEA)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _includeTeaCharge
                                ? CgColors.primary
                                : CgColors.warmBorder,
                          ),
                        ),
                        child: Text(
                          t('可選加購', 'Optional extras'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _includeTeaCharge
                                ? CgColors.primary
                                : CgColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFEDE2DF)),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Column(
                    children: [
                      // 1. 頭圖 + 名稱 + 商戶
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(width: 78),
                            for (final p in packages)
                              Expanded(
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: SizedBox(
                                          height: 76,
                                          width: double.infinity,
                                          child: CatalogPhoto(url: p.image),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        p.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        p.shopName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 11,
                                            color: CgColors.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      // 2. 到手總價
                      rowBand(
                        context.tr('套餐票面價', 'Listed package price'),
                        shaded: true,
                        [
                          for (final p in packages)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  formatHkd(p.packagePrice),
                                  style: const TextStyle(
                                    color: CgColors.primary,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    fontFeatures: [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                                if (p.originalPrice > p.packagePrice)
                                  Text(
                                    formatHkd(p.originalPrice),
                                    style: const TextStyle(
                                      decoration: TextDecoration.lineThrough,
                                      fontSize: 11,
                                      color: CgColors.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                      // 3. 折合人均（最低高亮）
                      rowBand(
                        context.tr('折合人均', 'Per person'),
                        [
                          for (final p in packages)
                            Builder(builder: (_) {
                              final pp = _pp(p);
                              final isBest = (pp - minPp).abs() < 0.01;
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'HK\$${pp.round()} / 位',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: isBest
                                          ? CgColors.success
                                          : CgColors.textPrimary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                  if (isBest)
                                    Container(
                                      margin: const EdgeInsets.only(top: 3),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFE8F5E9),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        context.tr('最低人均', 'Lowest / pp'),
                                        style: const TextStyle(
                                          color: CgColors.success,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            }),
                        ],
                      ),
                      // 3b. 真實全包人均（含加一 / 茶芥估算）
                      rowBand(
                        t('計及已知收費的人均金額', 'Per person with known fees'),
                        shaded: true,
                        [
                          for (final p in packages)
                            Builder(builder: (_) {
                              final allIn = _allInPp(p);
                              final isBestAllIn =
                                  (allIn - minAllInPp).abs() < 0.01;
                              final scFree = _isServiceFree(p);
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    p.decision.priceLabel(t) ?? formatHkd(allIn),
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: isBestAllIn
                                          ? CgColors.primary
                                          : CgColors.editorialInk,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                  if (_includeTeaCharge)
                                    for (final note in p.decision.optionalExtras) Text(note),
                                  if (_includeServiceCharge && p.decision.requiredExtra > 0)
                                    Text(t('已計入 ${formatHkd(p.decision.requiredExtra)}', 'Includes ${formatHkd(p.decision.requiredExtra)}')),
                                  if (scFree || (isBestAllIn && p.decision.feesConfirmed))
                                    Padding(
                                      padding: const EdgeInsets.only(top: 3),
                                      child: Text(
                                        scFree
                                            ? t('免收加一', 'No service fee')
                                            : t('實付最抵', 'Best all-in'),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: scFree
                                              ? CgColors.success
                                              : CgColors.brassGold,
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            }),
                        ],
                      ),
                      // 4. 立省幅度
                      rowBand(
                        context.tr('立省幅度', 'Savings'),
                        shaded: true,
                        [
                          for (final p in packages)
                            Builder(builder: (_) {
                              final isBest = maxSave >= 1 &&
                                  (p.savePercent - maxSave).abs() < 0.01;
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    p.savePercent >= 1
                                        ? '省 ${p.savePercent.toStringAsFixed(0)}%'
                                        : '—',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                      color: isBest
                                          ? CgColors.primary
                                          : CgColors.textPrimary,
                                    ),
                                  ),
                                  if (p.saveAmount > 0)
                                    Text(
                                      '省 ${formatHkd(p.saveAmount)}',
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: CgColors.textSecondary),
                                    ),
                                ],
                              );
                            }),
                        ],
                      ),
                      // 5. 人數與內容
                      rowBand(
                        context.tr('人數 · 內容', 'Party · Items'),
                        [
                          for (final p in packages)
                            Text(
                              '${p.personCount} 人用 · ${p.itemLines.isNotEmpty ? p.itemLines.length : p.items.length} 項內容',
                              style: const TextStyle(fontSize: 12),
                            ),
                        ],
                      ),
                      // 6. 預約要求
                      rowBand(
                        context.tr('預約要求', 'Booking'),
                        shaded: true,
                        [
                          for (final p in packages)
                            Text(
                              p.needBooking
                                  ? context.tr('需提前預約', 'Required')
                                  : p.decision.walkIn ? context.tr('免預約即用', 'No booking') : context.tr('預約待確認', 'Check booking'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: p.needBooking
                                    ? CgColors.textPrimary
                                    : CgColors.success,
                              ),
                            ),
                        ],
                      ),
                      // 7. 時段與另付
                      rowBand(
                        context.tr('時段 · 另付', 'Times · Extra'),
                        [
                          for (final p in packages)
                            Text(
                              [
                                if (p.timeSlots.isNotEmpty)
                                  p.timeSlots.join('、')
                                else
                                  context.tr('全時段', 'All hours'),
                                if (p.excludes.isNotEmpty)
                                  '另付：${p.excludes.join('、')}',
                              ].join('\n'),
                              style: const TextStyle(
                                  fontSize: 11, color: CgColors.textSecondary),
                            ),
                        ],
                      ),
                      // 8. 退款保障
                      rowBand(
                        context.tr('退款保障', 'Refunds'),
                        shaded: true,
                        [
                          for (final p in packages)
                            Text(
                              p.isNonRefundable
                                  ? context.tr('不可退', 'Non-refundable')
                                  : context.tr('未使用可退', 'Refundable'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: p.isNonRefundable
                                    ? CgColors.textSecondary
                                    : CgColors.success,
                              ),
                            ),
                        ],
                      ),
                      // 行動按鈕
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
                        child: Row(
                          children: [
                            const SizedBox(width: 78),
                            for (final p in packages)
                              Expanded(
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: CgColors.primary,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 10),
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(18)),
                                    ),
                                    onPressed: () => widget.onOpenPackage(p),
                                    child: Text(
                                      context.tr('查看搶購', 'View deal'),
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                decoration: const BoxDecoration(
                  color: CgColors.warmSurface,
                  border: Border(top: BorderSide(color: CgColors.warmBorder)),
                ),
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const ValueKey('package-pk-whatsapp-poll'),
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(160, 46),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: () => _copyComparison(context, pollMode: true),
                      icon: const Icon(Icons.how_to_vote_rounded, size: 18),
                      label: Text(
                        t('一鍵生成 WhatsApp 約飯 PK 投票卡',
                            'Copy WhatsApp dining PK poll'),
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final _publicPackageRoute = RegExp(r'^/p/([a-z][a-z0-9-]{2,63})$');

String? publicTrialPackageSlug(String route) =>
    _publicPackageRoute.firstMatch(route)?.group(1);

Uri? publicTrialPackageShareUri(Uri current, String slug) {
  final route = '/p/$slug';
  if (publicTrialPackageSlug(route) == null ||
      !const {'http', 'https'}.contains(current.scheme) ||
      !current.hasAuthority ||
      current.userInfo.isNotEmpty) {
    return null;
  }
  // Keep the existing deployment subdirectory; never forward query strings.
  final path = current.path.endsWith('/')
      ? current.path
      : current.path.endsWith('/index.html')
          ? current.resolve('.').path
          : '${current.path}/';
  return Uri.parse(current.origin).replace(path: path, fragment: route);
}

/// Formats a customer-facing package share pitch using server-provided fields.
String formatPackageSharePitch(Package p, {required bool english}) {
  if (english) {
    return '[Coupon!Go Dining Deal] ${p.shopName} — ${p.name} (For ${p.personCount}) | '
        '${formatHkd(p.packagePrice)} (Reg. ${formatHkd(p.originalPrice)})';
  }
  return '【Coupon!Go 套餐推介】${p.shopName} — ${p.name}（${p.personCount}人餐）｜'
      '優惠價 ${formatHkd(p.packagePrice)}（原價 ${formatHkd(p.originalPrice)}）';
}

/// Package detail (UI_SPEC §3.1): image carousel, price area + refund
/// rule line, contents, usage rules, stores, reviews, fixed bottom bar.
class PackageDetailScreen extends StatefulWidget {
  const PackageDetailScreen({
    super.key,
    required this.api,
    required int this.packageId,
  })  : publicSlug = null,
        shareKey = null,
        isSharedLink = false;

  const PackageDetailScreen.publicTrial({
    super.key,
    required this.api,
    required String this.publicSlug,
  })  : packageId = null,
        shareKey = null,
        isSharedLink = false;

  const PackageDetailScreen.sharedLink({
    super.key,
    required this.api,
    required int this.packageId,
    this.shareKey,
  })  : publicSlug = null,
        isSharedLink = true;

  final ApiClient api;
  final int? packageId;
  final String? publicSlug;
  final String? shareKey;
  final bool isSharedLink;

  @override
  State<PackageDetailScreen> createState() => _PackageDetailScreenState();
}

class PackageAaSplitSpec {
  const PackageAaSplitSpec({
    required this.diners,
    required this.sets,
    required this.singleSetAuthoritativeHkd,
    required this.totalBillHkd,
    required this.perDinerHkd,
    required this.regularPerDinerHkd,
    required this.feeBasisNote,
    required this.collectMessage,
  });

  final int diners;
  final int sets;
  final double singleSetAuthoritativeHkd;
  final double totalBillHkd;
  final double perDinerHkd;
  final double regularPerDinerHkd;
  final String feeBasisNote;
  final String collectMessage;
}

PackageAaSplitSpec buildPackageAaSplitSpec({
  required Package pkg,
  required int diners,
  int sets = 1,
  Uri? shareLink,
  required bool english,
}) {
  final safeDiners = diners.clamp(2, 12);
  final safeSets = sets.clamp(1, 4);
  final singleSetAuthoritativeHkd =
      pkg.decision.totalHkd ?? (pkg.packagePrice + pkg.decision.requiredExtra);
  final totalBillHkd = singleSetAuthoritativeHkd * safeSets;
  final perDinerHkd = (safeSets == 1 &&
          safeDiners == pkg.personCount &&
          pkg.decision.perPerson != null)
      ? pkg.decision.perPerson!
      : (totalBillHkd / safeDiners);
  final regularPerDinerHkd = pkg.originalPrice > pkg.packagePrice
      ? (pkg.originalPrice * safeSets) / safeDiners
      : 0.0;
  final includedHeadcount = pkg.personCount * safeSets;
  final extraDiners = safeDiners > includedHeadcount;

  final String feeBasisNote;
  if (pkg.decision.noService && pkg.decision.requiredExtra <= 0) {
    feeBasisNote = english
        ? 'Service charge waived · Zero extra bill fees'
        : '已包免加一 · 埋單零附加費';
  } else if (pkg.decision.requiredExtra > 0) {
    final extraHkd = formatHkd(pkg.decision.requiredExtra * safeSets);
    feeBasisNote = english
        ? 'Includes verified surcharge $extraHkd${extraDiners ? ' (extra headcount tea/add-ons per store)' : ''}'
        : '已計入服務端核實附加費 $extraHkd${extraDiners ? '（多出人數茶位/加點以門市為準）' : ''}';
  } else {
    feeBasisNote = english
        ? 'Split by voucher price · Any on-site service/tea fee per store'
        : '按團購券面價攤分 · 現場加一／茶芥以門市為準';
  }

  final shopPrefix = pkg.shopName.isNotEmpty ? '${pkg.shopName} — ' : '';
  final buf = StringBuffer();
  if (english) {
    buf.writeln('[Coupon!Go AA Bill Split] $shopPrefix${pkg.name}');
    buf.writeln(
        'Sets: $safeSets (serves $includedHeadcount) · Split $safeDiners ways');
    buf.writeln('Total: ${formatHkd(totalBillHkd)} ($feeBasisNote)');
    buf.write(
        'Each pays: ${formatHkd(perDinerHkd)} / person (PayMe / FPS ready)');
    if (shareLink != null) {
      buf.write('\nPackage & branches: $shareLink');
    }
  } else {
    buf.writeln('【Coupon!Go 飯局 AA 夾錢單】$shopPrefix${pkg.name}');
    buf.writeln('份數：$safeSets 份（原定 $includedHeadcount 人份）｜共 $safeDiners 位夾');
    buf.writeln('總額：${formatHkd(totalBillHkd)}（$feeBasisNote）');
    buf.write('每位夾：${formatHkd(perDinerHkd)} / 位（PayMe / FPS 轉數快都得）');
    if (shareLink != null) {
      buf.write('\n套餐詳情及分店：$shareLink');
    }
  }

  return PackageAaSplitSpec(
    diners: safeDiners,
    sets: safeSets,
    singleSetAuthoritativeHkd: singleSetAuthoritativeHkd,
    totalBillHkd: totalBillHkd,
    perDinerHkd: perDinerHkd,
    regularPerDinerHkd: regularPerDinerHkd,
    feeBasisNote: feeBasisNote,
    collectMessage: buf.toString(),
  );
}

class _PackageAaSplitCard extends StatelessWidget {
  const _PackageAaSplitCard({
    required this.pkg,
    required this.diners,
    required this.sets,
    required this.onDinersChanged,
    required this.onSetsChanged,
    required this.onCopySlip,
    required this.onWhatsAppSplit,
  });

  final Package pkg;
  final int diners;
  final int sets;
  final ValueChanged<int> onDinersChanged;
  final ValueChanged<int> onSetsChanged;
  final VoidCallback onCopySlip;
  final VoidCallback onWhatsAppSplit;

  @override
  Widget build(BuildContext context) {
    final english = context.tr('zh', 'en') == 'en';
    final spec = buildPackageAaSplitSpec(
      pkg: pkg,
      diners: diners,
      sets: sets,
      english: english,
    );
    final savePerDiner = spec.regularPerDinerHkd > spec.perDinerHkd
        ? spec.regularPerDinerHkd - spec.perDinerHkd
        : 0.0;

    return Container(
      key: const ValueKey('package-aa-split-card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFCF7),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE7D6BE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(
              'AA SPLIT · 港式夾錢收數單',
              'AA SPLIT · BILL & PAYME/FPS SLIP',
            ),
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: CgColors.brassGold,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: const ValueKey('package-aa-minus'),
                    tooltip: context.tr('減少夾錢人數', 'Fewer diners'),
                    constraints:
                        const BoxConstraints(minWidth: 40, minHeight: 40),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: spec.diners <= 2
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            onDinersChanged(spec.diners - 1);
                          },
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFF6EFE6),
                      side: const BorderSide(color: Color(0xFFE2D1BA)),
                    ),
                    icon: const Icon(Icons.remove_rounded, size: 18),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      context.tr(
                        '${spec.diners} 位夾',
                        '${spec.diners} diners',
                      ),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: CgColors.editorialInk,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('package-aa-plus'),
                    tooltip: context.tr('增加夾錢人數', 'More diners'),
                    constraints:
                        const BoxConstraints(minWidth: 40, minHeight: 40),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: spec.diners >= 12
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            onDinersChanged(spec.diners + 1);
                          },
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFF6EFE6),
                      side: const BorderSide(color: Color(0xFFE2D1BA)),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in const [1, 2, 3])
                    Material(
                      color: spec.sets == s ? CgColors.primary : Colors.white,
                      shape: StadiumBorder(
                        side: BorderSide(
                          color: spec.sets == s
                              ? CgColors.primary
                              : const Color(0xFFE2D1BA),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: ValueKey('package-aa-sets-$s'),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onSetsChanged(s);
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 36),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 7),
                          alignment: Alignment.center,
                          child: Text(
                            context.tr('$s 份', '$s ${s == 1 ? 'set' : 'sets'}'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: spec.sets == s
                                  ? Colors.white
                                  : CgColors.editorialInk,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF4F0),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFF0CFC8)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      context.tr('每位夾', 'Each pays'),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: CgColors.textSecondary,
                      ),
                    ),
                    Text(
                      formatHkd(spec.perDinerHkd),
                      key: const ValueKey('package-aa-per-diner'),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: CgColors.primary,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      context.tr(
                        '共 ${formatHkd(spec.totalBillHkd)}',
                        'Total ${formatHkd(spec.totalBillHkd)}',
                      ),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: CgColors.editorialInk,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (savePerDiner >= 1)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0xFFF0CFC8)),
                        ),
                        child: Text(
                          context.tr(
                            '每人省 ${formatHkd(savePerDiner)}',
                            'Save ${formatHkd(savePerDiner)}/pp',
                          ),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: CgColors.primary,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  spec.feeBasisNote,
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: Color(0xFF6B5349),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('package-aa-copy-btn'),
                onPressed: onCopySlip,
                style: OutlinedButton.styleFrom(
                  foregroundColor: CgColors.editorialInk,
                  side: const BorderSide(color: Color(0xFFDCC7AA)),
                  backgroundColor: Colors.white,
                  minimumSize: const Size(0, 42),
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: Text(
                  context.tr('複製收數單', 'Copy AA slip'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('package-aa-whatsapp-btn'),
                onPressed: onWhatsAppSplit,
                style: FilledButton.styleFrom(
                  backgroundColor: CgColors.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 42),
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Icons.send_rounded, size: 16),
                label: Text(
                  context.tr('WhatsApp 夾錢', 'WhatsApp split'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PackageDetailScreenState extends State<PackageDetailScreen> {
  Package? _pkg;
  bool _loading = true;
  bool _error = false;
  bool _checkingShare = false;
  int _page = 0;
  int? _aaDiners;
  int _aaSets = 1;
  Uri? _cachedAaShareLink;
  int? _cachedAaPkgId;
  bool _publicUnavailable = false;
  bool get _shared => widget.publicSlug != null || widget.isSharedLink;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final slug = widget.publicSlug;
      late final Map<String, dynamic> data;
      if (widget.isSharedLink) {
        final id = widget.packageId!;
        final path = publicTrial
            ? '/trial/public-package-items/$id'
            : '/public-packages/$id';
        final key = widget.shareKey;
        final response = await widget.api.get(
          path,
          query: key == null ? null : {'key': key},
        );
        final projected = response['package'];
        if (projected is! Map<String, dynamic>) {
          throw const FormatException('Invalid shared package');
        }
        data = projected;
      } else if (slug == null) {
        data = await widget.api.packageDetails(widget.packageId!);
      } else {
        if (slug.isEmpty) throw ApiException(404, 'Invalid package link');
        final response = await widget.api.publicTrialPackage(slug);
        final projected = response['package'];
        if (response['slug'] != slug ||
            projected is! Map<String, dynamic> ||
            !const {'active', 'sold_out', 'expired'}
                .contains(projected['status']) ||
            projected['name'] is! String ||
            projected['shop_name'] is! String ||
            projected['package_price'] is! num ||
            projected['original_price'] is! num ||
            projected['person_count'] is! int ||
            projected['branches'] is! List ||
            projected['usage_rules'] is! Map ||
            !const {'non_refundable', 'anytime', 'expiry_only'}
                .contains(projected['refund_policy'])) {
          throw const FormatException('Invalid shared package');
        }
        data = projected;
      }
      if (!mounted) return;
      final pkg = Package.fromJson(data);
      if (!_shared && (pkg.id != widget.packageId || pkg.id <= 0)) {
        throw const FormatException('invalid package');
      }
      setState(() {
        _pkg = pkg;
        if (_cachedAaPkgId != pkg.id) {
          _cachedAaPkgId = pkg.id;
          _aaDiners = (pkg.personCount >= 2 ? pkg.personCount : 2).clamp(2, 12);
          _aaSets = 1;
          _cachedAaShareLink = null;
        }
        _loading = false;
        _error = false;
        _publicUnavailable = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
          _publicUnavailable =
              _shared && error is ApiException && error.status == 404;
        });
      }
    }
  }

  Future<void> _buy() async {
    final pkg = _pkg;
    if (_shared || pkg == null || pkg.stockLeft <= 0 || pkg.isOffShelf) return;
    final ok = await requirePackageLogin(context, widget.api);
    if (!ok || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PackageCheckoutScreen(api: widget.api, package: pkg)));
    if (mounted) _load();
  }

  void _openReviews() {
    final p = _pkg;
    if (p == null) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ShopReviewsScreen(
              api: widget.api,
              shop:
                  Shop.fromJson({'shop_id': p.shopId, 'shop_name': p.shopName}),
            )));
  }

  void _openStore(Package p) {
    if (_shared || p.shopId <= 0) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ShopDetailScreen(
        api: widget.api,
        shop: Shop.fromJson({
          'shop_id': p.shopId,
          'shop_name': p.shopName,
          'address': p.shopAddress,
          'phone': p.shopPhone,
          'area_name': p.shopArea,
          'category_name': p.shopCategory,
          'image': p.shopImage,
        }),
        onOpenCoupon: (c) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => CouponDetailScreen(
              api: widget.api,
              coupon: c,
              loadPublicDetails: true,
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> _copyPublicLink() async {
    final slug = widget.publicSlug;
    final link =
        slug == null ? null : publicTrialPackageShareUri(Uri.base, slug);
    if (!kIsWeb || link == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: link.toString()));
      if (!mounted) return;
      showCgToast(context, context.tr('已複製套餐連結', 'Package link copied'));
    } catch (_) {
      if (!mounted) return;
      showCgToast(context, context.tr('未能複製連結', 'Could not copy the link'));
    }
  }

  void _packageShareUnavailable() => showCgToast(
        context,
        publicTrial
            ? context.tr(
                '只有試用目錄內的公開套餐可分享。',
                'Only public packages in the trial catalog can be shared.',
              )
            : context.tr(
                '此套餐暫不能分享。',
                'This package is unavailable for sharing.',
              ),
      );

  Future<void> _sharePackage() async {
    final p = _pkg;
    if (p == null || _checkingShare || p.id <= 0) return;
    setState(() => _checkingShare = true);
    try {
      final path = publicTrial
          ? '/trial/public-package-items/${p.id}'
          : '/public-packages/${p.id}';
      final result = await widget.api.get(
        path,
        query: widget.shareKey == null ? null : {'key': widget.shareKey!},
      );
      final rawPkg = result['package'];
      if (rawPkg is! Map<String, dynamic>) {
        if (mounted) _packageShareUnavailable();
        return;
      }
      final published = Package.fromJson(rawPkg);
      if (publicTrial &&
          (published.name != p.name ||
              published.shopName != p.shopName ||
              published.packagePrice != p.packagePrice ||
              published.originalPrice != p.originalPrice ||
              published.personCount != p.personCount)) {
        if (mounted) _packageShareUnavailable();
        return;
      }
      final key = result['share_key'] as String?;
      final link = customerShareUri(
        'package',
        publicTrial && key != null ? '${p.id}-$key' : '${p.id}',
      );
      if (link == null) throw const FormatException('Invalid share address');
      if (!mounted) return;
      final english = context.tr('zh', 'en') == 'en';
      await showCustomerShare(
        context,
        title: context.tr('分享套餐', 'Share package'),
        uri: link,
        badgeLabel: context.tr('${p.personCount} 人套餐', 'For ${p.personCount}'),
        sharePitch: formatPackageSharePitch(p, english: english),
        message: publicTrial
            ? context.tr(
                '朋友會看到試用目錄中的套餐詳情。',
                'Friends will see this package in the trial catalog.',
              )
            : context.tr(
                '朋友可開啟連結查看套餐詳情及分店。',
                'Friends can open this link to view package details and branches.',
              ),
      );
    } on ApiException catch (error) {
      if (mounted) {
        if (error.status == 404) {
          _packageShareUnavailable();
        } else {
          showCgToast(
            context,
            context.tr('暫時未能分享，請重試。', 'Could not share right now. Try again.'),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        showCgToast(
          context,
          context.tr('暫時未能分享，請重試。', 'Could not share right now. Try again.'),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingShare = false);
    }
  }

  Future<Uri?> _resolveAaShareUri(Package p) async {
    final slug = widget.publicSlug;
    if (slug != null && kIsWeb) {
      return publicTrialPackageShareUri(Uri.base, slug);
    }
    if (widget.isSharedLink && p.id > 0) {
      return customerShareUri(
        'package',
        widget.shareKey != null ? '${p.id}-${widget.shareKey}' : '${p.id}',
      );
    }
    if (_cachedAaShareLink != null) return _cachedAaShareLink;
    if (p.id <= 0 || customerShareUri('package', '${p.id}') == null) {
      return null;
    }
    try {
      final path = publicTrial
          ? '/trial/public-package-items/${p.id}'
          : '/public-packages/${p.id}';
      final result = await widget.api
          .get(
            path,
            query: widget.shareKey == null ? null : {'key': widget.shareKey!},
          )
          .timeout(const Duration(seconds: 3));
      final rawPkg = result['package'];
      if (rawPkg is! Map<String, dynamic>) return null;
      final key = result['share_key'] as String?;
      final link = customerShareUri(
        'package',
        publicTrial && key != null ? '${p.id}-$key' : '${p.id}',
      );
      if (link != null) _cachedAaShareLink = link;
      return link;
    } catch (_) {
      return null;
    }
  }

  Future<void> _copyAaSlip(Package p) async {
    final english = context.tr('zh', 'en') == 'en';
    final diners =
        (_aaDiners ?? (p.personCount >= 2 ? p.personCount : 2)).clamp(2, 12);
    final sets = _aaSets;
    final copiedMsg = context.tr(
      '已複製 PayMe / FPS 夾錢收數單',
      'AA split slip copied for PayMe / FPS',
    );
    final shareLink = await _resolveAaShareUri(p);
    final spec = buildPackageAaSplitSpec(
      pkg: p,
      diners: diners,
      sets: sets,
      shareLink: shareLink,
      english: english,
    );
    try {
      await Clipboard.setData(ClipboardData(text: spec.collectMessage));
      HapticFeedback.selectionClick();
      if (mounted) showCgToast(context, copiedMsg);
    } catch (_) {
      if (mounted) {
        showCgToast(
          context,
          context.tr('未能複製收數單，請重試', 'Could not copy AA split slip'),
        );
      }
    }
  }

  Future<void> _shareAaWhatsApp(Package p) async {
    final english = context.tr('zh', 'en') == 'en';
    final diners =
        (_aaDiners ?? (p.personCount >= 2 ? p.personCount : 2)).clamp(2, 12);
    final sets = _aaSets;
    final fallbackMsg = context.tr(
      '已複製夾錢收數單，可直接貼到 WhatsApp 群組',
      'AA split slip copied — paste in WhatsApp',
    );
    final shareLink = await _resolveAaShareUri(p);
    final spec = buildPackageAaSplitSpec(
      pkg: p,
      diners: diners,
      sets: sets,
      shareLink: shareLink,
      english: english,
    );
    final waUri = Uri.parse(
      'https://wa.me/?text=${Uri.encodeComponent(spec.collectMessage)}',
    );
    final opened = await launchUrl(
      waUri,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: spec.collectMessage));
      HapticFeedback.selectionClick();
      if (mounted) showCgToast(context, fallbackMsg);
    }
  }

  PreferredSizeWidget _detailAppBar(String title, {List<Widget>? actions}) =>
      AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFD93440), Color(0xFFB3222D)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: actions,
      );

  List<Widget> _buildGroupedMenuLines(BuildContext context, Package p) {
    final lines = p.itemLines;
    final hasCategories =
        lines.any((l) => '${l['category'] ?? ''}'.trim().isNotEmpty);
    Widget buildLineRow(Map<String, dynamic> line) {
      final name = '${line['name'] ?? ''}'.trim();
      final qty = (line['qty'] as num?)?.toInt() ??
          (line['quantity'] as num?)?.toInt() ??
          1;
      final unit = (line['unit_price'] as num?)?.toDouble() ??
          (line['price'] as num?)?.toDouble();
      final lineTotal = unit != null ? unit * qty : null;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.only(top: 7, right: 9),
              decoration: const BoxDecoration(
                color: CgColors.primary,
                shape: BoxShape.circle,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                      height: 1.35,
                    ),
                  ),
                  if (unit != null && qty > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        context.tr('單價 ${formatHkd(unit)} / 份',
                            'Unit ${formatHkd(unit)}'),
                        style: const TextStyle(
                          fontSize: 11,
                          color: CgColors.textSecondary,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFFAF5F4),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                context.tr('$qty 份', 'x$qty'),
                style: const TextStyle(
                  color: CgColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (lineTotal != null) ...[
              const SizedBox(width: 10),
              SizedBox(
                width: 86,
                child: Text(
                  formatHkd(lineTotal),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    if (!hasCategories) {
      return [for (final l in lines) buildLineRow(l)];
    }
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final l in lines) {
      final cat = '${l['category'] ?? ''}'.trim();
      final key = cat.isEmpty ? context.tr('精選項目', 'Included items') : cat;
      grouped.putIfAbsent(key, () => []).add(l);
    }
    final out = <Widget>[];
    var firstGroup = true;
    for (final entry in grouped.entries) {
      if (!firstGroup) out.add(const SizedBox(height: 8));
      firstGroup = false;
      out.add(
        Container(
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF5F3),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 3,
                height: 12,
                margin: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(
                  color: CgColors.primary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Text(
                entry.key,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: CgColors.primary,
                ),
              ),
            ],
          ),
        ),
      );
      for (final row in entry.value) {
        out.add(buildLineRow(row));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final p = _pkg;
    String sharedText(String zh, String en) =>
        _shared ? context.tr(zh, en) : zh;
    if (_loading) {
      return Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _detailAppBar('套餐詳情'),
        body: const _LoadingList(),
      );
    }
    if (_publicUnavailable) {
      return Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _detailAppBar(context.tr('套餐詳情', 'Package details')),
        body: Center(
          child:
              Text(context.tr('此套餐連結已失效', 'This package link is unavailable')),
        ),
      );
    }
    if (_error || p == null) {
      return Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _detailAppBar('套餐詳情'),
        body: _ErrorView(onRetry: _load),
      );
    }
    if (p.isOffShelf) {
      return Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _detailAppBar('套餐詳情'),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.remove_circle_outline,
                    size: 64, color: CgColors.textSecondary),
                const SizedBox(height: 16),
                const Text('該套餐已下架',
                    style:
                        TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text(p.name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: CgColors.textSecondary)),
                const SizedBox(height: 24),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      minimumSize: const Size(160, 48),
                      shape: const StadiumBorder()),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('返回'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final images = p.carouselImages;
    final branches = p.branches.map(OfferBranch.fromJson);
    final soldOut = _shared ? p.status == 'sold_out' : p.stockLeft <= 0;
    final ended = _shared && p.status == 'expired';
    final refundRule = _shared && p.isNonRefundable
        ? context.tr('該套餐售出後不可退', 'Non-refundable')
        : _displayRefundRule(context, p);
    final perPerson = p.personCount > 0 && p.packagePrice > 0
        ? p.payablePerPerson.toStringAsFixed(2)
        : null;

    Widget factBadge(IconData icon, String text, {bool positive = false}) =>
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: positive
                ? const Color(0xFFE6F5EC)
                : const Color(0xFFFAF6F5),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: positive
                  ? const Color(0xFFC2E5CF)
                  : const Color(0xFFEDE2DF),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 14,
                  color: positive
                      ? const Color(0xFF176836)
                      : CgColors.textSecondary),
              const SizedBox(width: 4),
              Text(
                text,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: positive
                      ? const Color(0xFF176836)
                      : CgColors.textPrimary,
                ),
              ),
            ],
          ),
        );

    final hoursSummary = p.shopBusinessHours.entries
        .take(2)
        .map((e) => '${e.key}：${e.value}')
        .join(' ｜ ');

    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: _detailAppBar(
        _shared ? context.tr('套餐詳情', 'Package details') : '套餐詳情',
        actions: [
          if (!_shared && p.id > 0)
            IconButton(
              key: const ValueKey('package-ask-qbot-btn'),
              tooltip: context.tr('問 Q仔同類比價', 'Compare similar deals with Q仔'),
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
              onPressed: () {
                final people = p.personCount > 0 ? p.personCount : 2;
                final ceiling = p.packagePrice > 0
                    ? (p.packagePrice * 1.15).ceil()
                    : 300;
                Navigator.of(context).pushNamed(
                  '/qbot',
                  arguments: {
                    'prompt': context.tr(
                      '比較$people人套餐，總預算HK\$$ceiling',
                      'Compare packages for $people, total budget HK\$$ceiling',
                    ),
                    'local': true,
                    'contextLabel': p.shopName.isNotEmpty
                        ? '${p.shopName} · ${p.name}'
                        : p.name,
                  },
                );
              },
            ),
          if (widget.publicSlug != null && kIsWeb)
            IconButton(
              onPressed: _copyPublicLink,
              icon: const Icon(Icons.link),
              tooltip: context.tr('複製套餐連結', 'Copy package link'),
            ),
          if (widget.publicSlug == null &&
              p.id > 0 &&
              customerShareUri('package', '${p.id}') != null)
            IconButton(
              key: const ValueKey('package-share-btn'),
              onPressed: _checkingShare ? null : _sharePackage,
              icon: const Icon(Icons.share_outlined),
              tooltip: context.tr('分享套餐', 'Share package'),
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_shared || images.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: SizedBox(
                      height: 236,
                      child: images.isEmpty
                          ? const CatalogPhoto(url: '')
                          : Stack(
                              children: [
                                PageView.builder(
                                  itemCount: images.length,
                                  onPageChanged: (i) =>
                                      setState(() => _page = i),
                                  itemBuilder: (_, i) => GestureDetector(
                                    onTap: () => showReviewPhotoLightbox(
                                      context,
                                      images,
                                      initialIndex: i,
                                      apiBaseUrl: widget.api.baseUrl,
                                      caption: '${p.shopName} · ${p.name}',
                                    ),
                                    child: CatalogPhoto(url: images[i]),
                                  ),
                                ),
                                Positioned(
                                  left: 12,
                                  top: 12,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.black.withValues(alpha: 0.62),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.restaurant_rounded,
                                            size: 13,
                                            color: Color(0xFFFFE082)),
                                        const SizedBox(width: 4),
                                        Text(
                                          sharedText(
                                            '團購精選 · ${p.personCount}人餐',
                                            'Group deal · Serves ${p.personCount}',
                                          ),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: 12,
                                  bottom: 12,
                                  child: GestureDetector(
                                    onTap: () => showReviewPhotoLightbox(
                                      context,
                                      images,
                                      initialIndex: _page,
                                      apiBaseUrl: widget.api.baseUrl,
                                      caption: '${p.shopName} · ${p.name}',
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Colors.black
                                            .withValues(alpha: 0.64),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                              Icons.photo_library_outlined,
                                              size: 12.5,
                                              color: Colors.white),
                                          const SizedBox(width: 4),
                                          Text(
                                            '${_page + 1} / ${images.length}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              fontFeatures: [
                                                FontFeature.tabularFigures()
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (images.length > 1)
                                  Positioned(
                                    bottom: 14,
                                    left: 0,
                                    right: 0,
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: List.generate(
                                        images.length,
                                        (i) => AnimatedContainer(
                                          duration:
                                              MediaQuery.disableAnimationsOf(
                                                      context)
                                                  ? Duration.zero
                                                  : const Duration(
                                                      milliseconds: 180),
                                          width: i == _page ? 18 : 7,
                                          height: 7,
                                          margin: const EdgeInsets.symmetric(
                                              horizontal: 3),
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            color: i == _page
                                                ? Colors.white
                                                : Colors.white
                                                    .withValues(alpha: 0.55),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ),
                const SizedBox(height: 14),
                // 第 1 卡：主價、人均價值錨點與服務保障卡
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFEDE2DF)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.name,
                          style: const TextStyle(
                              fontSize: 21, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 5),
                      Text(
                          _shared
                              ? context.tr('${p.shopName} · ${p.personCount} 人用',
                                  '${p.shopName} · Serves ${p.personCount}')
                              : '${p.shopName} · ${p.personCount} 人用',
                          style: const TextStyle(
                              color: CgColors.textSecondary, fontSize: 13)),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFFF4F2), Color(0xFFFFFCF8)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFF2D6D1)),
                        ),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(formatHkd(p.packagePrice),
                                style: const TextStyle(
                                    color: CgColors.primary,
                                    fontSize: 28,
                                    fontWeight: FontWeight.w900,
                                    fontFeatures: [
                                      FontFeature.tabularFigures()
                                    ])),
                            if (perPerson != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                      color: const Color(0xFFF0C9C4)),
                                ),
                                child: Text(
                                  context.tr('折合人均 HK\$$perPerson / 位',
                                      'HK\$$perPerson / person'),
                                  style: const TextStyle(
                                    color: CgColors.primary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    fontFeatures: [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                              ),
                            if (!_shared &&
                                cashbackEnabled &&
                                p.cashbackEligible)
                              const EligibleCashbackBadge(),
                            if (p.originalPrice > p.packagePrice)
                              Text(formatHkd(p.originalPrice),
                                  style: const TextStyle(
                                      decoration: TextDecoration.lineThrough,
                                      color: CgColors.textSecondary)),
                            if (p.saveAmount > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFECEA),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  p.savePercent >= 1
                                      ? '省 ${formatHkd(p.saveAmount)} (${p.savePercent.toStringAsFixed(0)}%)'
                                      : '省 ${formatHkd(p.saveAmount)}',
                                  style: const TextStyle(
                                    color: CgColors.primary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          factBadge(
                            p.needBooking
                                ? Icons.event_available_outlined
                                : Icons.flash_on_rounded,
                            p.needBooking
                                ? sharedText('需提前預約', 'Advance booking required')
                                : p.decision.walkIn ? sharedText('免預約即用', 'Walk-in ready') : sharedText('預約待確認', 'Check booking'),
                            positive: p.decision.walkIn,
                          ),
                          factBadge(
                            p.isNonRefundable
                                ? Icons.info_outline
                                : Icons.verified_user_outlined,
                            p.isNonRefundable
                                ? sharedText('售出不可退', 'Non-refundable')
                                : sharedText('隨時可退', 'Refundable'),
                            positive: !p.isNonRefundable,
                          ),
                          factBadge(
                            Icons.qr_code_scanner_rounded,
                            sharedText('到店亮碼核銷', 'QR redeem'),
                          ),
                          if (!_shared && couponGiftAvailable)
                            factBadge(
                              Icons.card_giftcard_rounded,
                              sharedText('可轉贈好友', 'Giftable'),
                              positive: true,
                            ),
                          if (!_shared)
                            factBadge(Icons.local_fire_department_outlined,
                                '已售 ${p.soldCount}'),
                        ],
                      ),
                      if (!_shared && couponGiftAvailable) ...[
                        const SizedBox(height: 8),
                        Container(
                          key: const ValueKey('package-detail-gift-hint'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF8EC),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: const Color(0xFFF0D7A7)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.card_giftcard_rounded,
                                  size: 16, color: Color(0xFF9E5800)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  context.tr(
                                    '支持好友轉贈：購買單份或多份後，可於「我的訂單 / Q Wallet」逐份生成禮遇連結送畀朋友。',
                                    'Giftable pass: Buy 1 or more sets and send individual gift links to friends from Orders or Q Wallet.',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    height: 1.35,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF7D4600),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (!_shared && cashbackEnabled && p.cashbackEligible) ...[
                        const SizedBox(height: 8),
                        DineInCashbackTerms(api: widget.api),
                      ],
                      const SizedBox(height: 10),
                      // 退款规则：固定放价格区下方一行字，来自接口字段，不可退不允许隐藏。
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: p.isNonRefundable
                              ? const Color(0xFFFDECEA)
                              : const Color(0xFFFFF8E6),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: p.isNonRefundable
                                ? const Color(0xFFF5C6C2)
                                : const Color(0xFFF3E2B3),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              p.isNonRefundable
                                  ? Icons.report_gmailerrorred_rounded
                                  : Icons.gpp_good_outlined,
                              size: 17,
                              color: p.isNonRefundable
                                  ? CgColors.primary
                                  : const Color(0xFF8A5A00),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                _shared
                                    ? context.tr(
                                        '退款規則：$refundRule',
                                        'Refunds: $refundRule',
                                      )
                                    : '退款規則：$refundRule',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                // 第 2 卡：商戶門店與港鐵指引卡（大眾點評商戶橫條）
                if (!_shared && p.shopId > 0) ...[
                  const SizedBox(height: 12),
                  Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _openStore(p),
                      child: Container(
                        padding: const EdgeInsets.all(15),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFFEDE2DF)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(11),
                                  child: SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: p.shopImage.isNotEmpty
                                        ? CatalogPhoto(url: p.shopImage)
                                        : const ColoredBox(
                                            color: Color(0xFFFFF1EF),
                                            child: Icon(
                                                Icons.storefront_rounded,
                                                color: CgColors.primary),
                                          ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              p.shopName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                          if (p.rating?.overall != null &&
                                              (p.rating?.reviewCount ?? 0) >
                                                  0) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFFF8E1),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(Icons.star_rounded,
                                                      size: 13,
                                                      color: CgColors.amber),
                                                  const SizedBox(width: 2),
                                                  Text(
                                                    p.rating!.overall!
                                                        .toStringAsFixed(1),
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      if (p.shopArea.isNotEmpty ||
                                          p.shopCategory.isNotEmpty ||
                                          p.shopAddress.isNotEmpty)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 3),
                                          child: Text(
                                            [
                                              if (p.shopArea.isNotEmpty)
                                                p.shopArea,
                                              if (p.shopCategory.isNotEmpty)
                                                p.shopCategory,
                                              if (p.shopAddress.isNotEmpty)
                                                p.shopAddress,
                                            ].join(' · '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: CgColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 11, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFF3F1),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        context.tr('進店逛逛', 'Visit store'),
                                        style: const TextStyle(
                                          color: CgColors.primary,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const Icon(Icons.chevron_right_rounded,
                                          size: 15, color: CgColors.primary),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (hoursSummary.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  const Icon(Icons.access_time_rounded,
                                      size: 14, color: CgColors.textSecondary),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      hoursSummary,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: CgColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (p.shopAnnouncement.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 7),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFFAF0),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                      color: const Color(0xFFF3E2B8)),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.only(top: 1.5),
                                      child: Icon(Icons.campaign_outlined,
                                          size: 15, color: Color(0xFF9A5B00)),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        p.shopAnnouncement,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF6E4300),
                                          height: 1.35,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                // 第 3 卡：港式小票式菜單明細卡（真齒孔實體票根 + 立省蓋章）
                ClipPath(
                  key: const ValueKey('package-editorial-receipt'),
                  clipper: const CgTicketClipper(
                    borderRadius: 18,
                    notchRadius: 9,
                    verticalSplitFraction: 0.72,
                  ),
                  child: CustomPaint(
                    foregroundPainter: const CgTicketBorderPainter(
                      borderColor: Color(0xFFE7DDD2),
                      perforationColor: Color(0xFFD5B7AC),
                      borderRadius: 18,
                      notchRadius: 9,
                      verticalSplitFraction: 0.72,
                    ),
                    child: Material(
                      color: Colors.white,
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              sharedText('ITEMIZED MENU · 堂食明細',
                                  'ITEMIZED MENU'),
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.0,
                                color: CgColors.brassGold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const Icon(Icons.restaurant_menu_rounded,
                                    size: 18, color: CgColors.primary),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    sharedText(
                                        '套餐內容', 'Included in the package'),
                                    style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFAF6F5),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    sharedText(
                                      '共 ${p.itemLines.isNotEmpty ? p.itemLines.length : p.items.length} 項',
                                      '${p.itemLines.isNotEmpty ? p.itemLines.length : p.items.length} items',
                                    ),
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: CgColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (p.itemLines.isNotEmpty)
                              ..._buildGroupedMenuLines(context, p)
                            else
                              ...p.items.map((i) => Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text('· $i'),
                                  )),
                            const SizedBox(height: 18),
                            if (p.originalPrice > p.packagePrice) ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      sharedText('門市總價值', 'Regular total'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: CgColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    formatHkd(p.originalPrice),
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      decoration: TextDecoration.lineThrough,
                                      color: CgColors.textSecondary,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      sharedText('團購優惠立減', 'Bundle discount'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: CgColors.primary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '-${formatHkd(p.originalPrice - p.packagePrice)}',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: CgColors.primary,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                            ],
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(sharedText('合計', 'Total'),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800)),
                                    if (p.originalPrice > p.packagePrice)
                                      Transform.rotate(
                                        angle: -0.05,
                                        child: Container(
                                          key: const ValueKey(
                                              'package-receipt-seal'),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFFF4F2),
                                            borderRadius:
                                                BorderRadius.circular(5),
                                            border: Border.all(
                                              color: CgColors.primary
                                                  .withValues(alpha: 0.72),
                                              width: 1.2,
                                            ),
                                          ),
                                          child: Text(
                                            sharedText(
                                              '立省 ${formatHkd(p.originalPrice - p.packagePrice)}',
                                              'SAVE ${formatHkd(p.originalPrice - p.packagePrice)}',
                                            ),
                                            style: const TextStyle(
                                              color: CgColors.primary,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w900,
                                              fontFeatures: [
                                                FontFeature.tabularFigures()
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                Text(formatHkd(p.packagePrice),
                                    style: const TextStyle(
                                        color: CgColors.primary,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w900,
                                        fontFeatures: [
                                          FontFeature.tabularFigures()
                                        ])),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (p.packagePrice > 0) ...[
                  const SizedBox(height: 12),
                  _PackageAaSplitCard(
                    pkg: p,
                    diners: (_aaDiners ??
                            (p.personCount >= 2 ? p.personCount : 2))
                        .clamp(2, 12),
                    sets: _aaSets,
                    onDinersChanged: (next) =>
                        setState(() => _aaDiners = next.clamp(2, 12)),
                    onSetsChanged: (next) => setState(() {
                      final prevSets = _aaSets;
                      final currentDiners = (_aaDiners ??
                              (p.personCount >= 2 ? p.personCount : 2))
                          .clamp(2, 12);
                      _aaSets = next.clamp(1, 4);
                      if (currentDiners == prevSets * p.personCount) {
                        _aaDiners = (_aaSets *
                                (p.personCount >= 1 ? p.personCount : 2))
                            .clamp(2, 12);
                      }
                    }),
                    onCopySlip: () => _copyAaSlip(p),
                    onWhatsAppSplit: () => _shareAaWhatsApp(p),
                  ),
                ],
                const SizedBox(height: 12),
                // 第 4 卡：適用分店與結構化購買須知表
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFEDE2DF)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.place_outlined,
                              size: 18, color: CgColors.primary),
                          const SizedBox(width: 6),
                          Text(sharedText('適用分店', 'Valid branches'),
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w800)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (branches.isEmpty)
                        Text(sharedText('請向商戶確認適用分店。',
                            'Check eligible branches with the merchant.'))
                      else
                        for (final branch in branches)
                          if (_shared)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(branch.name),
                              subtitle: branch.address.isEmpty
                                  ? null
                                  : Text(branch.address),
                            )
                          else
                            OfferBranchTile(
                              api: widget.api,
                              branch: branch,
                              onOpenCoupon: (coupon) =>
                                  Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => CouponDetailScreen(
                                    api: widget.api,
                                    coupon: coupon,
                                    loadPublicDetails: true,
                                  ),
                                ),
                              ),
                            ),
                      const Divider(height: 24, color: Color(0xFFF1E8E6)),
                      Row(
                        children: [
                          const Icon(Icons.fact_check_outlined,
                              size: 18, color: CgColors.primary),
                          const SizedBox(width: 6),
                          Text(sharedText('使用規則', 'Usage terms'),
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w800)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _RuleRow(
                        icon: Icons.date_range_outlined,
                        label: sharedText('有效期', 'Valid dates'),
                        value: p.validTo == null
                            ? ''
                            : p.validFrom == null
                                ? '至 ${formatDateYmd(p.validTo)}'
                                : '${formatDateYmd(p.validFrom)} 至 ${formatDateYmd(p.validTo)}',
                      ),
                      if (p.timeSlots.isNotEmpty)
                        _RuleRow(
                          icon: Icons.schedule_outlined,
                          label: sharedText('可用時段', 'Use times'),
                          value: p.timeSlots.join('、'),
                        ),
                      if (p.bookingNotice.isNotEmpty)
                        _RuleRow(
                          icon: Icons.phone_in_talk_outlined,
                          label: sharedText('預約提示', 'Booking'),
                          value: p.bookingNotice,
                        )
                      else if (!_shared && p.decision.walkIn)
                        const _RuleRow(
                          icon: Icons.flash_on_outlined,
                          label: '是否需預約',
                          value: '無需預約',
                        )
                      else if (p.needBooking)
                        _RuleRow(
                          icon: Icons.event_available_outlined,
                          label: sharedText('預約提示', 'Booking'),
                          value: sharedText('需提前向商戶預約留座', 'Advance booking required'),
                        ),
                      if (p.diningDuration.isNotEmpty)
                        _RuleRow(
                          icon: Icons.timelapse_outlined,
                          label: sharedText('用餐說明', 'Duration'),
                          value: p.diningDuration,
                        ),
                      if (p.usageRules['weekday_only'] == true)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(sharedText('只限平日', 'Weekdays only')),
                        ),
                      if (p.usageRules['holiday'] == false)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(sharedText(
                              '公眾假期不適用', 'Excludes public holidays')),
                        ),
                      if (p.usageRules['min_spend'] case final num minimum
                          when minimum > 0)
                        _RuleRow(
                          icon: Icons.payments_outlined,
                          label: sharedText('最低消費', 'Minimum spend'),
                          value: formatHkd(minimum.toDouble()),
                        ),
                      if (p.includes.isNotEmpty)
                        _RuleRow(
                          icon: Icons.check_circle_outline_rounded,
                          label: sharedText('已包括', 'Included'),
                          value: p.includes.join('、'),
                        ),
                      if (p.excludes.isNotEmpty)
                        _RuleRow(
                          icon: Icons.info_outline_rounded,
                          label: sharedText('另收費', 'Not included'),
                          value: p.excludes.join('、'),
                        ),
                      if (p.perTableLimit.isNotEmpty)
                        _RuleRow(
                          icon: Icons.table_restaurant_outlined,
                          label: sharedText('每枱規則', 'Per table'),
                          value: p.perTableLimit,
                        ),
                      if (p.perUserLimit != null)
                        _RuleRow(
                          icon: Icons.person_outline_rounded,
                          label: '每人限購',
                          value: '每人限購 ${p.perUserLimit} 份',
                        ),
                      if (p.stackable != null)
                        _RuleRow(
                          icon: Icons.layers_outlined,
                          label: '是否可疊加',
                          value: p.stackable! ? '可與其他優惠疊加' : '不可與其他優惠疊加',
                        ),
                      if (!_shared) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFAF6F5),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.qr_code_2_rounded,
                                  size: 18, color: CgColors.primary),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '到店出示 QR 碼核銷，整張一次核銷，不可拆分',
                                  style: TextStyle(
                                    color: CgColors.textSecondary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                // 第 5 卡：大眾點評多維評分看板與帶圖精選食評
                if (!_shared) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: const Color(0xFFEDE2DF)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        InkWell(
                          onTap: _openReviews,
                          borderRadius: BorderRadius.circular(10),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              children: [
                                const Icon(Icons.star_rounded,
                                    color: CgColors.amber, size: 20),
                                const SizedBox(width: 6),
                                const Expanded(
                                  child: Text(
                                    '評價',
                                    style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800),
                                  ),
                                ),
                                Text(
                                  p.rating == null ||
                                          p.rating!.reviewCount == 0
                                      ? context.tr('查看評價', 'View reviews')
                                      : context.tr(
                                          '全部 ${p.rating!.reviewCount} 條 >',
                                          'All ${p.rating!.reviewCount} >',
                                        ),
                                  style: const TextStyle(
                                    color: CgColors.primary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (p.rating == null || p.rating!.overall == null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              context.tr('暫無評分', 'No ratings yet'),
                              style: const TextStyle(
                                  color: CgColors.textSecondary),
                            ),
                          )
                        else ...[
                          DianpingRatingSummaryStrip(
                            overall: p.rating!.overall!,
                            reviewCount: p.rating!.reviewCount,
                            taste: p.rating!.taste,
                            ambience: p.rating!.ambience,
                            service: p.rating!.service,
                            distribution: p.rating!.ratingDistribution,
                            popularTags: p.rating!.popularTags,
                            onTapAll: _openReviews,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '總分 ${p.rating!.overall?.toStringAsFixed(1) ?? '-'} · '
                            '口味 ${p.rating!.taste?.toStringAsFixed(1) ?? '-'} · '
                            '環境 ${p.rating!.ambience?.toStringAsFixed(1) ?? '-'} · '
                            '服務 ${p.rating!.service?.toStringAsFixed(1) ?? '-'} '
                            '（${p.rating!.reviewCount} 條）',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: CgColors.textSecondary,
                            ),
                          ),
                        ],
                        if (p.reviews.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          for (final r in p.reviews.take(3))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: DianpingReviewPreviewCard(
                                review: r,
                                apiBaseUrl: widget.api.baseUrl,
                                onTapCard: _openReviews,
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: _shared
          ? SafeArea(
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFEDE2DF))),
                ),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Text(
                  soldOut
                      ? context.tr('已售罄', 'Sold out')
                      : ended
                          ? context.tr('優惠已結束', 'Offer ended')
                          : context.tr('此連結只供查看套餐',
                              'This link is for viewing package details'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: CgColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            )
          : SafeArea(
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFEDE2DF))),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x14000000),
                      blurRadius: 12,
                      offset: Offset(0, -4),
                    ),
                  ],
                ),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 6,
                                runSpacing: 2,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    formatHkd(p.packagePrice),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: CgColors.primary,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w900,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                  if (p.saveAmount > 0)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFFF2DF),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                            color: const Color(0xFFEAD29A)),
                                      ),
                                      child: Text(
                                        context.tr(
                                            '立省 ${formatHkd(p.saveAmount)}',
                                            'Save ${formatHkd(p.saveAmount)}'),
                                        style: const TextStyle(
                                          color: Color(0xFF7D4900),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  if (cashbackEnabled && p.cashbackEligible)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFE7F6EE),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        context.tr('賺返現', 'Cashback'),
                                        style: const TextStyle(
                                          color: Color(0xFF116435),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              if (perPerson != null)
                                Text(
                                  context.tr('折合人均 HK\$$perPerson / 位',
                                      'HK\$$perPerson / person'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: CgColors.textSecondary,
                                    fontSize: 11,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: CgColors.primary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              minimumSize: const Size(156, 48),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 30),
                              shape: const StadiumBorder(),
                            ),
                            onPressed: soldOut ? null : _buy,
                            child: Text(
                              soldOut
                                  ? context.tr('已售罄', 'Sold out')
                                  : context.tr('立即搶購', 'Buy now'),
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({required this.label, required this.value, this.icon});

  final String label;
  final String value;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    if (value.isEmpty) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 6),
              child: Icon(icon, size: 15, color: CgColors.primary),
            ),
          ],
          SizedBox(
              width: 84,
              child: Text(label,
                  style: const TextStyle(
                    color: CgColors.textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ))),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// 下单页（UI_SPEC §3.2）：套餐摘要 + 数量步进器、支付方式二选一、
/// 金额明细、购买须知勾选、确认支付（防重复点击）。
class PackageCheckoutScreen extends StatefulWidget {
  const PackageCheckoutScreen(
      {super.key, required this.api, required this.package});

  final ApiClient api;
  final Package package;

  @override
  State<PackageCheckoutScreen> createState() => _PackageCheckoutScreenState();
}

class _PackageCheckoutScreenState extends State<PackageCheckoutScreen> {
  int _qty = 1;
  final Map<String, String> _checkoutRefs = {};
  String _method = 'card';
  bool _agreed = false;
  bool _busy = false;
  bool _optionsLoading = true;
  bool _cardAvailable = false;
  bool _fpsAvailable = false;
  String _paymentMode = 'unavailable';

  @override
  void initState() {
    super.initState();
    _loadPaymentOptions();
  }

  Future<void> _loadPaymentOptions() async {
    if (mounted) setState(() => _optionsLoading = true);
    try {
      final options = await widget.api.get('/payment-options');
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final mode = options['mode'] is String ? options['mode'] as String : 'unavailable';
      final valid = !const bool.fromEnvironment('PUBLIC_TRIAL') || mode == 'demo';
      final fps = valid && options['fps'] == true;
      final card = valid && options['card'] == true;
      final last = prefs.getString('last_payment_method');
      setState(() {
        _fpsAvailable = fps;
        _cardAvailable = card;
        _paymentMode = valid ? mode : 'unavailable';
        _method = last == 'fps' && fps ? 'fps' : 'card';
        _optionsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _optionsLoading = false);
    }
  }

  int get _maxQty => widget.package.maxQuantity;

  /// 展示用合计（套餐价 × 数量）；实际支付金额以服务端订单为准。
  double get _displayTotal => widget.package.packagePrice * _qty;

  Future<void> _confirmPay() async {
    if (_busy || !_agreed || (_method == 'card' ? !_cardAvailable : !_fpsAvailable)) return;
    final pkg = widget.package;
    setState(() => _busy = true);
    try {
      final res = await widget.api.purchasePackage(pkg.id, _method,
          quantity: _qty,
          clientRef: _checkoutRefs.putIfAbsent('$_qty/$_method',
              () => 'app-${DateTime.now().microsecondsSinceEpoch}'));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_payment_method', _method);
      final order = PackageOrder.fromJson(res['order'] as Map<String, dynamic>);
      if (!mounted) return;
      setState(() => _busy = false);
      // 支付页完成后进入结果轮询，不再向服务端传支付结果。
      final done = await showPaymentSheet(context, widget.api, order);
      if (done != true || !mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PaymentResultScreen(
              api: widget.api, initialOrder: order)));
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showCgToast(context, e.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.package;
    final soldOut = _maxQty <= 0;
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFD93440), Color(0xFFB3222D)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title: Text(context.tr('確認訂單', 'Review order'),
            style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // 套餐摘要實體票聯
              ClipPath(
                key: const ValueKey('checkout-summary-ticket'),
                clipper: const CgTicketClipper(
                  borderRadius: 18,
                  notchRadius: 8,
                  verticalSplitFraction: 0.72,
                ),
                child: CustomPaint(
                  foregroundPainter: const CgTicketBorderPainter(
                    borderRadius: 18,
                    notchRadius: 8,
                    verticalSplitFraction: 0.72,
                    borderColor: Color(0xFFE6D5CE),
                    perforationColor: Color(0xFFDDC9C0),
                  ),
                  child: Container(
                    color: Colors.white,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(
                                  width: 76,
                                  height: 76,
                                  child: CatalogPhoto(url: p.image),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(p.name,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 16)),
                                    const SizedBox(height: 4),
                                    Text('${p.shopName} · ${p.personCount} 人用',
                                        style: const TextStyle(
                                            color: CgColors.textSecondary)),
                                    const SizedBox(height: 4),
                                    Text(formatHkd(p.packagePrice),
                                        style: const TextStyle(
                                            color: CgColors.primary,
                                            fontWeight: FontWeight.w800,
                                            fontFeatures: [
                                              FontFeature.tabularFigures()
                                            ])),
                                  ],
                                ),
                              ),
                              // 数量步进器
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon:
                                        const Icon(Icons.remove_circle_outline),
                                    tooltip: '減少數量',
                                    onPressed: _qty > 1
                                        ? () => setState(() => _qty--)
                                        : null,
                                  ),
                                  Text('$_qty',
                                      style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w800,
                                          fontFeatures: [
                                            FontFeature.tabularFigures()
                                          ])),
                                  IconButton(
                                    icon: const Icon(Icons.add_circle_outline),
                                    tooltip: '增加數量',
                                    onPressed: _qty < _maxQty
                                        ? () => setState(() => _qty++)
                                        : null,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Container(
                          color: const Color(0xFFFFFAF5),
                          padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  context.tr(
                                    '共 ${(p.personCount > 0 ? p.personCount : 1) * _qty} 位享用 · 人均 ${formatHkd(p.payablePerPerson)}',
                                    'For ${(p.personCount > 0 ? p.personCount : 1) * _qty} · ${formatHkd(p.payablePerPerson)} / pax',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: CgColors.textSecondary,
                                    fontFeatures: [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                              ),
                              if (p.originalPrice > p.packagePrice) ...[
                                const SizedBox(width: 8),
                                Container(
                                  key: const ValueKey('checkout-savings-pill'),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFF0EE),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                        color: const Color(0xFFF3C6C0)),
                                  ),
                                  child: Text(
                                    context.tr(
                                      '本單立省 ${formatHkd((p.originalPrice - p.packagePrice) * _qty)}',
                                      'Save ${formatHkd((p.originalPrice - p.packagePrice) * _qty)}',
                                    ),
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: CgColors.primary,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (p.limitRemaining != null || p.perUserLimit != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('每單最多購買 $_maxQty 份（限購餘量與庫存取較小值）',
                      style: const TextStyle(color: CgColors.textSecondary)),
                ),
              if (soldOut)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child:
                      Text('該套餐已售罄。', style: TextStyle(color: CgColors.primary)),
                ),
              const SizedBox(height: 12),
              // 支付方式與金額明細卡
              Card(
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: Color(0xFFEDE2DF)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('支付方式',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      RadioGroup<String>(
                        groupValue: _method,
                        onChanged: (v) =>
                            setState(() => _method = v ?? 'card'),
                        child: Column(
                          children: [
                            RadioListTile<String>(
                              contentPadding: EdgeInsets.zero,
                              title: Text(_fpsAvailable
                                  ? 'FPS 轉數快'
                                  : 'FPS 轉數快（暫未提供）'),
                              value: 'fps',
                              enabled: _fpsAvailable,
                            ),
                            RadioListTile<String>(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('信用卡'),
                              value: 'card',
                              enabled: _cardAvailable,
                            ),
                          ],
                        ),
                      ),
                      if (_paymentMode == 'demo' ||
                          _paymentMode == 'stripe_test')
                        Text(
                          context.tr('確認訂單不會扣款。',
                              'Confirming the order will not charge you.'),
                          style: const TextStyle(
                              color: CgColors.textSecondary, fontSize: 12.5),
                        ),
                      if (!_optionsLoading && !_cardAvailable && !_fpsAvailable)
                        TextButton(
                          onPressed: _loadPaymentOptions,
                          child: Text(context.tr('未能載入付款方式，請重試。',
                              'Could not load payment options. Try again.')),
                        ),
                      const Divider(height: 22, color: Color(0xFFF1E8E6)),
                      const Text('金額明細',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text('套餐價 ${formatHkd(p.packagePrice)} × $_qty'),
                          const Spacer(),
                          Text(formatHkd(_displayTotal),
                              style: const TextStyle(
                                  fontFeatures: [
                                    FontFeature.tabularFigures()
                                  ])),
                        ],
                      ),
                      if (cashbackEnabled && p.cashbackEligible)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: DineInCashbackTerms(api: widget.api),
                        ),
                      const Divider(height: 24, color: Color(0xFFF1E8E6)),
                      Row(
                        children: [
                          const Text('合計',
                              style: TextStyle(fontWeight: FontWeight.w800)),
                          const Spacer(),
                          Text(formatHkd(_displayTotal),
                              style: const TextStyle(
                                  color: CgColors.primary,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: [
                                    FontFeature.tabularFigures()
                                  ])),
                        ],
                      ),
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text('實際支付金額以服務端訂單為準。',
                            style: TextStyle(
                                color: CgColors.textSecondary, fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // 不可退：购买页再次醒目提示
              if (p.isNonRefundable)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFDECEA),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFF5C6C2)),
                  ),
                  child: Text(
                      context.tr('該套餐售出後不可退款，請確認後再購買。',
                          'This package is non-refundable. Check your order before buying.'),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              if (p.isNonRefundable) const SizedBox(height: 12),
              // 购买须知勾选
              Row(
                children: [
                  Expanded(
                    child: CheckboxListTile(
                      value: _agreed,
                      onChanged: (v) => setState(() => _agreed = v ?? false),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.tr(
                          '我已閱讀並同意購買須知', 'I agree to the purchase terms')),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => PackageTermsScreen(
                                package: p,
                                demoPayment: _paymentMode == 'demo'))),
                    child: Text(context.tr('查看購買須知', 'View purchase terms')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFEDE2DF))),
          ),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  elevation: 0,
                  minimumSize: const Size(double.infinity, 50),
                  shape: const StadiumBorder(),
                ),
                onPressed: (_agreed &&
                        !_busy &&
                        !soldOut &&
                        !_optionsLoading &&
                        (_method == 'card' ? _cardAvailable : _fpsAvailable))
                    ? _confirmPay
                    : null,
                child: Text(
                  _busy
                      ? context.tr('處理中…', 'Processing…')
                      : context.tr('確認支付 ${formatHkd(_displayTotal)}',
                          'Confirm payment ${formatHkd(_displayTotal)}'),
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 购买须知页：内含退款规则（不可退套餐醒目提示）与使用规则。
class PackageTermsScreen extends StatelessWidget {
  const PackageTermsScreen(
      {super.key, required this.package, this.demoPayment = false});

  final Package package;
  final bool demoPayment;

  @override
  Widget build(BuildContext context) {
    final p = package;
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFD93440), Color(0xFFB3222D)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title:
            const Text('購買須知', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: Color(0xFFEDE2DF)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: p.isNonRefundable
                              ? const Color(0xFFFDECEA)
                              : const Color(0xFFFFF8E6),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                            '退款規則：${_displayRefundRule(context, p)}',
                            style:
                                const TextStyle(fontWeight: FontWeight.w800)),
                      ),
                      if (!p.isNonRefundable)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(demoPayment ||
                                  const bool.fromEnvironment('PUBLIC_TRIAL')
                              ? context.tr('退款只更新訂單記錄，不會退回款項。',
                                  'A refund only updates the order record; no money is returned.')
                              : context.tr('退款退回原付款方式，入賬時間視付款機構而定。',
                                  'Refunds go to the original payment method. Timing depends on the payment provider.')),
                        ),
                      const SizedBox(height: 16),
                      const Text('使用規則',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      if (p.validTo != null)
                        Text(
                            '有效期：${p.validFrom == null ? '' : '${formatDateYmd(p.validFrom)} 至 '}${formatDateYmd(p.validTo)}'),
                      if (p.timeSlots.isNotEmpty)
                        Text('可用時段：${p.timeSlots.join('、')}'),
                      Text(p.needBooking ? '需提前預約。' : p.decision.walkIn ? '無需預約。' : '預約要求待確認。'),
                      if (p.perUserLimit != null)
                        Text('每人限購 ${p.perUserLimit} 份。'),
                      if (p.stackable != null)
                        Text(p.stackable! ? '可與其他優惠疊加。' : '不可與其他優惠疊加。'),
                      const Text('到店出示 QR 碼核銷，整張一次核銷，不可拆分。'),
                      const SizedBox(height: 16),
                      const Text('套餐內容',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      ...p.items.map((i) => Text('· $i')),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}



/// My orders (UI_SPEC §3.4): tabs 全部 / 待支付 / 已支付 / 已退款；
/// tap a card for the order detail (number, method, times, refund).
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({
    super.key,
    required this.api,
    this.guest = false,
    this.initialTab = 0,
  }) : assert(initialTab >= 0 && initialTab < 4);

  final ApiClient api;
  final bool guest;
  final int initialTab;

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> with WalletUpdates<OrdersScreen> {
  List<PackageOrder> _orders = [];
  bool _loading = true;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  bool get walletPageActive => !widget.guest;

  @override
  Future<void> syncWallet() => refreshOnReceiptChange(widget.api, () async {
        await _load(quiet: true);
        return mounted && !_error;
      });

  Future<void> _load({bool quiet = false}) async {
    if (widget.guest) {
      if (mounted) setState(() { _orders = []; _loading = false; _error = false; });
      return;
    }
    if (mounted && !quiet) setState(() => _loading = true);
    try {
      final list = await widget.api.orders();
      if (!mounted) return;
      setState(() {
        _orders = list.map((e) => PackageOrder.fromJson(e)).toList();
        _loading = false;
        _error = false;
      });
    } on ApiException catch (_) {
      if (quiet) rethrow;
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  Future<void> _act(Future<Map<String, dynamic>> Function() call) async {
    try {
      final res = await call();
      if (!mounted) return;
      showCgToast(context, (res['message'] as String?) ?? '已處理');
      _load();
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    }
  }

  /// 待支付订单：打开支付页，完成後进入结果轮询。
  Future<void> _pay(PackageOrder o) async {
    final done = await showPaymentSheet(context, widget.api, o);
    if (done != true || !mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) =>
            PaymentResultScreen(api: widget.api, initialOrder: o)));
  }

  /// 失败/逾時订单：重新发起支付，完成後进入结果轮询。
  Future<void> _retry(PackageOrder o) async {
    try {
      final res = await widget.api.retryPayment(
          o.id, o.paymentMethod.isEmpty ? 'fps' : o.paymentMethod);
      final order = PackageOrder.fromJson(res['order'] as Map<String, dynamic>);
      if (!mounted) return;
      final done = await showPaymentSheet(context, widget.api, order);
      if (done != true) {
        _load();
        return;
      }
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
          builder: (_) =>
              PaymentResultScreen(api: widget.api, initialOrder: order)));
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    }
  }

  Future<void> _refund(PackageOrder o) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('申請退款'),
        content: Text(
            '訂單 ${o.orderNoText} · ${formatHkd(o.paidAmount)}\n將退款整筆訂單及其所有券（共 ${o.quantity} 份），只有全部符合退款條件時才可申請。確定嗎？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消')),
          ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('確認退款')),
        ],
      ),
    );
    if (ok == true) {
      _act(() => widget.api.refundOrder(o.id));
    }
  }

  List<PackageOrder> _filtered(int tab) {
    switch (tab) {
      case 1:
        return _orders.where((o) => o.paymentStatus == 'pending').toList();
      case 2:
        return _orders.where((o) => o.paymentStatus == 'paid' &&
            o.refundStatus != 'refunded' && o.refundStatus != 'requested').toList();
      case 3:
        return _orders.where((o) => o.hasRefundActivity).toList();
      default:
        return _orders;
    }
  }

  String _emptyMessage(int tab) {
    if (widget.guest) {
      return context.tr('登入後可查看你的訂單。', 'Sign in to view your orders.');
    }
    switch (tab) {
      case 1:
        return const bool.fromEnvironment('PUBLIC_TRIAL')
            ? context.tr('暫時沒有待確認訂單。', 'No orders awaiting confirmation.')
            : context.tr('暫時沒有待支付訂單。', 'No orders awaiting payment.');
      case 2:
        return const bool.fromEnvironment('PUBLIC_TRIAL')
            ? context.tr('暫時沒有已確認訂單。', 'No confirmed orders.')
            : context.tr('暫時沒有已支付訂單。', 'No paid orders.');
      case 3:
        return context.tr('暫時沒有退款記錄。', 'No refund activity.');
      default:
        return context.tr('暫時沒有訂單。', 'No orders yet.');
    }
  }

  bool _canUseOrderVoucher(PackageOrder o) =>
      o.paymentStatus == 'paid' &&
      o.refundStatus == 'none' &&
      !o.voucherRedeemed &&
      !o.isFullyGifted &&
      o.walletStatus != 3;

  Future<void> _giftOrderVoucher(PackageOrder o) async {
    final wiId = o.giftableWalletItemId;
    if (wiId == null || wiId <= 0) return;
    final api = widget.api;
    final item = WalletItem.fromJson({
      'id': wiId,
      'coupon_name': o.packageName,
      'shop_name': o.shopName,
      'status': 1,
      'source': 'purchase',
      'is_package': true,
      'gift_eligible': true,
      if (o.giftStatus == 'pending') 'gift_status': 'pending',
    });
    await showDialog<void>(
      context: context,
      builder: (_) => CouponGiftDialog(
        api: api,
        item: item,
        session: api.sessionRevision,
      ),
    );
    if (mounted) _load();
  }

  Future<void> _useOrderVoucher(PackageOrder o) async {
    final api = widget.api;
    if (o.quantity == 1 && (o.walletItemId ?? 0) > 0 && !o.walletNeedsReview) {
      final item = WalletItem.fromJson({
        'id': o.walletItemId,
        'coupon_name': o.packageName,
        'shop_name': o.shopName,
        'status': 1,
      });
      await openWalletCouponQr(context, api, item);
      if (mounted) _load();
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (routeContext) => Scaffold(
        appBar: AppBar(title: Text(routeContext.tr('訂單優惠券', 'Order vouchers'))),
        body: WalletScreen(
          api: api,
          focusOrderId: o.id,
          onShowQr: (item) => openWalletCouponQr(routeContext, api, item),
        ),
      ),
    ));
    if (mounted) _load();
  }

  Color _statusBg(PackageOrder o) {
    if (o.refundStatus == 'refunded') return const Color(0xFFF2F2F2);
    if (o.refundStatus == 'requested') return const Color(0xFFFFF4E0);
    if (o.giftStatus == 'sent' || o.giftStatus == 'partial') {
      return const Color(0xFFFFF3E0);
    }
    if (o.giftStatus == 'pending') return const Color(0xFFFFF8E1);
    if (o.paymentStatus == 'paid' && o.walletStatus != 3) {
      return const Color(0xFFE8F5E9);
    }
    if (o.paymentStatus == 'pending') return const Color(0xFFFFF4E0);
    return const Color(0xFFF2F2F2);
  }

  Color _statusFg(PackageOrder o) {
    if (o.refundStatus == 'refunded') return CgColors.textSecondary;
    if (o.refundStatus == 'requested') return const Color(0xFF8A5300);
    if (o.giftStatus == 'sent' || o.giftStatus == 'partial') {
      return const Color(0xFF9E4700);
    }
    if (o.giftStatus == 'pending') return const Color(0xFF8A5300);
    if (o.paymentStatus == 'paid' && o.walletStatus != 3) {
      return CgColors.success;
    }
    if (o.paymentStatus == 'pending') return const Color(0xFF8A5300);
    return CgColors.textSecondary;
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      initialIndex: widget.initialTab,
      child: Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: AppBar(
          flexibleSpace: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFFD93440), Color(0xFFB3222D)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          title: Text(context.tr('我的訂單', 'My orders'),
              style: const TextStyle(fontWeight: FontWeight.w800)),
          actions: [
            IconButton(
              key: const ValueKey('orders-ask-qbot-btn'),
              tooltip: context.tr('問 Q仔查訂單與退款進度', 'Ask Q仔 about orders & refunds'),
              onPressed: () => Navigator.of(context).pushNamed(
                '/qbot',
                arguments: {
                  'prompt': context.tr('我有咩訂單？', 'Check my orders'),
                  'local': true,
                  'contextLabel': context.tr('我的訂單', 'My Orders'),
                },
              ),
              icon: const Icon(Icons.smart_toy_outlined, color: Colors.white, size: 21),
            ),
          ],
          bottom: TabBar(
            indicatorColor: const Color(0xFFFFE082),
            indicatorWeight: 3,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            labelStyle:
                const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
            unselectedLabelStyle:
                const TextStyle(fontWeight: FontWeight.w500, fontSize: 13.5),
            tabs: [
              Tab(text: context.tr('全部', 'All')),
              Tab(
                  text: const bool.fromEnvironment('PUBLIC_TRIAL')
                      ? context.tr('待確認', 'Awaiting confirmation')
                      : context.tr('待支付', 'Awaiting payment')),
              Tab(
                  text: const bool.fromEnvironment('PUBLIC_TRIAL')
                      ? context.tr('已確認', 'Confirmed')
                      : context.tr('已支付', 'Paid')),
              Tab(text: context.tr('退款', 'Refunds')),
            ],
          ),
        ),
        body: _loading
            ? const _LoadingList()
            : _error
                ? _ErrorView(onRetry: _load)
                : TabBarView(
                    children: List.generate(4, (tab) {
                      final orders = _filtered(tab);
                      if (orders.isEmpty) {
                        return _EmptyView(
                          message: _emptyMessage(tab),
                          actionLabel: '去看看套餐',
                          onAction: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) =>
                                      PackageListScreen(api: widget.api))),
                        );
                      }
                      final showSummary =
                          tab == 0 && !widget.guest && orders.isNotEmpty;
                      final usableCount =
                          _orders.where(_canUseOrderVoucher).length;
                      final pendingCount = _orders
                          .where((o) => o.paymentStatus == 'pending')
                          .length;
                      return RefreshIndicator(
                        onRefresh: _load,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 880),
                            child: ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: orders.length + (showSummary ? 1 : 0),
                              itemBuilder: (_, i) {
                                if (showSummary && i == 0) {
                                  return Container(
                                    key: const ValueKey('orders-summary-strip'),
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFF8E8),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                          color: const Color(0xFFF0D9A7)),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.receipt_long_rounded,
                                            size: 18, color: Color(0xFF8A5300)),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            context.tr(
                                              '共 ${_orders.length} 筆訂單 · $usableCount 份待核銷',
                                              '${_orders.length} orders · $usableCount ready to use',
                                            ),
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF704200),
                                            ),
                                          ),
                                        ),
                                        if (pendingCount > 0) ...[
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFF1D6),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                  color:
                                                      const Color(0xFFF0C775)),
                                            ),
                                            child: Text(
                                              context.tr(
                                                '$pendingCount 筆待處理',
                                                '$pendingCount pending',
                                              ),
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF8A5300),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                }
                                final o = orders[showSummary ? i - 1 : i];
                                final canUse = _canUseOrderVoucher(o);
                                return RepaintBoundary(
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: CgHoverSurface(
                                      borderRadius: BorderRadius.circular(18),
                                      child: Card(
                                        elevation: 0,
                                        color: Colors.white,
                                        margin: EdgeInsets.zero,
                                        clipBehavior: Clip.antiAlias,
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(18),
                                          side: const BorderSide(
                                              color: Color(0xFFEDE2DF)),
                                        ),
                                        child: InkWell(
                                          onTap: () => Navigator.of(context)
                                              .push(MaterialPageRoute(
                                                  builder: (_) =>
                                                      OrderDetailScreen(
                                                          api: widget.api,
                                                          orderId: o.id)))
                                              .then((_) => _load()),
                                          child: Padding(
                                            padding: const EdgeInsets.all(15),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Container(
                                                      width: 24,
                                                      height: 24,
                                                      decoration: BoxDecoration(
                                                        color: const Color(
                                                            0xFFFFF2F0),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(7),
                                                      ),
                                                      child: const Icon(
                                                          Icons
                                                              .storefront_outlined,
                                                          size: 14,
                                                          color:
                                                              CgColors.primary),
                                                    ),
                                                    const SizedBox(width: 7),
                                                    Expanded(
                                                      child: Text(
                                                        o.shopName,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          color: CgColors
                                                              .textSecondary,
                                                          fontSize: 12.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 10,
                                                          vertical: 4),
                                                      decoration: BoxDecoration(
                                                        color: _statusBg(o),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(999),
                                                      ),
                                                      child: Text(
                                                        _statusLabel(
                                                            context, o),
                                                        style: TextStyle(
                                                          color: _statusFg(o),
                                                          fontSize: 12,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 9),
                                                Row(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        o.packageName,
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          fontSize: 16,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Text(
                                                      formatHkd(o.amount),
                                                      style: const TextStyle(
                                                        color: CgColors.primary,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        fontSize: 16,
                                                        fontFeatures: [
                                                          FontFeature
                                                              .tabularFigures()
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  o.demoPayment
                                                      ? '${o.shopName} · ${formatHkd(o.amount)}'
                                                      : '${o.shopName} · ${o.paymentMethodText} · ${formatHkd(o.amount)}',
                                                  style: const TextStyle(
                                                    color:
                                                        CgColors.textSecondary,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                                if (o.orderNoText
                                                    .isNotEmpty) ...[
                                                  const SizedBox(height: 6),
                                                  InkWell(
                                                    key: ValueKey(
                                                        'order-copy-${o.id}'),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            8),
                                                    onTap: () {
                                                      Clipboard.setData(
                                                          ClipboardData(
                                                              text: o
                                                                  .orderNoText));
                                                      showCgToast(
                                                        context,
                                                        context.tr(
                                                          '已複製訂單號：${o.orderNoText}',
                                                          'Copied order: ${o.orderNoText}',
                                                        ),
                                                      );
                                                    },
                                                    child: Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8,
                                                          vertical: 3),
                                                      decoration: BoxDecoration(
                                                        color: const Color(
                                                            0xFFFAF6F5),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(8),
                                                        border: Border.all(
                                                            color: const Color(
                                                                0xFFEDE2DF)),
                                                      ),
                                                      child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          const Icon(
                                                              Icons
                                                                  .copy_rounded,
                                                              size: 12,
                                                              color: CgColors
                                                                  .textSecondary),
                                                          const SizedBox(
                                                              width: 4),
                                                          Text(
                                                            o.orderNoText,
                                                            style:
                                                                const TextStyle(
                                                              fontSize: 11,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                              color: CgColors
                                                                  .textSecondary,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                                if (o.refundStatus !=
                                                    'none') ...[
                                                  const SizedBox(height: 4),
                                                  Text(
                                                      '${context.tr('退款狀態：${o.refundStatusText}', 'Refund: ${o.refundStatusEnglishText}')}'
                                                      '${o.refundAmount > 0 ? ' · ${formatHkd(o.refundAmount)}' : ''}',
                                                      style: const TextStyle(
                                                          color:
                                                              CgColors.primary,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          fontSize: 12.5)),
                                                ],
                                                if (canUse ||
                                                    (couponGiftAvailable &&
                                                        o.canManageGift) ||
                                                    o.canPay ||
                                                    o.canRetry ||
                                                    o.canRefund) ...[
                                                  const SizedBox(height: 10),
                                                  Wrap(
                                                    spacing: 8,
                                                    runSpacing: 8,
                                                    children: [
                                                      if (canUse)
                                                        ElevatedButton.icon(
                                                          style: ElevatedButton
                                                              .styleFrom(
                                                            elevation: 0,
                                                            minimumSize:
                                                                const Size(
                                                                    96, 40),
                                                            shape:
                                                                const StadiumBorder(),
                                                          ),
                                                          onPressed: () =>
                                                              _useOrderVoucher(
                                                                  o),
                                                          icon: const Icon(
                                                              Icons
                                                                  .qr_code_2_rounded,
                                                              size: 17),
                                                          label: Text(
                                                              context.tr('去用券',
                                                                  'Use voucher')),
                                                        ),
                                                      if (o.canPay)
                                                        ElevatedButton(
                                                          style: ElevatedButton
                                                              .styleFrom(
                                                                  elevation: 0,
                                                                  minimumSize:
                                                                      const Size(
                                                                          88,
                                                                          42),
                                                                  shape:
                                                                      const StadiumBorder()),
                                                          onPressed: () =>
                                                              _pay(o),
                                                          child: Text(o
                                                                  .demoPayment
                                                              ? context.tr(
                                                                  '確認訂單',
                                                                  'Confirm order')
                                                              : context.tr(
                                                                  '前往付款',
                                                                  'Continue to checkout')),
                                                        ),
                                                      if (o.canPay)
                                                        OutlinedButton(
                                                          style: OutlinedButton
                                                              .styleFrom(
                                                                  minimumSize:
                                                                      const Size(
                                                                          88,
                                                                          42),
                                                                  shape:
                                                                      const StadiumBorder()),
                                                          onPressed: () => _act(
                                                              () => widget.api
                                                                  .cancelOrder(
                                                                      o.id)),
                                                          child: const Text(
                                                              '取消訂單'),
                                                        ),
                                                      if (o.canRetry)
                                                        ElevatedButton(
                                                          style: ElevatedButton
                                                              .styleFrom(
                                                                  elevation: 0,
                                                                  minimumSize:
                                                                      const Size(
                                                                          88,
                                                                          42),
                                                                  shape:
                                                                      const StadiumBorder()),
                                                          onPressed: () =>
                                                              _retry(o),
                                                          child: const Text(
                                                              '重新支付'),
                                                        ),
                                                      if (couponGiftAvailable &&
                                                          o.canManageGift)
                                                        OutlinedButton.icon(
                                                          key: ValueKey(
                                                              'order-gift-${o.id}'),
                                                          style: OutlinedButton
                                                              .styleFrom(
                                                            minimumSize:
                                                                const Size(
                                                                    96, 40),
                                                            foregroundColor:
                                                                CgColors.primary,
                                                            side: const BorderSide(
                                                                color: Color(
                                                                    0xFFE6BEAA)),
                                                            shape:
                                                                const StadiumBorder(),
                                                          ),
                                                          onPressed: () =>
                                                              _giftOrderVoucher(
                                                                  o),
                                                          icon: const Icon(
                                                              Icons
                                                                  .card_giftcard_rounded,
                                                              size: 16),
                                                          label: Text(o
                                                                      .giftStatus ==
                                                                  'pending'
                                                              ? context.tr(
                                                                  '管理轉贈',
                                                                  'Manage gift')
                                                              : context.tr(
                                                                  '轉贈好友',
                                                                  'Gift to a friend')),
                                                        ),
                                                      if (o.canRefund)
                                                        OutlinedButton(
                                                          style: OutlinedButton
                                                              .styleFrom(
                                                                  minimumSize:
                                                                      const Size(
                                                                          88,
                                                                          40),
                                                                  shape:
                                                                      const StadiumBorder()),
                                                          onPressed: () =>
                                                              _refund(o),
                                                          child: const Text(
                                                              '申請退款'),
                                                        ),
                                                    ],
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
      ),
    );
  }
}

/// 逾時订单服务端已关闭，列表上直接显示「訂單已關閉」。
String _statusLabel(BuildContext context, PackageOrder o) =>
    o.refundStatus != 'none'
        ? context.tr(o.refundStatusText, o.refundStatusEnglishText)
        : o.giftStatus == 'sent'
            ? (o.voucherRedeemed
                ? context.tr('好友已使用', 'Used by friend')
                : context.tr('已轉贈', 'Gifted'))
            : o.giftStatus == 'pending'
                ? context.tr('轉贈待領取', 'Gift pending')
                : o.giftStatus == 'partial'
                    ? context.tr('部分已轉贈', 'Partially gifted')
                    : o.walletStatus == 3
                        ? context.tr('券已失效', 'Voucher expired')
                        : o.paymentStatus == 'timeout'
                            ? context.tr('訂單已關閉', 'Order closed')
                            : context.tr(
                                o.paymentStatusText, o.paymentStatusEnglishText);

/// Order detail (UI_SPEC §3.4): order number, payment method/time,
/// refund status + amount, expected arrival; refund button only when
/// the voucher is unused and refundable (hidden, not disabled, otherwise).
class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({super.key, required this.api, required this.orderId});

  final ApiClient api;
  final int orderId;

  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> with WalletUpdates<OrderDetailScreen> {
  PackageOrder? _order;
  bool _loading = true;
  bool _error = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Future<void> syncWallet() => refreshOnReceiptChange(widget.api, () async {
        await _load(quiet: true);
        return mounted && !_error;
      });

  Future<void> _load({bool quiet = false}) async {
    if (mounted && !quiet) setState(() => _loading = true);
    try {
      final data = await widget.api.orderDetails(widget.orderId);
      if (!mounted) return;
      setState(() {
        _order = PackageOrder.fromJson(data);
        _loading = false;
        _error = false;
      });
    } on ApiException catch (_) {
      if (quiet) rethrow;
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  Future<void> _refund() async {
    final o = _order;
    if (o == null || _busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('申請退款'),
        content: Text(
            '訂單 ${o.orderNoText} · ${formatHkd(o.paidAmount)}\n將退款整筆訂單及其所有券（共 ${o.quantity} 份），只有全部符合退款條件時才可申請。確定嗎？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消')),
          ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('確認退款')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = await widget.api.refundOrder(o.id);
      if (!mounted) return;
      showCgToast(context, result['message'] as String? ?? '退款申請已提交');
      _load();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showCgToast(context, e.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _gift() async {
    final o = _order;
    final wiId = o?.giftableWalletItemId;
    if (o == null || wiId == null || wiId <= 0 || _busy) return;
    final api = widget.api;
    final item = WalletItem.fromJson({
      'id': wiId,
      'coupon_name': o.packageName,
      'shop_name': o.shopName,
      'status': 1,
      'source': 'purchase',
      'is_package': true,
      'gift_eligible': true,
      if (o.giftStatus == 'pending') 'gift_status': 'pending',
    });
    await showDialog<void>(
      context: context,
      builder: (_) => CouponGiftDialog(
        api: api,
        item: item,
        session: api.sessionRevision,
      ),
    );
    if (mounted) await _load(quiet: true);
  }

  PreferredSizeWidget _orderAppBar(String title) => AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFD93440), Color(0xFFB3222D)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
      );

  @override
  Widget build(BuildContext context) {
    final o = _order;
    if (_loading) {
      return Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _orderAppBar('訂單詳情'),
        body: const _LoadingList(),
      );
    }
    if (_error || o == null) {
      return Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _orderAppBar('訂單詳情'),
        body: _ErrorView(onRetry: _load),
      );
    }
    final showRefundEta = o.refundStatus == 'refunded';
    final canUseVoucher = o.paymentStatus == 'paid' &&
        o.refundStatus == 'none' &&
        !o.voucherRedeemed &&
        o.walletStatus != 3;
    Future<void> openVoucher() async {
      final api = widget.api;
      if (o.quantity == 1 && (o.walletItemId ?? 0) > 0 && !o.walletNeedsReview) {
        final item = WalletItem.fromJson({
          'id': o.walletItemId,
          'coupon_name': o.packageName,
          'shop_name': o.shopName,
          'status': 1,
        });
        await openWalletCouponQr(context, api, item);
        if (mounted) _load();
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (routeContext) => Scaffold(
          appBar:
              AppBar(title: Text(routeContext.tr('訂單優惠券', 'Order vouchers'))),
          body: WalletScreen(
            api: api,
            focusOrderId: o.id,
            onShowQr: (item) => openWalletCouponQr(routeContext, api, item),
          ),
        ),
      ));
      if (mounted) _load();
    }

    Widget stepNode(
      String label, {
      required bool done,
      required bool active,
      Color activeColor = CgColors.primary,
      Color doneColor = const Color(0xFF176836),
    }) {
      final dotColor = done
          ? doneColor
          : active
              ? activeColor
              : const Color(0xFFD5C8C5);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: done
                  ? dotColor
                  : active
                      ? dotColor.withValues(alpha: 0.14)
                      : const Color(0xFFF6F2F1),
              shape: BoxShape.circle,
              border: Border.all(color: dotColor, width: 1.6),
            ),
            child: done
                ? const Icon(Icons.check_rounded, size: 13, color: Colors.white)
                : Center(
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: (done || active) ? FontWeight.w700 : FontWeight.w500,
              color: done
                  ? doneColor
                  : active
                      ? activeColor
                      : CgColors.textSecondary,
            ),
          ),
        ],
      );
    }

    final step2Paid = o.paymentStatus == 'paid';
    final step2Pending = o.paymentStatus == 'pending';
    final step2Label = o.demoPayment
        ? context.tr('已確認', 'Confirmed')
        : context.tr('已付款', 'Paid');
    final (step3Label, step3Done, step3Active, step3Color) =
        o.refundStatus == 'refunded'
            ? (
                context.tr('已退款', 'Refunded'),
                true,
                false,
                CgColors.textSecondary
              )
            : o.refundStatus == 'requested'
                ? (
                    context.tr('退款審核中', 'Refunding'),
                    false,
                    true,
                    const Color(0xFFD97706)
                  )
                : o.voucherRedeemed
                    ? (
                        context.tr('已到店核銷', 'Redeemed'),
                        true,
                        false,
                        const Color(0xFF176836)
                      )
                    : o.walletStatus == 3
                        ? (
                            context.tr('券已過期', 'Expired'),
                            false,
                            false,
                            CgColors.textSecondary
                          )
                        : step2Paid
                            ? (
                                context.tr('待到店核銷', 'Ready to use'),
                                false,
                                true,
                                CgColors.primary
                              )
                            : (
                                context.tr('待完成', 'Pending'),
                                false,
                                false,
                                CgColors.textSecondary
                              );

    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: _orderAppBar('訂單詳情'),
      body: RefreshIndicator(
        onRefresh: _load,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                ClipPath(
                  key: const ValueKey('order-detail-ticket'),
                  clipper: const CgTicketClipper(
                    borderRadius: 20,
                    notchRadius: 9,
                    verticalSplitFraction: 0.44,
                  ),
                  child: CustomPaint(
                    foregroundPainter: const CgTicketBorderPainter(
                      borderRadius: 20,
                      notchRadius: 9,
                      verticalSplitFraction: 0.44,
                      borderColor: Color(0xFFE6D5CE),
                      perforationColor: Color(0xFFDDC9C0),
                    ),
                    child: Container(
                      color: Colors.white,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: double.infinity,
                            color: const Color(0xFFFFFAF7),
                            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(o.packageName,
                                          style: const TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w800)),
                                      const SizedBox(height: 4),
                                      Text(o.shopName,
                                          style: const TextStyle(
                                              color: CgColors.textSecondary)),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Builder(builder: (context) {
                                  final (sealText, sealFg, sealBg) =
                                      o.refundStatus == 'refunded'
                                          ? (
                                              context.tr('已退款 · REFUNDED',
                                                  'REFUNDED'),
                                              CgColors.textSecondary,
                                              const Color(0xFFF3F0EE),
                                            )
                                          : o.refundStatus == 'requested'
                                              ? (
                                                  context.tr('退款中 · REFUNDING',
                                                      'REFUNDING'),
                                                  const Color(0xFF915900),
                                                  const Color(0xFFFFF4DC),
                                                )
                                              : o.voucherRedeemed
                                                  ? (
                                                      context.tr(
                                                          '已核銷 · USED',
                                                          'REDEEMED'),
                                                      const Color(0xFF176836),
                                                      const Color(0xFFE7F5EC),
                                                    )
                                                  : step2Paid
                                                      ? (
                                                          context.tr(
                                                              '已出票 · PAID',
                                                              'ISSUED'),
                                                          CgColors.primary,
                                                          const Color(
                                                              0xFFFFF4F2),
                                                        )
                                                      : (
                                                          context.tr(
                                                              '待處理 · PENDING',
                                                              'PENDING'),
                                                          const Color(
                                                              0xFF915900),
                                                          const Color(
                                                              0xFFFFF4DC),
                                                        );
                                  return Transform.rotate(
                                    angle: -0.05,
                                    child: Container(
                                      key: const ValueKey('order-status-seal'),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: sealBg,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                            color: sealFg, width: 1.6),
                                      ),
                                      child: Text(
                                        sealText,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.8,
                                          color: sealFg,
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  key: const ValueKey('order-lifecycle-stepper'),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFAF6F5),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: const Color(0xFFEDE2DF)),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: stepNode(
                                          context.tr('已下單', 'Ordered'),
                                          done: true,
                                          active: false,
                                        ),
                                      ),
                                      Expanded(
                                        child: Container(
                                          height: 2,
                                          margin: const EdgeInsets.only(
                                              bottom: 18),
                                          color: (step2Paid || step2Pending)
                                              ? const Color(0xFF176836)
                                                  .withValues(alpha: 0.45)
                                              : const Color(0xFFE0D4D1),
                                        ),
                                      ),
                                      Expanded(
                                        child: stepNode(
                                          step2Label,
                                          done: step2Paid,
                                          active: step2Pending,
                                          activeColor:
                                              const Color(0xFFD97706),
                                        ),
                                      ),
                                      Expanded(
                                        child: Container(
                                          height: 2,
                                          margin: const EdgeInsets.only(
                                              bottom: 18),
                                          color: (step3Done || step3Active)
                                              ? step3Color
                                                  .withValues(alpha: 0.45)
                                              : const Color(0xFFE0D4D1),
                                        ),
                                      ),
                                      Expanded(
                                        child: stepNode(
                                          step3Label,
                                          done: step3Done,
                                          active: step3Active,
                                          activeColor: step3Color,
                                          doneColor: step3Color,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (canUseVoucher) ...[
                                  const SizedBox(height: 14),
                                  SizedBox(
                                    width: double.infinity,
                                    height: 46,
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        elevation: 0,
                                        shape: const StadiumBorder(),
                                      ),
                                      onPressed: openVoucher,
                                      icon: const Icon(
                                          Icons.qr_code_2_rounded,
                                          size: 18),
                                      label: Text(
                                        context.tr('去用券', 'Use voucher'),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Card(
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: Color(0xFFEDE2DF)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                              child: _DetailRow(
                                  label: '訂單號', value: o.orderNoText)),
                          IconButton(
                            tooltip: context.tr('複製訂單號', 'Copy order no.'),
                            icon: const Icon(Icons.copy_rounded,
                                size: 17, color: CgColors.textSecondary),
                            onPressed: () {
                              Clipboard.setData(
                                  ClipboardData(text: o.orderNoText));
                              showCgToast(
                                  context,
                                  context.tr(
                                      '已複製訂單號', 'Order number copied'));
                            },
                          ),
                        ],
                      ),
                      if (!o.demoPayment)
                        _DetailRow(
                            label: context.tr('付款方式', 'Payment method'),
                            value: o.paymentMethodText),
                      _DetailRow(
                          label: o.demoPayment
                              ? context.tr('確認時間', 'Confirmed at')
                              : context.tr('付款時間', 'Payment time'),
                          value: o.paidAt != null
                              ? formatDateTime(o.paidAt)
                              : (o.paymentStatus == 'paid'
                                  ? formatDateTime(o.createdAt)
                                  : '—')),
                      _DetailRow(
                          label: '下單時間', value: formatDateTime(o.createdAt)),
                      if (o.quantity > 1)
                        _DetailRow(label: '數量', value: '${o.quantity} 份'),
                      _DetailRow(
                          label: '金額',
                          value: formatHkd(o.amount),
                          valueBold: true),
                      _DetailRow(
                          label: o.demoPayment
                              ? context.tr('確認狀態', 'Confirmation status')
                              : context.tr('支付狀態', 'Payment status'),
                          value: context.tr(o.paymentStatusText,
                              o.paymentStatusEnglishText)),
                      _DetailRow(
                          label: context.tr('退款狀態', 'Refund status'),
                          value: context.tr(
                              o.refundStatusText, o.refundStatusEnglishText)),
                      if (o.voucherStatusText.isNotEmpty)
                        _DetailRow(
                            label: context.tr('套餐券', 'Package voucher'),
                            value: context.tr(o.voucherStatusText,
                                o.voucherStatusEnglishText)),
                      if (o.latestRefundReason.isNotEmpty)
                        _DetailRow(
                            label: context.tr('退款原因', 'Refund reason'),
                            value: o.latestRefundReason),
                      if (o.refundAmount > 0)
                        _DetailRow(
                            label: '退款金額', value: formatHkd(o.refundAmount)),
                      if (showRefundEta)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                              o.demoPayment
                                  ? context.tr('退款只更新訂單記錄，不會退回款項。',
                                      'A refund only updates the order record; no money is returned.')
                                  : context.tr('退款已發起，入賬時間視付款機構而定。',
                                      'The refund was initiated. Timing depends on the payment provider.'),
                              style: const TextStyle(
                                  color: CgColors.textSecondary)),
                        ),
                    ],
                  ),
                ),
              ),
              if (couponGiftAvailable && o.canManageGift) ...[
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    key: ValueKey('order-detail-gift-${o.id}'),
                    style: FilledButton.styleFrom(
                      backgroundColor: CgColors.primary,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: _busy ? null : _gift,
                    icon: const Icon(Icons.card_giftcard_rounded, size: 18),
                    label: Text(o.giftStatus == 'pending'
                        ? context.tr('管理套餐轉贈連結', 'Manage package gift link')
                        : context.tr('轉贈此套餐給好友', 'Gift package to a friend')),
                  ),
                ),
              ],
              if (o.canRefund) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                    ),
                    onPressed: _busy ? null : _refund,
                    child: Text(_busy
                        ? context.tr('處理中…', 'Processing…')
                        : context.tr('申請退款', 'Request a refund')),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(
      {required this.label, required this.value, this.valueBold = false});

  final String label;
  final String value;
  final bool valueBold;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
              width: 88,
              child: Text(label,
                  style: const TextStyle(color: CgColors.textSecondary))),
          Expanded(
            child: Text(value,
                style: TextStyle(
                    fontWeight:
                        valueBold ? FontWeight.bold : FontWeight.normal,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ),
        ],
      ),
    );
  }
}

/// 支付页（跳转/对话框）完成后的确认入口：用户在支付页完成支付后
/// 点「我已完成支付」，调用方随即进入 [PaymentResultScreen] 轮询结果。
/// 返回 true 表示进入轮询，false/null 表示用户取消，订单留在待支付状态。
Future<bool?> showPaymentSheet(BuildContext context, ApiClient api, PackageOrder order,
    {bool cashbackEligible = false}) async {
  if (const bool.fromEnvironment('PUBLIC_TRIAL') && !order.demoPayment) {
    showCgToast(context, context.tr('未能確認訂單，請稍後重試。', 'Could not confirm the order. Try again later.'));
    return false;
  }
  if (order.paymentStatus == 'paid') return true;
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr('確認訂單', 'Confirm order')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(ctx.tr(
          '訂單 #${order.id} · ${formatHkd(order.amount)}\n確認此訂單不會扣款。',
          'Order #${order.id} · ${formatHkd(order.amount)}\nConfirming this order will not charge you.',
        )),
        if (cashbackEnabled && cashbackEligible) ...[
          const SizedBox(height: 8),
          DineInCashbackTerms(api: api),
        ],
      ]),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(order.demoPayment ? ctx.tr('確認訂單', 'Confirm order') : ctx.tr('前往付款頁', 'Continue to checkout')),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  if (!order.demoPayment) {
    try {
      final details = await api.get('/orders/${order.id}/stripe-test-payment');
      final token = api.paymentAccessToken;
      if (token == null || !context.mounted) return false;
      final opened = await openStripeTestPayment({
        ...details,
        'order_id': order.id,
        'api_base': api.baseUrl,
        'access_token': token,
        'return_url': Uri.base.toString(),
      });
      if (!opened && context.mounted) {
        showCgToast(context, context.tr('請使用網頁版完成付款。', 'Use the web version to continue to checkout.'));
      }
    } on ApiException catch (e) {
      if (context.mounted) showCgToast(context, e.message);
    } catch (_) {
      if (context.mounted) showCgToast(context, '未能開啟付款頁，請稍後重試');
    }
    // Web navigation replaces this screen; never treat opening the page as payment.
    return false;
  }
  try {
    await api.post('/orders/${order.id}/demo-payment');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showCgToast(context, e.message);
    return false;
  }
}

/// 支付结果轮询页（UI_SPEC §3.3）。
///
/// 支付页完成后每 2 秒轮询 GET /orders/{id}，最多 60 秒，直到
/// payment_status 为 paid / failed / timeout。60 秒后仍为 pending，
/// 停在「仍在確認」页，由用户选择继续确认或去订单列表查看。
/// pending 且已超 15 分钟（以服务端返回的 created_at 为准）视为已关闭。
class PaymentResultScreen extends StatefulWidget {
  const PaymentResultScreen(
      {super.key, required this.api, required this.initialOrder});

  final ApiClient api;

  /// 下单/重试接口返回的订单快照；金额等字段以轮询到的服务端值为准。
  final PackageOrder initialOrder;

  @override
  State<PaymentResultScreen> createState() => _PaymentResultScreenState();
}

enum _PollPhase { polling, paid, failed, timeout, closed, stillPending, error }

class _PaymentResultScreenState extends State<PaymentResultScreen> {
  static const _pollInterval = Duration(seconds: 2);

  /// 单轮轮询上限 60 秒（30 次 × 2 秒）。
  static const _maxAttempts = 30;

  /// 服务端订单关闭时限：pending 超 15 分钟视为已关闭。
  static const _closeAfter = Duration(minutes: 15);

  Timer? _timer;
  _PollPhase _phase = _PollPhase.polling;
  late PackageOrder _order;
  late final int _session;
  String? _failureMessage;
  int _attempts = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _session = widget.api.sessionRevision;
    _order = widget.initialOrder;
    _startPolling();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startPolling() {
    _timer?.cancel();
    _attempts = 0;
    setState(() => _phase = _PollPhase.polling);
    _pollOnce();
    _timer = Timer.periodic(_pollInterval, (_) {
      if (_attempts >= _maxAttempts) {
        _timer?.cancel();
        if (mounted && _phase == _PollPhase.polling) {
          setState(() => _phase = _PollPhase.stillPending);
        }
        return;
      }
      _pollOnce();
    });
  }

  Future<void> _pollOnce() async {
    if (!mounted || _phase != _PollPhase.polling) return;
    _attempts++;
    try {
      final raw = await widget.api.orderDetails(_order.id);
      if (!mounted || _phase != _PollPhase.polling) return;
      final order = PackageOrder.fromJson(raw);
      final created = order.createdAt;
      final expiredPending = order.paymentStatus == 'pending' &&
          created != null &&
          DateTime.now().difference(created) >= _closeAfter;
      setState(() => _order = order);
      if (expiredPending) {
        _finish(_PollPhase.timeout);
        return;
      }
      switch (order.paymentStatus) {
        case 'paid':
          _finish(_PollPhase.paid);
        case 'failed':
          _failureMessage = _lastFailureMessage(raw);
          _finish(_PollPhase.failed);
        case 'timeout':
          _finish(_PollPhase.timeout);
        case 'cancelled':
          _finish(_PollPhase.closed);
      }
    } on ApiException catch (_) {
      if (!mounted) return;
      _timer?.cancel();
      setState(() => _phase = _PollPhase.error);
    }
  }

  void _finish(_PollPhase phase) {
    _timer?.cancel();
    if (mounted) setState(() => _phase = phase);
  }

  static String? _lastFailureMessage(Map<String, dynamic> raw) {
    final payments = raw['payments'] as List? ?? [];
    if (payments.isEmpty) return null;
    final last = payments.last as Map<String, dynamic>;
    final msg = (last['failure_message'] as String?)?.trim();
    return (msg == null || msg.isEmpty) ? null : msg;
  }

  Future<void> _onBackPressed() async {
    if (_phase != _PollPhase.polling) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('確定離開？'),
        content: const Text('支付可能仍在處理，確定離開？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('繼續等待'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('確定離開'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) {
      // 离开后订单在「我的订单」里继续显示状态。
      Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => OrdersScreen(api: widget.api)));
    }
  }

  Future<void> _retry() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final res = await widget.api.retryPayment(
          _order.id, _order.paymentMethod.isEmpty ? 'fps' : _order.paymentMethod);
      final order = PackageOrder.fromJson(res['order'] as Map<String, dynamic>);
      if (!mounted) return;
      setState(() => _busy = false);
      final done = await showPaymentSheet(context, widget.api, order);
      if (done != true || !mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => PaymentResultScreen(
              api: widget.api, initialOrder: order)));
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showCgToast(context, e.message);
      }
    }
  }

  Future<void> _cancel() async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('取消訂單'),
        content: Text('確定取消訂單 #${_order.id} 嗎？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('返回'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('確定取消'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.cancelOrder(_order.id);
      if (!mounted) return;
      showCgToast(context, '訂單已取消');
      Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => OrdersScreen(api: widget.api)));
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showCgToast(context, e.message);
      }
    }
  }

  void _openOrders() {
    Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => OrdersScreen(api: widget.api)));
  }

  bool get _canShowSingle =>
      _order.quantity == 1 && (_order.walletItemId ?? 0) > 0 &&
      _order.walletStatus == 1 && !_order.walletNeedsReview &&
      !{'refunded', 'requested'}.contains(_order.refundStatus) &&
      !_order.voucherRedeemed;

  Future<void> _openVouchers() async {
    final api = widget.api;
    if (api.sessionRevision != _session) return;
    if (_canShowSingle) {
      final item = WalletItem.fromJson({
        'id': _order.walletItemId,
        'coupon_name': _order.packageName,
        'shop_name': _order.shopName,
        'status': _order.walletStatus,
      });
      await openWalletCouponQr(context, api, item);
      if (mounted && api.sessionRevision == _session) _startPolling();
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (routeContext) => Scaffold(
        appBar: AppBar(title: Text(routeContext.tr('選擇優惠券', 'Choose a coupon'))),
        body: WalletScreen(
          api: api,
          focusOrderId: _order.id,
          onShowQr: (item) => openWalletCouponQr(routeContext, api, item),
        ),
      ),
    ));
  }

  void _goHome() {
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final polling = _phase == _PollPhase.polling;
    return PopScope(
      canPop: !polling,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && polling) _onBackPressed();
      },
      child: Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: AppBar(
          flexibleSpace: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFFD93440), Color(0xFFB3222D)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          title: const Text('支付結果',
              style: TextStyle(fontWeight: FontWeight.w800)),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: '返回',
            onPressed: _onBackPressed,
          ),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: switch (_phase) {
              _PollPhase.polling => _buildPolling(),
              _PollPhase.paid => _buildPaid(),
              _PollPhase.failed => _buildFailed(),
              _PollPhase.timeout => _buildFailed(),
              _PollPhase.closed => _buildClosed(),
              _PollPhase.stillPending => _buildStillPending(),
              _PollPhase.error => _ErrorView(
                  message: '網絡不穩定，請重試',
                  onRetry: _startPolling,
                ),
            },
          ),
        ),
      ),
    );
  }

  Widget _orderSummary() {
    final isIssued = _phase == _PollPhase.paid && (_order.walletItemId ?? 0) > 0;
    return ClipPath(
      key: const ValueKey('payment-result-ticket'),
      clipper: const CgTicketClipper(
        borderRadius: 18,
        notchRadius: 8,
        verticalSplitFraction: 0.66,
      ),
      child: CustomPaint(
        foregroundPainter: const CgTicketBorderPainter(
          borderColor: Color(0xFFE7DDD2),
          perforationColor: Color(0xFFD5B7AC),
          borderRadius: 18,
          notchRadius: 8,
          verticalSplitFraction: 0.66,
        ),
        child: Material(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_order.packageName,
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Text('${_order.shopName} · 訂單 #${_order.id}',
                              style: const TextStyle(
                                  color: CgColors.textSecondary)),
                        ],
                      ),
                    ),
                    if (isIssued)
                      Transform.rotate(
                        angle: -0.06,
                        child: Container(
                          key: const ValueKey('payment-paid-seal'),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF4F2),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: CgColors.primary,
                              width: 1.4,
                            ),
                          ),
                          child: Text(
                            context.tr('已出券 · ISSUED', 'ISSUED'),
                            style: const TextStyle(
                              color: CgColors.primary,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(formatHkd(_order.amount),
                    style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: CgColors.primary,
                        fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox(height: 18),
                Row(
                  children: [
                    const Icon(Icons.qr_code_2_rounded,
                        size: 16, color: CgColors.brassGold),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        context.tr(
                          'Q Wallet 電子憑證 · 到店出示核銷',
                          'Q Wallet digital voucher · present in store',
                        ),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: CgColors.textSecondary,
                        ),
                      ),
                    ),
                    Text(
                      '× ${_order.quantity}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: CgColors.editorialInk,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPolling() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SkeletonBox(height: 20, width: 180),
        const SizedBox(height: 12),
        const SkeletonBox(height: 16, width: 240),
        const SizedBox(height: 12),
        const SkeletonBox(height: 28, width: 140),
        const SizedBox(height: 24),
        const Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            SizedBox(width: 12),
            Expanded(
              child: Text('正在確認支付結果',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text('請勿關閉頁面，結果確認後會自動顯示。',
            style: TextStyle(color: CgColors.textSecondary)),
        const SizedBox(height: 24),
        _orderSummary(),
      ],
    );
  }

  Widget _buildPaid() {
    final issued = (_order.walletItemId ?? 0) > 0;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SizedBox(height: 28),
        Center(
          child: Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: const Color(0xFFFFF0EE),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Icon(Icons.confirmation_number_rounded,
                size: 44, color: CgColors.primary),
          ),
        ),
        const SizedBox(height: 16),
        Text(
            issued
                ? context.tr('優惠券已存入錢包', 'Voucher added to wallet')
                : context.tr('付款已確認，優惠券待發出',
                    'Payment confirmed. Vouchers are being issued.'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        if (_order.demoPayment || const bool.fromEnvironment('PUBLIC_TRIAL'))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                context.tr('訂單已確認，不會扣款。',
                    'Order confirmed. You will not be charged.'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: CgColors.textSecondary)),
          ),
        const SizedBox(height: 24),
        _orderSummary(),
        const SizedBox(height: 28),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            minimumSize: const Size(double.infinity, 50),
            shape: const StadiumBorder(),
          ),
          onPressed: issued ? _openVouchers : _openOrders,
          child: Text(!issued
              ? context.tr('查看訂單', 'View order')
              : _canShowSingle
                  ? context.tr('出示優惠券', 'Show coupon')
                  : context.tr('選擇優惠券', 'Choose a coupon')),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 48),
            shape: const StadiumBorder(),
          ),
          onPressed: _goHome,
          child: const Text('繼續逛'),
        ),
      ],
    );
  }

  Widget _buildFailed() {
    final isTimeout = _phase == _PollPhase.timeout;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SizedBox(height: 28),
        Icon(isTimeout ? Icons.timer_off : Icons.error_outline,
            size: 68, color: CgColors.primary),
        const SizedBox(height: 16),
        Text(isTimeout ? '訂單已關閉' : '支付失敗',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text(
            isTimeout
                ? '支付逾時，訂單已關閉。你可以重新支付或取消訂單。'
                : (_failureMessage ?? '支付失敗，請重試或選擇其他支付方式。'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: CgColors.textSecondary)),
        const SizedBox(height: 24),
        _orderSummary(),
        const SizedBox(height: 28),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            minimumSize: const Size(double.infinity, 50),
            shape: const StadiumBorder(),
          ),
          onPressed: _busy ? null : _retry,
          child: Text(_busy ? '處理中…' : '重新支付'),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 48),
            shape: const StadiumBorder(),
          ),
          onPressed: _busy ? null : _cancel,
          child: const Text('取消訂單'),
        ),
        const SizedBox(height: 8),
        TextButton(
          style: TextButton.styleFrom(
              minimumSize: const Size(double.infinity, 46)),
          onPressed: _openOrders,
          child: const Text('查看我的訂單'),
        ),
      ],
    );
  }

  Widget _buildClosed() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SizedBox(height: 28),
        const Icon(Icons.receipt_long, size: 68, color: CgColors.primary),
        const SizedBox(height: 16),
        const Text('訂單已關閉',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text('此訂單已取消。',
            textAlign: TextAlign.center,
            style: TextStyle(color: CgColors.textSecondary)),
        const SizedBox(height: 24),
        _orderSummary(),
        const SizedBox(height: 28),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            minimumSize: const Size(double.infinity, 50),
            shape: const StadiumBorder(),
          ),
          onPressed: _openOrders,
          child: const Text('查看我的訂單'),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 48),
            shape: const StadiumBorder(),
          ),
          onPressed: _goHome,
          child: const Text('繼續逛'),
        ),
      ],
    );
  }

  Widget _buildStillPending() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SizedBox(height: 28),
        const Icon(Icons.hourglass_top, size: 68, color: CgColors.primary),
        const SizedBox(height: 16),
        const Text('仍在確認支付結果',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text('支付結果仍在確認中，你可以繼續等待，或稍後在「我的訂單」查看最新狀態。',
            textAlign: TextAlign.center,
            style: TextStyle(color: CgColors.textSecondary)),
        const SizedBox(height: 24),
        _orderSummary(),
        const SizedBox(height: 28),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            minimumSize: const Size(double.infinity, 50),
            shape: const StadiumBorder(),
          ),
          onPressed: _startPolling,
          child: const Text('繼續確認'),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 48),
            shape: const StadiumBorder(),
          ),
          onPressed: _openOrders,
          child: const Text('查看我的訂單'),
        ),
      ],
    );
  }
}

/// 加载态：骨架屏，不用转圈。
class _LoadingList extends StatelessWidget {
  const _LoadingList();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: const [
        SkeletonBox(height: 72),
        SizedBox(height: 12),
        SkeletonBox(height: 72),
        SizedBox(height: 12),
        SkeletonBox(height: 72),
      ],
    );
  }
}

/// 空态：一句话 + 一个动作按钮。
class _EmptyView extends StatelessWidget {
  const _EmptyView(
      {required this.message, required this.actionLabel, required this.onAction});

  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  minimumSize: const Size(160, 48)),
              onPressed: onAction,
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}

/// 错误态：一句话 + 重试。
class _ErrorView extends StatelessWidget {
  const _ErrorView({this.message = '網絡不穩定，請重試', required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off, size: 48, color: CgColors.textSecondary),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  minimumSize: const Size(160, 48)),
              onPressed: onRetry,
              child: const Text('重試'),
            ),
          ],
        ),
      ),
    );
  }
}
