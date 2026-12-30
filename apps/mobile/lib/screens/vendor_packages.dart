import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api_client.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../share_links.dart';
import '../theme.dart';
import '../vendor_coupon_lifecycle.dart';
import '../widgets/merchant_layout.dart';
import '../widgets/merchant_pricing_simulator.dart';
import '../widgets/widgets.dart';
import 'vendor_coupon_workspace.dart'
    show
        MerchantOfferEmpty,
        MerchantOfferHeading,
        MerchantOfferMetrics,
        MerchantOfferSearch,
        couponListingStatuses;

class VendorPackageDiagnostics {
  const VendorPackageDiagnostics({
    required this.totalCount,
    required this.activeCount,
    required this.lowStockActiveCount,
    required this.soldOutCount,
    required this.draftCount,
    required this.avgDiscountPct,
    required this.hasLowAvgDiscount,
    required this.bestSellerName,
    required this.bestSellerSoldCount,
    required this.recommendations,
  });

  final int totalCount;
  final int activeCount;
  final int lowStockActiveCount;
  final int soldOutCount;
  final int draftCount;
  final double? avgDiscountPct;
  final bool hasLowAvgDiscount;
  final String? bestSellerName;
  final int bestSellerSoldCount;
  final List<String> recommendations;

  int get restockAlertCount => lowStockActiveCount + soldOutCount;

  String toCopyableSummary({required bool english}) {
    final buf = StringBuffer()
      ..writeln(english
          ? 'Q仔 Package Stock & Conversion Check'
          : 'Q仔套餐庫存與轉化診斷')
      ..writeln(english
          ? 'Live: $activeCount · Low stock: $lowStockActiveCount · Sold out: $soldOutCount · Unsubmitted: $draftCount'
          : '在售 $activeCount 款 · 低庫存 $lowStockActiveCount 款 · 缺貨 $soldOutCount 款 · 未送審 $draftCount 款');
    if (avgDiscountPct != null) {
      buf.writeln(english
          ? 'Avg discount: ${avgDiscountPct!.toStringAsFixed(0)}%'
          : '平均折扣力度：${avgDiscountPct!.toStringAsFixed(0)}%');
    }
    if (bestSellerName != null) {
      buf.writeln(english
          ? 'Top seller: "$bestSellerName" ($bestSellerSoldCount sold)'
          : '熱賣領跑：「$bestSellerName」（已售 $bestSellerSoldCount 份）');
    }
    for (final rec in recommendations) {
      buf.writeln('• $rec');
    }
    return buf.toString().trimRight();
  }
}

double? _asPkgDouble(Object? raw) {
  if (raw is num) {
    final d = raw.toDouble();
    return d.isFinite ? d : null;
  }
  if (raw is String) {
    final cleaned = raw.trim().replaceAll(',', '');
    if (cleaned.isEmpty) return null;
    final d = double.tryParse(cleaned);
    return (d != null && d.isFinite) ? d : null;
  }
  return null;
}

bool isVendorPackageLowStockOrSoldOut(Map<String, dynamic> pkg) {
  final status = '${pkg['status'] ?? ''}'.trim().toLowerCase();
  final stockLeft = _asPkgDouble(pkg['stock_left']) ?? 0;
  if (status == 'sold_out') return true;
  if (status == 'active' && stockLeft <= 3) return true;
  return false;
}

VendorPackageDiagnostics? buildVendorPackageDiagnostics(
  List<Map<String, dynamic>> packages, {
  required bool english,
}) {
  if (packages.isEmpty) return null;
  int activeCount = 0, lowStockCount = 0, soldOutCount = 0, draftCount = 0, nonAnytime = 0;
  double discSum = 0;
  int discCount = 0;
  String? bestName;
  int bestSold = -1;
  int bestId = 1 << 30;

  for (final pkg in packages) {
    final status = '${pkg['status'] ?? ''}'.trim().toLowerCase();
    final stockLeft = _asPkgDouble(pkg['stock_left']) ?? 0;
    if (status == 'draft') draftCount++;
    if (status == 'sold_out' || (status == 'active' && stockLeft <= 0)) {
      soldOutCount++;
    }
    if (status == 'active') {
      activeCount++;
      if (stockLeft > 0 && stockLeft <= 3) lowStockCount++;
      final policy = '${pkg['refund_policy'] ?? ''}'.trim().toLowerCase();
      if (policy != 'anytime') nonAnytime++;
      final orig = _asPkgDouble(pkg['original_price']);
      final sale = _asPkgDouble(pkg['package_price']);
      if (orig != null && orig > 0 && sale != null && sale >= 0) {
        discSum += (((orig - sale) / orig) * 100.0).clamp(0.0, 100.0);
        discCount++;
      }
      final explicitSold = _asPkgDouble(pkg['sold_count']);
      final totalStock = _asPkgDouble(pkg['stock_total']) ?? 0;
      final sold = explicitSold != null && explicitSold >= 0
          ? explicitSold.round()
          : math.max(0, (totalStock - stockLeft).round());
      final id = (_asPkgDouble(pkg['id']) ?? 0).round();
      final rawName = '${pkg['name'] ?? ''}'.trim();
      final title = rawName.isNotEmpty ? rawName : (english ? 'Package' : '套餐');
      if (sold > bestSold || (sold == bestSold && id < bestId)) {
        bestSold = sold;
        bestId = id;
        bestName = title;
      }
    }
  }

  final avgDisc = discCount > 0 ? discSum / discCount : null;
  final lowDisc = avgDisc != null && avgDisc < 15.0;
  final recs = <String>[];
  if (soldOutCount > 0 || lowStockCount > 0) {
    final urgent = soldOutCount + lowStockCount;
    recs.add(english
        ? 'Restock $urgent low-stock / sold-out package(s) before dinner peak to prevent lost orders.'
        : '晚市高峰前建議先補貨 $urgent 款缺貨或低庫存套餐，避免流失即買客源。');
  }
  if (recs.length < 2 && draftCount > 0) {
    recs.add(english
        ? 'Submit $draftCount unsubmitted package(s) for approval to unlock Q仔 recommendations.'
        : '尚有 $draftCount 款未送審套餐，提交審核上架後即可接入 Q仔同區比價推薦。');
  }
  if (recs.length < 2 && lowDisc) {
    recs.add(english
        ? 'Avg discount is ${avgDisc.toStringAsFixed(0)}% (<15%); >=20% savings rank higher in Q仔 comparisons.'
        : '目前平均折扣為 ${avgDisc.toStringAsFixed(0)}%（低於 15%），提升至 20% 以上更易獲 Q仔優先推薦。');
  }
  if (recs.length < 2 && activeCount > 0 && nonAnytime == activeCount) {
    recs.add(english
        ? 'Enabling Anytime Refund on at least 1 flagship set lifts diner checkout confidence.'
        : '建議為至少 1 款主打套餐開啟「未使用隨時退」，顯著提升新客下單轉化率。');
  }
  if (recs.isEmpty) {
    recs.add(english
        ? 'Inventory and discount structure look healthy across active packages.'
        : '目前在售套餐庫存與折扣結構健康，可持續觀察晚市核銷表現。');
  }

  return VendorPackageDiagnostics(
    totalCount: packages.length,
    activeCount: activeCount,
    lowStockActiveCount: lowStockCount,
    soldOutCount: soldOutCount,
    draftCount: draftCount,
    avgDiscountPct: avgDisc,
    hasLowAvgDiscount: lowDisc,
    bestSellerName: bestSold > 0 ? bestName : null,
    bestSellerSoldCount: math.max(0, bestSold),
    recommendations: recs.take(2).toList(growable: false),
  );
}

/// Merchant package workspace. Server status is always the source of truth.
class VendorPackagesScreen extends StatefulWidget {
  const VendorPackagesScreen({super.key, required this.api, this.packageId});
  final ApiClient api;
  final int? packageId;

  @override
  State<VendorPackagesScreen> createState() => _VendorPackagesScreenState();
}

class _VendorPackagesScreenState extends State<VendorPackagesScreen> {
  final _search = TextEditingController();
  List<Map<String, dynamic>> _shops = [];
  List<Map<String, dynamic>> _packages = [];
  late final int _session;
  int _request = 0;
  bool _loading = true;
  int? _busyId;
  String? _error;
  String _query = '';
  String _statusFilter = '';
  int? _shopFilter;
  bool _onlyLowStock = false;

  bool get _current => mounted && widget.api.sessionRevision == _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.sessionRevision;
    widget.api.addListener(_accountChanged);
    _load();
  }

  void _accountChanged() {
    if (_current || !mounted) return;
    ++_request;
    setState(() {
      _shops = [];
      _packages = [];
      _loading = false;
      _error = null;
      _busyId = null;
    });
  }

  @override
  void dispose() {
    widget.api.removeListener(_accountChanged);
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_current) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.api.vendorPackageWorkspace();
      if (!_current || request != _request) return;
      setState(() {
        _shops = (result['shops'] as List? ?? [])
            .whereType<Map>()
            .map((x) => Map<String, dynamic>.from(x))
            .toList();
        _packages = (result['packages'] as List? ?? [])
            .whereType<Map>()
            .map((x) => Map<String, dynamic>.from(x))
            .toList();
        if (!_shops.any((shop) => shop['id'] == _shopFilter)) {
          _shopFilter = null;
        }
        _loading = false;
      });
    } catch (e) {
      if (!_current || request != _request) return;
      setState(() {
        _loading = false;
        _error = e is ApiException
            ? e.message
            : context.tr('請稍後再試', 'Please try again');
      });
    }
  }

  Future<void> _edit([Map<String, dynamic>? item]) async {
    if (!_current || _loading || _busyId != null || _shops.isEmpty) return;
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
        MaterialPageRoute(
            builder: (_) => VendorPackageEditor(
                api: widget.api, shops: _shops, package: item)));
    if (!mounted || !_current || result == null) return;
    if (result['_refresh_only'] == true) {
      await _load();
      return;
    }
    final status = '${result['status'] ?? ''}';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            '${context.tr('已儲存', 'Saved')} · ${_status(context, status)}')));
    await _load();
  }

  Future<void> _action(
      Map<String, dynamic> item, VendorCouponAction action) async {
    final id = item['id'] as int;
    if (!_current || _loading || _busyId != null || !_packages.contains(item)) {
      return;
    }
    if (!VendorCouponAction.forManagementStatus('${item['status']}')
        .contains(action)) {
      return;
    }
    setState(() => _busyId = id);
    try {
      if (action == VendorCouponAction.unlist) {
        final t = context.tr;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(t('下架套餐？', 'Unlist package?')),
            content: Text(t('套餐將移回草稿，顧客不能再購買。已付款的訂單仍可查看。',
                'The package will return to drafts and customers can no longer buy it. Paid orders remain available.')),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialog).pop(false),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialog).pop(true),
                child: Text(t('確認下架', 'Confirm unlist')),
              ),
            ],
          ),
        );
        if (confirmed != true || !_current || !_packages.contains(item)) return;
      }
      final result = await widget.api.vendorPackageAction(id, action.endpoint);
      if (!mounted || !_current) return;
      final status = result['status'];
      if (status is! String || !couponListingStatuses.contains(status)) {
        throw const FormatException('Invalid package status');
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            '${context.tr('已更新', 'Updated')} · ${_status(context, status)}'),
      ));
      await _load();
    } catch (e) {
      if (!mounted || !_current) return;
      final uncertain = e is! ApiException || e.status >= 500;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(uncertain
            ? context.tr('未能確認變更，正在重新載入套餐。',
                'Could not confirm the change. Reloading packages.')
            : e.message),
      ));
      if (uncertain) await _load();
    } finally {
      if (_current) setState(() => _busyId = null);
    }
  }

  List<Map<String, dynamic>> get _visiblePackages {
    final query = _query.trim().toLowerCase();
    return _packages.where((item) {
      return (widget.packageId == null || item['id'] == widget.packageId) &&
          (!_onlyLowStock || isVendorPackageLowStockOrSoldOut(item)) &&
          (_statusFilter.isEmpty || item['status'] == _statusFilter) &&
          (_shopFilter == null || item['shop_id'] == _shopFilter) &&
          (query.isEmpty ||
              ['name', 'name_en', 'shop_name'].any(
                  (key) => '${item[key] ?? ''}'.toLowerCase().contains(query)));
    }).toList();
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _statusFilter = '';
      _shopFilter = null;
      _onlyLowStock = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final rows = _visiblePackages;
    return Scaffold(
      appBar: AppBar(title: Text(t('套餐管理', 'Packages'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: RefreshIndicator(
            onRefresh: () async {
              if (_busyId == null) await _load();
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(CgTheme.pageInset),
              children: [
                if (!_current)
                  MerchantOfferEmpty(
                    icon: Icons.lock_outline,
                    title: t('帳戶已切換，請返回工作台。',
                        'Account changed. Return to the workspace.'),
                  )
                else ...[
                  if (widget.packageId == null)
                    MerchantOfferHeading(
                      title: t('我的套餐', 'My packages'),
                      subtitle: t('管理套餐內容、價格和可售份數。',
                          'Manage package details, prices and available quantities.'),
                      action: t('建立套餐', 'Create package'),
                      icon: Icons.add,
                      onPressed: _loading ||
                              _error != null ||
                              _busyId != null ||
                              _shops.isEmpty
                          ? null
                          : () => _edit(),
                    ),
                  const SizedBox(height: CgTheme.space16),
                  if (_loading)
                    const SkeletonBox(height: 164)
                  else if (_error case final error?)
                    MerchantOfferEmpty(
                      icon: Icons.cloud_off_outlined,
                      title: t('未能載入套餐', 'Could not load packages'),
                      description: error,
                      action: TextButton(
                          onPressed: _load, child: Text(t('重試', 'Retry'))),
                    )
                  else if (_shops.isEmpty)
                    MerchantOfferEmpty(
                      icon: Icons.storefront_outlined,
                      title: t('尚未有可管理的商店', 'No stores to manage'),
                      description: t('完成商戶入駐後可建立套餐。',
                          'You can create packages after merchant onboarding.'),
                    )
                  else if (widget.packageId != null)
                    if (rows.isEmpty)
                      MerchantOfferEmpty(
                        icon: Icons.restaurant_menu,
                        title: t('未能找到此套餐', 'Package not found'),
                      )
                    else
                      _packageTile(rows.single)
                  else if (_packages.isEmpty)
                    MerchantOfferEmpty(
                      icon: Icons.restaurant_menu,
                      title: t('尚未建立套餐', 'No packages yet'),
                      description: t('建立後可在這裡查看上架狀態。',
                          'Created packages and their status appear here.'),
                    )
                  else ...[
                    _filters(),
                    Padding(
                      padding: const EdgeInsets.only(
                          top: CgTheme.space8, bottom: CgTheme.space4),
                      child: Row(children: [
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                                t('共 ${rows.length} 款套餐',
                                    '${rows.length} ${rows.length == 1 ? 'package' : 'packages'}'),
                                style: Theme.of(context).textTheme.labelLarge),
                          ),
                        ),
                        IconButton(
                          onPressed: _busyId == null ? _load : null,
                          tooltip: t('重新載入', 'Reload'),
                          icon: const Icon(Icons.refresh),
                        ),
                      ]),
                    ),
                    if (rows.isEmpty)
                      MerchantOfferEmpty(
                        icon: Icons.search_off,
                        title:
                            t('沒有符合條件的套餐。', 'No packages match these filters.'),
                        action: TextButton(
                            onPressed: _clearFilters,
                            child: Text(t('清除篩選', 'Clear filters'))),
                      ),
                    for (final item in rows) _packageTile(item),
                    if (buildVendorPackageDiagnostics(
                      _packages,
                      english: Localizations.localeOf(context).languageCode == 'en',
                    ) case final diag?) ...[
                      Container(
                        key: const ValueKey('vendor-packages-ai-advisor'),
                        margin: const EdgeInsets.only(top: CgTheme.space12),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFAF7F2),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: const Color(0xFFC8922A).withValues(alpha: 0.45),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.inventory_2_outlined, size: 18, color: Color(0xFF9A640A)),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    t('Q仔套餐庫存與轉化診斷', 'Q仔 Stock & Conversion Check'),
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: CgColors.vendorInk,
                                    ),
                                  ),
                                ),
                                InkWell(
                                  key: const ValueKey('vendor-packages-copy-advice'),
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () async {
                                    final isEn = Localizations.localeOf(context).languageCode == 'en';
                                    await Clipboard.setData(
                                      ClipboardData(text: diag.toCopyableSummary(english: isEn)),
                                    );
                                    if (!context.mounted) return;
                                    showCgToast(
                                      context,
                                      t('已複製套餐經營診斷建議', 'Package diagnostics copied'),
                                    );
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.copy_rounded, size: 13, color: CgColors.textSecondary),
                                        const SizedBox(width: 3),
                                        Text(
                                          t('複製', 'Copy'),
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: CgColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                Text(
                                  t(
                                    '在售 ${diag.activeCount} 款 · 低庫存 ${diag.lowStockActiveCount} 款 · 缺貨 ${diag.soldOutCount} 款',
                                    'Live ${diag.activeCount} · Low ${diag.lowStockActiveCount} · Sold out ${diag.soldOutCount}',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: CgColors.textSecondary,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                                if (diag.avgDiscountPct != null)
                                  Text(
                                    t(
                                      '· 平均慳 ${diag.avgDiscountPct!.toStringAsFixed(0)}%',
                                      '· Avg ${diag.avgDiscountPct!.toStringAsFixed(0)}% off',
                                    ),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: diag.hasLowAvgDiscount
                                          ? const Color(0xFF9A640A)
                                          : const Color(0xFF1F6E4A),
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                              ],
                            ),
                            if (diag.bestSellerName != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                t(
                                  '熱賣領跑：「${diag.bestSellerName}」（已售 ${diag.bestSellerSoldCount} 份）',
                                  'Top seller: "${diag.bestSellerName}" (${diag.bestSellerSoldCount} sold)',
                                ),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF1F6E4A),
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                            const SizedBox(height: 6),
                            for (final rec in diag.recommendations)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  '• $rec',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.35,
                                    color: CgColors.vendorInk,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ),
                            if (diag.restockAlertCount > 0 || _onlyLowStock) ...[
                              const SizedBox(height: 6),
                              InkWell(
                                key: const ValueKey('vendor-packages-lowstock-filter'),
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => setState(() => _onlyLowStock = !_onlyLowStock),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: _onlyLowStock ? CgColors.primary : const Color(0xFFFFECEA),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: CgColors.primary.withValues(alpha: 0.45)),
                                  ),
                                  child: Text(
                                    _onlyLowStock
                                        ? t('已篩選缺貨／低庫存 (${diag.restockAlertCount}) ✕', 'Low / sold out (${diag.restockAlertCount}) ✕')
                                        : t('只看缺貨／低庫存 (${diag.restockAlertCount})', 'Filter low / sold out (${diag.restockAlertCount})'),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: _onlyLowStock ? Colors.white : CgColors.primary,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _filters() {
    final t = context.tr;
    final search = MerchantOfferSearch(
      fieldKey: const ValueKey('package-search'),
      controller: _search,
      enabled: _busyId == null,
      label: t('搜尋套餐或商店', 'Search packages or stores'),
      onChanged: (value) => setState(() => _query = value),
    );
    final status = DropdownButtonFormField<String>(
      key: ValueKey('package-status-$_statusFilter'),
      initialValue: _statusFilter,
      isExpanded: true,
      decoration: InputDecoration(
          isDense: true, labelText: t('上架狀態', 'Listing status')),
      items: [
        DropdownMenuItem(value: '', child: Text(t('所有狀態', 'All statuses'))),
        for (final status in couponListingStatuses)
          DropdownMenuItem(
              value: status, child: Text(_status(context, status))),
      ],
      onChanged: _busyId != null || _loading
          ? null
          : (value) => setState(() => _statusFilter = value ?? ''),
    );
    final shop = DropdownButtonFormField<int>(
      key: ValueKey('package-store-$_shopFilter'),
      initialValue: _shopFilter,
      isExpanded: true,
      decoration: InputDecoration(isDense: true, labelText: t('商店', 'Store')),
      items: [
        DropdownMenuItem(child: Text(t('所有商店', 'All stores'))),
        for (final store in _shops)
          DropdownMenuItem(
              value: store['id'] as int,
              child: Text('${store['name']}', overflow: TextOverflow.ellipsis)),
      ],
      onChanged: _busyId != null || _loading
          ? null
          : (value) => setState(() => _shopFilter = value),
    );
    return LayoutBuilder(builder: (context, bounds) {
      final narrowFilters = Row(children: [
        Expanded(child: status),
        if (_shops.length > 1) ...[
          const SizedBox(width: CgTheme.space8),
          Expanded(child: shop),
        ],
      ]);
      return bounds.maxWidth >= 660
          ? Row(children: [
              Expanded(flex: 3, child: search),
              const SizedBox(width: CgTheme.space12),
              Expanded(flex: _shops.length > 1 ? 4 : 2, child: narrowFilters),
            ])
          : Column(children: [
              search,
              const SizedBox(height: CgTheme.space8),
              narrowFilters,
            ]);
    });
  }

  Widget _packageTile(Map<String, dynamic> item) {
    final t = context.tr;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = '${item['status'] ?? ''}';
    final id = item['id'] as int;
    final price = item['package_price'] as num?;
    final people = item['person_count'];
    final images = item['images'];
    final featuredImage =
        images is List ? images.whereType<String>().firstOrNull : null;
    final actions = VendorCouponAction.forManagementStatus(status);
    final canEdit = VendorCouponAction.canEditListing(status);
    final identity =
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 64,
          height: 58,
          child: CatalogPhoto(
              url: featuredImage ?? '',
              height: 58,
              apiBaseUrl: widget.api.baseUrl),
        ),
      ),
      const SizedBox(width: CgTheme.space12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${item['name'] ?? ''}', style: theme.textTheme.titleMedium),
          const SizedBox(height: CgTheme.space4),
          Text('${item['shop_name'] ?? ''}',
              style: TextStyle(color: scheme.onSurfaceVariant)),
          if (people is int && people > 0)
            Text(
                t('適用 $people 人',
                    'For $people ${people == 1 ? 'person' : 'people'}'),
                style: theme.textTheme.bodySmall),
        ]),
      ),
    ]);
    final facts = MerchantOfferMetrics(values: [
      (t('套餐價', 'Price'), price == null ? '—' : formatHkd(price.toDouble())),
      (t('剩餘', 'Remaining'), '${item['stock_left'] ?? '—'}'),
      (t('已售', 'Sold'), '${item['sold_count'] ?? '—'}'),
    ]);
    final lifecycle =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      MerchantStatusPill(
          label: _status(context, status),
          active: status == 'active',
          listingStatus: status),
      if (status == 'pending_review')
        Padding(
          padding: const EdgeInsets.only(top: CgTheme.space4),
          child: Text(t('審核通過後才會上架。', 'Available after approval.'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant)),
        ),
      if (status == 'active' || status == 'scheduled')
        if (_hkPackageDate(item['valid_to']) case final date?)
          Padding(
            padding: const EdgeInsets.only(top: CgTheme.space4),
            child: Text(t('有效至 $date（香港）', 'Valid until $date (HKT)'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant)),
          ),
    ]);
    return Card(
      key: ValueKey('managed-package-$id'),
      margin: const EdgeInsets.only(bottom: CgTheme.space8),
      child: Padding(
        padding: const EdgeInsets.all(CgTheme.pageInset),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          LayoutBuilder(
              builder: (context, bounds) => bounds.maxWidth >= 760
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          Expanded(flex: 5, child: identity),
                          const SizedBox(width: CgTheme.space20),
                          Expanded(flex: 4, child: facts),
                          const SizedBox(width: CgTheme.space20),
                          Expanded(flex: 3, child: lifecycle),
                        ])
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                          identity,
                          const SizedBox(height: CgTheme.space12),
                          facts,
                          const SizedBox(height: CgTheme.space12),
                          lifecycle,
                        ])),
          if (canEdit || actions.isNotEmpty || status == 'active') ...[
            const SizedBox(height: CgTheme.space8),
            const Divider(height: 12),
            Wrap(spacing: CgTheme.space4, children: [
              if (status == 'active' &&
                  customerShareUri('package', '$id') != null)
                TextButton.icon(
                  key: ValueKey('vendor-share-package-$id'),
                  onPressed: _busyId == null ? () => _sharePackage(item) : null,
                  icon: const Icon(Icons.share_outlined, size: 16),
                  label: Text(t('分享套餐', 'Share')),
                ),
              if (canEdit)
                TextButton.icon(
                  onPressed: _busyId == null ? () => _edit(item) : null,
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: Text(t('編輯', 'Edit')),
                ),
              for (final action in actions)
                TextButton(
                  onPressed:
                      _busyId == null ? () => _action(item, action) : null,
                  child: Text(_busyId == id
                      ? t('處理中…', 'Working…')
                      : switch (action) {
                          VendorCouponAction.pause => t('暫停上架', 'Pause'),
                          VendorCouponAction.resume => t('恢復上架', 'Resume'),
                          VendorCouponAction.unlist => t('下架', 'Unlist'),
                          VendorCouponAction.submit => t('提交上架', 'Submit'),
                        }),
                ),
            ]),
          ],
        ]),
      ),
    );
  }

  Future<void> _sharePackage(Map<String, dynamic> item) async {
    final id = item['id'] as int;
    final name = '${item['name'] ?? ''}';
    final shopName = '${item['shop_name'] ?? ''}';
    final people = (item['person_count'] as num?)?.toInt() ?? 1;
    final price = (item['package_price'] as num?)?.toDouble();
    final orig = (item['original_price'] as num?)?.toDouble();
    try {
      final path = publicTrial
          ? '/trial/public-package-items/$id'
          : '/public-packages/$id';
      final res = await widget.api.get(path);
      final key = res['share_key'] as String?;
      final link = customerShareUri(
        'package',
        publicTrial && key != null ? '$id-$key' : '$id',
      );
      if (link == null || !mounted) return;
      final english = context.tr('zh', 'en') == 'en';
      final pricePart = price != null ? formatHkd(price) : '';
      final origPart = orig != null ? formatHkd(orig) : '';
      final pitch = english
          ? '[Coupon!Go Dining Deal] $shopName — $name (For $people) | $pricePart${origPart.isNotEmpty ? ' (Reg. $origPart)' : ''}'
          : '【Coupon!Go 套餐推介】$shopName — $name（$people人餐）${pricePart.isNotEmpty ? '｜優惠價 $pricePart' : ''}${origPart.isNotEmpty ? '（原價 $origPart）' : ''}';
      await showCustomerShare(
        context,
        title: context.tr('分享套餐', 'Share package'),
        uri: link,
        badgeLabel: context.tr('$people 人套餐', 'For $people'),
        sharePitch: pitch,
        message: context.tr(
          '貼到 WhatsApp 群組或 IG，客人點擊即可查看套餐詳情。',
          'Share on WhatsApp or social media for direct package viewing.',
        ),
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      showCgToast(
        context,
        error.status == 404 && publicTrial
            ? context.tr(
                '只有試用目錄內的公開套餐可分享。',
                'Only public packages in the trial catalog can be shared.',
              )
            : context.tr('暫時未能分享，請重試。', 'Could not share right now.'),
      );
    } catch (_) {
      if (!mounted) return;
      showCgToast(
        context,
        context.tr('暫時未能分享，請重試。', 'Could not share right now.'),
      );
    }
  }
}

String _status(BuildContext context, String value) {
  final t = context.tr;
  return switch (value) {
    'active' => t('上架中', 'Live'),
    'pending_review' => t('待審核', 'Pending review'),
    'scheduled' => t('待上架', 'Scheduled'),
    'paused' => t('已暫停', 'Paused'),
    'draft' => t('草稿', 'Draft'),
    'rejected' => t('未通過', 'Rejected'),
    'expired' => t('已過期', 'Expired'),
    'sold_out' => t('已售罄', 'Sold out'),
    _ => value.isEmpty ? t('狀態未提供', 'Status unavailable') : value,
  };
}

DateTime? _serverDate(dynamic value) {
  if (value is! String || value.isEmpty) return null;
  // API datetimes without an offset are stored as UTC.
  final hasOffset =
      value.endsWith('Z') || RegExp(r'[+-]\d\d:\d\d$').hasMatch(value);
  return DateTime.tryParse(hasOffset ? value : '${value}Z')?.toLocal();
}

String _date(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

String? _hkPackageDate(Object? value) {
  final instant = _serverDate(value);
  return instant == null
      ? null
      : _date(instant.toUtc().add(const Duration(hours: 8)));
}

class HkPackageCoverPreset {
  const HkPackageCoverPreset({
    required this.id,
    required this.zhLabel,
    required this.enLabel,
    required this.assetPath,
    required this.keywords,
  });

  final String id;
  final String zhLabel;
  final String enLabel;
  final String assetPath;
  final List<String> keywords;
}

const kCuratedHkPackageCovers = <HkPackageCoverPreset>[
  HkPackageCoverPreset(
    id: 'cha-chaan-teng',
    zhLabel: '冰室茶餐',
    enLabel: 'Cha Chaan Teng',
    assetPath: 'assets/images/mvp-shop-cha-chaan-teng.jpg',
    keywords: ['冰室', '茶餐', '奶茶', '西多', '菠蘿', '下午茶', '常餐', '餐蛋'],
  ),
  HkPackageCoverPreset(
    id: 'hotpot',
    zhLabel: '火鍋雞煲',
    enLabel: 'Hotpot',
    assetPath: 'assets/images/mvp-set-hotpot-for-four.jpg',
    keywords: ['火鍋', '雞煲', '打邊爐', '肥牛', '麻辣', '湯底', '煲仔'],
  ),
  HkPackageCoverPreset(
    id: 'bbq',
    zhLabel: '燒肉烤肉',
    enLabel: 'Yakiniku & Roast',
    assetPath: 'assets/images/mvp-offer-barbecue-platter.jpg',
    keywords: ['和牛', '燒肉', '烤肉', '牛舌', '炭火', '串燒', '燒味', '叉燒', '燒鵝'],
  ),
  HkPackageCoverPreset(
    id: 'cantonese',
    zhLabel: '粵菜粉麵',
    enLabel: 'Cantonese & Noodles',
    assetPath: 'assets/images/mvp-set-steamed-family-dinner.jpg',
    keywords: ['點心', '海鮮', '粵', '中菜', '小菜', '蒸', '粉麵', '雲吞', '竹昇'],
  ),
  HkPackageCoverPreset(
    id: 'sushi',
    zhLabel: '壽司日料',
    enLabel: 'Sushi & Japanese',
    assetPath: 'assets/images/mvp-set-sushi-for-two.jpg',
    keywords: ['壽司', '刺身', '日', '居酒屋', '拉麵', '手卷', '吞拿'],
  ),
  HkPackageCoverPreset(
    id: 'cafe',
    zhLabel: '西餐咖啡',
    enLabel: 'Cafe & Western',
    assetPath: 'assets/images/mvp-set-pour-over-breakfast.jpg',
    keywords: ['咖啡', '手沖', '意粉', '西餐', '牛扒', '沙律', '甜品', '蛋糕'],
  ),
  HkPackageCoverPreset(
    id: 'spa',
    zhLabel: '水療按摩',
    enLabel: 'Spa & Beauty',
    assetPath: 'assets/images/mvp-offer-hot-stone-spa.jpg',
    keywords: ['按摩', '水療', 'Spa', '美容', '泰式', '足浴', '頭皮', '美甲'],
  ),
  HkPackageCoverPreset(
    id: 'studio',
    zhLabel: '健身工坊',
    enLabel: 'Studio & Fitness',
    assetPath: 'assets/images/mvp-clay-day-studio.jpg',
    keywords: ['普拉提', '健身', '瑜伽', '工坊', '陶藝', '手作', '體驗'],
  ),
];

HkPackageCoverPreset recommendHkPackageCover(
    String title, String itemsText) {
  final haystack = '$title $itemsText'.toLowerCase();
  for (final preset in kCuratedHkPackageCovers) {
    for (final kw in preset.keywords) {
      if (haystack.contains(kw.toLowerCase())) return preset;
    }
  }
  return kCuratedHkPackageCovers.first;
}

class VendorPackageEditor extends StatefulWidget {
  const VendorPackageEditor(
      {super.key, required this.api, required this.shops, this.package});
  final ApiClient api;
  final List<Map<String, dynamic>> shops;
  final Map<String, dynamic>? package;
  @override
  State<VendorPackageEditor> createState() => _VendorPackageEditorState();
}

class _VendorPackageEditorState extends State<VendorPackageEditor> {
  final _form = GlobalKey<FormState>();
  late final int _session;
  bool get _current => mounted && widget.api.sessionRevision == _session;
  late final TextEditingController _name,
      _items,
      _original,
      _price,
      _stock,
      _people;
  late final Map<String, dynamic> _rules;
  late final String _initialItems;
  late int _shopId;
  late String _refund;
  late bool _booking;
  late final bool _initialBooking;
  late final bool _hasUnknownRules;
  late DateTime _from, _to;
  final _smartMenu = TextEditingController();
  String _selectedCover = '';
  bool _coverChanged = false;
  bool _showSmartMenu = false;
  bool _rulesChanged = false;
  bool _fromChanged = false,
      _toChanged = false,
      _saving = false,
      _dirty = false;
  bool _saveUncertain = false;
  String? _error;
  static const _refundPolicies = {'anytime', 'expiry_only', 'non_refundable'};
  bool get _editing => widget.package != null;

  @override
  void initState() {
    super.initState();
    _session = widget.api.sessionRevision;
    widget.api.addListener(_accountChanged);
    final p = widget.package ?? {};
    _shopId = (p['shop_id'] as int?) ?? (widget.shops.first['id'] as int);
    _name = TextEditingController(text: '${p['name'] ?? ''}');
    _initialItems = (p['items'] as List? ?? [])
        .whereType<Map>()
        .map((x) => '${x['name'] ?? ''} ×${x['qty'] ?? 1}')
        .join('\n');
    _items = TextEditingController(text: _initialItems);
    _original = TextEditingController(
        text: p['original_price'] == null ? '' : '${p['original_price']}');
    _price = TextEditingController(
        text: p['package_price'] == null ? '' : '${p['package_price']}');
    _stock = TextEditingController(
        text: p['stock_total'] == null ? '' : '${p['stock_total']}');
    _people = TextEditingController(text: '${p['person_count'] ?? 2}');
    _rules = p['usage_rules'] is Map
        ? Map<String, dynamic>.from(p['usage_rules'] as Map)
        : {};
    _booking = _rules['need_booking'] == true;
    _initialBooking = _booking;
    const supportedRules = {
      'weekday_only',
      'holiday',
      'need_booking',
      'includes',
      'excludes',
      'time_slots',
      'stackable',
      'per_user_limit'
    };
    _hasUnknownRules = _rules.keys.any((key) => !supportedRules.contains(key));
    _refund = '${p['refund_policy'] ?? 'anytime'}';
    final existingImgs = p['images'];
    if (existingImgs is List) {
      final match = existingImgs
          .whereType<String>()
          .where((u) => kCuratedHkPackageCovers.any((c) => c.assetPath == u))
          .firstOrNull;
      if (match != null) _selectedCover = match;
    }
    _from = _serverDate(p['valid_from']) ?? DateTime.now();
    _to = _serverDate(p['valid_to']) ??
        DateTime.now().add(const Duration(days: 30));
    for (final c in [_name, _items, _original, _price, _stock, _people]) {
      c.addListener(_markDirty);
    }
  }

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  void _accountChanged() {
    if (mounted && !_current) setState(() => _saving = false);
  }

  @override
  void dispose() {
    widget.api.removeListener(_accountChanged);
    for (final c in [_name, _items, _original, _price, _stock, _people, _smartMenu]) {
      c.dispose();
    }
    super.dispose();
  }

  String _formatSmartAmount(double value) =>
      value == value.roundToDouble() ? '${value.round()}' : value.toStringAsFixed(2);

  double _suggestGroupPrice(double orig) {
    if (orig <= 20) return (orig * 0.8).roundToDouble().clamp(1, orig);
    final raw = (orig * 0.72).round();
    final base10 = (raw ~/ 10) * 10 + 8;
    final candidate = base10 < orig ? base10.toDouble() : raw.toDouble();
    return candidate.clamp(1, orig);
  }

  void _applySmartMenu(String raw) {
    final text = raw.trim();
    if (text.isEmpty || _saving || _editing) return;
    var working = text;
    String? extractedTitle;
    final bracketTitle =
        RegExp(r'^[【《\[]([^】》\]]{2,36})[】》\]]\s*(.*)$', dotAll: true)
            .firstMatch(working);
    if (bracketTitle != null) {
      extractedTitle = bracketTitle.group(1)!.trim();
      working = bracketTitle.group(2)!.trim();
    }

    int? pax;
    final numPax = RegExp(r'([1-9]\d?)\s*(?:人|位)').firstMatch(text);
    if (numPax != null) {
      pax = int.tryParse(numPax.group(1)!);
    } else if (RegExp(r'雙人|二人|兩人|兩位').hasMatch(text)) {
      pax = 2;
    } else if (RegExp(r'四人|四位').hasMatch(text)) {
      pax = 4;
    } else if (RegExp(r'三人|三位').hasMatch(text)) {
      pax = 3;
    } else if (RegExp(r'六人|六位').hasMatch(text)) {
      pax = 6;
    } else if (RegExp(r'單人|一人').hasMatch(text)) {
      pax = 1;
    }

    final origMatch = RegExp(
            r'(?:原價|門售價|總值|價值)\s*(?:HK\$|\$)?\s*(\d+(?:\.\d{1,2})?)')
        .firstMatch(text);
    final dealMatch = RegExp(
            r'(?:團購價|套餐價|優惠價|特價|現價|震撼價)\s*(?:HK\$|\$)?\s*(\d+(?:\.\d{1,2})?)')
        .firstMatch(text);
    final stockMatch = RegExp(r'(?:限量|限售|限發|供應)\s*(\d+)\s*(?:份|套|張|席)')
        .firstMatch(text);

    final segments = working
        .split(RegExp(r'[\n；;]+'))
        .expand((line) => (line.contains('，') || line.contains(',')) &&
                RegExp(r'團購價|套餐價|優惠價|特價|免收?加一|另收.*加一|預約|限量')
                    .hasMatch(line)
            ? line.split(RegExp(r'[，,]'))
            : [line])
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final itemRows = <String>[];
    var computedOriginal = 0.0;
    final ruleOnlyRe = RegExp(
      r'^(?:原價|門售價|總值|團購價|套餐價|優惠價|特價|現價|免收?加一|已包加一|堂食.*加一|另收.*加一|(?:午市|晚市|下午茶)?(?:需|須).*預約|(?:午市|晚市|下午茶)?免預約|即買即用|限量\s*\d+|限售\s*\d+|適用時段)',
    );

    for (var i = 0; i < segments.length; i++) {
      var seg = segments[i]
          .replaceFirst(RegExp(r'^[•·\-*\d+\.、)\s]+'), '')
          .trim();
      if (seg.isEmpty || ruleOnlyRe.hasMatch(seg)) continue;
      if (i == 0 &&
          extractedTitle == null &&
          !RegExp(r'(?:HK\$|\$)\s*\d|[×xX*]\s*\d').hasMatch(seg) &&
          RegExp(r'套餐|餐|宴|席|組|Set|Menu', caseSensitive: false)
              .hasMatch(seg)) {
        extractedTitle = seg;
        continue;
      }
      var isLineTotal = false;
      double? dishPrice;
      final totalPriceMatch =
          RegExp(r'共\s*(?:HK\$|\$)\s*(\d+(?:\.\d{1,2})?)').firstMatch(seg);
      final unitPriceMatch =
          RegExp(r'(?:HK\$|\$)\s*(\d+(?:\.\d{1,2})?)(?:\s*[/／]\s*(?:份|位|杯|客|隻))?')
              .firstMatch(seg);
      if (totalPriceMatch != null) {
        isLineTotal = true;
        dishPrice = double.tryParse(totalPriceMatch.group(1)!);
        seg = seg.replaceFirst(totalPriceMatch.group(0)!, ' ').trim();
      } else if (unitPriceMatch != null) {
        dishPrice = double.tryParse(unitPriceMatch.group(1)!);
        seg = seg.replaceFirst(unitPriceMatch.group(0)!, ' ').trim();
      }

      var qty = 1;
      final multMatch = RegExp(r'(?:[×xX*]\s*(\d+)|\s+(\d+)\s*(?:份|杯|客|碗|盅|位)$)')
          .firstMatch(seg);
      if (multMatch != null) {
        qty = int.tryParse(multMatch.group(1) ?? multMatch.group(2) ?? '1') ?? 1;
        seg = seg.replaceFirst(multMatch.group(0)!, ' ').trim();
      }
      seg = seg
          .replaceAll(RegExp(r'\s+'), ' ')
          .replaceAll(RegExp(r'^[：:]+|[，,。；;]+$'), '')
          .trim();
      if (seg.isEmpty || ruleOnlyRe.hasMatch(seg)) continue;
      itemRows.add('$seg ×${qty < 1 ? 1 : qty}');
      if (dishPrice != null && dishPrice > 0) {
        computedOriginal +=
            isLineTotal ? dishPrice : dishPrice * (qty < 1 ? 1 : qty);
      }
    }

    final resolvedPax = pax ?? (int.tryParse(_people.text) ?? 2);
    final resolvedOrig = origMatch != null
        ? double.tryParse(origMatch.group(1)!)
        : (computedOriginal > 0 ? computedOriginal : null);
    final resolvedDeal = dealMatch != null
        ? double.tryParse(dealMatch.group(1)!)
        : (resolvedOrig != null ? _suggestGroupPrice(resolvedOrig) : null);

    setState(() {
      _dirty = true;
      _error = null;
      _people.text = '$resolvedPax';
      if (extractedTitle != null && extractedTitle.isNotEmpty) {
        _name.text = extractedTitle;
      } else if (_name.text.trim().isEmpty) {
        final leadDish = itemRows.isNotEmpty
            ? itemRows.first.split(' ×').first
            : '精選堂食';
        _name.text = '$resolvedPax人$leadDish精選套餐';
      }
      if (itemRows.isNotEmpty) {
        _items.text = itemRows.join('\n');
      }
      if (resolvedOrig != null && resolvedOrig > 0) {
        _original.text = _formatSmartAmount(resolvedOrig);
      }
      if (resolvedDeal != null && resolvedDeal > 0) {
        final capped = resolvedOrig != null && resolvedDeal > resolvedOrig
            ? resolvedOrig
            : resolvedDeal;
        _price.text = _formatSmartAmount(capped);
      }
      if (stockMatch != null) {
        _stock.text = stockMatch.group(1)!;
      } else if (_stock.text.trim().isEmpty) {
        _stock.text = '30';
      }
      if (RegExp(r'免預約|毋須預約|即買即用').hasMatch(text)) {
        _booking = false;
      } else if (RegExp(r'需.*預約|須.*預約|提前.*預約|敬請預約').hasMatch(text)) {
        _booking = true;
      }
      final includes = <String>[
        ...(_rules['includes'] is List
            ? (_rules['includes'] as List).whereType<String>()
            : const <String>[]),
      ];
      final excludes = <String>[
        ...(_rules['excludes'] is List
            ? (_rules['excludes'] as List).whereType<String>()
            : const <String>[]),
      ];
      if (RegExp(r'免收?加一|已包(?:全數)?(?:加一|服務費)|免收?服務費').hasMatch(text)) {
        excludes.removeWhere((e) => e.contains('加一') || e.contains('服務費'));
        if (!includes.any((e) => e.contains('加一') || e.contains('服務費'))) {
          includes.add('免收加一服務費');
        }
        _rules['includes'] = includes;
        if (excludes.isEmpty) {
          _rules.remove('excludes');
        } else {
          _rules['excludes'] = excludes;
        }
        _rulesChanged = true;
      } else if (RegExp(r'原價.*加一|另收.*加一|加一服務費').hasMatch(text)) {
        includes.removeWhere((e) => e.contains('加一'));
        final note = text.contains('原價')
            ? '堂食按原價另收加一服務費'
            : '堂食另收加一服務費';
        if (!excludes.any((e) => e.contains('加一'))) {
          excludes.add(note);
        }
        _rules['excludes'] = excludes;
        if (includes.isEmpty) {
          _rules.remove('includes');
        } else {
          _rules['includes'] = includes;
        }
        _rulesChanged = true;
      }
      final slotMatch =
          RegExp(r'((?:星期[^，,；;\s]*\s*)?\d{1,2}:\d{2}\s*[-–—~至]\s*\d{1,2}:\d{2})')
              .firstMatch(text);
      if (slotMatch != null) {
        _rules['time_slots'] = [slotMatch.group(1)!.trim()];
        _rulesChanged = true;
      } else if (text.contains('午市')) {
        _rules['time_slots'] = ['星期一至五 11:30–14:30'];
        _rulesChanged = true;
      } else if (text.contains('下午茶')) {
        _rules['time_slots'] = ['每日 14:30–17:30'];
        _rulesChanged = true;
      } else if (text.contains('晚市')) {
        _rules['time_slots'] = ['每日 18:00–22:00'];
        _rulesChanged = true;
      }
      _showSmartMenu = false;
    });
    FocusScope.of(context).unfocus();
    showCgToast(
      context,
      context.tr('已智能拆解餐牌項目、原價與條款！', 'Menu items, pricing and terms parsed!'),
    );
  }

  String _buildHkPromoCopy() {
    final storeName = widget.package?['shop_name'] as String? ??
        widget.shops
            .where((s) => s['id'] == _shopId)
            .map((s) => '${s['name'] ?? ''}')
            .firstOrNull ??
        '本店';
    final title = _name.text.trim().isEmpty ? '人氣堂食精選套餐' : _name.text.trim();
    final orig = double.tryParse(_original.text.trim());
    final deal = double.tryParse(_price.text.trim());
    final pax = int.tryParse(_people.text.trim()) ?? 2;
    final lines = _itemLines();
    final dishHighlights = lines.isEmpty
        ? '🥢 多款招牌主菜及特飲組合'
        : lines
            .take(4)
            .map((x) => '🥢 ${x['name']} ×${x['qty']}')
            .join('\n');
    final priceHeadline = (deal != null && orig != null && orig > deal)
        ? '💰 震撼團購價 ${formatHkd(deal)}（原價 ${formatHkd(orig)} · 激慳 ${(((orig - deal) / orig) * 100).round()}%！）'
        : (deal != null ? '💰 驚喜團購價 ${formatHkd(deal)}' : '💰 限時團購優惠現已開搶');
    final perPersonLine = (deal != null && pax > 0)
        ? '👥 $pax 位用 · 人均只需 ${formatHkd(deal / pax)}！'
        : '';
    final includes = (_rules['includes'] is List)
        ? (_rules['includes'] as List).whereType<String>().toList()
        : const <String>[];
    final noServiceTag = includes.any(
            (e) => e.contains('免') && (e.contains('加一') || e.contains('服務費')))
        ? '✅ 免收加一'
        : '📌 條款清晰零隱藏收費';
    final bookingTag = _booking ? '📞 建議提前預約留座' : '⚡ 免預約即買即用';
    final refundTag = _refund == 'non_refundable'
        ? '🔥 限量特價手快有手慢無'
        : '🛡️ 未使用隨時退・過期自動退';
    return [
      '🔥【$storeName｜$title】限時著數登場！',
      priceHeadline,
      if (perPersonLine.isNotEmpty) perPersonLine,
      '',
      dishHighlights,
      '',
      '$bookingTag ｜ $noServiceTag ｜ $refundTag',
      '📲 立即上 Coupon GO! 搶券鎖位，到店出示 QR Code 兩秒核銷！',
      '#香港搵食 #香港美食 #香港著數 #CouponGO #${storeName.replaceAll(RegExp(r'\s+'), '')}',
    ].join('\n');
  }

  Future<void> _openPromoCopyDialog() async {
    final copy = _buildHkPromoCopy();
    final storeName = widget.package?['shop_name'] as String? ??
        widget.shops
            .where((s) => s['id'] == _shopId)
            .map((s) => '${s['name'] ?? ''}')
            .firstOrNull ??
        '精選商戶';
    final title =
        _name.text.trim().isEmpty ? '人氣堂食精選套餐' : _name.text.trim();
    final orig = double.tryParse(_original.text.trim());
    final deal = double.tryParse(_price.text.trim());
    final pax = int.tryParse(_people.text.trim()) ?? 2;
    final savePct = (orig != null && deal != null && orig > deal && orig > 0)
        ? (((orig - deal) / orig) * 100).round()
        : 0;
    final coverAsset = _selectedCover.isNotEmpty
        ? _selectedCover
        : recommendHkPackageCover(_name.text, _items.text).assetPath;
    final dishTags = _itemLines()
        .take(3)
        .map((x) => '${x['name']} ×${x['qty']}')
        .toList();
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const ValueKey('vendor-package-promo-dialog'),
        title: Row(
          children: [
            const Icon(Icons.auto_awesome_rounded,
                size: 19, color: CgColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                dialog.tr('港式街招 POP 海報與推廣文案',
                    'HK POP Poster & Social Promo Copy'),
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  key: const ValueKey('vendor-package-pop-poster'),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFB71C1C), Color(0xFFE65100)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border:
                        Border.all(color: const Color(0xFFFFD54F), width: 1.5),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFD54F),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                dialog.tr('COUPON GO! 街坊快閃', 'FLASH DEAL'),
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF5D1010),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                storeName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            if (savePct > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  dialog.tr('激慳 $savePct%', 'SAVE $savePct%'),
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFFB71C1C),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 68,
                                height: 68,
                                child: CatalogPhoto(
                                  url: coverAsset,
                                  height: 68,
                                  apiBaseUrl: widget.api.baseUrl,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                      height: 1.25,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        deal != null
                                            ? formatHkd(deal)
                                            : 'HK\$—',
                                        style: const TextStyle(
                                          fontSize: 19,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFFFFEE58),
                                        ),
                                      ),
                                      if (orig != null &&
                                          deal != null &&
                                          orig > deal)
                                        Text(
                                          formatHkd(orig),
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: Color(0xFFFFCDD2),
                                            decoration:
                                                TextDecoration.lineThrough,
                                          ),
                                        ),
                                      if (deal != null && pax > 0)
                                        Text(
                                          dialog.tr(
                                            '人均 ${formatHkd(deal / pax)}',
                                            '${formatHkd(deal / pax)}/pax',
                                          ),
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (dishTags.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final tag in dishTags)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    tag,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 8),
                        Text(
                          dialog.tr(
                            '${_booking ? '需提前預約' : '免預約即買即用'} · 到店出示 QR 碼兩秒極速核銷',
                            '${_booking ? 'Booking required' : 'No booking needed'} · Instant QR redemption',
                          ),
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFFFF8E1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBF7),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFEDE2DF)),
                  ),
                  child: SelectableText(
                    copy,
                    style: const TextStyle(fontSize: 13, height: 1.48),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: Text(dialog.tr('關閉', 'Close')),
          ),
          FilledButton.icon(
            key: const ValueKey('vendor-package-promo-copy-confirm'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: copy));
              Navigator.of(dialog).pop();
              showCgToast(
                context,
                context.tr('已複製港味推廣文案，可直貼 WhatsApp / IG！',
                    'Promo copy copied for WhatsApp / IG!'),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: Text(dialog.tr('一鍵複製文案', 'Copy text')),
          ),
        ],
      ),
    );
  }

  Future<bool> _canLeave() async {
    if (!_current || !_dirty) return true;
    if (_saving) return false;
    return await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                    title: Text(
                        context.tr('放棄尚未儲存的內容？', 'Discard unsaved changes?')),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: Text(context.tr('繼續編輯', 'Keep editing'))),
                      TextButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: Text(context.tr('放棄', 'Discard')))
                    ])) ??
        false;
  }

  List<Map<String, dynamic>> _itemLines() => _items.text
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .map((line) {
        final match = RegExp(r'^(.*?)(?:\s*[×xX]\s*(\d+))?$').firstMatch(line)!;
        return <String, dynamic>{
          'name': match.group(1)!.trim(),
          'qty': int.tryParse(match.group(2) ?? '1') ?? 0
        };
      }).toList();

  Future<void> _pickDate(bool start) async {
    final current = start ? _from : _to;
    final now = DateTime.now();
    final defaultFirst = DateTime(now.year - 10);
    final defaultLast = DateTime(now.year + 10);
    final picked = await showDatePicker(
        context: context,
        initialDate: current,
        firstDate: current.isBefore(defaultFirst) ? current : defaultFirst,
        lastDate: current.isAfter(defaultLast) ? current : defaultLast);
    if (picked != null && _current) {
      setState(() {
        if (start) {
          _from = picked;
          _fromChanged = true;
        } else {
          _to = picked;
          _toChanged = true;
        }
        _dirty = true;
      });
    }
  }

  Future<void> _save() async {
    if (!_current || _saving || _saveUncertain) return;
    final invalidFields = _form.currentState!.validateGranularly();
    if (invalidFields.isNotEmpty) {
      final first = invalidFields.first;
      setState(
          () => _error = context.tr('請核對標示的欄位。', 'Check the marked fields.'));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_current && first.mounted) {
          Scrollable.ensureVisible(first.context, alignment: 0.10);
        }
      });
      return;
    }
    final from = DateTime(_from.year, _from.month, _from.day);
    final to = DateTime(_to.year, _to.month, _to.day, 23, 59, 59);
    if (!to.isAfter(from)) {
      setState(() => _error =
          context.tr('結束日期須在開始日期之後。', 'End date must follow start date.'));
      return;
    }
    if (to.isBefore(DateTime.now())) {
      setState(() => _error =
          context.tr('結束日期不能早於今天。', 'End date cannot be in the past.'));
      return;
    }
    if (_itemLines()
        .any((x) => (x['name'] as String).isEmpty || (x['qty'] as int) < 1)) {
      setState(() => _error =
          context.tr('請檢查套餐項目及數量。', 'Check item names and quantities.'));
      return;
    }
    final body = <String, dynamic>{
      if (!_editing) 'shop_id': _shopId,
      'name': _name.text.trim(),
      if (!_editing || _items.text != _initialItems) 'items': _itemLines(),
      'original_price': double.parse(_original.text),
      'package_price': double.parse(_price.text),
      'stock_total': int.parse(_stock.text),
      'person_count': int.parse(_people.text),
      if (!_editing || _fromChanged)
        'valid_from': from.toUtc().toIso8601String().replaceFirst('Z', ''),
      if (!_editing || _toChanged)
        'valid_to': to.toUtc().toIso8601String().replaceFirst('Z', ''),
      if (_refundPolicies.contains(_refund)) 'refund_policy': _refund,
      if (!_editing || _booking != _initialBooking || _rulesChanged)
        'usage_rules': {..._rules, 'need_booking': _booking},
      if (_coverChanged && _selectedCover.isNotEmpty)
        'images': [_selectedCover],
    };
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final response = _editing
          ? await widget.api
              .editVendorPackage(widget.package!['id'] as int, body)
          : await widget.api.createVendorPackage(body);
      final package = response['package'];
      if (package is! Map ||
          package['status'] is! String ||
          (_editing && package['id'] != widget.package!['id'])) {
        throw const FormatException('Invalid package receipt');
      }
      if (!mounted || !_current) return;
      Navigator.of(context).pop(Map<String, dynamic>.from(package));
    } catch (e) {
      if (!mounted || !_current) return;
      setState(() {
        _saving = false;
        _saveUncertain = e is! ApiException || e.status >= 500;
        _error = _saveUncertain
            ? context.tr('無法確認是否已儲存，請返回列表重新載入後再試。',
                'Could not confirm the save. Return to the list and refresh before retrying.')
            : (e as ApiException).message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    String? requiredText(String? value) =>
        value == null || value.trim().isEmpty ? t('請填寫此項', 'Required') : null;
    double? parsePrice(String? value) {
      if (value == null || !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(value)) {
        return null;
      }
      final amount = double.tryParse(value);
      return amount != null && amount > 0 && amount <= 99999999.99
          ? amount
          : null;
    }
    String? price(String? value) => parsePrice(value) == null
        ? t('請輸入有效金額，最多兩位小數', 'Enter a valid amount with up to two decimals')
        : null;

    String? integer(String? value, {bool allowZero = false}) {
      final number = int.tryParse(value ?? '');
      return number == null || number < (allowZero ? 0 : 1) || number > 1000000
          ? t('請輸入有效數量', 'Enter a valid quantity')
          : null;
    }

    Widget pair(Widget first, Widget second) {
      return LayoutBuilder(builder: (context, bounds) {
        if (bounds.maxWidth >= 480) {
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: first),
            const SizedBox(width: CgTheme.space12),
            Expanded(child: second),
          ]);
        }
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              first,
              const SizedBox(height: CgTheme.space12),
              second,
            ]);
      });
    }

    final save = MerchantPrimaryAction(
      onPressed: _saving || _saveUncertain ? null : _save,
      label: _saving ? t('儲存中…', 'Saving…') : t('儲存套餐', 'Save package'),
    );
    final theme = Theme.of(context);
    final shopName = widget.package?['shop_name'];
    final currentStatus = widget.package?['status'];
    return PopScope(
      canPop: !_current || (!_dirty && !_saving),
      onPopInvokedWithResult: (didPop, result) async {
        if (!didPop && await _canLeave() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
            title: Text(_editing
                ? t('編輯套餐', 'Edit package')
                : t('建立套餐', 'Create package'))),
        body: !_current
            ? Center(
                child: MerchantOfferEmpty(
                icon: Icons.lock_outline,
                title:
                    t('帳戶已切換，請重新開啟套餐。', 'Account changed. Reopen the package.'),
              ))
            : Form(
                key: _form,
                child: Center(
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(maxWidth: CgTheme.formMaxWidth),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(CgTheme.pageInset),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_editing &&
                              (shopName is String ||
                                  currentStatus is String)) ...[
                            Wrap(
                              spacing: CgTheme.space12,
                              runSpacing: CgTheme.space8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (shopName is String && shopName.isNotEmpty)
                                  Text(shopName,
                                      style: theme.textTheme.titleMedium),
                                if (currentStatus is String)
                                  MerchantStatusPill(
                                    active: currentStatus == 'active',
                                    label: _status(context, currentStatus),
                                    listingStatus: currentStatus,
                                  ),
                              ],
                            ),
                            const SizedBox(height: CgTheme.space12),
                          ],
                          if (!_editing) ...[
                            Container(
                              key: const ValueKey('vendor-package-templates'),
                              margin: const EdgeInsets.only(bottom: CgTheme.space12),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFFBF4),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFFEAD8BA)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.auto_awesome_mosaic_outlined,
                                          size: 16, color: Color(0xFF8A5600)),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          t('港式堂食場景一鍵套用',
                                              'Quick dining package presets'),
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF4A3310),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final tpl in [
                                        (
                                          label: t('1人工作午市餐', '1p Express Lunch'),
                                          name: '工作日單人極速午市套餐',
                                          items: '招牌主食 ×1\n是日例湯或凍熱飲 ×1',
                                          orig: '98',
                                          price: '68',
                                          stock: '50',
                                          people: '1',
                                        ),
                                        (
                                          label: t('2人精選組合餐', '2p Duo Set'),
                                          name: '人氣雙人堂食精選套餐',
                                          items: '精選主菜 ×2\n特色小食 ×1\n手打特飲 ×2',
                                          orig: '298',
                                          price: '198',
                                          stock: '40',
                                          people: '2',
                                        ),
                                        (
                                          label: t('4人聚會分享餐', '4p Feast Set'),
                                          name: '四人歡聚招牌分享盛宴',
                                          items: '招牌鍋物或烤肉拼盤 ×1\n精選熱菜 ×3\n手作甜品 ×4',
                                          orig: '788',
                                          price: '568',
                                          stock: '20',
                                          people: '4',
                                        ),
                                      ])
                                        InkWell(
                                          borderRadius: BorderRadius.circular(14),
                                          onTap: _saving
                                              ? null
                                              : () {
                                                  _name.text = tpl.name;
                                                  _items.text = tpl.items;
                                                  _original.text = tpl.orig;
                                                  _price.text = tpl.price;
                                                  _stock.text = tpl.stock;
                                                  _people.text = tpl.people;
                                                  setState(() => _dirty = true);
                                                },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 11, vertical: 7),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius: BorderRadius.circular(14),
                                              border: Border.all(
                                                  color: const Color(0xFFE3CEA8)),
                                            ),
                                            child: Text(
                                              tpl.label,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: CgColors.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  const Divider(height: 1, color: Color(0xFFEAD8BA)),
                                  const SizedBox(height: 10),
                                  InkWell(
                                    key: const ValueKey('vendor-smart-menu-toggle'),
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: _saving
                                        ? null
                                        : () => setState(
                                            () => _showSmartMenu = !_showSmartMenu),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.auto_fix_high_rounded,
                                            size: 17, color: CgColors.primary),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            t('AI 智能餐牌拆單助手 · 貼上餐牌自動計原價與條款',
                                                'Smart Menu Parser · Paste menu to auto-fill'),
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w800,
                                              color: CgColors.primary,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          _showSmartMenu
                                              ? t('收起', 'Hide')
                                              : t('展開拆單', 'Parse menu'),
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: CgColors.primary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (_showSmartMenu) ...[
                                    const SizedBox(height: 10),
                                    TextField(
                                      key: const ValueKey('vendor-smart-menu-input'),
                                      controller: _smartMenu,
                                      enabled: !_saving,
                                      minLines: 2,
                                      maxLines: 4,
                                      decoration: InputDecoration(
                                        hintText: t(
                                          r'貼上餐牌文字，例如：【雙人炭火和牛餐】鹿兒島A4和牛盛合 x1 $428；厚切牛舌芯 $128；柚子梳打 x2 $32；團購價 $498，需預約，另收原價加一',
                                          'Paste menu lines with unit prices, deal price & rules',
                                        ),
                                        filled: true,
                                        fillColor: Colors.white,
                                        isDense: true,
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        for (final sample in const [
                                          (
                                            label: '示例：雙人炭火和牛餐',
                                            raw:
                                                r'【雙人炭火和牛燒肉餐】鹿兒島A4和牛盛合 x1 $428；厚切鹽燒牛舌芯 $128；黑松露凱撒沙律 $68；日本柚子梳打 x2 $32；團購價 $498，晚市需提前預約，另收原價加一，限量 30 份',
                                          ),
                                          (
                                            label: '示例：冰室雙人下午茶',
                                            raw:
                                                r'【2人懷舊冰室下午茶】花生醬厚切西多士 $42；秘製瑞士雞翼（4隻） $38；即焗酥皮菠蘿油 x2 $16；手沖絲襪奶茶 x2 $18；團購價 $108，下午茶免預約，免收加一，限量 50 份',
                                          ),
                                        ])
                                          InkWell(
                                            borderRadius: BorderRadius.circular(12),
                                            onTap: _saving
                                                ? null
                                                : () {
                                                    _smartMenu.text = sample.raw;
                                                    _applySmartMenu(sample.raw);
                                                  },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(
                                                  horizontal: 9, vertical: 5),
                                              decoration: BoxDecoration(
                                                color: Colors.white,
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                border: Border.all(
                                                    color: const Color(0xFFE3CEA8)),
                                              ),
                                              child: Text(
                                                sample.label,
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF4A3310),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: FilledButton.icon(
                                        key: const ValueKey('vendor-smart-menu-apply'),
                                        onPressed: _saving
                                            ? null
                                            : () => _applySmartMenu(_smartMenu.text),
                                        icon: const Icon(Icons.bolt_rounded, size: 16),
                                        label: Text(t('智能拆解並填表', 'Parse & auto-fill')),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                          _PackageEditorSection(
                            title: t('套餐內容', 'Package details'),
                            children: [
                              if (!_editing) ...[
                                DropdownButtonFormField<int>(
                                  initialValue: _shopId,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                      labelText: t('商店', 'Store')),
                                  items: widget.shops
                                      .map((shop) => DropdownMenuItem<int>(
                                          value: shop['id'] as int,
                                          child: Text('${shop['name']}',
                                              overflow: TextOverflow.ellipsis)))
                                      .toList(),
                                  onChanged: _saving
                                      ? null
                                      : (value) {
                                          if (value == null) return;
                                          setState(() {
                                            _shopId = value;
                                            _dirty = true;
                                          });
                                        },
                                ),
                                const SizedBox(height: CgTheme.space12),
                              ],
                              TextFormField(
                                controller: _name,
                                enabled: !_saving,
                                maxLength: 160,
                                validator: requiredText,
                                decoration: InputDecoration(
                                    labelText: t('套餐名稱', 'Package name')),
                              ),
                              const SizedBox(height: CgTheme.space8),
                              TextFormField(
                                controller: _items,
                                enabled: !_saving,
                                minLines: 2,
                                maxLines: 5,
                                decoration: InputDecoration(
                                  labelText: t('套餐項目', 'Items'),
                                  hintText: t('每行一項，例如：主菜 ×2',
                                      'One per line, e.g. Main course ×2'),
                                  helperText: t('可留空；數量預設為 1',
                                      'Optional; quantity defaults to 1'),
                                ),
                              ),
                              const SizedBox(height: CgTheme.space12),
                              ListenableBuilder(
                                listenable: Listenable.merge([_name, _items]),
                                builder: (context, _) {
                                  final recommended = recommendHkPackageCover(
                                    _name.text,
                                    _items.text,
                                  );
                                  return Container(
                                    key: const ValueKey(
                                        'vendor-package-cover-picker'),
                                    padding: const EdgeInsets.all(11),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFFBF7),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                          color: const Color(0xFFEDE2DF)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(
                                                Icons.photo_library_outlined,
                                                size: 16,
                                                color: CgColors.primary),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                t('零算力港式高轉化封面匹配',
                                                    'Smart HK Cuisine Cover Matcher'),
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: CgColors.textPrimary,
                                                ),
                                              ),
                                            ),
                                            InkWell(
                                              key: const ValueKey(
                                                  'vendor-package-cover-auto'),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              onTap: _saving
                                                  ? null
                                                  : () {
                                                      setState(() {
                                                        _selectedCover =
                                                            recommended
                                                                .assetPath;
                                                        _coverChanged = true;
                                                        _dirty = true;
                                                      });
                                                    },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 3),
                                                decoration: BoxDecoration(
                                                  color:
                                                      const Color(0xFFFFF0EC),
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          999),
                                                ),
                                                child: Text(
                                                  t('智能配圖：${recommended.zhLabel}',
                                                      'Auto: ${recommended.enLabel}'),
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w800,
                                                    color: CgColors.primary,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: [
                                            for (final preset
                                                in kCuratedHkPackageCovers)
                                              InkWell(
                                                key: ValueKey(
                                                    'vendor-package-cover-${preset.id}'),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                onTap: _saving
                                                    ? null
                                                    : () {
                                                        setState(() {
                                                          _selectedCover =
                                                              preset.assetPath;
                                                          _coverChanged = true;
                                                          _dirty = true;
                                                        });
                                                      },
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 8,
                                                      vertical: 5),
                                                  decoration: BoxDecoration(
                                                    color: _selectedCover ==
                                                            preset.assetPath
                                                        ? const Color(
                                                            0xFFFFEFEA)
                                                        : Colors.white,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            10),
                                                    border: Border.all(
                                                      color: _selectedCover ==
                                                              preset.assetPath
                                                          ? CgColors.primary
                                                          : const Color(
                                                              0xFFE2D6D2),
                                                    ),
                                                  ),
                                                  child: Text(
                                                    t(preset.zhLabel,
                                                        preset.enLabel),
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          _selectedCover ==
                                                                  preset
                                                                      .assetPath
                                                              ? FontWeight.w800
                                                              : FontWeight.w600,
                                                      color: _selectedCover ==
                                                              preset.assetPath
                                                          ? CgColors.primary
                                                          : CgColors
                                                              .textPrimary,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        if (_selectedCover.isNotEmpty) ...[
                                          const SizedBox(height: 8),
                                          ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            child: SizedBox(
                                              height: 76,
                                              width: double.infinity,
                                              child: CatalogPhoto(
                                                url: _selectedCover,
                                                height: 76,
                                                apiBaseUrl: widget.api.baseUrl,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                          _PackageEditorSection(
                            title: t('價格與數量', 'Price and quantity'),
                            children: [
                              pair(
                                TextFormField(
                                  controller: _original,
                                  enabled: !_saving,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  validator: price,
                                  decoration: InputDecoration(
                                      labelText: t(
                                          '原價（HK\$）', 'Original price (HK\$)')),
                                ),
                                TextFormField(
                                  controller: _price,
                                  enabled: !_saving,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  validator: (value) {
                                    final problem = price(value);
                                    if (problem != null) return problem;
                                    final original =
                                        double.tryParse(_original.text);
                                    return original != null &&
                                            double.parse(value!) > original
                                        ? t('套餐價不可高於原價',
                                            'Package price cannot exceed original price')
                                        : null;
                                  },
                                  decoration: InputDecoration(
                                      labelText: t(
                                          '套餐價（HK\$）', 'Package price (HK\$)')),
                                ),
                              ),
                              const SizedBox(height: CgTheme.space12),
                              pair(
                                TextFormField(
                                  controller: _stock,
                                  enabled: !_saving,
                                  keyboardType: TextInputType.number,
                                  validator: (value) =>
                                      integer(value, allowZero: _editing),
                                  decoration: InputDecoration(
                                      labelText: t('總份數', 'Total quantity')),
                                ),
                                TextFormField(
                                  controller: _people,
                                  enabled: !_saving,
                                  keyboardType: TextInputType.number,
                                  validator: (value) => integer(value),
                                  decoration: InputDecoration(
                                      labelText: t('適用人數', 'People')),
                                ),
                              ),
                            ],
                          ),
                          MerchantPackagePricingSimulatorCard(
                            originalController: _original,
                            priceController: _price,
                            peopleController: _people,
                            stockController: _stock,
                            usageRules: _rules,
                            locked: _saving,
                            onApplySuggestedPrice: (suggested) {
                              _price.text = suggested;
                              setState(() => _dirty = true);
                            },
                          ),
                          ListenableBuilder(
                            listenable: Listenable.merge(
                                [_name, _items, _original, _price, _people]),
                            builder: (context, _) {
                              final draftTitle = _name.text.trim().isEmpty
                                  ? t('輸入名稱後即時預覽顧客票根',
                                      'Enter a package name for live preview')
                                  : t('票根預覽 · ${_name.text.trim()}',
                                      'Preview · ${_name.text.trim()}');
                              final itemCount = _items.text
                                  .split('\n')
                                  .where((e) => e.trim().isNotEmpty)
                                  .length;
                              final origVal = parsePrice(_original.text);
                              final pkgVal = parsePrice(_price.text);
                              final pax = int.tryParse(_people.text) ?? 0;
                              final hasValidPrices = origVal != null &&
                                  pkgVal != null &&
                                  pkgVal > 0 &&
                                  origVal >= pkgVal;
                              final saveAmt =
                                  hasValidPrices ? (origVal - pkgVal) : 0.0;
                              final savePct = hasValidPrices && origVal > 0
                                  ? ((saveAmt / origVal) * 100).round()
                                  : 0;
                              final perPax = pkgVal != null && pax > 0
                                  ? formatHkd(pkgVal / pax)
                                  : null;
                              return Padding(
                                padding: const EdgeInsets.only(
                                    bottom: CgTheme.space12),
                                child: ClipPath(
                                  key: const ValueKey(
                                      'vendor-package-live-preview'),
                                  clipper: const CgTicketClipper(
                                    borderRadius: 16,
                                    notchRadius: 8,
                                    verticalSplitFraction: 0.66,
                                  ),
                                  child: CustomPaint(
                                    foregroundPainter:
                                        const CgTicketBorderPainter(
                                      borderColor: Color(0xFFE7DDD2),
                                      perforationColor: Color(0xFFD5B7AC),
                                      borderRadius: 16,
                                      notchRadius: 8,
                                      verticalSplitFraction: 0.66,
                                    ),
                                    child: Material(
                                      color: Colors.white,
                                      child: Padding(
                                        padding: const EdgeInsets.all(14),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    t('CUSTOMER VIEW · 顧客視角票根預覽',
                                                        'CUSTOMER VIEW · LIVE TICKET'),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      letterSpacing: 0.6,
                                                      color: CgColors.brassGold,
                                                    ),
                                                  ),
                                                ),
                                                if (savePct > 0) ...[
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 7,
                                                        vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                          0xFFFFF1F1),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              999),
                                                    ),
                                                    child: Text(
                                                      t('慳 $savePct%',
                                                          'Save $savePct%'),
                                                      style: const TextStyle(
                                                        color: CgColors.primary,
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              draftTitle,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                                color: CgColors.editorialInk,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 4,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                Text(
                                                  pkgVal != null
                                                      ? formatHkd(pkgVal)
                                                      : 'HK\$—',
                                                  style: const TextStyle(
                                                    color: CgColors.primary,
                                                    fontSize: 18,
                                                    fontWeight: FontWeight.w900,
                                                    fontFeatures: [
                                                      FontFeature
                                                          .tabularFigures()
                                                    ],
                                                  ),
                                                ),
                                                if (origVal != null &&
                                                    pkgVal != null &&
                                                    origVal > pkgVal)
                                                  Text(
                                                    formatHkd(origVal),
                                                    style: const TextStyle(
                                                      decoration: TextDecoration
                                                          .lineThrough,
                                                      fontSize: 12,
                                                      color: CgColors
                                                          .textSecondary,
                                                    ),
                                                  ),
                                                Text(
                                                  itemCount > 0
                                                      ? t('共 $itemCount 項餐點',
                                                          '$itemCount menu items')
                                                      : t('暫未填寫餐點項目',
                                                          'No items listed yet'),
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    color:
                                                        CgColors.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 16),
                                            Row(
                                              children: [
                                                Icon(
                                                  Icons.people_outline_rounded,
                                                  size: 14,
                                                  color: perPax != null
                                                      ? CgColors.primary
                                                      : CgColors.textSecondary,
                                                ),
                                                const SizedBox(width: 5),
                                                Expanded(
                                                  child: Text(
                                                    perPax != null
                                                        ? t('人均 $perPax / 位 · 堂食團購票聯',
                                                            '$perPax / pax · Dine-in pass')
                                                        : t('填寫人數後即時計算人均價',
                                                            'Set party size to preview per-pax rate'),
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: CgColors
                                                          .textSecondary,
                                                      fontFeatures: [
                                                        FontFeature
                                                            .tabularFigures()
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                if (saveAmt > 0)
                                                  Text(
                                                    t('立省 HK\$${saveAmt.round()}',
                                                        'Save HK\$${saveAmt.round()}'),
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: Color(0xFF176836),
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
                              );
                            },
                          ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: CgTheme.space12),
                            child: OutlinedButton.icon(
                              key: const ValueKey('vendor-package-promo-copy'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: CgColors.primary,
                                side: const BorderSide(color: Color(0xFFE3C6BE)),
                                backgroundColor: const Color(0xFFFFFBF8),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 11),
                              ),
                              onPressed: _saving ? null : _openPromoCopyDialog,
                              icon: const Icon(Icons.campaign_outlined, size: 18),
                              label: Text(
                                t('一鍵生成 WhatsApp / IG 港味推廣文案',
                                    'Generate WhatsApp / IG HK promo copy'),
                                style: const TextStyle(fontWeight: FontWeight.w800),
                              ),
                            ),
                          ),
                          _PackageEditorSection(
                            title: t('有效期與退款', 'Validity and refunds'),
                            children: [
                              pair(
                                OutlinedButton.icon(
                                  onPressed:
                                      _saving ? null : () => _pickDate(true),
                                  icon:
                                      const Icon(Icons.calendar_today_outlined),
                                  label: Text(
                                      '${t('開始日期', 'Start date')} · ${_date(_from)}'),
                                ),
                                OutlinedButton.icon(
                                  onPressed:
                                      _saving ? null : () => _pickDate(false),
                                  icon: const Icon(Icons.event_outlined),
                                  label: Text(
                                      '${t('結束日期', 'End date')} · ${_date(_to)}'),
                                ),
                              ),
                              const SizedBox(height: CgTheme.space12),
                              DropdownButtonFormField<String>(
                                initialValue: _refund,
                                isExpanded: true,
                                decoration: InputDecoration(
                                    labelText: t('退款規則', 'Refund policy')),
                                items: [
                                  if (!_refundPolicies.contains(_refund))
                                    DropdownMenuItem(
                                        value: _refund,
                                        child: Text(t('原有規則（保留）',
                                            'Existing policy (preserved)'))),
                                  DropdownMenuItem(
                                      value: 'anytime',
                                      child: Text(t('未使用可退，過期自動退',
                                          'Unused or expired: refund'))),
                                  DropdownMenuItem(
                                      value: 'expiry_only',
                                      child: Text(t(
                                          '僅過期自動退', 'Refund on expiry only'))),
                                  DropdownMenuItem(
                                      value: 'non_refundable',
                                      child: Text(t('不設退款', 'Non-refundable'))),
                                ],
                                onChanged: _saving
                                    ? null
                                    : (value) {
                                        if (value == null) return;
                                        setState(() {
                                          _refund = value;
                                          _dirty = true;
                                        });
                                      },
                              ),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(t('需要預約', 'Reservation required')),
                                subtitle: _hasUnknownRules
                                    ? Text(
                                        t('部分現有使用規則不能在此修改。',
                                            'Some existing rules cannot be changed here.'),
                                      )
                                    : null,
                                value: _booking,
                                onChanged: _saving || _hasUnknownRules
                                    ? null
                                    : (value) {
                                        setState(() {
                                          _booking = value;
                                          _dirty = true;
                                        });
                                      },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
        bottomNavigationBar: !_current
            ? null
            : ColoredBox(
                color: theme.colorScheme.surface,
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.symmetric(
                      horizontal: CgTheme.space16, vertical: CgTheme.space12),
                  child: Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                      constraints:
                          const BoxConstraints(maxWidth: CgTheme.formMaxWidth),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_error case final error?)
                            Semantics(
                              liveRegion: true,
                              child: Padding(
                                padding: const EdgeInsets.only(
                                    bottom: CgTheme.space8),
                                child: Text(error,
                                    style: TextStyle(
                                        color: theme.colorScheme.error)),
                              ),
                            ),
                          if (_saveUncertain)
                            TextButton(
                              onPressed: () => Navigator.of(context)
                                  .pop({'_refresh_only': true}),
                              child: Text(t('返回並重新載入', 'Return and refresh')),
                            ),
                          save,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _PackageEditorSection extends StatelessWidget {
  const _PackageEditorSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: CgTheme.space12),
        child: Padding(
          padding: const EdgeInsets.all(CgTheme.pageInset),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
                header: true,
                child: Text(title,
                    style: Theme.of(context).textTheme.titleMedium)),
            const SizedBox(height: CgTheme.space12),
            ...children,
          ]),
        ),
      );
}
