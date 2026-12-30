import 'package:flutter/material.dart';
import '../api_client.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../models.dart';
import '../offer_decision.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import '../widgets/favorite_control.dart';
import '../widgets/shop_discovery_card.dart';
import 'packages.dart' show PackageDetailScreen;

/// Keeps one request alive across rebuilds. A changed filter supplies a new key.
class RequestView<T> extends StatefulWidget {
  const RequestView({super.key, required this.load, required this.content});
  final Future<T> Function() load;
  final Widget Function(T) content;
  @override
  State<RequestView<T>> createState() => _RequestViewState<T>();
}

class _RequestViewState<T> extends State<RequestView<T>> {
  late Future<T> request = widget.load();
  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: request,
        builder: (c, result) {
          if (result.connectionState != ConnectionState.done) {
            return const Padding(
                padding: EdgeInsets.all(16), child: SkeletonBox(height: 88));
          }
          if (result.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_off_rounded,
                      size: 40, color: CgColors.textSecondary),
                  const SizedBox(height: 10),
                  Text(c.tr('未能載入資料', 'Could not load data')),
                  const SizedBox(height: 8),
                  TextButton(
                      onPressed: () => setState(() {
                            request = widget.load();
                          }),
                      child: Text(c.tr('重試', 'Retry'))),
                ]),
              ),
            );
          }
          return widget.content(result.requireData);
        },
      );
}

class DiscoveryScreen extends StatefulWidget {
  const DiscoveryScreen(
      {super.key,
      required this.api,
      required this.onOpenSearch,
      required this.onOpenCoupon,
      this.onOpenLimited,
      this.embedded = false,
      this.scrollController});
  final ApiClient api;
  final VoidCallback onOpenSearch;
  final VoidCallback? onOpenLimited;
  final ValueChanged<Coupon> onOpenCoupon;
  final bool embedded;
  final ScrollController? scrollController;
  @override
  State<DiscoveryScreen> createState() => _DiscoveryScreenState();
}

class _DiscoveryScreenState extends State<DiscoveryScreen> {
  String? area, draftArea;
  int? category, draftCategory;
  bool? regionPanel;
  String? _mtrStation;
  Set<MealFilter> _mealFilters = {};
  void _toggleMeal(MealFilter field) => setState(() => _mealFilters = toggleMealFilter(_mealFilters, field));
  bool _availableNowOnly = false;
  String _sortBy = 'default';
  bool _freeOnly = false;
  bool _cashbackOnly = false;
  bool _compactListMode = false;
  bool _filtersCollapsed = false;
  bool _manualFilterPinned = false;
  double _lastScrollOffset = 0;
  ScrollController? _ownedScrollController;
  bool _showBackToTop = false;

  ScrollController get _scrollController =>
      widget.scrollController ?? (_ownedScrollController ??= ScrollController());

  void _onScrollChanged() {
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.offset.clamp(0.0, double.infinity);
    final visible = offset > 520;
    var nextCollapsed = _filtersCollapsed;
    var nextPinned = _manualFilterPinned;
    if (offset <= 32) {
      nextCollapsed = false;
      nextPinned = false;
    } else if (offset > 108 &&
        offset - _lastScrollOffset > 10 &&
        !_manualFilterPinned) {
      nextCollapsed = true;
    } else if (_lastScrollOffset - offset > 18 && _filtersCollapsed) {
      nextCollapsed = false;
    }
    _lastScrollOffset = offset;
    if ((visible != _showBackToTop ||
            nextCollapsed != _filtersCollapsed ||
            nextPinned != _manualFilterPinned) &&
        mounted) {
      setState(() {
        _showBackToTop = visible;
        _filtersCollapsed = nextCollapsed;
        _manualFilterPinned = nextPinned;
      });
    }
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(0);
    } else {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScrollChanged);
  }

  @override
  void didUpdateWidget(DiscoveryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      (oldWidget.scrollController ?? _ownedScrollController)
          ?.removeListener(_onScrollChanged);
      _scrollController.addListener(_onScrollChanged);
      _onScrollChanged();
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScrollChanged);
    _ownedScrollController?.dispose();
    super.dispose();
  }

  void open(bool region) => setState(() {
        draftArea = area;
        draftCategory = category;
        regionPanel = regionPanel == region ? null : region;
      });

  Widget _optionTile({
    required String title,
    required bool selected,
    required VoidCallback onTap,
    IconData? leadingIcon,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Material(
        color: selected ? const Color(0xFFFFF4F2) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? CgColors.primary : const Color(0xFFECE1DE),
            width: selected ? 1.4 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: leadingIcon == null
              ? null
              : Icon(leadingIcon,
                  size: 20,
                  color: selected ? CgColors.primary : CgColors.textSecondary),
          title: Text(
            title,
            style: TextStyle(
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? CgColors.primary : CgColors.textPrimary,
            ),
          ),
          selected: selected,
          selectedColor: CgColors.primary,
          trailing: selected
              ? Container(
                  width: 24,
                  height: 24,
                  decoration: const BoxDecoration(
                    color: CgColors.primary,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.check, size: 15, color: Colors.white),
                )
              : null,
          onTap: onTap,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFB81D24), Color(0xFFD63228)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        titleSpacing: widget.embedded ? 16 : 8,
        title: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: widget.embedded ? CgTheme.listMaxWidth : 680),
            child: SizedBox(
              height: 40,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: CgColors.textSecondary,
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                side: const BorderSide(color: Color(0xFFF3DDD9)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
              onPressed: widget.onOpenSearch,
              icon:
                  const Icon(Icons.search, size: 19, color: CgColors.primary),
              label: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  t('搜尋商戶或優惠', 'Search stores and offers'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: CgColors.textSecondary,
                  ),
                ),
              ),
            ),
            ),
          ),
        ),
        actions: [
          IconButton(
            key: const ValueKey('discovery-ask-qbot-btn'),
            tooltip: t('問 Q仔智能搵券', 'Ask Q仔 for deals'),
            onPressed: () {
              final loc = (_mtrStation?.trim().isNotEmpty == true)
                  ? _mtrStation!.trim()
                  : area?.trim();
              Navigator.of(context).pushNamed(
                '/qbot',
                arguments: {
                  'prompt': (loc != null && loc.isNotEmpty)
                      ? t('$loc有咩精選優惠？', 'Top dining deals near $loc?')
                      : t('有咩精選優惠？', 'What offers are available?'),
                  'local': true,
                  if (loc != null && loc.isNotEmpty) 'contextLabel': loc,
                },
              );
            },
            icon: const Icon(Icons.smart_toy_outlined, color: Colors.white, size: 21),
          ),
        ],
      ),
      body: Column(children: [
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.white,
            border: const Border(bottom: BorderSide(color: Color(0xFFEDE4E2))),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.start,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _filterPill(
                        label: t('地區', 'Region'),
                        active: regionPanel == true || area != null,
                        hasDropdown: true,
                        icon: Icons.place_outlined,
                        onTap: () => open(true),
                      ),
                      _filterPill(
                        label: t('分類', 'Category'),
                        active: regionPanel == false || category != null,
                        hasDropdown: true,
                        icon: Icons.category_outlined,
                        onTap: () => open(false),
                      ),
                      _filterPill(
                        label: t('附近', 'Nearby'),
                        active: false,
                        icon: Icons.near_me_outlined,
                        onTap: () => Navigator.pushNamed(context, '/nearby'),
                      ),
                      if (widget.onOpenLimited case final openLimited?)
                        _filterPill(
                          label: t('限時', 'Limited time'),
                          active: false,
                          icon: Icons.access_time,
                          onTap: openLimited,
                        ),
                      Builder(builder: (context) {
                        final activeSubFilters = _mealFilters.length +
                            (_availableNowOnly ? 1 : 0) +
                            (_mtrStation != null ? 1 : 0) +
                            (_freeOnly ? 1 : 0) +
                            (_cashbackOnly ? 1 : 0);
                        if (!_filtersCollapsed && activeSubFilters == 0) {
                          return const SizedBox.shrink();
                        }
                        return KeyedSubtree(
                          key: const ValueKey('discovery-filter-collapse-pill'),
                          child: _filterPill(
                            label: activeSubFilters > 0
                                ? t('篩選 ($activeSubFilters)',
                                    'Filters ($activeSubFilters)')
                                : t('篩選', 'Filters'),
                            active: !_filtersCollapsed || activeSubFilters > 0,
                            hasDropdown: true,
                            icon: Icons.tune_rounded,
                            onTap: () => setState(() {
                              _filtersCollapsed = !_filtersCollapsed;
                              _manualFilterPinned = !_filtersCollapsed;
                            }),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (regionPanel == null)
          ClipRect(
            child: AnimatedAlign(
              alignment: Alignment.topCenter,
              heightFactor: _filtersCollapsed ? 0.0 : 1.0,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: MealFilterChips(_mealFilters, _toggleMeal),
                  ),
                  Container(
                    width: double.infinity,
                    color: const Color(0xFFFFFBFA),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 880),
                        child: MtrAvailableNowBar(
                          availableNowOnly: _availableNowOnly,
                          onToggleAvailableNow: (v) =>
                              setState(() => _availableNowOnly = v),
                          selectedStation: _mtrStation,
                          onSelectStation: (s) =>
                              setState(() => _mtrStation = s),
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                          fadeColor: const Color(0xFFFFFBFA),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (regionPanel == null)
          Container(
            key: const ValueKey('discovery-sort-bar'),
            width: double.infinity,
            decoration: const BoxDecoration(
              color: Color(0xFFFFFBFA),
              border: Border(bottom: BorderSide(color: Color(0xFFF1E6E3))),
            ),
            padding: const EdgeInsets.fromLTRB(0, 6, 0, 8),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      for (final (key, zh, en) in const [
                        ('default', '綜合推薦', 'Top picks'),
                        ('best_value', '最抵折扣', 'Best deal'),
                        ('no_min_spend', '免低消', 'No min spend'),
                        ('low_stock', '即將搶完', 'Low stock'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => setState(() => _sortBy = key),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: _sortBy == key
                                    ? const Color(0xFF3A2B29)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: _sortBy == key
                                      ? const Color(0xFF3A2B29)
                                      : CgColors.warmBorder,
                                ),
                              ),
                              child: Text(
                                t(zh, en),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _sortBy == key
                                      ? Colors.white
                                      : CgColors.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () =>
                              setState(() => _freeOnly = !_freeOnly),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: _freeOnly
                                  ? const Color(0xFFFFF1F1)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: _freeOnly
                                    ? CgColors.primary
                                    : CgColors.warmBorder,
                              ),
                            ),
                            child: Text(
                              t('免費領取', 'Free only'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _freeOnly
                                    ? CgColors.primary
                                    : CgColors.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (cashbackEnabled)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () =>
                                setState(() => _cashbackOnly = !_cashbackOnly),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: _cashbackOnly
                                    ? const Color(0xFFE7F6EE)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: _cashbackOnly
                                      ? const Color(0xFF178046)
                                      : CgColors.warmBorder,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.savings_outlined,
                                    size: 13,
                                    color: _cashbackOnly
                                        ? const Color(0xFF116435)
                                        : CgColors.textSecondary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    t('可賺返現', 'Cashback'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: _cashbackOnly
                                          ? const Color(0xFF116435)
                                          : CgColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      InkWell(
                        key: const ValueKey('discovery-view-toggle'),
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(
                            () => _compactListMode = !_compactListMode),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: _compactListMode
                                ? CgColors.editorialInk
                                : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: _compactListMode
                                  ? CgColors.editorialInk
                                  : CgColors.warmBorder,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _compactListMode
                                    ? Icons.grid_view_rounded
                                    : Icons.view_agenda_outlined,
                                size: 13,
                                color: _compactListMode
                                    ? Colors.white
                                    : CgColors.textSecondary,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _compactListMode
                                    ? t('雙列票格', 'Grid view')
                                    : t('單列食誌', 'List view'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _compactListMode
                                      ? Colors.white
                                      : CgColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (regionPanel == null && (area != null || category != null))
          Container(
            width: double.infinity,
            color: const Color(0xFFFFF8F6),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (area != null)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: const Color(0xFFFFF1F1),
                              side: const BorderSide(color: Color(0xFFF3CECA)),
                              label: Text(area!,
                                  style: const TextStyle(
                                      color: CgColors.primary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700)),
                              onDeleted: () => setState(() => area = null),
                            ),
                          if (category != null)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: const Color(0xFFFFF1F1),
                              side: const BorderSide(color: Color(0xFFF3CECA)),
                              label: Text(t('已選分類', 'Category active'),
                                  style: const TextStyle(
                                      color: CgColors.primary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700)),
                              onDeleted: () => setState(() => category = null),
                            ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        area = null;
                        category = null;
                      }),
                      child: Text(t('重設', 'Reset')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (regionPanel != null) ...[
          Expanded(
              child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: regionPanel!
                  ? ListView(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      children: [
                        for (final entry in <String?, String>{
                          null: t('不限', 'No Limit'),
                          '香港': t('香港', 'Hong Kong'),
                          '九龍': t('九龍', 'Kowloon'),
                          '新界': t('新界', 'New Territories')
                        }.entries)
                          _optionTile(
                            title: entry.value,
                            selected: draftArea == entry.key,
                            leadingIcon: entry.key == null
                                ? Icons.public_rounded
                                : Icons.location_city_rounded,
                            onTap: () => setState(() => draftArea = entry.key),
                          ),
                      ],
                    )
                  : RequestView(
                      load: () => widget.api.get('/new-filter-details'),
                      content: (data) => ListView(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            children: [
                              for (final row in [
                                {'id': null, 'name': t('不限', 'No Limit')},
                                ...data['categories'] as List
                              ])
                                _optionTile(
                                  title: '${row['name']}',
                                  selected: row['id'] == draftCategory,
                                  leadingIcon: row['id'] == null
                                      ? Icons.apps_rounded
                                      : Icons.local_offer_outlined,
                                  onTap: () => setState(
                                      () => draftCategory = row['id']),
                                ),
                            ],
                          )),
            ),
          )),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              border: const Border(top: BorderSide(color: Color(0xFFEDE2DF))),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 8,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: SafeArea(
                top: false,
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 880),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 10),
                      child: Row(children: [
                        Expanded(
                          child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 44),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(22)),
                              ),
                              onPressed: () =>
                                  setState(() => regionPanel = null),
                              child: Text(t('取消', 'Cancel'))),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: CgColors.primary,
                                minimumSize: const Size(0, 44),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(22)),
                              ),
                              onPressed: () => setState(() {
                                    area = draftArea;
                                    category = draftCategory;
                                    regionPanel = null;
                                  }),
                              child: Text(t('確定', 'Confirm'))),
                        ),
                      ]),
                    ),
                  ),
                )),
          ),
        ] else
          Expanded(
              child: Stack(
            children: [
              Center(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: CouponResults(
                          key: ValueKey((area, category)),
                          api: widget.api,
                          scrollController: _scrollController,
                          availableNowOnly: _availableNowOnly,
                          mtrStation: _mtrStation,
                          mealFilters: _mealFilters, onMealToggle: _toggleMeal,
                          sortBy: _sortBy,
                          freeOnly: _freeOnly,
                          cashbackOnly: _cashbackOnly,
                          compactListMode: _compactListMode,
                          onRelaxFilter: (field) => setState(() {
                            if (field == 'now') _availableNowOnly = false;
                            if (field == 'free') _freeOnly = false;
                            if (field == 'cashback') _cashbackOnly = false;
                          }),
                          load: () => widget.api
                              .classification(categoryId: category, area: area),
                          onOpenCoupon: widget.onOpenCoupon))),
              Positioned(
                right: 16,
                bottom: 16,
                child: Builder(builder: (context) {
                  final reduceMotion = MediaQuery.disableAnimationsOf(context);
                  return IgnorePointer(
                    ignoring: !_showBackToTop,
                    child: AnimatedOpacity(
                      opacity: _showBackToTop ? 1.0 : 0.0,
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: AnimatedScale(
                        scale: _showBackToTop ? 1.0 : 0.88,
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: Semantics(
                          button: true,
                          label: t('返回頂部', 'Back to top'),
                          child: Tooltip(
                            message: t('返回頂部', 'Back to top'),
                            child: Material(
                              key: const ValueKey('discovery-back-to-top'),
                              color: Colors.white,
                              elevation: 3,
                              shadowColor: Colors.black.withValues(alpha: 0.14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                                side: const BorderSide(
                                    color: CgColors.warmBorder),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: _scrollToTop,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 9),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.arrow_upward_rounded,
                                          size: 17, color: CgColors.primary),
                                      const SizedBox(width: 4),
                                      Text(
                                        t('頂部', 'Top'),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          color: CgColors.textPrimary,
                                        ),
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
                }),
              ),
            ],
          )),
      ]),
    );
  }

  Widget _filterPill({
    required String label,
    required bool active,
    bool hasDropdown = false,
    IconData? icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7.5),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFFFF1F1) : const Color(0xFFF8F5F4),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? CgColors.primary : const Color(0xFFE6DDD9),
            width: active ? 1.2 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon,
                  size: 15,
                  color: active ? CgColors.primary : CgColors.textSecondary),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                color: active ? CgColors.primary : CgColors.textPrimary,
              ),
            ),
            if (hasDropdown) ...[
              const SizedBox(width: 2),
              Icon(Icons.keyboard_arrow_down_rounded,
                  size: 17,
                  color: active ? CgColors.primary : CgColors.textSecondary),
            ],
          ],
        ),
      ),
    );
  }
}

class CouponResults extends StatelessWidget {
  const CouponResults({
    super.key,
    required this.api,
    required this.load,
    required this.onOpenCoupon,
    this.scrollController,
    this.availableNowOnly = false,
    this.mtrStation,
    this.sortBy = 'default',
    this.freeOnly = false,
    this.cashbackOnly = false,
    this.compactListMode = false,
    this.onRelaxFilter,
    this.mealFilters = const {}, this.onMealToggle,
  });
  final ApiClient api;
  final Future<List<dynamic>> Function() load;
  final ValueChanged<Coupon> onOpenCoupon;
  final ScrollController? scrollController;
  final bool availableNowOnly;
  final String? mtrStation;
  final String sortBy;
  final bool freeOnly;
  final bool cashbackOnly;
  final bool compactListMode;
  final ValueChanged<String>? onRelaxFilter;
  final Set<MealFilter> mealFilters;
  final ValueChanged<MealFilter>? onMealToggle;

  static double _dealScore(Coupon c) {
    if (c.comparableOriginalPrice != null &&
        c.discountPrice != null &&
        c.comparableOriginalPrice! > 0) {
      return ((c.comparableOriginalPrice! - c.discountPrice!) /
              c.comparableOriginalPrice!) *
          100.0;
    }
    if (c.type == 'Discount' && c.percentage != null) {
      return (100.0 - c.percentage!).clamp(0, 99);
    }
    if (c.type == 'Cash' && c.cashAmount != null) {
      return c.cashAmount!;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) => RequestView(
      load: load,
      content: (rawRows) {
        final nearby = rawRows.whereType<Map<String, dynamic>>().map(Coupon.fromJson)
            .where((c) => mtrStation == null || matchesMtrStation(c, mtrStation!)).toList();
        final checks = <String, bool Function(Coupon)>{
          if (availableNowOnly) 'now': (c) => isCouponAvailableNowHk(c),
          if (freeOnly) 'free': (c) => !c.isPaid,
          if (cashbackOnly) 'cashback': (c) => c.cashbackEligible,
        };
        bool matches(Coupon c, [String? ignore]) => checks.entries.every((e) => e.key == ignore || e.value(c));
        final candidates = nearby.where((c) => matches(c)).toList();
        final coupons = candidates.where((c) => c.decision.matches(mealFilters)).toList();
        final relax = coupons.isEmpty ? relaxation(mealFilters, candidates.map((c) => c.decision)) : null;
        if (sortBy == 'best_value') {
          coupons.sort((a, b) => _dealScore(b).compareTo(_dealScore(a)));
        } else if (sortBy == 'no_min_spend') {
          coupons.sort((a, b) => a.minSpend.compareTo(b.minSpend));
        } else if (sortBy == 'low_stock') {
          coupons.sort((a, b) {
            final ar = a.remaining > 0 ? a.remaining : 999999;
            final br = b.remaining > 0 ? b.remaining : 999999;
            return ar.compareTo(br);
          });
        }
        if (coupons.isEmpty) {
          final filteredEmpty = rawRows.isNotEmpty &&
              (mealFilters.isNotEmpty || availableNowOnly ||
                  mtrStation != null ||
                  freeOnly ||
                  cashbackOnly);
          final other = relax != null ? null : checks.keys.where((field) => nearby.any(
              (c) => matches(c, field) && c.decision.matches(mealFilters))).firstOrNull;
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFF1F1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.confirmation_number_outlined,
                        size: 30, color: CgColors.primary),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    filteredEmpty
                        ? context.tr('此站點或時段暫無可用優惠',
                            'No matching offers at this station or time')
                        : context.tr('找不到優惠券！', 'Coupon Not Found!'),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: CgColors.textSecondary,
                    ),
                  ),
                  if (relax != null && onMealToggle != null) RelaxMealFilter(relax, onMealToggle!),
                  if (other != null && onRelaxFilter != null)
                    TextButton(key: const ValueKey('offer-relax-one'),
                      onPressed: () => onRelaxFilter!(other),
                      child: Text(switch (other) {
                        'now' => context.tr('包括稍後時段', 'Include later times'),
                        'free' => context.tr('包括付費券', 'Include paid offers'),
                        _ => context.tr('包括無返現優惠', 'Include offers without cashback'),
                      })),
                ],
              ),
            ),
          );
        }
        Widget card(int index, {bool compact = false}) {
          final coupon = coupons[index];
          return FavoriteControl(
            key: ValueKey(coupon.id),
            api: api,
            id: coupon.id,
            initial: coupon.isFavorite,
            builder: (favorite, onFavorite) => CouponCard(
              coupon: coupon,
              compact: compact,
              isFavorite: favorite,
              onFavorite: onFavorite,
              onTap: () => onOpenCoupon(coupon),
            ),
          );
        }

        // Each row grows to fit its contents, including long translated copy
        // and larger system text. Rows are built lazily as the user scrolls.
        if (compactListMode) {
          return ListView.builder(
            controller: scrollController,
            cacheExtent: 640,
            padding: const EdgeInsets.all(12),
            itemCount: coupons.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(
                    context.tr(
                      '找到 ${coupons.length} 張精選優惠',
                      '${coupons.length} curated deals found',
                    ),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: CgColors.textSecondary,
                    ),
                  ),
                );
              }
              return card(index - 1, compact: true);
            },
          );
        }
        return LayoutBuilder(builder: (context, constraints) {
          final columns =
              ((constraints.maxWidth - 16) / 230).floor().clamp(2, 5);
          final rowCount = (coupons.length + columns - 1) ~/ columns;
          return ListView.builder(
            controller: scrollController,
            cacheExtent: 640,
            padding: const EdgeInsets.all(12),
            itemCount: rowCount + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(
                    context.tr(
                      '找到 ${coupons.length} 張精選優惠',
                      '${coupons.length} curated deals found',
                    ),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: CgColors.textSecondary,
                    ),
                  ),
                );
              }
              final row = index - 1;
              final first = row * columns;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: IntrinsicHeight(
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < columns; i++) ...[
                          if (i > 0) const SizedBox(width: 10),
                          Expanded(
                              child: first + i < coupons.length
                                  ? card(first + i)
                                  : const SizedBox()),
                        ],
                      ]),
                ),
              );
            },
          );
        });
      });
}

class BranchResults extends StatelessWidget {
  const BranchResults(
      {super.key,
      required this.api,
      required this.shopId,
      this.openShop,
      required this.onOpenCoupon,
      required this.keyword});
  final ApiClient api;
  final int shopId;
  final VoidCallback? openShop;
  final ValueChanged<Coupon> onOpenCoupon;
  final String keyword;
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: AppBar(title: Text(context.tr('分店', 'Branches'))),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: RequestView(
                load: () => api
                    .get('/get-nearest-branchs', query: {'shop_id': '$shopId'}),
                content: (data) => ListView(
                      padding: const EdgeInsets.all(14),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
                          child: Row(
                            children: [
                              const Icon(Icons.storefront_rounded,
                                  size: 20, color: CgColors.primary),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(keyword,
                                    style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800)),
                              ),
                            ],
                          ),
                        ),
                        if ((data['branches'] as List).isEmpty)
                          Center(
                              child: Text(
                                  context.tr('找不到分店', 'No branches found'))),
                        for (final row in data['branches'])
                          Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            elevation: 0,
                            color: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side:
                                  const BorderSide(color: Color(0xFFEDE2DF)),
                            ),
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              child: OfferBranchTile(
                                api: api,
                                branch: OfferBranch.fromJson(row),
                                openShop: openShop,
                                onOpenCoupon: onOpenCoupon,
                              ),
                            ),
                          ),
                      ],
                    )),
          ),
        ),
      );
}

class OfferBranchTile extends StatelessWidget {
  const OfferBranchTile({
    super.key,
    required this.api,
    required this.branch,
    this.onOpenCoupon,
    this.openShop,
    this.launchMap,
  });

  final ApiClient api;
  final OfferBranch branch;
  final ValueChanged<Coupon>? onOpenCoupon;
  final VoidCallback? openShop;
  final ValueChanged<Uri>? launchMap;

  @override
  Widget build(BuildContext context) {
    final openCoupon = onOpenCoupon;
    final map = branch.mapUri;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: const Color(0xFFFFF3F1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.store_outlined,
            size: 18, color: CgColors.primary),
      ),
      title: Text(branch.name,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
      subtitle: branch.address.isEmpty
          ? null
          : Text(branch.address,
              style: const TextStyle(
                  fontSize: 12, color: CgColors.textSecondary)),
      onTap: branch.id <= 0 || openCoupon == null
          ? null
          : () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => BranchOffersScreen(
                  api: api,
                  branch: branch,
                  openShop: openShop,
                  onOpenCoupon: openCoupon,
                ),
              )),
      trailing: map == null
          ? (openCoupon != null && branch.id > 0
              ? const Icon(Icons.chevron_right, color: CgColors.textSecondary)
              : null)
          : IconButton(
              tooltip:
                  context.tr('分店地圖：${branch.name}', 'Map: ${branch.name}'),
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xFFFFF3F1),
                foregroundColor: CgColors.primary,
                minimumSize: const Size(36, 36),
              ),
              icon: const Icon(Icons.directions_outlined, size: 18),
              onPressed: () {
                if (launchMap case final launch?) {
                  launch(map);
                } else {
                  openShopMap(context, map);
                }
              },
            ),
    );
  }
}

class BranchOffersScreen extends StatelessWidget {
  const BranchOffersScreen({
    super.key,
    required this.api,
    required this.branch,
    this.openShop,
    required this.onOpenCoupon,
  });

  final ApiClient api;
  final OfferBranch branch;
  final VoidCallback? openShop;
  final ValueChanged<Coupon> onOpenCoupon;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: AppBar(title: Text(branch.name)),
        body: RequestView(
          load: () =>
              api.get('/branch-details', query: {'branch_id': '${branch.id}'}),
          content: (details) {
            final location = OfferBranch.fromJson(details);
            final address =
                location.address.isEmpty ? branch.address : location.address;
            final phone = details['phone'] as String? ?? '';
            final map = location.mapUri ?? branch.mapUri;
            final coupons = (details['coupons'] as List? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(Coupon.fromJson)
                .toList();
            final packages = (details['packages'] as List? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(Package.fromJson)
                .toList();
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: ListView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  children: [
                    if (address.isNotEmpty || phone.isNotEmpty)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        elevation: 0,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: Color(0xFFEDE2DF)),
                        ),
                        child: ListTile(
                          leading: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF3F1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.location_on_outlined,
                                color: CgColors.primary, size: 20),
                          ),
                          title: Text(address.isEmpty ? phone : address,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: address.isNotEmpty && phone.isNotEmpty
                              ? Text(phone)
                              : null,
                          trailing: map != null
                              ? IconButton(
                                  tooltip: context.tr('地圖導航', 'Directions'),
                                  style: IconButton.styleFrom(
                                    backgroundColor: const Color(0xFFFFF3F1),
                                    foregroundColor: CgColors.primary,
                                  ),
                                  icon: const Icon(Icons.directions_outlined),
                                  onPressed: () => openShopMap(context, map),
                                )
                              : null,
                        ),
                      ),
                    if (openShop != null)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        elevation: 0,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: Color(0xFFEDE2DF)),
                        ),
                        child: ListTile(
                          leading: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF3F1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.storefront,
                                color: CgColors.primary, size: 20),
                          ),
                          title: Text(
                              context.tr(
                                  '商戶詳情及優惠', 'Merchant details and offers'),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: openShop,
                        ),
                      ),
                    if (coupons.isEmpty && packages.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 16),
                        child: Text(context.tr('此分店暫時沒有可用優惠。',
                            'This branch has no available offers right now.')),
                      ),
                    if (coupons.isNotEmpty)
                      SectionHeader(
                          title:
                              context.tr('此分店優惠券', 'Coupons at this branch')),
                    for (final coupon in coupons)
                      CouponCard(
                        coupon: coupon,
                        compact: true,
                        branchName: branch.name,
                        onTap: () => onOpenCoupon(coupon),
                      ),
                    if (packages.isNotEmpty)
                      SectionHeader(
                          title:
                              context.tr('此分店套餐', 'Packages at this branch')),
                    for (final package in packages)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        clipBehavior: Clip.antiAlias,
                        elevation: 0,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: Color(0xFFEDE2DF)),
                        ),
                        child: InkWell(
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                  builder: (_) => PackageDetailScreen(
                                      api: api, packageId: package.id))),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: SizedBox(
                                    width: 64,
                                    height: 58,
                                    child: CatalogPhoto(url: package.image),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(package.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14.5)),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${formatHkd(package.packagePrice)}'
                                        '${package.personCount > 0 ? ' · 人均 HK\$${package.payablePerPerson.toStringAsFixed(2)}/位' : ''}',
                                        style: const TextStyle(
                                          color: CgColors.primary,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_right,
                                    color: CgColors.textSecondary),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );
}
