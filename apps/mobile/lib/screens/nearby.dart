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
          lat: _lat, lng: _lng, radiusKm: _radiusKm, sort: _sort.name,
          byBranch: true);
      if (!isCurrent()) return;
      final rows = data['shops'];
      if (rows is! List) throw const FormatException('Missing nearby shops');
      final shops = rows
          .map((e) => Shop.fromJson(e as Map<String, dynamic>))
          .toList();
      setState(() => _shops = shops);
    } catch (_) {
      if (isCurrent()) {
        setState(() {
          _shops = [];
          _error = context.tr('網絡不穩定，請重試', 'Could not load nearby shops. Try again.');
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
      builder: (_) => CouponDetailScreen(api: widget.api, coupon: coupon),
    ));
  }

  void _openShop(Shop shop) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ShopDetailScreen(
        api: widget.api, shop: shop, onOpenCoupon: _openCoupon,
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

  Widget _shopCard(Shop shop) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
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
                      api: widget.api, shopId: shop.id, keyword: shop.name,
                      openShop: () => _openShop(shop),
                      onOpenCoupon: _openCoupon,
                    ),
                  ))
              : null,
          selected: shop.nearbyKey == _selectedLocation,
        ),
      );

  Widget _emptyState() {
    final t = context.tr;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(_offersOnly
              ? t('此範圍內暫無可用優惠', 'No available offers in this area')
              : t('此範圍內暫無商戶', 'No shops in this area')),
          const SizedBox(height: 12),
          if (_radiusKm < 10) ElevatedButton(
            onPressed: () {
              setState(() => _radiusKm = 10);
              _load();
            },
            child: Text(t('擴大範圍至 10 公里', 'Expand to 10 km')),
          ),
        ],
      ),
    );
  }

  Widget _errorState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          ElevatedButton(onPressed: _load, child: Text(context.tr('重試', 'Retry'))),
        ],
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

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final categories = {
      for (final shop in _shops)
        if (shop.categoryId case final id?)
          if (shop.categoryName.isNotEmpty) id: shop.categoryName,
    };
    final filter = categories.containsKey(_categoryId) ? _categoryId : null;
    final shops = _shops.where((shop) =>
        (filter == null || shop.categoryId == filter) &&
        (!_offersOnly || shop.hasCoupon || shop.hasPackage)).toList();
    final selectedShop =
        shops.where((shop) => shop.nearbyKey == _selectedLocation).firstOrNull;
    final anchor = _anchorRegion;
    return Scaffold(
      appBar: AppBar(title: Text(t('附近商戶', 'Nearby shops'))),
      body: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Row(children: [
                      Expanded(
                          child: Text(
                              anchor == null
                                  ? t('距離以我的位置為起點', 'Distances from my location')
                                  : t('距離以所選地區 $anchor 為起點',
                                      'Distances from selected area: $anchor'),
                              style: Theme.of(context).textTheme.titleMedium)),
                      IconButton(
                        onPressed: _locating ? null : _requestLocation,
                        tooltip: t('使用我的位置', 'Use my location'),
                        icon: _locating
                            ? const SizedBox.square(
                                dimension: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.my_location),
                      ),
                    ]),
                  ),
                  SizedBox(
                    height: 48,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: _presets.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, index) {
                        final entry = _presets.entries.elementAt(index);
                        return ChoiceChip(
                          label: Text(entry.key),
                          selected: anchor == entry.key,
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
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DropdownButton<double>(
                          value: _radiusKm,
                          onChanged: (value) {
                            if (value == null || value == _radiusKm) return;
                            setState(() => _radiusKm = value);
                            _load();
                          },
                          items: [
                            for (final radius in const [1.0, 3.0, 5.0, 10.0])
                              DropdownMenuItem(
                                  value: radius,
                                  child: Text(t('${radius.toInt()} 公里',
                                      '${radius.toInt()} km'))),
                          ],
                        ),
                        DropdownButton<_NearbySort>(
                          value: _sort,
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
                        FilterChip(
                          label: Text(t('有可用優惠', 'Available offers')),
                          selected: _offersOnly,
                          onSelected: (selected) {
                            setState(() {
                              _offersOnly = selected;
                              _selectedLocation = null;
                            });
                          },
                        ),
                        SegmentedButton<_NearbyView>(
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(
                                value: _NearbyView.list,
                                icon: const Icon(Icons.list),
                                tooltip: t('列表', 'List')),
                            ButtonSegment(
                                value: _NearbyView.map,
                                icon: const Icon(Icons.map_outlined),
                                tooltip: t('位置圖', 'Locations')),
                          ],
                          selected: {_view},
                          onSelectionChanged: (value) =>
                              setState(() => _view = value.first),
                        ),
                      ],
                    ),
                  ),
                  if (categories.isNotEmpty)
                    SizedBox(
                      height: 46,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: [
                          ChoiceChip(
                              label: Text(t('全部分類', 'All categories')),
                              selected: filter == null,
                              onSelected: (_) =>
                                  setState(() => _categoryId = null)),
                          for (final entry in categories.entries)
                            Padding(
                              padding:
                                  const EdgeInsetsDirectional.only(start: 8),
                              child: ChoiceChip(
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
                  const SizedBox(height: 8),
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
                                                horizontal: 16),
                                            child: _MarkerMap(
                                              shops: shops,
                                              centerLat: _lat,
                                              centerLng: _lng,
                                              usingDevicePosition: anchor == null,
                                              selectedLocation: _selectedLocation,
                                              onSelect: (s) => setState(
                                                  () => _selectedLocation = s.nearbyKey),
                                            ),
                                          ),
                                          if (selectedShop != null)
                                            _shopCard(selectedShop),
                                          Expanded(
                                            child: RefreshIndicator(
                                              onRefresh: _load,
                                              child: ListView.builder(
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
  if (category.contains('餐')) return Colors.red.shade400;
  if (category.contains('咖啡')) return Colors.brown;
  if (category.contains('美容')) return Colors.pink.shade300;
  if (category.contains('娛樂') || category.contains('娱乐')) {
    return Colors.purple.shade300;
  }
  return CgColors.primary;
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
      height: 180,
      decoration: BoxDecoration(
        color: const Color(0xFFF5F1E8),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE0D9C8)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth - 24;
          final h = constraints.maxHeight - 24;
          double px(double lng) => (lng - minLng) / (maxLng - minLng) * w;
          double py(double lat) => (1 - (lat - minLat) / (maxLat - minLat)) * h;
          return Stack(
            children: [
              Positioned(
                left: 8,
                top: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text('位置示意圖（非實景地圖）',
                      style: TextStyle(fontSize: 12)),
                ),
              ),
              Positioned(
                left: px(centerLng),
                top: py(centerLat),
                child: Icon(usingDevicePosition ? Icons.my_location : Icons.adjust,
                    color: CgColors.primary, size: 22),
              ),
              for (final s in shops)
                if (s.nearbyLatitude != null && s.nearbyLongitude != null)
                  Positioned(
                    left: px(s.nearbyLongitude!),
                    top: py(s.nearbyLatitude!),
                    child: Semantics(
                      label: s.nearbyBranch?.name ?? s.name,
                      button: true,
                      child: GestureDetector(
                        onTap: () => onSelect(s),
                        child: Icon(Icons.place,
                            color: s.nearbyKey == selectedLocation
                                ? CgColors.primary
                                : _categoryColor(s.categoryName),
                            size: s.nearbyKey == selectedLocation ? 30 : 24),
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
