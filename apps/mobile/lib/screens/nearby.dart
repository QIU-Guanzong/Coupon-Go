import 'package:flutter/material.dart';

import '../api_client.dart';
import '../discovery_location.dart';
import '../language.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import '../widgets/shop_discovery_card.dart';
import 'customer.dart';
import 'discovery.dart' show BranchOffersScreen, BranchResults;

enum _NearbyView { list, map }

enum _NearbySort { distance, rating, newest }

class NearbyScreen extends StatefulWidget {
  const NearbyScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyScreenState extends State<NearbyScreen> {
  static const _presets = {
    '中環': (22.2845, 114.1580),
    '旺角': (22.3190, 114.1694),
    '沙田': (22.3828, 114.1882),
    '尖沙咀': (22.2976, 114.1722),
    '銅鑼灣': (22.2804, 114.1858),
    '灣仔': (22.2775, 114.1731),
    '觀塘': (22.3121, 114.2263),
  };

  double _lat = 22.2845;
  double _lng = 114.1580;
  String? _anchorRegion = '中環';
  int _anchorRevision = 0;
  double _radiusKm = 5;
  List<Shop> _shops = [];
  bool _loading = false;
  int _loadGeneration = 0;
  String? _error;
  (int, int?)? _selectedLocation;
  bool _locating = false;
  _NearbyView _view = _NearbyView.list;
  _NearbySort _sort = _NearbySort.distance;
  int? _categoryId;
  bool _offersOnly = false;
  bool _walkableOnly = false;

  @override
  void initState() {
    super.initState();
    widget.api.reviewSubmitted.addListener(_onReview);
    _load();
  }

  @override
  void didUpdateWidget(covariant NearbyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.api, widget.api)) return;
    oldWidget.api.reviewSubmitted.removeListener(_onReview);
    widget.api.reviewSubmitted.addListener(_onReview);
    _shops = [];
    _load();
  }

  @override
  void dispose() {
    widget.api.reviewSubmitted.removeListener(_onReview);
    super.dispose();
  }

  void _onReview() {
    final shopId = widget.api.reviewSubmitted.value?.shopId;
    if (_shops.any((shop) => shop.id == shopId)) _load();
  }

  Future<void> _load() async {
    // Area, radius and sort can change while a previous request is in flight.
    // Only the newest request owns the results, error and loading state.
    final generation = ++_loadGeneration;
    bool isCurrent() => mounted && generation == _loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.api.nearbyShops(
          lat: _lat,
          lng: _lng,
          radiusKm: _radiusKm,
          sort: _sort.name,
          byBranch: true);
      if (!isCurrent()) return;
      final rows = data['shops'];
      if (rows is! List) throw const FormatException('Missing nearby shops');
      final shops =
          rows.map((e) => Shop.fromJson(e as Map<String, dynamic>)).toList();
      setState(() => _shops = shops);
    } catch (_) {
      if (isCurrent()) {
        setState(() {
          _shops = [];
          _error = context.tr(
              '網絡不穩定，請重試', 'Could not load nearby shops. Try again.');
        });
      }
    } finally {
      if (isCurrent()) setState(() => _loading = false);
    }
  }

  Future<void> _requestLocation() async {
    if (_locating) return;
    final generation = _anchorRevision;
    setState(() => _locating = true);
    try {
      final position = await findDiscoveryPosition();
      if (!mounted || generation != _anchorRevision) return;
      if (position != null) {
        setState(() {
          _lat = position.lat;
          _lng = position.lng;
          _anchorRegion = null;
          _selectedLocation = null;
        });
        await _load();
        return;
      }
    } catch (_) {
      // Manual district selection stays available when the OS cannot locate.
    } finally {
      if (mounted) setState(() => _locating = false);
    }
    if (mounted && generation == _anchorRevision) {
      showCgToast(
          context,
          context.tr('未能取得位置，可手動選擇地區。',
              'Location is unavailable. Choose a district instead.'));
    }
  }

  void _openCoupon(Coupon coupon) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => CouponDetailScreen(
        api: widget.api,
        coupon: coupon,
        loadPublicDetails: true,
      ),
    ));
  }

  void _openShop(Shop shop) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ShopDetailScreen(
        api: widget.api,
        shop: shop,
        onOpenCoupon: _openCoupon,
      ),
    ));
  }

  void _openBranch(Shop shop, OfferBranch branch) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BranchOffersScreen(
        api: widget.api,
        branch: branch,
        openShop: () => _openShop(shop),
        onOpenCoupon: _openCoupon,
      ),
    ));
  }

  Widget _shopCard(Shop shop) => RepaintBoundary(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: ShopDiscoveryCard(
            shop: shop,
            apiBaseUrl: widget.api.baseUrl,
            nearby: true,
            onOpen: () {
              if (shop.nearbyBranch case final branch?) {
                _openBranch(shop, branch);
              } else {
                _openShop(shop);
              }
            },
            onOpenBranches: shop.nearbyBranch == null && shop.branchCount > 0
                ? () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => BranchResults(
                        api: widget.api,
                        shopId: shop.id,
                        keyword: shop.name,
                        openShop: () => _openShop(shop),
                        onOpenCoupon: _openCoupon,
                      ),
                    ))
                : null,
            selected: shop.nearbyKey == _selectedLocation,
          ),
        ),
      );

  Widget _emptyState() {
    final t = context.tr;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(
                color: Color(0xFFFFF1F1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.explore_off_outlined,
                  color: CgColors.primary, size: 28),
            ),
            const SizedBox(height: 12),
            Text(
              _walkableOnly
                  ? t('步行 10 分鐘內暫無商戶', 'No shops within a 10-min walk')
                  : _offersOnly
                      ? t('此範圍內暫無可用優惠', 'No available offers in this area')
                      : t('此範圍內暫無商戶', 'No shops in this area'),
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: CgColors.textSecondary),
            ),
            const SizedBox(height: 14),
            if (_walkableOnly)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size(160, 42),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(21))),
                  onPressed: () => setState(() {
                    _walkableOnly = false;
                    _selectedLocation = null;
                  }),
                  child: Text(t('顯示全部距離', 'Show all distances')),
                ),
              ),
            if (_radiusKm < 10)
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    minimumSize: const Size(180, 46),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(23))),
                onPressed: () {
                  setState(() => _radiusKm = 10);
                  _load();
                },
                child: Text(t('擴大範圍至 10 公里', 'Expand to 10 km')),
              ),
          ],
        ),
      ),
    );
  }

  Widget _errorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.wifi_off_rounded,
                size: 42, color: CgColors.textSecondary),
            const SizedBox(height: 10),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  minimumSize: const Size(140, 44),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22))),
              onPressed: _load,
              child: Text(context.tr('重試', 'Retry')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loadingState() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: const [
        SkeletonBox(height: 96),
        SizedBox(height: 8),
        SkeletonBox(height: 96),
        SizedBox(height: 8),
        SkeletonBox(height: 96),
      ],
    );
  }

  Widget _dropdownPill({required Widget child}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      height: 36,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE6DBD8)),
      ),
      alignment: Alignment.center,
      child: DropdownButtonHideUnderline(child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final categories = {
      for (final shop in _shops)
        if (shop.categoryId case final id?)
          if (shop.categoryName.isNotEmpty) id: shop.categoryName,
    };
    final filter = categories.containsKey(_categoryId) ? _categoryId : null;
    final shops = _shops
        .where((shop) =>
            (filter == null || shop.categoryId == filter) &&
            (!_offersOnly || shop.hasCoupon || shop.hasPackage) &&
            (!_walkableOnly ||
                (shop.distanceKm != null && shop.distanceKm! <= 0.85)))
        .toList();
    final selectedShop =
        shops.where((shop) => shop.nearbyKey == _selectedLocation).firstOrNull;
    final anchor = _anchorRegion;

    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: AppBar(title: Text(t('附近商戶', 'Nearby shops'))),
      body: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Column(
                children: [
                  Container(
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border:
                          Border(bottom: BorderSide(color: Color(0xFFEDE2DF))),
                    ),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 12, 6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF8F6),
                              borderRadius: BorderRadius.circular(14),
                              border:
                                  Border.all(color: const Color(0xFFF3DFDC)),
                            ),
                            child: Row(children: [
                              Container(
                                width: 30,
                                height: 30,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFEAE8),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Icon(
                                  anchor == null
                                      ? Icons.gps_fixed_rounded
                                      : Icons.place_rounded,
                                  size: 17,
                                  color: CgColors.primary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                  child: Text(
                                      anchor == null
                                          ? t('距離以我的位置為起點',
                                              'Distances from my location')
                                          : t('距離以所選地區 $anchor 為起點',
                                              'Distances from selected area: $anchor'),
                                      style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: CgColors.textPrimary))),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: _locating ? null : _requestLocation,
                                tooltip: t('使用我的位置', 'Use my location'),
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  side: const BorderSide(
                                      color: Color(0xFFEBD9D6)),
                                ),
                                icon: _locating
                                    ? const SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2))
                                    : const Icon(Icons.my_location,
                                        size: 18, color: CgColors.primary),
                              ),
                            ]),
                          ),
                        ),
                        SizedBox(
                          height: 42,
                          child: Stack(
                            children: [
                              ListView.separated(
                                scrollDirection: Axis.horizontal,
                                padding:
                                    const EdgeInsets.fromLTRB(14, 0, 26, 0),
                                itemCount: _presets.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(width: 8),
                                itemBuilder: (_, index) {
                                  final entry = _presets.entries.elementAt(index);
                                  final isSel = anchor == entry.key;
                                  return ChoiceChip(
                                    showCheckmark: false,
                                    selectedColor: CgColors.primary,
                                    backgroundColor: const Color(0xFFF8F5F4),
                                    side: BorderSide(
                                      color: isSel
                                          ? CgColors.primary
                                          : const Color(0xFFE6DBD8),
                                    ),
                                    labelStyle: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isSel
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      color: isSel
                                          ? Colors.white
                                          : CgColors.textPrimary,
                                    ),
                                    label: Text(entry.key),
                                    selected: isSel,
                                    onSelected: (selected) {
                                      if (!selected) return;
                                      setState(() {
                                        _lat = entry.value.$1;
                                        _lng = entry.value.$2;
                                        _anchorRegion = entry.key;
                                        _anchorRevision++;
                                        _selectedLocation = null;
                                      });
                                      _load();
                                    },
                                  );
                                },
                              ),
                              Positioned(
                                right: 0,
                                top: 0,
                                bottom: 0,
                                width: 22,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.centerLeft,
                                        end: Alignment.centerRight,
                                        colors: [
                                          Colors.white.withValues(alpha: 0),
                                          Colors.white,
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                  if (!_loading && _error == null && shops.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                      child: Row(
                        children: [
                          const Icon(Icons.radar_rounded,
                              size: 14, color: CgColors.primary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              t(
                                '找到 ${shops.length} 間附近商戶 · ${shops.where((s) => s.hasCoupon || s.hasPackage).length} 間有優惠',
                                '${shops.length} nearby shops · ${shops.where((s) => s.hasCoupon || s.hasPackage).length} with offers',
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: CgColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _dropdownPill(
                                child: DropdownButton<double>(
                                  value: _radiusKm,
                                  isDense: true,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: CgColors.textPrimary),
                                  onChanged: (value) {
                                    if (value == null || value == _radiusKm) {
                                      return;
                                    }
                                    setState(() => _radiusKm = value);
                                    _load();
                                  },
                                  items: [
                                    for (final radius in const [
                                      1.0,
                                      3.0,
                                      5.0,
                                      10.0
                                    ])
                                      DropdownMenuItem(
                                          value: radius,
                                          child: Text(t(
                                              '${radius.toInt()} 公里',
                                              '${radius.toInt()} km'))),
                                  ],
                                ),
                              ),
                              _dropdownPill(
                                child: DropdownButton<_NearbySort>(
                                  value: _sort,
                                  isDense: true,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: CgColors.textPrimary),
                                  onChanged: (value) {
                                    if (value == null || value == _sort) return;
                                    setState(() => _sort = value);
                                    _load();
                                  },
                                  items: [
                                    DropdownMenuItem(
                                        value: _NearbySort.distance,
                                        child: Text(t('距離最近', 'Nearest'))),
                                    DropdownMenuItem(
                                        value: _NearbySort.rating,
                                        child: Text(t('評分最高', 'Top rated'))),
                                    DropdownMenuItem(
                                        value: _NearbySort.newest,
                                        child: Text(t('最新', 'Newest'))),
                                  ],
                                ),
                              ),
                              FilterChip(
                                visualDensity: VisualDensity.compact,
                                selectedColor: const Color(0xFFFFEAE8),
                                checkmarkColor: CgColors.primary,
                                side: BorderSide(
                                  color: _offersOnly
                                      ? CgColors.primary
                                      : const Color(0xFFE6DBD8),
                                ),
                                labelStyle: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: _offersOnly
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: _offersOnly
                                      ? CgColors.primary
                                      : CgColors.textPrimary,
                                ),
                                label: Text(t('有可用優惠', 'Available offers')),
                                selected: _offersOnly,
                                onSelected: (selected) {
                                  setState(() {
                                    _offersOnly = selected;
                                    _selectedLocation = null;
                                  });
                                },
                              ),
                              FilterChip(
                                key: const ValueKey('nearby-walkable-chip'),
                                visualDensity: VisualDensity.compact,
                                selectedColor: const Color(0xFFE7F6EE),
                                checkmarkColor: const Color(0xFF176836),
                                side: BorderSide(
                                  color: _walkableOnly
                                      ? const Color(0xFF176836)
                                      : const Color(0xFFE6DBD8),
                                ),
                                labelStyle: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: _walkableOnly
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: _walkableOnly
                                      ? const Color(0xFF176836)
                                      : CgColors.textPrimary,
                                ),
                                label: Text(t('步行 10 分鐘內', 'Within 10 min walk')),
                                selected: _walkableOnly,
                                onSelected: (selected) {
                                  setState(() {
                                    _walkableOnly = selected;
                                    _selectedLocation = null;
                                  });
                                },
                              ),
                              SegmentedButton<_NearbyView>(
                                style: SegmentedButton.styleFrom(
                                    visualDensity: VisualDensity.compact),
                                showSelectedIcon: false,
                                segments: [
                                  ButtonSegment(
                                      value: _NearbyView.list,
                                      icon: const Icon(Icons.list, size: 18),
                                      tooltip: t('列表', 'List')),
                                  ButtonSegment(
                                      value: _NearbyView.map,
                                      icon: const Icon(Icons.map_outlined,
                                          size: 18),
                                      tooltip: t('位置圖', 'Locations')),
                                ],
                                selected: {_view},
                                onSelectionChanged: (value) =>
                                    setState(() => _view = value.first),
                              ),
                            ],
                          ),
                        ),
                        if (categories.isNotEmpty) ...[
                          const SizedBox(height: 6),
                  if (!_loading && _error == null && shops.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                      child: Row(
                        children: [
                          const Icon(Icons.radar_rounded,
                              size: 14, color: CgColors.primary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              t(
                                '找到 ${shops.length} 間附近商戶 · ${shops.where((s) => s.hasCoupon || s.hasPackage).length} 間有優惠',
                                '${shops.length} nearby shops · ${shops.where((s) => s.hasCoupon || s.hasPackage).length} with offers',
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: CgColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                          SizedBox(
                            height: 38,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              children: [
                                ChoiceChip(
                                    visualDensity: VisualDensity.compact,
                                    showCheckmark: false,
                                    selectedColor: CgColors.primary,
                                    labelStyle: TextStyle(
                                      fontSize: 12,
                                      color: filter == null
                                          ? Colors.white
                                          : CgColors.textPrimary,
                                    ),
                                    label: Text(t('全部分類', 'All categories')),
                                    selected: filter == null,
                                    onSelected: (_) =>
                                        setState(() => _categoryId = null)),
                                for (final entry in categories.entries)
                                  Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                        start: 8),
                                    child: ChoiceChip(
                                        visualDensity: VisualDensity.compact,
                                        showCheckmark: false,
                                        selectedColor: CgColors.primary,
                                        labelStyle: TextStyle(
                                          fontSize: 12,
                                          color: filter == entry.key
                                              ? Colors.white
                                              : CgColors.textPrimary,
                                        ),
                                        label: Text(entry.value),
                                        selected: filter == entry.key,
                                        onSelected: (selected) => setState(() {
                                              _categoryId =
                                                  selected ? entry.key : null;
                                              _selectedLocation = null;
                                            })),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (!_loading && _error == null && shops.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                      child: Row(
                        children: [
                          const Icon(Icons.radar_rounded,
                              size: 14, color: CgColors.primary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              t(
                                '找到 ${shops.length} 間附近商戶 · ${shops.where((s) => s.hasCoupon || s.hasPackage).length} 間有優惠',
                                '${shops.length} nearby shops · ${shops.where((s) => s.hasCoupon || s.hasPackage).length} with offers',
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: CgColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: _loading
                        ? _loadingState()
                        : _error != null
                            ? _errorState()
                            : shops.isEmpty
                                ? _emptyState()
                                : _view == _NearbyView.map
                                    ? Column(
                                        children: [
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 14, vertical: 4),
                                            child: _MarkerMap(
                                              shops: shops,
                                              centerLat: _lat,
                                              centerLng: _lng,
                                              usingDevicePosition:
                                                  anchor == null,
                                              selectedLocation:
                                                  _selectedLocation,
                                              onSelect: (s) => setState(() =>
                                                  _selectedLocation =
                                                      s.nearbyKey),
                                            ),
                                          ),
                                          if (selectedShop != null)
                                            _shopCard(selectedShop),
                                          Expanded(
                                            child: RefreshIndicator(
                                              onRefresh: _load,
                                              child: ListView.builder(
                                                padding: const EdgeInsets.only(
                                                    bottom: 20),
                                                itemCount: shops.length,
                                                itemBuilder: (_, i) =>
                                                    _shopCard(shops[i]),
                                              ),
                                            ),
                                          ),
                                        ],
                                      )
                                    : RefreshIndicator(
                                        onRefresh: _load,
                                        child: ListView.builder(
                                          padding: const EdgeInsets.only(
                                              bottom: 20),
                                          itemCount: shops.length,
                                          itemBuilder: (_, i) =>
                                              _shopCard(shops[i]),
                                        ),
                                      ),
                  ),
                ],
              ))),
    );
  }
}

/// Marker colour by category (UI_SPEC §6).
Color _categoryColor(String category) {
  if (category.contains('餐')) return const Color(0xFFD63228);
  if (category.contains('咖啡')) return const Color(0xFF795548);
  if (category.contains('美容') || category.contains('水療')) {
    return const Color(0xFFD81B60);
  }
  if (category.contains('娛樂') || category.contains('娱乐')) {
    return const Color(0xFF7B1FA2);
  }
  return CgColors.primary;
}

class _RadarGridPainter extends CustomPainter {
  const _RadarGridPainter({required this.center});
  final Offset center;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = const Color(0xFFE7DFD0)
      ..strokeWidth = 0.8;
    for (var i = 1; i < 6; i++) {
      final x = size.width * i / 6;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var j = 1; j < 4; j++) {
      final y = size.height * j / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final ringPaint = Paint()
      ..color = CgColors.primary.withValues(alpha: 0.14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    for (final r in const [32.0, 68.0, 112.0]) {
      canvas.drawCircle(center, r, ringPaint);
    }
  }

  @override
  bool shouldRepaint(_RadarGridPainter old) => old.center != center;
}

/// Schematic marker view: shops as dots positioned by lat/lng within the
/// visible bounds. Labelled as a schematic — it is not a map tile layer.
class _MarkerMap extends StatelessWidget {
  const _MarkerMap(
      {required this.shops,
      required this.centerLat,
      required this.centerLng,
      required this.usingDevicePosition,
      required this.selectedLocation,
      required this.onSelect});

  final List<Shop> shops;
  final double centerLat;
  final double centerLng;
  final bool usingDevicePosition;
  final (int, int?)? selectedLocation;
  final void Function(Shop) onSelect;

  @override
  Widget build(BuildContext context) {
    final lats = shops.map((s) => s.nearbyLatitude ?? centerLat).toList();
    final lngs = shops.map((s) => s.nearbyLongitude ?? centerLng).toList();
    var minLat = [...lats, centerLat].reduce((a, b) => a < b ? a : b);
    var maxLat = [...lats, centerLat].reduce((a, b) => a > b ? a : b);
    var minLng = [...lngs, centerLng].reduce((a, b) => a < b ? a : b);
    var maxLng = [...lngs, centerLng].reduce((a, b) => a > b ? a : b);
    if (maxLat - minLat < 0.002) {
      minLat -= 0.001;
      maxLat += 0.001;
    }
    if (maxLng - minLng < 0.002) {
      minLng -= 0.001;
      maxLng += 0.001;
    }
    return Container(
      height: 196,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFAF6EE), Color(0xFFF3ECE0)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE3DACB)),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = (constraints.maxWidth - 34).clamp(1.0, double.infinity);
          final h = (constraints.maxHeight - 40).clamp(1.0, double.infinity);
          double px(double lng) => 12 + (lng - minLng) / (maxLng - minLng) * w;
          double py(double lat) =>
              14 + (1 - (lat - minLat) / (maxLat - minLat)) * h;
          final cx = px(centerLng);
          final cy = py(centerLat);
          return Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _RadarGridPainter(center: Offset(cx, cy)),
                ),
              ),
              Positioned(
                left: 10,
                top: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE5DDD0)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.radar_rounded,
                          size: 13, color: CgColors.primary),
                      SizedBox(width: 4),
                      Text('位置示意圖（非實景地圖）',
                          style: TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: cx - 12,
                top: cy - 12,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: CgColors.primary.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                      usingDevicePosition ? Icons.my_location : Icons.adjust,
                      color: CgColors.primary,
                      size: 16),
                ),
              ),
              for (final s in shops)
                if (s.nearbyLatitude != null && s.nearbyLongitude != null)
                  Positioned(
                    left: px(s.nearbyLongitude!) -
                        (s.nearbyKey == selectedLocation ? 15 : 12),
                    top: py(s.nearbyLatitude!) -
                        (s.nearbyKey == selectedLocation ? 15 : 12),
                    child: Semantics(
                      label: s.nearbyBranch?.name ?? s.name,
                      button: true,
                      child: GestureDetector(
                        onTap: () => onSelect(s),
                        child: Container(
                          width: s.nearbyKey == selectedLocation ? 30 : 24,
                          height: s.nearbyKey == selectedLocation ? 30 : 24,
                          decoration: BoxDecoration(
                            color: s.nearbyKey == selectedLocation
                                ? CgColors.primary
                                : _categoryColor(s.categoryName),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.20),
                                blurRadius:
                                    s.nearbyKey == selectedLocation ? 8 : 4,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Icon(
                            Icons.storefront_rounded,
                            color: Colors.white,
                            size: s.nearbyKey == selectedLocation ? 15 : 12,
                          ),
                        ),
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }
}
