import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api_client.dart';
import '../discovery_location.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../share_links.dart';
import 'discovery.dart';
import 'guest_auth.dart' show guestLoginPrompt;
export 'discovery.dart' show DiscoveryScreen;
import '../models.dart';
import '../offer_decision.dart';
import '../qbot_offers.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import '../widgets/shop_discovery_card.dart';
import '../widgets/favorite_control.dart';
import 'account.dart' show openClaimedCouponWallet, openWalletCouponQr;
import 'bargain.dart';
import 'cashback.dart' show CashbackScreen;
import 'packages.dart';
import 'reviews_admin.dart';
import 'stamp_cards.dart' show StampCardDetailScreen;

/// Search and region offers lead into category browsing, bargains and packages.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.api, required this.onOpenCoupon,
    required this.onOpenShop, required this.onOpenSearch, required this.onOpenLimited, required this.onNotifications,
    this.scrollController});

  final ApiClient api;
  final void Function(Coupon) onOpenCoupon;
  final void Function(Shop) onOpenShop;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenLimited;
  final VoidCallback onNotifications;
  final ScrollController? scrollController;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Map<String, dynamic>? _home;
  List<Package> _packages = [];
  List<BargainCampaign> _campaigns = [];
  List<Coupon> _areaCoupons = [];
  String _area = '全部地區';
  String? _mtrStation;
  bool _availableNowOnly = false;
  int _yieldWaveIndex = 0;
  static const int _initialHomePackages = 8;
  int _visiblePackageLimit = _initialHomePackages;
  bool _loading = true;
  bool _error = false;
  bool _packagesPending = false;
  bool _areaPending = false, _areaError = false;
  int _homeLoad = 0;
  int _areaLoad = 0;
  int? _pointsBalance;
  double? _cashbackWithdrawable;
  double? _cashbackPending;
  static const _qbotHintSeen = 'home_qbot_hint_seen_v1';
  final _qbotHint = GlobalKey<TooltipState>();
  Timer? _qbotHintTimer;
  ScrollController? _ownedScrollController;
  bool _showBackToTop = false;

  ScrollController get _scrollController =>
      widget.scrollController ?? (_ownedScrollController ??= ScrollController());

  void _onScrollChanged() {
    final visible = _scrollController.hasClients && _scrollController.offset > 520;
    if (visible != _showBackToTop && mounted) {
      setState(() => _showBackToTop = visible);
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
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _showQbotHint());
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrollController != widget.scrollController) {
      (oldWidget.scrollController ?? _ownedScrollController)
          ?.removeListener(_onScrollChanged);
      _scrollController.addListener(_onScrollChanged);
      _onScrollChanged();
    }
  }

  Future<void> _showQbotHint() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true ||
          prefs.getBool(_qbotHintSeen) == true) {
        return;
      }
      if (_qbotHint.currentState?.ensureTooltipVisible() != true) return;
      _qbotHintTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Tooltip.dismissAllToolTips();
        }
      });
      await prefs.setBool(_qbotHintSeen, true);
    } catch (_) {
      // The hint is optional when preferences are unavailable.
    }
  }

  void _openQbot() {
    _qbotHintTimer?.cancel();
    Tooltip.dismissAllToolTips();
    Navigator.of(context).pushNamed('/qbot');
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScrollChanged);
    _ownedScrollController?.dispose();
    _qbotHintTimer?.cancel();
    super.dispose();
  }

  bool _isCurrentHomeLoad(ApiClient api, int load) =>
      mounted && identical(widget.api, api) && load == _homeLoad;

  Future<void> _load() async {
    if (!mounted) return;
    final api = widget.api;
    final load = ++_homeLoad;
    final coldStart = _home == null;
    final position = lastDiscoveryPosition;
    setState(() {
      _loading = true;
      if (coldStart) _packagesPending = true;
    });
    try {
      final firstHome = api.home(lat: position?.lat, lng: position?.lng);
      final location = position == null ? _locate() : null;
      if (coldStart) {
        // Cold start fires independent home sections in parallel to remove one RTT.
        unawaited(_loadPackages(api, load));
        unawaited(_loadCampaigns(api, load));
        unawaited(_loadPointsBalance(api, load));
        if (cashbackEnabled) unawaited(_loadCashbackSummary(api, load));
      }
      final data = await firstHome;
      if (!_isCurrentHomeLoad(api, load)) return;
      setState(() {
        _home = data;
        if (!coldStart) _packagesPending = true;
        _loading = false;
        _error = false;
      });
      // Secondary sections are independent: never hold the home result for either.
      if (!coldStart) {
        unawaited(_loadPackages(api, load));
        unawaited(_loadCampaigns(api, load));
        unawaited(_loadPointsBalance(api, load));
        if (cashbackEnabled) unawaited(_loadCashbackSummary(api, load));
      }
      unawaited(_loadAreaCoupons());
      if (location != null) unawaited(_refreshDistances(api, load, location));
    } catch (_) {
      if (!_isCurrentHomeLoad(api, load)) return;
      setState(() {
        _loading = false;
        _error = true;
      });
    }
  }

  Future<DiscoveryPosition?> _locate() async {
    try {
      return await findDiscoveryPosition(requestPermission: false);
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshDistances(
      ApiClient api, int load, Future<DiscoveryPosition?> location) async {
    final position = await location;
    if (position == null || !_isCurrentHomeLoad(api, load)) return;
    try {
      final data = await api.home(lat: position.lat, lng: position.lng);
      if (!_isCurrentHomeLoad(api, load)) return;
      final current = _home;
      final coupons = current?['popular_coupons'];
      final located = data['popular_coupons'];
      if (current == null || coupons is! List || located is! List) return;
      final distances = {
        for (final row in located.whereType<Map>()) row['id']: row['distance_km'],
      };
      setState(() => _home = {
        ...current,
        'popular_coupons': [
          for (final row in coupons.cast<Map<String, dynamic>>())
            {...row, 'distance_km': distances[row['id']]},
        ],
      });
    } catch (_) {
      // Keep the first result when the optional distance refresh fails.
    }
  }

  Future<void> _loadPackages(ApiClient api, int load) async {
    var packages = <Package>[];
    try {
      packages = (await api.packages())
          .map((row) => Package.fromJson(row as Map<String, dynamic>))
          .toList();
    } catch (_) {
      // Optional content should not change the main home result.
    }
    if (!_isCurrentHomeLoad(api, load)) return;
    setState(() {
      _packages = packages;
      _packagesPending = false;
    });
  }

  Future<void> _loadCampaigns(ApiClient api, int load) async {
    var campaigns = <BargainCampaign>[];
    try {
      campaigns = (await api.bargainCampaigns())
          .map((row) => BargainCampaign.fromJson(row as Map<String, dynamic>))
          .toList();
    } catch (_) {
      // Optional content should not change the main home result.
    }
    if (!_isCurrentHomeLoad(api, load)) return;
    setState(() => _campaigns = campaigns);
  }

  Future<void> _loadPointsBalance(ApiClient api, int load) async {
    if (!api.isLoggedIn) return;
    try {
      final data = await api.points();
      final bal = data['balance'];
      if (_isCurrentHomeLoad(api, load) && bal is int) {
        setState(() => _pointsBalance = bal);
      }
    } catch (_) {
      // Optional header balance must never break home screen.
    }
  }

  Future<void> _loadCashbackSummary(ApiClient api, int load) async {
    if (!api.isLoggedIn) return;
    try {
      final data = await api.cashback();
      final withdrawable = (data['withdrawable_balance'] as num?)?.toDouble();
      final pending = ((data['pending_balance'] as num?)?.toDouble() ?? 0) +
          ((data['tracked_balance'] as num?)?.toDouble() ?? 0);
      if (_isCurrentHomeLoad(api, load) && withdrawable != null) {
        setState(() {
          _cashbackWithdrawable = withdrawable;
          _cashbackPending = pending;
        });
      }
    } catch (_) {
      // Optional cashback summary must never block home screen.
    }
  }

  Future<void> _loadAreaCoupons() async {
    final api = widget.api;
    final homeLoad = _homeLoad;
    final areaLoad = ++_areaLoad;
    final area = _area;
    bool current() => _isCurrentHomeLoad(api, homeLoad) && areaLoad == _areaLoad;
    setState(() {
      _areaCoupons = [];
      _areaPending = area != '全部地區';
      _areaError = false;
    });
    if (area == '全部地區') return;
    try {
      final list = (await api.classification(area: area))
          .map((e) => Coupon.fromJson(e as Map<String, dynamic>))
          .toList();
      if (current()) {
        setState(() {
          _areaCoupons = list;
          _areaPending = false;
        });
      }
    } catch (_) {
      if (current()) {
        setState(() {
          _areaPending = false;
          _areaError = true;
        });
      }
    }
  }

  void _openBargainList() {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => BargainListScreen(api: widget.api)));
  }

  void _openPackageList() {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PackageListScreen(api: widget.api)));
  }

  void _openPackage(Package p) {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PackageDetailScreen(api: widget.api, packageId: p.id)));
  }

  void _openCampaign(BargainCampaign c) {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => BargainCampaignScreen(api: widget.api, campaign: c)));
  }

  List<Coupon> _applyYieldWave(List<Coupon> items) {
    if (_yieldWaveIndex == 0 || items.isEmpty) return items;
    const slotKeywords = {
      1: ['午', '11:', '12:', '13:', '14:00', 'lunch'],
      2: ['茶', '14:', '15:', '16:', '17:', 'tea'],
      3: ['晚', '18:', '19:', '20:', 'dinner'],
      4: ['宵', '尾', '20:', '21:', '22:', 'night'],
    };
    final keys = slotKeywords[_yieldWaveIndex] ?? const <String>[];
    final matched = items.where((c) {
      final hay = '${c.name} ${c.timeSlots.join(' ')}'.toLowerCase();
      return keys.any(hay.contains);
    }).toList();
    if (matched.isNotEmpty) return matched;
    final ranked = List<Coupon>.of(items)
      ..sort((a, b) {
        final aScore = a.percentage ?? (a.isPaid ? 90.0 : 40.0);
        final bScore = b.percentage ?? (b.isPaid ? 90.0 : 40.0);
        final pctCmp = aScore.compareTo(bScore);
        if (pctCmp != 0) return pctCmp;
        return (a.salePrice ?? 0).compareTo(b.salePrice ?? 0);
      });
    return ranked;
  }

  @override
  Widget build(BuildContext context) {
    final categories = (_home?['categories'] as List?) ?? [];
    final rawAreaCoupons = _area == '全部地區'
        ? ((_home?['popular_coupons'] as List?) ?? [])
            .map((row) => Coupon.fromJson(row))
            .toList()
        : _areaCoupons;
    final filteredAreaCoupons = rawAreaCoupons
        .where((c) => !_availableNowOnly || isCouponAvailableNowHk(c))
        .where((c) => _mtrStation == null || matchesMtrStation(c, _mtrStation!))
        .toList();
    final areaCoupons = _applyYieldWave(filteredAreaCoupons);
    final lunchPassCoupons = rawAreaCoupons
        .where((c) => !c.isPaid && c.remaining > 0)
        .take(3)
        .toList();
    // 进行中的砍价活动（未售罄），最多 6 张；无活动时整块不显示。
    final activeCampaigns =
        _campaigns.where((c) => c.status == 'active' && !c.isSoldOut).take(6).toList();
    final mustEatShops = ((_home?['popular_merchants'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(Shop.fromJson)
        .toList()
      ..sort((a, b) {
        final rCmp = (b.rating ?? 0).compareTo(a.rating ?? 0);
        if (rCmp != 0) return rCmp;
        return b.reviewCount.compareTo(a.reviewCount);
      });
    final topMustEatShops = mustEatShops.take(6).toList();
    final topInset = MediaQuery.paddingOf(context).top;
    final unread = (_home?['unread_notifications'] as int?) ?? 0;
    final wideScreen = MediaQuery.sizeOf(context).width >= 600;
    const double homeMaxWidth = 880;

    Widget buildPointsPill({bool compact = false}) {
      return InkWell(
        onTap: () => Navigator.of(context).pushNamed('/points-mall'),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: EdgeInsets.symmetric(
              horizontal: compact ? 11 : 13, vertical: compact ? 5 : 7),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.10),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Q Point',
                style: TextStyle(
                    fontSize: compact ? 11 : 12,
                    color: CgColors.textSecondary,
                    fontWeight: FontWeight.w600),
              ),
              SizedBox(width: compact ? 6 : 8),
              if (_pointsBalance != null)
                TweenAnimationBuilder<double>(
                  tween: Tween(end: _pointsBalance!.toDouble()),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 360),
                  builder: (_, val, __) => Text(
                    _fmtHomePoints(val.round()),
                    style: TextStyle(
                        fontSize: compact ? 14 : 16,
                        fontWeight: FontWeight.w800,
                        color: CgColors.primary,
                        fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                )
              else
                Text(
                  context.tr('兌換', 'Mall'),
                  style: TextStyle(
                      fontSize: compact ? 14 : 16,
                      fontWeight: FontWeight.w800,
                      color: CgColors.primary),
                ),
              const SizedBox(width: 4),
              Icon(Icons.monetization_on,
                  size: compact ? 16 : 18, color: const Color(0xFFE5A910)),
              const SizedBox(width: 2),
              const Icon(Icons.chevron_right,
                  size: 15, color: CgColors.textSecondary),
            ],
          ),
        ),
      );
    }

    Widget buildQbotAndBell() {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            key: _qbotHint,
            message: context.tr('找優惠、問 Q仔。', 'Ask Q仔 about offers.'),
            triggerMode: TooltipTriggerMode.manual,
            preferBelow: true,
            verticalOffset: 24,
            margin: const EdgeInsets.only(right: 12),
            excludeFromSemantics: true,
            child: Material(
              color: Colors.white.withValues(alpha: 0.16),
              shape: StadiumBorder(
                side: BorderSide(
                  color: Colors.white.withValues(alpha: 0.34),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _openQbot,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 20,
                      height: 20,
                      padding: const EdgeInsets.all(2),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: Image.asset(
                        'assets/images/img_logo_cropped.png',
                        cacheWidth: 120,
                        fit: BoxFit.contain,
                        excludeFromSemantics: true,
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      'Q仔',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.notifications_outlined, color: Colors.white),
                if (unread > 0)
                  Positioned(
                    right: -4,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 1),
                      constraints: const BoxConstraints(minWidth: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFC940),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: const Color(0xFFB81D24), width: 1.2),
                      ),
                      child: Text(
                        unread > 9 ? '9+' : '$unread',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF6B1014),
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            tooltip: context.tr('通知', 'Notifications'),
            onPressed: widget.onNotifications,
          ),
        ],
      );
    }

    Widget buildBrandLeft() {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Builder(builder: (ctx) {
            final hasDrawer = Scaffold.maybeOf(ctx)?.hasDrawer ?? false;
            if (!hasDrawer) return const SizedBox.shrink();
            return IconButton(
              icon: const Icon(Icons.menu, color: Colors.white),
              visualDensity: VisualDensity.compact,
              tooltip: MaterialLocalizations.of(ctx).openAppDrawerTooltip,
              onPressed: () => Scaffold.of(ctx).openDrawer(),
            );
          }),
          const SizedBox(width: 2),
          Container(
            width: 28,
            height: 28,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(
                color: const Color(0xFFF7D47A),
                width: 1.5,
              ),
            ),
            child: Image.asset(
              'assets/images/img_logo_cropped.png',
              cacheWidth: 120,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const Icon(
                Icons.pets_rounded,
                size: 16,
                color: CgColors.primary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          const CgBrandWordmark(
            tone: CgBrandTone.onCrimson,
            fontSize: 16.5,
            showTicketIcon: false,
            showHkBadge: true,
          ),
        ],
      );
    }

    Widget buildTopNavBar({bool includePoints = false, bool reserveCatSpace = false}) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
            8, wideScreen ? 10 : topInset + 6, reserveCatSpace ? 78 : 10, includePoints ? 10 : 4),
        child: SizedBox(
          height: 42,
          child: Row(
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: buildBrandLeft(),
                ),
              ),
              const Spacer(),
              if (includePoints) ...[
                buildPointsPill(compact: true),
                const SizedBox(width: 8),
              ],
              buildQbotAndBell(),
            ],
          ),
        ),
      );
    }

    Widget wrapTopModule(Widget child) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: homeMaxWidth),
          child: Container(
            margin: wideScreen
                ? const EdgeInsets.fromLTRB(16, 12, 16, 4)
                : EdgeInsets.zero,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFB81D24), Color(0xFFD42C36)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: wideScreen
                  ? BorderRadius.circular(24)
                  : const BorderRadius.vertical(bottom: Radius.circular(22)),
              boxShadow: wideScreen
                  ? const [
                      BoxShadow(
                        color: Color(0x18B81D24),
                        blurRadius: 18,
                        offset: Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        ),
      );
    }

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            controller: _scrollController,
            cacheExtent: 640,
            slivers: [
          if (_loading) ...[
            SliverToBoxAdapter(child: wrapTopModule(buildTopNavBar())),
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: homeMaxWidth),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: List.generate(
                            5,
                            (_) => const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SkeletonBox(height: 48, width: 48, radius: 16),
                                SizedBox(height: 6),
                                SkeletonBox(height: 11, width: 42, radius: 6),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const SkeletonBox(height: 118, radius: 18),
                        const SizedBox(height: 14),
                        const Row(
                          children: [
                            SkeletonBox(height: 32, width: 84, radius: 16),
                            SizedBox(width: 8),
                            SkeletonBox(height: 32, width: 64, radius: 16),
                            SizedBox(width: 8),
                            SkeletonBox(height: 32, width: 64, radius: 16),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const Row(
                          children: [
                            Expanded(child: SkeletonBox(height: 172, radius: 16)),
                            SizedBox(width: 12),
                            Expanded(child: SkeletonBox(height: 172, radius: 16)),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Row(
                          children: [
                            Expanded(child: SkeletonBox(height: 172, radius: 16)),
                            SizedBox(width: 12),
                            Expanded(child: SkeletonBox(height: 172, radius: 16)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ] else if (_error) ...[
            SliverToBoxAdapter(child: wrapTopModule(buildTopNavBar())),
            SliverFillRemaining(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.wifi_off,
                          size: 48, color: CgColors.textSecondary),
                      const SizedBox(height: 12),
                      Text(
                          context.tr('網絡不穩定，請重試',
                              'Connection problem. Please retry.'),
                          textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                            minimumSize: const Size(160, 48)),
                        onPressed: _load,
                        child: Text(context.tr('重試', 'Retry')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ] else ...[
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 一體化緊湊頂端模組：寬屏單行收攏（左 Logo + 右 Q Point / Q仔 / 通知 + 最右趴著 Q仔）
                  wrapTopModule(
                    LayoutBuilder(builder: (context, constraints) {
                      final singleRow = constraints.maxWidth >= 620;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (singleRow)
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                buildTopNavBar(
                                    includePoints: true, reserveCatSpace: true),
                                Positioned(
                                  right: 12,
                                  bottom: -6,
                                  child: GestureDetector(
                                    onTap: _openQbot,
                                    child: Semantics(
                                      button: true,
                                      label: context.tr('問 Q仔', 'Ask Q仔'),
                                      child: Image.asset(
                                        'assets/images/qbot_peeking.png',
                                        cacheHeight: 174,
                                        height: 58,
                                        fit: BoxFit.contain,
                                        errorBuilder: (_, __, ___) =>
                                            const SizedBox(),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            )
                          else ...[
                            buildTopNavBar(),
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 4, 16, 10),
                                  child: SizedBox(
                                    height: 42,
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: buildPointsPill(),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: 14,
                                  bottom: -6,
                                  child: GestureDetector(
                                    onTap: _openQbot,
                                    child: Semantics(
                                      button: true,
                                      label: context.tr('問 Q仔', 'Ask Q仔'),
                                      child: Image.asset(
                                        'assets/images/qbot_peeking.png',
                                        cacheHeight: 174,
                                        height: 56,
                                        fit: BoxFit.contain,
                                        errorBuilder: (_, __, ___) =>
                                            const SizedBox(),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          Container(
                            decoration: const BoxDecoration(
                              color: Color(0xFFFFFAF8),
                              borderRadius: BorderRadius.vertical(
                                top: Radius.circular(20),
                              ),
                            ),
                            padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                            child: Semantics(
                              button: true,
                              label: context.tr(
                                  '搜尋商戶或優惠', 'Search stores and offers'),
                              child: GestureDetector(
                                onTap: widget.onOpenSearch,
                                child: Container(
                                  height: 42,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(21),
                                    border: Border.all(
                                        color: const Color(0xFFEDE1DD)),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black
                                            .withValues(alpha: 0.04),
                                        blurRadius: 6,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.search,
                                          size: 20,
                                          color: CgColors.textSecondary),
                                      const SizedBox(width: 8),
                                      Text(
                                          context.tr('搜尋商戶或優惠',
                                              'Search stores and offers'),
                                          style: const TextStyle(
                                              color: CgColors.textSecondary,
                                              fontSize: 14)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    }),
                  ),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: homeMaxWidth),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                  // 概念圖 5 五大高頻入口（已移除「商戶加盟」與「定位」）
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        Flexible(
                          child: _HomeQuickAction(
                            icon: Icons.pets_rounded,
                            assetImage: 'assets/images/v4_icon_stamps.png',
                            label: context.tr('印花卡', 'Stamps'),
                            highlight: true,
                            onTap: () =>
                                Navigator.of(context).pushNamed('/stamps'),
                          ),
                        ),
                        Flexible(
                          child: _HomeQuickAction(
                            icon: Icons.local_fire_department_rounded,
                            assetImage: 'assets/images/v4_icon_trending.png',
                            label: context.tr('最多人搶', 'Trending'),
                            onTap: _openPackageList,
                          ),
                        ),
                        Flexible(
                          child: _HomeQuickAction(
                            icon: Icons.storefront_rounded,
                            assetImage: 'assets/images/v4_icon_shops.png',
                            label: context.tr('常用商戶', 'Shops'),
                            onTap: () =>
                                Navigator.of(context).pushNamed('/nearby'),
                          ),
                        ),
                        Flexible(
                          child: _HomeQuickAction(
                            icon: Icons.monetization_on_rounded,
                            assetImage: 'assets/images/v4_icon_mall.png',
                            label: context.tr('Q Point 商城', 'Q Mall'),
                            highlight: true,
                            onTap: () =>
                                Navigator.of(context).pushNamed('/points-mall'),
                          ),
                        ),
                        Flexible(
                          child: _HomeQuickAction(
                            icon: Icons.bolt_rounded,
                            assetImage: 'assets/images/v4_icon_limited.png',
                            label: context.tr('限時搶購', 'Limited'),
                            onTap: widget.onOpenLimited,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // V15.0 Editorial Bento 首屏畫報矩陣 + 港式消費保障條
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                    child: LayoutBuilder(builder: (context, constraints) {
                      final slides = [
                        _HeroSlide(
                          kicker: context.tr('主廚精選 · 本週食誌', 'Editorial Pick'),
                          title: context.tr('領券即減 \$50', 'Save \$50 instantly'),
                          cta: context.tr('立即領取 >', 'Claim now >'),
                          image: 'assets/images/mvp-offer-nigiri-selection.jpg',
                          onTap: _openPackageList,
                        ),
                        _HeroSlide(
                          kicker: context.tr('港式點心早午茶', 'Artisanal Dim Sum'),
                          title: context.tr('雙人套餐低至 68 折', 'Dim sum sets from 32% off'),
                          cta: context.tr('逛雙人餐 >', 'For 2 >'),
                          image: 'assets/images/v4_hero_dimsum.jpg',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => PackageListScreen(
                                api: widget.api,
                                initialParty: 2,
                              ),
                            ),
                          ),
                        ),
                        _HeroSlide(
                          kicker: context.tr('銅鑼灣和牛火鍋', 'Wagyu Hotpot'),
                          title: context.tr('限時砍價底價搶', 'Bargain down to bottom'),
                          cta: context.tr('去砍一刀 >', 'Bargain now >'),
                          image: 'assets/images/v4_hero_hotpot.jpg',
                          onTap: _openBargainList,
                        ),
                      ];
                      final yieldCard = _BentoSideCard(
                        cardKey: const ValueKey('home-bento-yield-card'),
                        darkCrimson: true,
                        tag: context.tr('閒時波峰閃購', 'Yield Flash'),
                        title: context.tr('下午茶低至 5 折', 'Off-peak from 50% off'),
                        subtitle: context.tr('14:30 / 20:30 波段', 'Tap to grab deals'),
                        icon: Icons.bolt_rounded,
                        onTap: widget.onOpenLimited,
                      );
                      final pkCard = _BentoSideCard(
                        cardKey: const ValueKey('home-bento-pk-card'),
                        darkCrimson: false,
                        tag: context.tr('絕無隱形消費', 'All-in PK'),
                        title: context.tr('全包人均比價台', 'True per-person PK'),
                        subtitle: context.tr('計清加一茶芥', 'Service & tea included'),
                        icon: Icons.compare_arrows_rounded,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PackageListScreen(
                              api: widget.api,
                              initialCompareMode: true,
                            ),
                          ),
                        ),
                      );
                      if (constraints.maxWidth >= 680) {
                        return KeyedSubtree(
                          key: const ValueKey('home-editorial-bento'),
                          child: SizedBox(
                            height: 172,
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 62,
                                  child: _HomeHeroCarousel(
                                    height: 172,
                                    slides: slides,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  flex: 38,
                                  child: Column(
                                    children: [
                                      Expanded(child: yieldCard),
                                      const SizedBox(height: 8),
                                      Expanded(child: pkCard),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      return KeyedSubtree(
                        key: const ValueKey('home-editorial-bento'),
                        child: _HomeHeroCarousel(height: 132, slides: slides),
                      );
                    }),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                    child: _HomeHkLivePulseBar(
                      spec: buildHkDiningPulseSpec(
                        nowUtc: DateTime.now().toUtc(),
                        coupons: rawAreaCoupons,
                        packages: _packages,
                        area: _area,
                        station: _mtrStation,
                        english: context.tr('zh', 'en') == 'en',
                      ),
                      availableNowOnly: _availableNowOnly,
                      onToggleAvailableNow: () {
                        unawaited(HapticFeedback.selectionClick());
                        setState(() => _availableNowOnly = !_availableNowOnly);
                      },
                      onAskQbot: (spec) {
                        unawaited(HapticFeedback.lightImpact());
                        _qbotHintTimer?.cancel();
                        Tooltip.dismissAllToolTips();
                        Navigator.of(context).pushNamed(
                          '/qbot',
                          arguments: {
                            'prompt': spec.qbotPrompt,
                            'local': true,
                            'contextLabel': spec.sealLabel,
                          },
                        );
                      },
                    ),
                  ),
                  _HomeSavingsVaultStrip(
                    pointsBalance: _pointsBalance,
                    cashbackWithdrawable: _cashbackWithdrawable,
                    cashbackPending: _cashbackPending,
                    onOpenMall: () =>
                        Navigator.of(context).pushNamed('/points-mall'),
                    onOpenSecondary: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => cashbackEnabled
                            ? CashbackScreen(api: widget.api)
                            : StampCardDetailScreen(
                                api: widget.api, campaignId: 1),
                      ),
                    ),
                    onOpenStamps: () =>
                        Navigator.of(context).pushNamed('/stamps'),
                  ),
                  // 定位城市 / 区域芯片
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Wrap(
                      spacing: 8,
                      children: ['全部地區', '香港', '九龍', '新界'].map((a) {
                        final selected = _area == a;
                        return ChoiceChip(
                          label: Text(context.tr(a, const {'全部地區':'All regions','香港':'Hong Kong','九龍':'Kowloon','新界':'New Territories'}[a] ?? a)),
                          selected: selected,
                          selectedColor: CgColors.primary,
                          labelStyle: TextStyle(
                              color: selected ? Colors.white : CgColors.textPrimary),
                          onSelected: (_) {
                            if (selected) return;
                            setState(() => _area = a);
                            unawaited(_loadAreaCoupons());
                          },
                        );
                      }).toList(),
                    ),
                  ),
                  MtrAvailableNowBar(
                    availableNowOnly: _availableNowOnly,
                    onToggleAvailableNow: (v) =>
                        setState(() => _availableNowOnly = v),
                    selectedStation: _mtrStation,
                    onSelectStation: (s) => setState(() => _mtrStation = s),
                  ),
                  if (!_areaPending &&
                      !_areaError &&
                      filteredAreaCoupons.isNotEmpty)
                    _HomeYieldTimeBar(
                      key: const ValueKey('home-yield-time-bar'),
                      selectedIndex: _yieldWaveIndex,
                      onSelect: (idx) => setState(() => _yieldWaveIndex = idx),
                      onOpenLimited: widget.onOpenLimited,
                    ),
                  SectionHeader(
                      title: _area == '全部地區'
                          ? context.tr('熱門優惠', 'Popular offers')
                          : context.tr('區內優惠', 'Offers in this region'),
                      badgeText: (!_areaPending && areaCoupons.isNotEmpty)
                          ? context.tr('${areaCoupons.length} 款可領',
                              '${areaCoupons.length} offers')
                          : null,
                      onViewAll: _openPackageList),
                  if (_areaPending)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: SkeletonBox(height: 96),
                    )
                  else if (_areaError || areaCoupons.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_areaError
                              ? context.tr('未能載入所選地區的優惠。', 'Could not load offers for this region.')
                              : (rawAreaCoupons.isNotEmpty &&
                                      (_availableNowOnly || _mtrStation != null))
                                  ? context.tr('此站點或時段暫無可領優惠。',
                                      'No offers match this MTR station or time right now.')
                                  : context.tr('暫時沒有優惠。', 'No offers right now.')),
                          if (!_areaError &&
                              rawAreaCoupons.isNotEmpty &&
                              (_availableNowOnly || _mtrStation != null))
                            TextButton(
                              onPressed: () => setState(() {
                                _availableNowOnly = false;
                                _mtrStation = null;
                              }),
                              child: Text(context.tr('重設篩選', 'Reset filters')),
                            )
                          else
                            TextButton(
                              onPressed:
                                  _area == '全部地區' ? _load : _loadAreaCoupons,
                              child: Text(_areaError
                                  ? context.tr('重試', 'Retry')
                                  : context.tr('重新整理', 'Refresh')),
                            ),
                        ],
                      ),
                    )
                  else
                    LayoutBuilder(builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 720;
                      if (!wide) {
                        return Column(
                          children: [
                            for (final coupon in areaCoupons)
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                child: CouponCard(
                                  coupon: coupon,
                                  compact: true,
                                  onTap: () => widget.onOpenCoupon(coupon),
                                ),
                              ),
                          ],
                        );
                      }
                      final cardWidth = (constraints.maxWidth - 24 - 10) / 2;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 4,
                          children: [
                            for (final coupon in areaCoupons)
                              SizedBox(
                                width: cardWidth,
                                child: CouponCard(
                                  coupon: coupon,
                                  compact: true,
                                  onTap: () => widget.onOpenCoupon(coupon),
                                ),
                              ),
                          ],
                        ),
                      );
                    }),
                  if (MediaQuery.sizeOf(context).width < 680)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: _BentoSideCard(
                              cardKey: const ValueKey('home-bento-yield-card'),
                              darkCrimson: true,
                              tag: context.tr('閒時波峰閃購', 'Yield Flash'),
                              title: context.tr('下午茶低至 5 折', 'Off-peak 50% off'),
                              subtitle: context.tr('14:30 / 20:30 波段', 'Tap to grab deals'),
                              icon: Icons.bolt_rounded,
                              onTap: widget.onOpenLimited,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _BentoSideCard(
                              cardKey: const ValueKey('home-bento-pk-card'),
                              darkCrimson: false,
                              tag: context.tr('絕無隱形消費', 'All-in PK'),
                              title: context.tr('全包人均比價台', 'All-in PK'),
                              subtitle: context.tr('計清加一茶芥', 'Service & tea'),
                              icon: Icons.compare_arrows_rounded,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => PackageListScreen(
                                    api: widget.api,
                                    initialCompareMode: true,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (!_areaPending && lunchPassCoupons.length >= 2)
                    _LunchPassBanner(
                      api: widget.api,
                      coupons: lunchPassCoupons,
                      onOpenCoupon: widget.onOpenCoupon,
                    ),
                  if (topMustEatShops.isNotEmpty)
                    _MustEatRankingSection(
                      shops: topMustEatShops,
                      onOpenShop: widget.onOpenShop,
                      onViewNearby: () =>
                          Navigator.of(context).pushNamed('/nearby'),
                    ),
                  // Category labels come from the catalogue. Each remains a
                  // direct link to the existing category screen.
                  if (categories.isNotEmpty)
                    LayoutBuilder(builder: (context, constraints) {
                      final tileWidth = ((constraints.maxWidth - 40) / 4)
                          .clamp(78.0, 144.0);
                      final textGrowth = (MediaQuery.textScalerOf(context)
                                  .scale(13) - 13)
                              .clamp(0, 24) *
                          2;
                      return SizedBox(
                        height: 120.0 + textGrowth.toDouble(),
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                          itemCount: categories.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final category = categories[index] as Map;
                            final name = category['name'] as String? ?? '';
                            final english = category['name_en'] as String? ?? name;
                            final label = context.tr(name, english);
                            final image = switch (english.toLowerCase()) {
                              'food & drink' => 'assets/images/mvp-offer-dim-sum-platter.jpg',
                              'retail' => 'assets/images/mvp-offer-produce-basket.jpg',
                              'services' => 'assets/images/mvp-offer-hot-stone-spa.jpg',
                              _ => null,
                            };
                            return SizedBox(
                              width: tileWidth,
                              child: Material(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () => Navigator.of(context).pushNamed(
                                    '/category',
                                    arguments: category['id'] as int,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: image == null
                                            ? const ColoredBox(
                                                color: CgColors.statusAttentionBg,
                                                child: Icon(Icons.grid_view_rounded,
                                                  color: CgColors.primary, size: 30),
                                              )
                                            : CatalogPhoto(url: image),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 7),
                                        child: Text(label,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: CgColors.textPrimary,
                                          )),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      );
                    }),
                  // 限时砍价：无进行中活动时整块不显示
                  if (activeCampaigns.isNotEmpty) ...[
                    SectionHeader(title: context.tr('限時砍價','Limited-time bargains'), onViewAll: _openBargainList),
                    SizedBox(
                      height: 216 + (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(0, 32) * 4,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        itemCount: activeCampaigns.length + 1,
                        itemBuilder: (_, i) {
                          if (i == activeCampaigns.length) {
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: SizedBox(
                                width: 96,
                                height: 200,
                                child: Card(
                                  child: InkWell(
                                    onTap: _openBargainList,
                                    child: const Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(Icons.chevron_right,
                                            color: CgColors.primary, size: 32),
                                        SizedBox(height: 4),
                                        Text('查看全部',
                                            style: TextStyle(
                                                color: CgColors.primary,
                                                fontWeight: FontWeight.bold)),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: _BargainHomeCard(
                              campaign: activeCampaigns[i],
                              onTap: () => _openCampaign(activeCampaigns[i]),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  // 热门套餐：场景决策快筛 + 响应式多列网格
                  SectionHeader(title: context.tr('熱門套餐','Popular packages'), onViewAll: _openPackageList),
                  SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                      children: [
                        for (final (icon, label, highlight, onTap) in [
                          (
                            Icons.flash_on_rounded,
                            context.tr('免預約即食', 'No booking'),
                            false,
                            () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => PackageListScreen(
                                    api: widget.api, initialScene: 'no_booking'))),
                          ),
                          (
                            Icons.savings_outlined,
                            context.tr('人均 \$150 內', 'Under \$150/pp'),
                            false,
                            () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => PackageListScreen(
                                    api: widget.api, initialScene: 'under_150_pp'))),
                          ),
                          (
                            Icons.people_outline_rounded,
                            context.tr('雙人約會餐', 'For 2'),
                            false,
                            () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => PackageListScreen(
                                    api: widget.api, initialParty: 2))),
                          ),
                          (
                            Icons.verified_user_outlined,
                            context.tr('隨時退保障', 'Refundable'),
                            false,
                            () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => PackageListScreen(
                                    api: widget.api, initialScene: 'refundable'))),
                          ),
                          (
                            Icons.compare_arrows_rounded,
                            context.tr('套餐比價 PK', 'Compare deals'),
                            true,
                            () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => PackageListScreen(
                                    api: widget.api, initialCompareMode: true))),
                          ),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Material(
                              color: highlight
                                  ? CgColors.primary
                                  : Colors.white,
                              shape: StadiumBorder(
                                side: BorderSide(
                                  color: highlight
                                      ? CgColors.primary
                                      : CgColors.cardBorder,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: onTap,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 11, vertical: 6),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(icon,
                                          size: 14,
                                          color: highlight
                                              ? Colors.white
                                              : CgColors.primary),
                                      const SizedBox(width: 4),
                                      Text(
                                        label,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: highlight
                                              ? Colors.white
                                              : CgColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_packages.isEmpty && _packagesPending)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: SkeletonBox(height: 40),
                    )
                  else if (_packages.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(context.tr('暫時沒有熱門套餐。','No popular packages yet.'),
                          style: const TextStyle(color: CgColors.textSecondary)),
                    )
                  else
                    LayoutBuilder(builder: (context, constraints) {
                      final narrowOrLarge = constraints.maxWidth < 350 ||
                          MediaQuery.textScalerOf(context).scale(14) > 21;
                      final columns = narrowOrLarge
                          ? 1
                          : (constraints.maxWidth / 260).floor().clamp(2, 4);
                      final itemWidth =
                          (constraints.maxWidth - 24 - (columns - 1) * 8) /
                              columns;
                      final visiblePackages =
                          _packages.take(_visiblePackageLimit).toList();
                      final remainingPackages =
                          _packages.length - visiblePackages.length;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final package in visiblePackages)
                                  SizedBox(
                                    width: itemWidth,
                                    child: _PackageHomeCard(
                                      package: package,
                                      onTap: () => _openPackage(package),
                                    ),
                                  ),
                              ],
                            ),
                            if (remainingPackages > 0) ...[
                              const SizedBox(height: 12),
                              Container(
                                key: const ValueKey('home-packages-expand-bar'),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: CgColors.warmSurface,
                                  borderRadius: BorderRadius.circular(14),
                                  border:
                                      Border.all(color: CgColors.warmBorder),
                                ),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    FilledButton.tonalIcon(
                                      key: const ValueKey(
                                          'home-packages-show-more'),
                                      style: FilledButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFFFFECEA),
                                        foregroundColor: CgColors.primary,
                                        minimumSize: const Size(0, 40),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 14, vertical: 8),
                                        shape: const StadiumBorder(),
                                      ),
                                      onPressed: () => setState(() {
                                        _visiblePackageLimit =
                                            (_visiblePackageLimit + 12)
                                                .clamp(0, _packages.length);
                                      }),
                                      icon: const Icon(
                                          Icons.expand_more_rounded,
                                          size: 18),
                                      label: Text(
                                        context.tr(
                                          '展開更多精選套餐（尚有 $remainingPackages 款）',
                                          'Show more ($remainingPackages left)',
                                        ),
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800),
                                      ),
                                    ),
                                    TextButton.icon(
                                      style: TextButton.styleFrom(
                                        foregroundColor: CgColors.editorialInk,
                                        minimumSize: const Size(0, 40),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 8),
                                      ),
                                      onPressed: () =>
                                          Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => PackageListScreen(
                                            api: widget.api,
                                            initialCompareMode: true,
                                          ),
                                        ),
                                      ),
                                      icon: const Icon(
                                          Icons.compare_arrows_rounded,
                                          size: 16,
                                          color: CgColors.primary),
                                      label: Text(
                                        context.tr(
                                            '全包比價 PK →', 'Compare all →'),
                                        style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w800),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                  const SizedBox(height: 24),
                        ],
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
        Positioned(
          right: 16,
          bottom: 16,
          child: IgnorePointer(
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
                  label: context.tr('返回頂部', 'Back to top'),
                  child: Tooltip(
                    message: context.tr('返回頂部', 'Back to top'),
                    child: Material(
                      key: const ValueKey('home-back-to-top'),
                      color: Colors.white,
                      elevation: 3,
                      shadowColor: Colors.black.withValues(alpha: 0.14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                        side: const BorderSide(color: CgColors.warmBorder),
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
                                context.tr('頂部', 'Top'),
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
          ),
        ),
      ],
    );
  }
}

String _fmtHomePoints(int v) {
  final s = v.toString();
  return s.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
}

class _HeroSlide {
  const _HeroSlide({
    required this.kicker,
    required this.title,
    required this.cta,
    required this.image,
    required this.onTap,
  });

  final String kicker;
  final String title;
  final String cta;
  final String image;
  final VoidCallback onTap;
}

class _HomeHeroCarousel extends StatefulWidget {
  const _HomeHeroCarousel({required this.slides, this.height = 138});

  final List<_HeroSlide> slides;
  final double height;

  @override
  State<_HomeHeroCarousel> createState() => _HomeHeroCarouselState();
}

class _HomeHeroCarouselState extends State<_HomeHeroCarousel> {
  final PageController _controller = PageController();
  Timer? _autoTimer;
  int _index = 0;
  bool _hovered = false;
  bool _pointerDown = false;
  bool _focused = false;
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextReduce = MediaQuery.disableAnimationsOf(context);
    if (nextReduce != _reduceMotion) {
      _reduceMotion = nextReduce;
      _syncTimer();
    } else if (_autoTimer == null && !_reduceMotion && widget.slides.length > 1) {
      _syncTimer();
    }
  }

  void _syncTimer() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (_reduceMotion ||
        widget.slides.length <= 1 ||
        _hovered ||
        _pointerDown ||
        _focused) {
      return;
    }
    _autoTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_controller.hasClients) return;
      final next = (_index + 1) % widget.slides.length;
      _controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _goTo(int target) {
    if (!mounted || !_controller.hasClients || widget.slides.isEmpty) return;
    final wrapped = (target + widget.slides.length) % widget.slides.length;
    setState(() => _index = wrapped);
    if (_reduceMotion) {
      _controller.jumpToPage(wrapped);
    } else {
      _controller.animateToPage(
        wrapped,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.slides.isEmpty) return const SizedBox.shrink();
    return Focus(
      onFocusChange: (f) {
        _focused = f;
        _syncTimer();
      },
      child: MouseRegion(
        onEnter: (_) {
          _hovered = true;
          _syncTimer();
        },
        onExit: (_) {
          _hovered = false;
          _syncTimer();
        },
        child: Listener(
          onPointerDown: (_) {
            _pointerDown = true;
            _syncTimer();
          },
          onPointerUp: (_) {
            _pointerDown = false;
            _syncTimer();
          },
          onPointerCancel: (_) {
            _pointerDown = false;
            _syncTimer();
          },
          child: LayoutBuilder(builder: (context, constraints) {
            final showArrows =
                constraints.maxWidth >= 560 && widget.slides.length > 1;
            return Container(
              height: widget.height,
              decoration: BoxDecoration(
                color: const Color(0xFF7E1111),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0x33F7D47A)),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF7E1111).withValues(alpha: 0.16),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  PageView.builder(
                    controller: _controller,
                    itemCount: widget.slides.length,
                    onPageChanged: (i) => setState(() => _index = i),
                    itemBuilder: (context, i) {
                      final slide = widget.slides[i];
                      return InkWell(
                        onTap: slide.onTap,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            FractionallySizedBox(
                              alignment: Alignment.centerRight,
                              widthFactor: 0.72,
                              heightFactor: 1.0,
                              child: CatalogPhoto(
                                  url: slide.image, showOutline: false),
                            ),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    const Color(0xFF7E1111),
                                    const Color(0xFF9E1818)
                                        .withValues(alpha: 0.94),
                                    const Color(0xFF9E1818)
                                        .withValues(alpha: 0.36),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.34, 0.64, 1.0],
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                ),
                              ),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(18, 10, 18, 10),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 270),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 2.5),
                                          decoration: BoxDecoration(
                                            color: Colors.black
                                                .withValues(alpha: 0.28),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color: const Color(0xFFF7D47A)
                                                  .withValues(alpha: 0.55),
                                              width: 0.8,
                                            ),
                                          ),
                                          child: Text(
                                            slide.kicker,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                color: Color(0xFFFFE5B4),
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700),
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          slide.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 20,
                                              fontWeight: FontWeight.w800),
                                        ),
                                        const SizedBox(height: 10),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 12, vertical: 4.5),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF6E3B4),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: Text(
                                            slide.cta,
                                            style: const TextStyle(
                                                color: Color(0xFF5A2E00),
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w800),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  if (showArrows) ...[
                    Positioned(
                      right: 52,
                      top: 10,
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.32),
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: IconButton(
                          constraints:
                              const BoxConstraints.tightFor(width: 30, height: 30),
                          padding: EdgeInsets.zero,
                          iconSize: 18,
                          color: Colors.white,
                          tooltip: context.tr('上一張', 'Previous slide'),
                          onPressed: () => _goTo(_index - 1),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 14,
                      top: 10,
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.32),
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: IconButton(
                          constraints:
                              const BoxConstraints.tightFor(width: 30, height: 30),
                          padding: EdgeInsets.zero,
                          iconSize: 18,
                          color: Colors.white,
                          tooltip: context.tr('下一張', 'Next slide'),
                          onPressed: () => _goTo(_index + 1),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ),
                    ),
                  ],
                  if (widget.slides.length > 1)
                    Positioned(
                      right: 14,
                      bottom: 11,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < widget.slides.length; i++)
                            Semantics(
                              button: true,
                              label: context.tr('第 ${i + 1} 張優惠', 'Slide ${i + 1}'),
                              child: GestureDetector(
                                onTap: () => _goTo(i),
                                child: AnimatedContainer(
                                  duration: MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : const Duration(milliseconds: 200),
                                  curve: Curves.easeOut,
                                  width: i == _index ? 18 : 7,
                                  height: 7,
                                  margin: const EdgeInsets.only(left: 5),
                                  decoration: BoxDecoration(
                                    color: i == _index
                                        ? const Color(0xFFF7D47A)
                                        : Colors.white.withValues(alpha: 0.55),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _BentoSideCard extends StatelessWidget {
  const _BentoSideCard({
    required this.cardKey,
    required this.darkCrimson,
    required this.tag,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  final Key cardKey;
  final bool darkCrimson;
  final String tag;
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = darkCrimson ? Colors.white : CgColors.editorialInk;
    final sub = darkCrimson ? const Color(0xFFFFE0B2) : CgColors.textSecondary;
    return Material(
      key: cardKey,
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: darkCrimson
                  ? const [CgColors.primary, CgColors.primaryDark]
                  : const [Color(0xFFFFFCF6), Color(0xFFF8F1E5)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: darkCrimson
                  ? CgColors.brassGold.withValues(alpha: 0.45)
                  : const Color(0xFFE5D4B8),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: darkCrimson
                              ? const Color(0xFFF7D47A)
                              : CgColors.brassGold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: fg,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: sub),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: darkCrimson
                        ? Colors.white.withValues(alpha: 0.16)
                        : CgColors.brassGold.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    icon,
                    size: 16,
                    color: darkCrimson
                        ? const Color(0xFFF7D47A)
                        : CgColors.primary,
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

class _HomeYieldTimeBar extends StatelessWidget {
  const _HomeYieldTimeBar({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required this.onOpenLimited,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onOpenLimited;

  static const _waves = [
    (time: '全天', labelZh: '精選', labelEn: 'All', discountZh: '多款熱領', discountEn: 'All deals', level: 0.45),
    (time: '12:00', labelZh: '午市', labelEn: 'Lunch', discountZh: '85折', discountEn: '15% off', level: 0.62),
    (time: '14:30', labelZh: '下午茶', labelEn: 'Tea', discountZh: '低至5折', discountEn: '50% off', level: 1.00),
    (time: '18:30', labelZh: '晚市', labelEn: 'Dinner', discountZh: '75折', discountEn: '25% off', level: 0.72),
    (time: '20:30', labelZh: '尾市', labelEn: 'Late', discountZh: '盲袋6折', discountEn: '40% off', level: 0.88),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final hkHour = DateTime.now().toUtc().add(const Duration(hours: 8)).hour;
    final liveIdx = (hkHour >= 11 && hkHour <= 13)
        ? 1
        : (hkHour >= 14 && hkHour <= 17)
            ? 2
            : (hkHour >= 18 && hkHour <= 20)
                ? 3
                : (hkHour >= 21 || hkHour <= 3)
                    ? 4
                    : 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Material(
        color: CgColors.warmSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: CgColors.warmBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_graph_rounded,
                    size: 16, color: CgColors.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    t('今日時段折扣波峰 · 錯峰堂食最抵', 'Live Yield Time-Bar · Off-peak savings'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: CgColors.editorialInk,
                    ),
                  ),
                ),
                InkWell(
                  onTap: onOpenLimited,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      t('限時專場 >', 'Flash >'),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: CgColors.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 54,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < _waves.length; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    Expanded(
                      child: InkWell(
                        key: ValueKey('home-yield-slot-$i'),
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => onSelect(i),
                        child: AnimatedContainer(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 5),
                          decoration: BoxDecoration(
                            color: selectedIndex == i
                                ? CgColors.primary
                                : Color.lerp(
                                    const Color(0xFFFFFBF4),
                                    const Color(0xFFFFEBE7),
                                    _waves[i].level,
                                  ),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: selectedIndex == i
                                  ? CgColors.primaryDark
                                  : CgColors.warmBorder,
                            ),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (i == liveIdx && i > 0) ...[
                                      Container(
                                        width: 5.5,
                                        height: 5.5,
                                        decoration: BoxDecoration(
                                          color: selectedIndex == i
                                              ? const Color(0xFF86EFAC)
                                              : const Color(0xFF178046),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 3),
                                    ],
                                    Text(
                                      '${_waves[i].time} ${t(_waves[i].labelZh, _waves[i].labelEn)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: selectedIndex == i
                                            ? const Color(0xFFFFE5B4)
                                            : CgColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  t(_waves[i].discountZh, _waves[i].discountEn),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: selectedIndex == i
                                        ? Colors.white
                                        : CgColors.primary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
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
    );
  }
}

class HkDiningPulseSpec {
  const HkDiningPulseSpec({
    required this.waveId,
    required this.sealLabel,
    required this.summaryText,
    required this.qbotPrompt,
    required this.liveNowCount,
    required this.assuredCount,
  });

  final String waveId;
  final String sealLabel;
  final String summaryText;
  final String qbotPrompt;
  final int liveNowCount;
  final int assuredCount;
}

HkDiningPulseSpec buildHkDiningPulseSpec({
  required DateTime nowUtc,
  required List<Coupon> coupons,
  required List<Package> packages,
  String area = '全部地區',
  String? station,
  required bool english,
}) {
  final hk = nowUtc.toUtc().add(const Duration(hours: 8));
  final mins = hk.hour * 60 + hk.minute;
  final (String waveId, String sealZh, String sealEn, String topicZh, String topicEn) =
      switch (mins) {
    >= 360 && < 660 => (
        'morning',
        '早茶點心',
        'Morning Dim Sum',
        '早茶點心優惠',
        'dim sum & breakfast deals',
      ),
    >= 660 && < 870 => (
        'lunch',
        '午市即食',
        'Express Lunch',
        '免預約午餐優惠',
        'walk-in lunch deals',
      ),
    >= 870 && < 1050 => (
        'tea',
        '三點三下午茶',
        '3:15 Tea Break',
        '下午茶精選優惠',
        'afternoon tea deals',
      ),
    >= 1050 && < 1290 => (
        'dinner',
        '晚市開餐',
        'Dinner Tonight',
        '免預約2人晚餐套餐',
        'walk-in dinner sets for 2',
      ),
    _ => (
        'supper',
        '宵夜糖水',
        'Late Supper',
        '宵夜精選優惠',
        'late-night supper deals',
      ),
  };

  final liveCoupons = coupons
      .where((c) => c.remaining > 0 && isCouponAvailableNowHk(c, nowUtc))
      .length;
  final livePackages = packages
      .where((p) => p.stockLeft > 0 && (p.decision.availableNow ?? true))
      .length;
  final liveNowCount = liveCoupons + livePackages;

  final assuredCoupons = coupons
      .where((c) =>
          c.remaining > 0 &&
          (c.decision.noService ||
              c.decision.walkIn ||
              c.refundPolicy == 'anytime'))
      .length;
  final assuredPackages = packages
      .where((p) =>
          p.stockLeft > 0 &&
          (p.decision.noService ||
              p.decision.walkIn ||
              p.refundPolicy == 'anytime'))
      .length;
  final assuredCount = assuredCoupons + assuredPackages;

  final scope = (station != null && station.trim().isNotEmpty)
      ? station.trim()
      : (area != '全部地區' && area.trim().isNotEmpty ? area.trim() : '');
  const regionMapEn = {
    '香港': 'Hong Kong Island',
    '九龍': 'Kowloon',
    '新界': 'New Territories',
  };
  final scopeEn = regionMapEn[scope] ?? scope;
  final qbotPrompt = scope.isNotEmpty
      ? (english ? 'Best $topicEn in $scopeEn' : '推薦$scope$topicZh')
      : (english
          ? 'Recommend $topicEn available right now'
          : '推薦現在即食$topicZh');

  final summaryText = liveNowCount > 0
      ? (english
          ? '$liveNowCount live now · $assuredCount walk-in / auto-refund'
          : '現時即食 $liveNowCount 款 · 免加一/隨時退 $assuredCount 款')
      : (english
          ? 'Instant redeem · MTR nearby · Auto-refund'
          : '免預約即領即用 · 港鐵沿線覆蓋 · 過期自動退');

  return HkDiningPulseSpec(
    waveId: waveId,
    sealLabel: english ? sealEn : sealZh,
    summaryText: summaryText,
    qbotPrompt: qbotPrompt,
    liveNowCount: liveNowCount,
    assuredCount: assuredCount,
  );
}

class _HomeHkLivePulseBar extends StatelessWidget {
  const _HomeHkLivePulseBar({
    required this.spec,
    required this.availableNowOnly,
    required this.onToggleAvailableNow,
    required this.onAskQbot,
  });

  final HkDiningPulseSpec spec;
  final bool availableNowOnly;
  final VoidCallback onToggleAvailableNow;
  final ValueChanged<HkDiningPulseSpec> onAskQbot;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final sealBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: CgColors.primary,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: const BoxDecoration(
              color: Color(0xFFF7D47A),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            spec.sealLabel,
            style: const TextStyle(
              color: Color(0xFFFFFDF9),
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
    final summaryWidget = Text(
      spec.summaryText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        color: Color(0xFF3A2B28),
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
    final toggleBtn = Semantics(
      button: true,
      toggled: availableNowOnly,
      label: context.tr('只看現在即食優惠', 'Filter offers available right now'),
      child: InkWell(
        key: const ValueKey('home-hk-pulse-now-toggle'),
        borderRadius: BorderRadius.circular(999),
        onTap: onToggleAvailableNow,
        child: AnimatedContainer(
          duration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: BoxDecoration(
            color: availableNowOnly ? const Color(0xFF176836) : Colors.white,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: availableNowOnly
                  ? const Color(0xFF176836)
                  : const Color(0xFFDCC9B4),
            ),
          ),
          child: Text(
            availableNowOnly
                ? context.tr('即食中 ✓', 'Live ✓')
                : context.tr('只看即食', 'Live now'),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color:
                  availableNowOnly ? Colors.white : const Color(0xFF4A3B39),
            ),
          ),
        ),
      ),
    );
    final askQbotBtn = Semantics(
      button: true,
      label: context.tr('請 Q仔推薦當下時段 3 款好店', 'Ask Q仔 for top 3 deals now'),
      child: InkWell(
        key: const ValueKey('home-hk-pulse-ask-qbot'),
        borderRadius: BorderRadius.circular(999),
        onTap: () => onAskQbot(spec),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF1DC),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: const Color(0xFFDDB16A)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.chat_bubble_outline_rounded,
                size: 12,
                color: Color(0xFF7D4900),
              ),
              const SizedBox(width: 3.5),
              Text(
                context.tr('Q仔揀3款', 'Top 3'),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF7D4900),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Container(
      key: const ValueKey('home-hk-live-pulse'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFAF4),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE7D4BE)),
      ),
      child: LayoutBuilder(builder: (context, constraints) {
        final scaledTen = MediaQuery.textScalerOf(context).scale(10);
        final singleLine = constraints.maxWidth >= 336 && scaledTen <= 12.5;
        if (singleLine) {
          return Row(
            children: [
              sealBadge,
              const SizedBox(width: 7),
              Expanded(child: summaryWidget),
              const SizedBox(width: 6),
              toggleBtn,
              const SizedBox(width: 5),
              askQbotBtn,
            ],
          );
        }
        return Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                sealBadge,
                const SizedBox(width: 7),
                Flexible(child: summaryWidget),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [toggleBtn, askQbotBtn],
            ),
          ],
        );
      }),
    );
  }
}

class _HomeQuickAction extends StatefulWidget {
  const _HomeQuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlight = false,
    this.assetImage,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlight;
  final String? assetImage;

  @override
  State<_HomeQuickAction> createState() => _HomeQuickActionState();
}

class _HomeQuickActionState extends State<_HomeQuickAction> {
  bool _pressed = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final fallbackBadge = Icon(
      widget.icon,
      color: widget.highlight ? Colors.white : CgColors.primary,
      size: 24,
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          transform: Matrix4.translationValues(
            0,
            (_hovered && !_pressed && !reduceMotion) ? -2.0 : 0.0,
            0,
          ),
          child: AnimatedScale(
            scale: (_pressed && !reduceMotion) ? 0.96 : 1.0,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            child: InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                width: 68,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      padding: widget.assetImage != null
                          ? const EdgeInsets.all(2)
                          : EdgeInsets.zero,
                      decoration: BoxDecoration(
                        gradient: widget.assetImage != null
                            ? const LinearGradient(
                                colors: [Color(0xFFFFFFFF), Color(0xFFFFF5F2)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              )
                            : (widget.highlight
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xFFD93440),
                                      Color(0xFFB3222D)
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  )
                                : const LinearGradient(
                                    colors: [
                                      Color(0xFFFFF8F6),
                                      Color(0xFFFFECE8)
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  )),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _hovered
                              ? const Color(0xFFE0B4AC)
                              : (widget.highlight
                                  ? const Color(0x80F7D47A)
                                  : const Color(0xFFF0DFDB)),
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: _hovered
                                ? const Color(0xFFB31B1B)
                                    .withValues(alpha: 0.14)
                                : (widget.highlight
                                    ? CgColors.primary.withValues(alpha: 0.12)
                                    : Colors.black.withValues(alpha: 0.05)),
                            blurRadius: _hovered ? 12 : 8,
                            offset: Offset(0, _hovered ? 4 : 3),
                          ),
                        ],
                      ),
                      child: widget.assetImage != null
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(13),
                              child: Image.asset(
                                widget.assetImage!,
                                cacheWidth: 138,
                                width: 46,
                                height: 46,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    Center(child: fallbackBadge),
                              ),
                            )
                          : fallbackBadge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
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
    );
  }
}

class _BargainHomeCard extends StatelessWidget {
  const _BargainHomeCard({required this.campaign, required this.onTap});

  final BargainCampaign campaign;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final timeLeft = campaign.timeLeft;
    return SizedBox(
      width: 160,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: CatalogPhoto(url: campaign.image)),
              Padding(
                padding: const EdgeInsets.all(10),
                child: OfferCardSummary(
                  title: campaign.name,
                  price: context.tr('起價 ${formatHkd(campaign.originalPrice)}',
                      'Starts at ${formatHkd(campaign.originalPrice)}'),
                  location: campaign.shopName,
                  condition: timeLeft == null
                      ? context.tr('底價 ${formatHkd(campaign.floorPrice)}',
                          'Floor ${formatHkd(campaign.floorPrice)}')
                      : context.tr('剩 ${formatCountdown(timeLeft)}',
                          '${formatCountdown(timeLeft)} left'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PackageHomeCard extends StatelessWidget {
  const _PackageHomeCard({required this.package, required this.onTap});

  final Package package;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final branch = package.branches.length == 1
        ? OfferBranch.fromJson(package.branches.single).name : '';
    final perPerson = package.personCount > 0 && package.packagePrice > 0
        ? package.payablePerPerson.toStringAsFixed(2)
        : null;
    final saveBadge = package.savePercent >= 5
        ? context.tr('慳 ${package.savePercent.round()}%',
            'Save ${package.savePercent.round()}%')
        : (package.saveAmount > 0
            ? context.tr('省 ${formatHkd(package.saveAmount)}',
                'Save ${formatHkd(package.saveAmount)}')
            : null);
    final totalStock = package.soldCount + package.stockLeft;
    final heatRatio = totalStock > 0
        ? (package.soldCount / totalStock).clamp(0.05, 0.98)
        : 0.0;
    return RepaintBoundary(
      child: CgHoverSurface(
        borderRadius: BorderRadius.circular(16),
        child: Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: CgColors.warmBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CatalogPhoto(url: package.image),
                      if (saveBadge != null)
                        Positioned(
                          left: 8,
                          top: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFFD63228), Color(0xFFB31B1B)],
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              saveBadge,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      if (perPerson != null)
                        Positioned(
                          left: 8,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              context.tr('人均 \$$perPerson/位', '\$$perPerson/pp'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OfferCardSummary(
                        title: package.name,
                        price: formatHkd(package.packagePrice),
                        cashbackEligible: package.cashbackEligible,
                        originalPrice: package.originalPrice >
                                    package.packagePrice &&
                                package.originalPrice.isFinite
                            ? package.originalPrice
                            : null,
                        location: branch.isEmpty ? package.shopName : branch,
                        condition: package.isNonRefundable
                            ? context.tr('不設退款', 'Non-refundable')
                            : package.needBooking
                                ? context.tr('需提前預約', 'Booking required')
                                : package.timeSlots.firstOrNull ??
                                    context.tr('${package.personCount} 人用',
                                        'Serves ${package.personCount}'),
                      ),
                      if (package.soldCount > 0 || package.stockLeft > 0) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: heatRatio,
                                  minHeight: 4,
                                  backgroundColor: const Color(0xFFF3E7E4),
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                          Color(0xFFE85A24)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              package.soldCount > 0
                                  ? context.tr('已售 ${package.soldCount}',
                                      '${package.soldCount} sold')
                                  : context.tr('剩 ${package.stockLeft} 份',
                                      '${package.stockLeft} left'),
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
    );
  }
}

/// Search page: live suggestions (three branches), recent + hot searches.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.api,
    required this.onOpenCoupon,
    required this.onOpenShop,
  });

  final ApiClient api;
  final void Function(Coupon) onOpenCoupon;
  final void Function(Shop) onOpenShop;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _ctrl = TextEditingController();
  String _query = '';
  String _resultKind = 'all';
  Set<MealFilter> _mealFilters = {};
  void _toggleMeal(MealFilter f) => setState(() => _mealFilters = toggleMealFilter(_mealFilters, f));
  bool _clearingHistory = false;
  int _historyRevision = 0;
  int _resultSelection = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _useSearchText(String text) {
    if (text.isNotEmpty) {
      HapticFeedback.selectionClick();
      FocusManager.instance.primaryFocus?.unfocus();
    }
    _ctrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    setState(() {
      _query = text.trim();
      _resultKind = 'all';
    });
  }

  Future<void> _clearHistory() async {
    final revision = widget.api.sessionRevision;
    setState(() => _clearingHistory = true);
    try {
      await widget.api.clearSearchHistory();
      if (mounted && revision == widget.api.sessionRevision) {
        setState(() => _historyRevision++);
      }
    } catch (_) {
      if (mounted && revision == widget.api.sessionRevision) {
        showCgToast(
            context,
            context.tr('未能清除搜尋記錄，請重試',
                'Could not clear recent searches. Please retry.'));
      }
    } finally {
      if (mounted) setState(() => _clearingHistory = false);
    }
  }

  void _showResultError() {
    if (mounted) {
      showCgToast(
          context, context.tr('未能載入，請重試', 'Could not load. Please retry.'));
    }
  }

  Future<void> _openResult(Map row) async {
    final selection = ++_resultSelection;
    final keyword = _query;
    final api = widget.api;
    final revision = api.sessionRevision;
    bool isCurrent() =>
        mounted &&
        _resultSelection == selection &&
        _query == keyword &&
        api.sessionRevision == revision &&
        ModalRoute.isCurrentOf(context) != false;

    try {
      final id = row['id'] as int;
      if (row['kind'] == 'coupon') {
        final data = await api.couponDetails(id);
        if (!isCurrent()) return;
        final coupon = Coupon.fromJson(data['coupon']);
        api.rememberSearch(keyword);
        widget.onOpenCoupon(coupon);
      } else if (row['kind'] == 'package') {
        if (!isCurrent()) return;
        api.rememberSearch(keyword);
        await Navigator.of(context).pushNamed('/package-details', arguments: id);
      } else if (row['kind'] == 'branch' || row['has_branch'] == 1) {
        if (!isCurrent()) return;
        api.rememberSearch(keyword);
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => BranchResults(
                      api: api,
                      shopId: id,
                      keyword: keyword,
                      onOpenCoupon: widget.onOpenCoupon,
                      openShop: () async {
                        try {
                          final data = await api.shopDetails(id);
                          if (!mounted || api.sessionRevision != revision) {
                            return;
                          }
                          widget.onOpenShop(Shop.fromJson(data['shop']));
                        } catch (_) {
                          _showResultError();
                        }
                      },
                    )));
      } else {
        final data = await api.shopDetails(id);
        if (!isCurrent()) return;
        final shop = Shop.fromJson(data['shop']);
        api.rememberSearch(keyword);
        widget.onOpenShop(shop);
      }
    } catch (_) {
      if (isCurrent()) _showResultError();
    }
  }

  Widget _recentSearches(List<String> keywords) {
    final t = context.tr;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEDE2DF)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A1A1A1A),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.history_rounded,
              size: 18, color: CgColors.textSecondary),
          const SizedBox(width: 6),
          Expanded(
              child: Text(t('最近搜尋', 'Recent Searches'),
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700))),
          if (keywords.isNotEmpty)
            TextButton(
                onPressed: _clearingHistory ? null : _clearHistory,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: CgColors.textSecondary,
                ),
                child: Text(t('清除記錄', 'Clear history'))),
        ]),
        const SizedBox(height: 8),
        if (keywords.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              t('沒有最近搜尋', 'No recent searches'),
              style: const TextStyle(
                fontSize: 13,
                color: CgColors.textSecondary,
              ),
            ),
          )
        else
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final keyword in keywords)
              ActionChip(
                tooltip: keyword,
                backgroundColor: const Color(0xFFFAF6F5),
                side: const BorderSide(color: Color(0xFFEBDCD8)),
                shape: const StadiumBorder(),
                label: Text(
                  keyword,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: CgColors.textPrimary,
                  ),
                ),
                onPressed: () => _useSearchText(keyword),
              ),
          ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    const hotItems = [
      ('壽司', 'Sushi'),
      ('火鍋', 'Hotpot'),
      ('灣仔', 'Wan Chai'),
      ('銅鑼灣', 'Causeway Bay'),
      ('尖沙咀', 'Tsim Sha Tsui'),
      ('點心', 'Dim Sum'),
      ('咖啡', 'Coffee'),
      ('水療', 'Spa'),
    ];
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
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 14),
          child: Container(
            height: 40,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x18000000),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
              style: const TextStyle(
                fontSize: 14,
                color: CgColors.textPrimary,
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                hintText: t('搜尋商戶或優惠', 'Search stores and offers'),
                hintStyle: const TextStyle(
                  fontSize: 13.5,
                  color: CgColors.textSecondary,
                ),
                prefixIcon: const Icon(Icons.search,
                    size: 19, color: CgColors.primary),
                suffixIcon: _ctrl.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        color: CgColors.textSecondary,
                        tooltip: t('清除搜尋文字', 'Clear search text'),
                        onPressed: () => _useSearchText(''),
                      ),
              ),
              onChanged: (value) => setState(() {
                _query = value.trim();
                _resultKind = 'all';
              }),
            ),
          ),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: _query.isEmpty
              ? ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.all(16),
                  children: [
                  ListenableBuilder(
                      listenable: widget.api,
                      builder: (context, _) {
                        if (!widget.api.isLoggedIn) {
                          return _recentSearches(const []);
                        }
                        return RequestView(
                          key: ValueKey(
                              (widget.api.sessionRevision, _historyRevision)),
                          load: widget.api.recentSearches,
                          content: _recentSearches,
                        );
                      }),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFEDE2DF)),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x0A1A1A1A),
                          blurRadius: 10,
                          offset: Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.local_fire_department_rounded,
                                size: 19, color: CgColors.primary),
                            const SizedBox(width: 6),
                            Text(t('熱門搜尋', 'Popular Searches'),
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700)),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (var i = 0; i < hotItems.length; i++)
                              InkWell(
                                onTap: () => _useSearchText(
                                    t(hotItems[i].$1, hotItems[i].$2)),
                                borderRadius: BorderRadius.circular(20),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: i < 3
                                        ? const Color(0xFFFFF5F4)
                                        : const Color(0xFFFAF8F7),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: i < 3
                                          ? const Color(0xFFF3C7C3)
                                          : const Color(0xFFEBDCD8),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (i < 3) ...[
                                        Container(
                                          width: 16,
                                          height: 16,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: i == 0
                                                ? CgColors.primary
                                                : i == 1
                                                    ? CgColors.orange
                                                    : CgColors.amber,
                                            borderRadius:
                                                BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            '${i + 1}',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      Text(
                                        t(hotItems[i].$1, hotItems[i].$2),
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: i < 3
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          color: CgColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    key: const ValueKey('search-scene-shortcuts'),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBF9),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: CgColors.warmBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.explore_rounded,
                                size: 18, color: Color(0xFF9A640A)),
                            const SizedBox(width: 6),
                            Text(
                              t('港鐵美食快速探索', 'Quick HK Dining Picks'),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        LayoutBuilder(builder: (context, constraints) {
                          final halfWidth = (constraints.maxWidth - 8) / 2;
                          final scenes = [
                            (
                              Icons.local_fire_department_rounded,
                              t('銅鑼灣人氣火鍋', 'Causeway Bay Hotpot'),
                              t('銅鑼灣', 'Causeway Bay'),
                            ),
                            (
                              Icons.lunch_dining_rounded,
                              t('中環抵食午市', 'Central Lunch Deals'),
                              t('中環', 'Central'),
                            ),
                            (
                              Icons.coffee_rounded,
                              t('下午茶／咖啡優惠', 'Tea & Coffee Offers'),
                              t('咖啡', 'Coffee'),
                            ),
                            (
                              Icons.set_meal_rounded,
                              t('人氣日料壽司', 'Popular Sushi'),
                              t('壽司', 'Sushi'),
                            ),
                          ];
                          return Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final (icon, title, q) in scenes)
                                SizedBox(
                                  width: halfWidth,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => _useSearchText(q),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 9),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                            color: const Color(0xFFF0E4E1)),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(icon,
                                              size: 16,
                                              color: CgColors.primary),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w700,
                                                color: CgColors.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),
                ])
              : RequestView(
                  key: ValueKey(_query),
                  load: () => widget.api.suggestions(_query),
                  content: (rows) {
                    if (rows.isEmpty) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: const BoxDecoration(
                                  color: Color(0xFFFFF1F0),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.search_off_rounded,
                                  size: 30,
                                  color: CgColors.primary,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                t('沒有資料', 'No Data Found'),
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: CgColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                t('試試熱門關鍵字', 'Try popular searches'),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: CgColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: [
                                  for (final (zh, en) in const [
                                    ('銅鑼灣', 'Causeway Bay'),
                                    ('火鍋', 'Hotpot'),
                                    ('咖啡', 'Coffee'),
                                  ])
                                    InkWell(
                                      borderRadius: BorderRadius.circular(18),
                                      onTap: () => _useSearchText(t(zh, en)),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(18),
                                          border: Border.all(
                                              color: CgColors.warmBorder),
                                        ),
                                        child: Text(
                                          t(zh, en),
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: CgColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              OutlinedButton.icon(
                                key: const ValueKey('search-empty-ask-qbot-btn'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(150, 42),
                                  shape: const StadiumBorder(),
                                ),
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  Navigator.of(context).pushNamed(
                                    '/qbot',
                                    arguments: {
                                      'prompt': t(
                                        '$_query 有咩精選優惠？',
                                        'Any deals for $_query?',
                                      ),
                                      'local': true,
                                      'contextLabel': _query,
                                    },
                                  );
                                },
                                icon: const Icon(Icons.smart_toy_outlined,
                                    size: 17),
                                label: Text(t('問 Q仔搵「$_query」替代優惠', 'Ask Q仔 for "$_query"')),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    String rowKind(Map row) {
                      final k = row['kind'];
                      if (k == 'coupon') return 'coupon';
                      if (k == 'package') return 'package';
                      if (k == 'branch' || row['has_branch'] == 1) {
                        return 'branch';
                      }
                      return 'shop';
                    }
                    final couponCount =
                        rows.where((r) => rowKind(r as Map) == 'coupon').length;
                    final packageCount =
                        rows.where((r) => rowKind(r as Map) == 'package').length;
                    final branchCount =
                        rows.where((r) => rowKind(r as Map) == 'branch').length;
                    final shopCount =
                        rows.length - couponCount - packageCount - branchCount;
                    final activeKind = switch (_resultKind) {
                      'coupon' when couponCount > 0 => 'coupon',
                      'package' when packageCount > 0 => 'package',
                      'shop' when shopCount > 0 => 'shop',
                      'branch' when branchCount > 0 => 'branch',
                      _ => 'all',
                    };
                    final kindRows = activeKind == 'all'
                        ? rows
                        : rows
                            .where((r) => rowKind(r as Map) == activeKind)
                            .toList();
                    final visibleRows = _mealFilters.isEmpty ? kindRows : kindRows.where((r) =>
                      rowKind(r) == 'coupon' && OfferDecision.fromJson(r).matches(_mealFilters)).toList();
                    final relax = visibleRows.isEmpty ? relaxation(_mealFilters, kindRows.where(
                      (r) => rowKind(r) == 'coupon').map<OfferDecision>((r) => OfferDecision.fromJson(r))) : null;
                    return Column(
                      children: [
                        Container(
                          key: const ValueKey('search-result-filters'),
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                MealFilterChips(_mealFilters, _toggleMeal),
                                for (final (id, label) in [
                                  ('all', t('全部 (${rows.length})', 'All (${rows.length})')),
                                  if (couponCount > 0)
                                    ('coupon', t('優惠券 ($couponCount)', 'Coupons ($couponCount)')),
                                  if (packageCount > 0)
                                    ('package', t('套餐 ($packageCount)', 'Packages ($packageCount)')),
                                  if (shopCount > 0)
                                    ('shop', t('商戶 ($shopCount)', 'Stores ($shopCount)')),
                                  if (branchCount > 0)
                                    ('branch', t('分店 ($branchCount)', 'Branches ($branchCount)')),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(18),
                                      onTap: () {
                                        if (activeKind != id) {
                                          HapticFeedback.selectionClick();
                                        }
                                        setState(() => _resultKind = id);
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: activeKind == id
                                              ? CgColors.primary
                                              : Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(18),
                                          border: Border.all(
                                            color: activeKind == id
                                                ? CgColors.primary
                                                : CgColors.warmBorder,
                                          ),
                                        ),
                                        child: Text(
                                          label,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: activeKind == id
                                                ? Colors.white
                                                : CgColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (visibleRows.isEmpty) Text(t('暫無符合條件的優惠', 'No matching offers')),
                        if (relax != null) RelaxMealFilter(relax, _toggleMeal),
                        Expanded(
                          child: ListView.separated(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.all(12),
                            itemCount: visibleRows.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final row = visibleRows[idx];
                              final kind = row['kind'];
                              final isCoupon = kind == 'coupon';
                              final isPackage = kind == 'package';
                              final isBranch =
                                  kind == 'branch' || row['has_branch'] == 1;
                              final icon = isCoupon
                                  ? Icons.confirmation_number_outlined
                                  : isPackage
                                      ? Icons.restaurant_menu_rounded
                                      : isBranch
                                          ? Icons.place_outlined
                                          : Icons.storefront_outlined;
                              final badgeLabel = isCoupon
                                  ? t('優惠券', 'Coupon')
                                  : isPackage
                                      ? t('套餐', 'Package')
                                      : isBranch
                                          ? t('分店', 'Branch')
                                          : t('商戶', 'Shop');
                              final badgeBg = isCoupon
                                  ? const Color(0xFFFFF0EE)
                                  : isPackage
                                      ? const Color(0xFFFFF4DC)
                                      : isBranch
                                          ? const Color(0xFFFFF7E6)
                                          : const Color(0xFFF3F5F8);
                              final badgeFg = isCoupon
                                  ? CgColors.primary
                                  : isPackage
                                      ? const Color(0xFF8C5300)
                                      : isBranch
                                          ? const Color(0xFF9A5B00)
                                          : CgColors.textSecondary;
                              final subtitle = [
                                if ((row['subtitle'] ?? '').toString().isNotEmpty) row['subtitle'],
                                if (isCoupon) ...[if (OfferDecision.fromJson(row).priceLabel(t) case final price?) price],
                              ].join(' · ');
                              return RepaintBoundary(
                                child: CgHoverSurface(
                                  borderRadius: BorderRadius.circular(14),
                                  child: Material(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                            color: const Color(0xFFEDE2DF)),
                                      ),
                                      child: ListTile(
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                        ),
                                        leading: Container(
                                          width: 40,
                                          height: 40,
                                          decoration: BoxDecoration(
                                            color: badgeBg,
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: Icon(icon,
                                              size: 20, color: badgeFg),
                                        ),
                                        title: Text(
                                          row['title'],
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            color: CgColors.textPrimary,
                                          ),
                                        ),
                                        subtitle: subtitle.isEmpty
                                            ? null
                                            : Text(
                                                subtitle,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  color: CgColors.textSecondary,
                                                ),
                                              ),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 3),
                                              decoration: BoxDecoration(
                                                color: badgeBg,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                badgeLabel,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: badgeFg,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            const Icon(
                                                Icons.chevron_right_rounded,
                                                size: 18,
                                                color: CgColors.textSecondary),
                                          ],
                                        ),
                                        onTap: () => _openResult(row),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// Coupon detail: image, amount, validity, terms, claim button (>=56px).
String couponBranchScopeText(BuildContext context, Coupon coupon) {
  if (coupon.branchRestricted) {
    return context.tr('只限指定分店，請向商戶確認。', 'Selected branches only. Check with the merchant.');
  }
  return coupon.branchScopeKnown
      ? context.tr('全線分店適用', 'Valid at all branches')
      : context.tr('請向商戶確認適用分店。', 'Check eligible branches with the merchant.');
}

class CouponDetailScreen extends StatefulWidget {
  const CouponDetailScreen(
      {super.key,
      required this.api,
      required this.coupon,
      this.fromShare = false,
      this.readOnly = false,
      this.loadPublicDetails = false,
      this.shareKey,
      this.initialDetail,
      this.detailSession});

  final ApiClient api;
  final Coupon coupon;
  final bool fromShare;
  final bool readOnly;
  final bool loadPublicDetails;
  final String? shareKey;
  final Map<String, dynamic>? initialDetail;
  final int? detailSession;

  @override
  State<CouponDetailScreen> createState() => _CouponDetailScreenState();
}

class _CouponDetailScreenState extends State<CouponDetailScreen> {
  bool _claimed = false;
  bool _claiming = false;
  bool _checkingShare = false;
  bool _presentationKnown = false;
  bool _openingQr = false;
  bool _readingClaim = false;
  Future<void>? _claimRefresh;
  WalletItem? _presentableItem;
  int? _remaining, _claimedWalletItemId;
  String? _status;
  bool? _cashbackEligible;
  Map<String, dynamic>? _detailUsageRules;
  String? _detailTerms;
  Shop? _shop;
  Map<int, int> _ratingDistribution = const {};
  List<({String tag, int count})> _popularTags = const [];
  List<OfferBranch> _detailBranches = const [];
  List<OfferBranch> _shopBranches = const [];
  Map<String, dynamic>? _stampCard;
  List<Coupon> _moreCoupons = const [];
  List<Package> _shopPackages = const [];
  List<Review> _latestReviews = const [];
  int _claimRead = 0;
  late int _session;
  late String _purchaseRef;

  @override
  void initState() {
    super.initState();
    _purchaseRef = 'coupon-${widget.coupon.id}-${DateTime.now().microsecondsSinceEpoch}';
    _session = widget.api.sessionRevision;
    widget.api.addListener(_sessionChanged);
    if (!widget.readOnly && widget.coupon.packageId == null) {
      final detail = widget.initialDetail;
      if (detail != null && widget.detailSession == _session) {
        _applyDetail(detail);
      } else if (widget.api.isLoggedIn || widget.loadPublicDetails) {
        _claimRefresh = _readClaim();
      }
    }
  }

  @override
  void dispose() {
    widget.api.removeListener(_sessionChanged);
    super.dispose();
  }

  void _sessionChanged() {
    if (_session == widget.api.sessionRevision) return;
    _session = widget.api.sessionRevision;
    _claimRefresh = null;
    setState(() {
      _readingClaim = false;
      _claimed = false;
      _claimedWalletItemId = _remaining = null;
      _status = null;
      _detailUsageRules = null;
      _detailTerms = null;
      _presentableItem = null;
      _presentationKnown = false;
      _shop = null;
      _ratingDistribution = const {};
      _popularTags = const [];
      _detailBranches = const [];
      _shopBranches = const [];
      _stampCard = null;
      _moreCoupons = const [];
      _shopPackages = const [];
      _latestReviews = const [];
    });
    if (!widget.readOnly &&
        (widget.api.isLoggedIn || widget.loadPublicDetails) &&
        widget.coupon.packageId == null) {
      _claimRefresh = _readClaim();
    }
  }

  Future<void> _shareCoupon() async {
    final coupon = widget.coupon;
    if (_checkingShare) return;
    setState(() => _checkingShare = true);
    try {
      final share = await _loadSharedCoupon(widget.api, coupon.id, key: widget.shareKey);
      final published = share.coupon;
      if (publicTrial &&
          (published.name != coupon.name || published.shopName != coupon.shopName ||
           published.terms != coupon.terms || published.salePrice != coupon.salePrice ||
           published.minSpend != coupon.minSpend ||
           published.type != coupon.type || published.amountText != coupon.amountText)) {
        if (mounted) _shareUnavailable();
        return;
      }
      final link = customerShareUri('coupon', publicTrial ? '${coupon.id}-${share.key}' : '${coupon.id}');
      if (link == null) throw const FormatException('Invalid share address');
      if (mounted) {
        final english = context.tr('zh', 'en') == 'en';
        await showCustomerShare(
          context,
          title: context.tr('分享優惠券', 'Share coupon'),
          uri: link,
          badgeLabel: context.tr('精選禮遇', 'Featured offer'),
          sharePitch: english
              ? '[Coupon!Go Offer] ${coupon.shopName} — ${coupon.name}'
              : '【Coupon!Go 優惠推介】${coupon.shopName} — ${coupon.name}',
          message: publicTrial
              ? context.tr('朋友會看到試用目錄中的優惠詳情。', 'Friends will see this offer in the trial catalog.')
              : context.tr('朋友可開啟連結查看優惠詳情。', 'Friends can open the link to view this offer.'));
      }
    } on ApiException catch (error) {
      if (mounted) {
        if (error.status == 404) {
          _shareUnavailable();
        } else {
          showCgToast(context, context.tr('暫時未能分享，請重試。', 'Could not share right now. Try again.'));
        }
      }
    } catch (_) {
      if (mounted) showCgToast(context, context.tr('暫時未能分享，請重試。', 'Could not share right now. Try again.'));
    } finally {
      if (mounted) setState(() => _checkingShare = false);
    }
  }

  void _shareUnavailable() => showCgToast(context, publicTrial
      ? context.tr('只有試用目錄內的公開優惠可分享。', 'Only public offers in the trial catalog can be shared.')
      : context.tr('此優惠券暫不能分享。', 'This coupon is unavailable for sharing.'));

  Future<void> _readClaim() async {
    final session = _session;
    final read = ++_claimRead;
    setState(() => _readingClaim = true);
    try {
      final detail = await widget.api.couponDetails(widget.coupon.id)
          .timeout(const Duration(seconds: 8));
      if (!mounted || session != _session || read != _claimRead) return;
      setState(() => _applyDetail(detail));
    } catch (_) {
      if (!mounted || session != _session || read != _claimRead) return;
      // Do not offer a potentially redeemed item after a failed refresh.
      setState(() {
        _presentableItem = null;
        _presentationKnown = false;
      });
    } finally {
      if (mounted && session == _session && read == _claimRead) {
        setState(() => _readingClaim = false);
      }
    }
  }

  void _applyDetail(Map<String, dynamic> detail) {
    _presentableItem = _presentationItem(detail['presentable_wallet_item']);
    _claimed = _presentableItem != null || detail['is_claimed'] == true;
    _presentationKnown = detail.containsKey('presentable_wallet_item');
    _remaining = detail['coupon']?['remaining'] as int?;
    _status = detail['coupon']?['status'] as String?;
    final eligible = detail['coupon']?['cashback_eligible'];
    if (eligible is bool) _cashbackEligible = eligible;
    final rawUsage = detail['coupon']?['usage_rules'];
    if (rawUsage is Map) {
      _detailUsageRules = Map<String, dynamic>.from(rawUsage);
    }
    final rawTerms = detail['coupon']?['additional_terms'];
    if (rawTerms is String && rawTerms.trim().isNotEmpty) {
      _detailTerms = rawTerms;
    }
    final rawShop = detail['shop'];
    if (rawShop is Map<String, dynamic>) {
      _shop = Shop.fromJson(rawShop);
    }
    final rawDist = detail['rating_distribution'];
    if (rawDist is Map) {
      _ratingDistribution = {
        for (final entry in rawDist.entries)
          if (int.tryParse('${entry.key}') != null)
            int.parse('${entry.key}'): (entry.value as num?)?.toInt() ?? 0,
      };
    }
    final rawTags = detail['popular_tags'];
    if (rawTags is List) {
      _popularTags = [
        for (final item in rawTags)
          if (item is Map && '${item['tag'] ?? ''}'.trim().isNotEmpty)
            (
              tag: '${item['tag']}'.trim(),
              count: (item['count'] as num?)?.toInt() ?? 0,
            )
          else if (item is String && item.trim().isNotEmpty)
            (tag: item.trim(), count: 0),
      ];
    }
    final rawCouponBranches = detail['coupon']?['branches'];
    if (rawCouponBranches is List) {
      _detailBranches = rawCouponBranches
          .whereType<Map<String, dynamic>>()
          .map(OfferBranch.fromJson)
          .where((b) => b.name.isNotEmpty)
          .toList();
    }
    final rawShopBranches = detail['shop_branches'];
    if (rawShopBranches is List) {
      _shopBranches = rawShopBranches
          .whereType<Map<String, dynamic>>()
          .map(OfferBranch.fromJson)
          .where((b) => b.name.isNotEmpty)
          .toList();
    }
    final rawStamp = detail['stamp_card'];
    _stampCard =
        rawStamp is Map ? Map<String, dynamic>.from(rawStamp) : null;
    final rawMore = detail['more_coupons'];
    if (rawMore is List) {
      _moreCoupons = rawMore
          .whereType<Map<String, dynamic>>()
          .map(Coupon.fromJson)
          .toList();
    }
    final rawPkgs = detail['shop_packages'];
    if (rawPkgs is List) {
      _shopPackages = rawPkgs
          .whereType<Map<String, dynamic>>()
          .map(Package.fromJson)
          .toList();
    }
    final rawReviews = detail['latest_reviews'];
    if (rawReviews is List) {
      _latestReviews = rawReviews
          .whereType<Map<String, dynamic>>()
          .map(Review.fromJson)
          .toList();
    }
  }

  WalletItem? _presentationItem(dynamic raw) =>
      WalletItem.forPresentation(raw, widget.coupon.id);

  Future<void> _showClaimedCoupon() async {
    final item = _presentableItem;
    if (_openingQr || (item == null && _presentationKnown)) return;
    final session = _session;
    setState(() => _openingQr = true);
    try {
      if (item == null) {
        await openClaimedCouponWallet(context, widget.api,
            couponId: widget.coupon.id, walletItemId: _claimedWalletItemId);
      } else {
        await openWalletCouponQr(context, widget.api, item,
            fromCouponDetail: true, expectedSession: session);
      }
      if (mounted && session == _session && widget.api.isLoggedIn) {
        await _readClaim();
      }
    } finally {
      if (mounted) setState(() => _openingQr = false);
    }
  }

  bool get _soldOut =>
      (_remaining ?? widget.coupon.remaining) <= 0 ||
      (_status ?? widget.coupon.status) == 'sold_out';

  Future<void> _activateCoupon(Coupon c, bool eligibleCashback) async {
    if (_claiming || _openingQr) return;
    if (!c.isPaid && _claimed) {
      await _showClaimedCoupon();
      return;
    }
    if (_soldOut) return;
    var claimSession = _session;
    setState(() => _claiming = true);
    try {
      if (!widget.api.isLoggedIn) {
        if (!await guestLoginPrompt(context) || !mounted) return;
        await Navigator.of(context).pushNamed('/login');
        if (!widget.api.isLoggedIn || !mounted) return;
        claimSession = _session;
        await _claimRefresh;
        if (!mounted || claimSession != _session) return;
        if (!c.isPaid && _claimed) {
          await _showClaimedCoupon();
          return;
        }
        if (_soldOut) return;
      }
      if (c.isPaid) {
        final result = await widget.api
            .purchasePaidCoupon(c.id, 'card', clientRef: _purchaseRef);
        final order =
            PackageOrder.fromJson(result['order'] as Map<String, dynamic>);
        if (!mounted) return;
        final done = await showPaymentSheet(context, widget.api, order,
            cashbackEligible: eligibleCashback);
        if (done == true && mounted) {
          _purchaseRef =
              'coupon-${c.id}-${DateTime.now().microsecondsSinceEpoch}';
          await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  PaymentResultScreen(api: widget.api, initialOrder: order)));
        }
        return;
      }
      claimSession = _session;
      ++_claimRead;
      final result = await widget.api.claimCoupon(c.id);
      if (!mounted || claimSession != _session) return;
      final presentable = _presentationItem(result['wallet_item']);
      setState(() {
        _claimed = true;
        final item = result['wallet_item_id'];
        _claimedWalletItemId = item is int && item > 0 ? item : null;
        _presentableItem = presentable;
        _presentationKnown = presentable != null;
        _remaining = result['coupon']?['remaining'] as int?;
      });
      if (context.mounted) {
        final points = widget.api.appConfig.value.pointsClaim;
        showCgToast(
            context,
            points != null && points > 0
                ? context.tr('已存入 Q Wallet，+$points 積分',
                    'Saved to Q Wallet, +$points points')
                : context.tr('已存入 Q Wallet', 'Saved to Q Wallet'));
      }
    } on ApiException catch (e) {
      if (!context.mounted || (!c.isPaid && claimSession != _session)) return;
      if (!c.isPaid && e.status == 409 && e.code == 'coupon_already_claimed') {
        setState(() => _claimed = true);
        unawaited(_readClaim());
      }
      if (e.code == 'coupon_sold_out') {
        setState(() => _remaining = 0);
      } else if (e.code == 'coupon_unavailable') {
        unawaited(_readClaim());
      }
      showCgToast(context, e.message);
    } catch (_) {
      if (mounted) {
        showCgToast(
            context,
            context.tr(
                '未能確認領券結果，請重試', 'Could not confirm the claim. Try again.'));
      }
    } finally {
      if (mounted) {
        setState(() => _claiming = false);
        if (claimSession != _session && widget.api.isLoggedIn) {
          unawaited(_readClaim());
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.coupon;
    final validDate = c.validTo;
    final validText = validDate?.toLocal().toString().split(' ').first;
    final remaining = _remaining ?? c.remaining;
    final eligibleCashback = cashbackEnabled && !widget.readOnly &&
        (_cashbackEligible ?? c.cashbackEligible);
    final benefit = context.tr(c.amountText, c.amountTextEnglish);
    final amount = !c.isPaid ? benefit : switch (c.salePrice) {
      final price? when price > 0 => formatHkd(price),
      _ => context.tr('價格暫不可用', 'Price unavailable'),
    };
    final refund = switch (c.refundPolicy) {
      'non_refundable' => context.tr('不設退款', 'Non-refundable'),
      'anytime' => publicTrial
          ? context.tr('未使用可申請退款；過期不會自動退款。', 'Unused vouchers can be refunded on request. Expiry does not trigger an automatic refund.')
          : context.tr('未使用可申請退款，過期自動退款。', 'Unused vouchers can be refunded on request and are automatically refunded on expiry.'),
      'expiry_only' => publicTrial
          ? context.tr('不設手動退款。', 'Refunds cannot be requested manually.')
          : context.tr('只限過期自動退款。', 'Automatically refunded on expiry only.'),
      _ => context.tr('請向商戶確認退款條件。', 'Check the refund terms with the merchant.'),
    };
    final expired = (_status ?? c.status) == 'expired';
    final invalidPrice = c.isPaid && (c.salePrice ?? 0) <= 0;
    final claimed = !c.isPaid && _claimed;
    final canPresent = claimed && _presentableItem != null;
    if (c.packageId != null) {
      return PackageDetailScreen(api: widget.api, packageId: c.packageId!);
    }
    final actionLabel = switch (c) {
      _ when canPresent => context.tr('立即出示', 'Show coupon now'),
      _ when claimed && _presentationKnown => context.tr('已領取', 'Claimed'),
      _ when claimed => context.tr('去錢包出示', 'Show in wallet'),
      _ when expired => context.tr('已到期', 'Expired'),
      _ when _soldOut => context.tr('已售罄', 'Sold out'),
      _ when invalidPrice => context.tr('價格暫不可用', 'Price unavailable'),
      _ when _claiming || _readingClaim => context.tr('處理中…', 'Processing…'),
      _ when c.isPaid => context.tr(
          '購買 HK\$${c.salePrice!.toStringAsFixed(2)}',
          'Buy HK\$${c.salePrice!.toStringAsFixed(2)}',
        ),
      _ => context.tr('立即領取', 'Claim now'),
    };
    final actionDisabled = _claiming ||
        _openingQr ||
        _readingClaim ||
        (claimed
            ? _presentationKnown && !canPresent
            : expired || _soldOut || invalidPrice);
    final effectiveBranches =
        _detailBranches.isNotEmpty ? _detailBranches : c.branches;
    final targetShopId = _shop?.id ?? c.shopId;
    final canOpenShop = !widget.readOnly && targetShopId > 0;
    final pointsClaim = widget.api.appConfig.value.pointsClaim;
    final offerTypeTag = switch (c.type) {
      'Cash' => context.tr('現金立減', 'Cash off'),
      'Discount' => context.tr('折扣優惠', 'Discount'),
      'Gift' => context.tr('免費贈禮', 'Free gift'),
      _ => c.isPaid
          ? context.tr('超值搶購', 'Special deal')
          : context.tr('門店優惠', 'Store offer'),
    };
    final effectiveUsageRules =
        _detailUsageRules != null && _detailUsageRules!.isNotEmpty
            ? _detailUsageRules!
            : c.usageRules;
    final effectiveHighlights =
        (effectiveUsageRules['highlights'] as List? ?? c.highlights)
            .map((e) => '$e'.trim())
            .where((e) => e.isNotEmpty)
            .toList();
    final effectiveNeedBooking =
        effectiveUsageRules['need_booking'] as bool? ?? c.needBooking;
    final effectiveBookingNotice =
        '${effectiveUsageRules['booking_notice'] ?? ''}'.trim();
    final effectiveDineInOnly =
        effectiveUsageRules['dine_in_only'] as bool? ?? c.dineInOnly;
    final effectiveServiceChargeNote =
        '${effectiveUsageRules['service_charge_note'] ?? c.serviceChargeNote}'
            .trim();
    final effectiveTerms = c.terms.trim().isNotEmpty
        ? c.terms.trim()
        : (_detailTerms?.trim() ?? '');
    final heroLightboxPhotos = <String>[
      if (c.image.isNotEmpty) c.image,
      for (final g in (_shop?.gallery ?? const <String>[]))
        if (g.isNotEmpty && g != c.image) g,
    ];
    void openCouponPage(Coupon next) {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CouponDetailScreen(
          api: widget.api,
          coupon: next,
          loadPublicDetails: widget.loadPublicDetails,
        ),
      ));
    }

    void openShopPage() {
      if (!canOpenShop) return;
      final shopObj = _shop ??
          Shop.fromJson({
            'id': targetShopId,
            'shop_name': c.shopName,
            'area_name': c.areaName,
          });
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ShopDetailScreen(
          api: widget.api,
          shop: shopObj,
          onOpenCoupon: openCouponPage,
        ),
      ));
    }

    final footerHintTitle = canPresent
        ? context.tr('已存入卡包 · 到店即用', 'In wallet · ready to use')
        : c.isPaid
            ? context.tr('線上搶購 · 極速出券', 'Instant digital voucher')
            : context.tr('免費領取 · 到店亮碼', 'Free to claim · show in store');
    final footerHintSub = expired
        ? context.tr('活動已結束', 'Offer ended')
        : _soldOut
            ? context.tr('名額已搶光', 'Out of stock')
            : context.tr('尚餘 $remaining 張名額', '$remaining left');

    return Scaffold(
      backgroundColor: CgColors.pageBg,
      bottomNavigationBar: widget.readOnly
          ? null
          : SafeArea(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border:
                      const Border(top: BorderSide(color: Color(0xFFEDE4E2))),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 8,
                      offset: const Offset(0, -2),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  footerHintTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: CgColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  footerHintSub,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: CgColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size(156, 48),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 22, vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24)),
                            ),
                            onPressed: actionDisabled
                                ? null
                                : () => _activateCoupon(c, eligibleCashback),
                            child: Text(actionLabel,
                                style: const TextStyle(
                                    fontSize: 15, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
      appBar: AppBar(
        title: Text(context.tr('優惠券詳情', 'Coupon details')),
        actions: [
          if (!widget.readOnly && c.id > 0)
            IconButton(
              key: const ValueKey('coupon-ask-qbot-btn'),
              tooltip: context.tr('問 Q仔同類優惠', 'Ask Q仔 for similar deals'),
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
              onPressed: () {
                final english = LanguageScope.of(context).english;
                final prompt = buildCouponDetailQBotPrompt(
                  couponName: c.name,
                  areaName: _shop?.areaName ?? c.areaName,
                  categoryName: _shop?.categoryName ?? '',
                  address: _shop?.address ?? '',
                  isLimitedTime: c.name.contains('限時') ||
                      (c.daysLeft >= 0 && c.daysLeft <= 2),
                  english: english,
                );
                Navigator.of(context).pushNamed(
                  '/qbot',
                  arguments: {
                    'prompt': prompt,
                    'local': true,
                    'contextLabel': c.shopName.isNotEmpty
                        ? '${c.shopName} · ${c.name}'
                        : c.name,
                  },
                );
              },
            ),
          if (customerShareUri('coupon', '${c.id}') != null)
            IconButton(
              onPressed: _checkingShare ? null : _shareCoupon,
              tooltip: context.tr('分享優惠券', 'Share coupon'),
              icon: const Icon(Icons.share_outlined),
            ),
          if (!widget.readOnly)
            FavoriteControl(api: widget.api, id: c.id, initial: c.isFavorite),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
            children: [
              // 第 1 卡：真齒孔實體票根主視覺卡 + 可點擊商戶名片條
              ClipPath(
                key: const ValueKey('coupon-detail-ticket'),
                clipper: CgTicketClipper(
                  borderRadius: 18,
                  notchRadius: 9,
                  verticalSplitFraction: c.image.isNotEmpty ? 0.80 : 0.72,
                ),
                child: CustomPaint(
                  foregroundPainter: CgTicketBorderPainter(
                    borderColor: const Color(0xFFE7DDD2),
                    perforationColor: const Color(0xFFD5B7AC),
                    borderRadius: 18,
                    notchRadius: 9,
                    verticalSplitFraction: c.image.isNotEmpty ? 0.80 : 0.72,
                  ),
                  child: Material(
                    color: Colors.white,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    if (c.image.isNotEmpty)
                      GestureDetector(
                        onTap: () => showReviewPhotoLightbox(
                          context,
                          heroLightboxPhotos,
                          initialIndex: 0,
                          apiBaseUrl: widget.api.baseUrl,
                          caption: c.name,
                        ),
                        child: SizedBox(
                          height: 204,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CatalogPhoto(url: c.image, height: 204),
                              Positioned(
                                left: 12,
                                top: 12,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: CgColors.primary,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    offerTypeTag,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                right: 12,
                                top: 12,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.52),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.zoom_out_map_rounded,
                                          size: 12, color: Colors.white),
                                      if (heroLightboxPhotos.length > 1) ...[
                                        const SizedBox(width: 4),
                                        Text(
                                          '1/${heroLightboxPhotos.length}',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                              if (c.downloads > 0)
                                Positioned(
                                  right: 12,
                                  bottom: 10,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 9, vertical: 3),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.black.withValues(alpha: 0.65),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      context.tr('已領 ${c.downloads} 張',
                                          '${c.downloads} claimed'),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (amount.isNotEmpty && amount != c.name)
                                Text(amount,
                                    style: const TextStyle(
                                        color: CgColors.primary,
                                        fontSize: 26,
                                        fontWeight: FontWeight.w900,
                                        fontFeatures: [
                                          FontFeature.tabularFigures()
                                        ])),
                              if (c.comparableOriginalPrice case final original?)
                                Text(formatHkd(original),
                                    style: const TextStyle(
                                        decoration: TextDecoration.lineThrough,
                                        color: CgColors.textSecondary,
                                        fontSize: 13)),
                              if (eligibleCashback) const EligibleCashbackBadge(),
                              if (validDate != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFF1F1),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    c.daysLeft > 0
                                        ? context.tr('剩 ${c.daysLeft} 日',
                                            '${c.daysLeft} days left')
                                        : validDate.isBefore(DateTime.now())
                                            ? context.tr('已到期', 'Expired')
                                            : context.tr('即將到期', 'Ends soon'),
                                    style: const TextStyle(
                                      color: CgColors.primary,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              if (!widget.readOnly &&
                                  pointsClaim != null &&
                                  pointsClaim > 0 &&
                                  !c.isPaid)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFF8E1),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    context.tr('領券 +$pointsClaim 積分',
                                        '+$pointsClaim pts'),
                                    style: const TextStyle(
                                      color: Color(0xFF8A5300),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(c.name,
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w800)),
                          if (c.isPaid &&
                              benefit != c.name &&
                              benefit != amount) ...[
                            const SizedBox(height: 4),
                            Text(benefit,
                                style: const TextStyle(
                                    color: CgColors.textSecondary,
                                    fontSize: 13)),
                          ],
                          if (effectiveHighlights.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final h in effectiveHighlights.take(5))
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3.5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEDF8F2),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                          color: const Color(0xFFCBEAD9)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.check_circle_outline_rounded,
                                          size: 13,
                                          color: Color(0xFF1F7A4C),
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          h,
                                          style: const TextStyle(
                                            color: Color(0xFF1F7A4C),
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ],
                          if (eligibleCashback)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: DineInCashbackTerms(
                                  api: widget.api, payAtStore: !c.isPaid),
                            ),
                        ],
                      ),
                    ),
                    // 預留票根齒孔透氣間距（由 CgTicketClipper + CgTicketBorderPainter 繪製真實半圓缺口與撕線）
                    const SizedBox(height: 16),
                    // 可點擊商戶名片條
                    InkWell(
                      onTap: canOpenShop ? openShopPage : null,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 14, 12),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 38,
                                height: 38,
                                child: (_shop?.image.isNotEmpty ?? false)
                                    ? CatalogPhoto(url: _shop!.image)
                                    : const ColoredBox(
                                        color: Color(0xFFFFF1F1),
                                        child: Icon(Icons.storefront_rounded,
                                            size: 20, color: CgColors.primary),
                                      ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          c.shopName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ),
                                      if (_shop?.rating != null &&
                                          (_shop?.reviewCount ?? 0) > 0) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFFF8E1),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(Icons.star_rounded,
                                                  size: 12,
                                                  color: CgColors.amber),
                                              const SizedBox(width: 2),
                                              Text(
                                                _shop!.rating!
                                                    .toStringAsFixed(1),
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if ((_shop?.areaName.isNotEmpty ?? false) ||
                                      c.areaName.isNotEmpty)
                                    Text(
                                      [
                                        if ((_shop?.areaName ?? c.areaName)
                                            .isNotEmpty)
                                          (_shop?.areaName ?? c.areaName),
                                        if (_shop?.categoryName.isNotEmpty ??
                                            false)
                                          _shop!.categoryName,
                                        if (_shop?.tasteRating != null)
                                          context.tr(
                                            '口味 ${_shop!.tasteRating!.toStringAsFixed(1)} · 環境 ${(_shop!.ambienceRating ?? _shop!.tasteRating!).toStringAsFixed(1)} · 服務 ${(_shop!.serviceRating ?? _shop!.tasteRating!).toStringAsFixed(1)}',
                                            'Taste ${_shop!.tasteRating!.toStringAsFixed(1)}',
                                          ),
                                      ].join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: CgColors.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  if (_shop?.announcement.isNotEmpty ?? false) ...[
                                    const SizedBox(height: 3),
                                    Row(
                                      children: [
                                        const Icon(Icons.directions_subway_rounded,
                                            size: 13, color: Color(0xFF9A5B00)),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            _shop!.announcement,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: Color(0xFF8A5300),
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (canOpenShop)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFF3F1),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      context.tr('進店', 'Store'),
                                      style: const TextStyle(
                                        color: CgColors.primary,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right,
                                        size: 15, color: CgColors.primary),
                                  ],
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
              const SizedBox(height: 10),
              _CouponEarningsEstimateBar(coupon: c),
              const SizedBox(height: 10),
              // 第 2 卡：適用分店與核心使用條件（保持緊湊在首屏折疊線之上）
              Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: Color(0xFFEDE4E2)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.tr('適用分店', 'Valid branches'),
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      if (effectiveBranches
                          .any((branch) => branch.name.isNotEmpty)) ...[
                        for (final branch in effectiveBranches)
                          if (branch.name.isNotEmpty)
                            OfferBranchTile(
                              api: widget.api,
                              branch: branch,
                              onOpenCoupon:
                                  widget.readOnly ? null : openCouponPage,
                            ),
                      ] else ...[
                        Text(couponBranchScopeText(context, c)),
                        if (!c.branchRestricted &&
                            c.branchScopeKnown &&
                            _shopBranches.isNotEmpty)
                          for (final branch in _shopBranches.take(3))
                            OfferBranchTile(
                              api: widget.api,
                              branch: branch,
                              onOpenCoupon:
                                  widget.readOnly ? null : openCouponPage,
                            ),
                      ],
                      const Divider(height: 18),
                      if (validText != null)
                        _couponMetaRow(
                            Icons.event_outlined,
                            context.tr(
                                '有效日期：至 $validText', 'Valid until $validText')),
                      if (c.minSpend > 0)
                        _couponMetaRow(
                            Icons.payments_outlined,
                            context.tr('於本店惠顧滿 ${formatHkd(c.minSpend)}',
                                'Minimum spend ${formatHkd(c.minSpend)}')),
                      if (c.timeSlots.isNotEmpty)
                        _couponMetaRow(
                            Icons.schedule_outlined,
                            context.tr('使用時段：${c.timeSlots.join('、')}',
                                'Use times: ${c.timeSlots.join(', ')}')),
                      if (effectiveBookingNotice.isNotEmpty ||
                          effectiveNeedBooking != null)
                        _couponMetaRow(
                          Icons.event_available_outlined,
                          effectiveBookingNotice.isNotEmpty
                              ? context.tr('預約要求：$effectiveBookingNotice',
                                  'Booking: $effectiveBookingNotice')
                              : effectiveNeedBooking == true
                                  ? context.tr('預約要求：需提前致電門店預約留座',
                                      'Booking: Advance reservation required')
                                  : context.tr('預約要求：免預約，直接到店即可使用',
                                      'Booking: No reservation needed'),
                        ),
                      if (effectiveDineInOnly != null)
                        _couponMetaRow(
                          Icons.restaurant_outlined,
                          effectiveDineInOnly
                              ? context.tr('用餐方式：只限堂食，不設外賣打包',
                                  'Dining: Dine-in only')
                              : context.tr('用餐方式：堂食及外賣自取均適用',
                                  'Dining: Valid for dine-in and takeaway'),
                        ),
                      if (effectiveServiceChargeNote.isNotEmpty)
                        _couponMetaRow(
                          Icons.receipt_long_outlined,
                          context.tr('服務費說明：$effectiveServiceChargeNote',
                              'Service charge: $effectiveServiceChargeNote'),
                        ),
                      if (c.perUserLimit != null && c.perUserLimit! > 0)
                        _couponMetaRow(
                          Icons.person_outline_rounded,
                          context.tr('限領規則：每位用戶限領 ${c.perUserLimit} 張',
                              'Limit: ${c.perUserLimit} per customer'),
                        ),
                      if (c.isPaid)
                        _couponMetaRow(
                            Icons.assignment_return_outlined,
                            context.tr('退款規則：$refund', 'Refunds: $refund')),
                      if (effectiveTerms.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFAF6F5),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFEDE2DF)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.description_outlined,
                                      size: 15, color: CgColors.primary),
                                  const SizedBox(width: 6),
                                  Text(
                                    context.tr('條款和條件', 'Terms and conditions'),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13.5),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                effectiveTerms,
                                style: const TextStyle(
                                  color: CgColors.textSecondary,
                                  fontSize: 12.5,
                                  height: 1.52,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Text(
                          context.tr('剩餘數量：$remaining / ${c.total}',
                              'Remaining: $remaining / ${c.total}'),
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                      if (c.total > 0) ...[
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            minHeight: 6,
                            value: (remaining / c.total).clamp(0.0, 1.0),
                            backgroundColor: const Color(0xFFF3E6E4),
                            valueColor: const AlwaysStoppedAnimation<Color>(
                                CgColors.primary),
                          ),
                        ),
                      ],
                      if (widget.readOnly && (expired || _soldOut)) ...[
                        const SizedBox(height: 8),
                        Text(expired
                            ? context.tr('此優惠已到期', 'This offer has expired')
                            : context.tr('此優惠已售罄', 'This offer has sold out')),
                      ],
                    ],
                  ),
                ),
              ),
              // 第 3 區：三步用券指引 + 印花卡 + 同店套餐/更多券 + 核銷評價
              if (!widget.readOnly) ...[
                const SizedBox(height: 10),
                Card(
                  margin: EdgeInsets.zero,
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: Color(0xFFEDE4E2)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 11),
                    child: Row(
                      children: [
                        _stepPill('1', context.tr('領取 / 搶購', 'Claim')),
                        const Icon(Icons.chevron_right,
                            size: 16, color: CgColors.textSecondary),
                        _stepPill('2', context.tr('存入卡包', 'In wallet')),
                        const Icon(Icons.chevron_right,
                            size: 16, color: CgColors.textSecondary),
                        _stepPill('3', context.tr('到店亮碼', 'Scan QR')),
                      ],
                    ),
                  ),
                ),
              ],
              if (!widget.readOnly && _stampCard != null) ...[
                const SizedBox(height: 10),
                Material(
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () async {
                      final cid = _stampCard!['campaign_id'] as int? ?? 0;
                      if (cid <= 0) return;
                      await Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => StampCardDetailScreen(
                            api: widget.api, campaignId: cid),
                      ));
                    },
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xFFB81D24), Color(0xFFD93B30)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.pets_rounded,
                                color: Colors.white, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (_stampCard!['title'] as String?) ??
                                      context.tr('本店印花卡', 'Store stamp card'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '已集 ${_stampCard!['stamps_collected'] ?? 0}/${_stampCard!['target_stamps'] ?? 5} 枚 · ${(_stampCard!['reward_title'] as String?) ?? ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.92),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              context.tr('去集印', 'Collect'),
                              style: const TextStyle(
                                color: CgColors.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              if (!widget.readOnly && _shopPackages.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(context.tr('同店堂食套餐', 'Dine-in packages at this store'),
                    style: const TextStyle(
                        fontSize: 15.5, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                for (final pkg in _shopPackages)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    clipBehavior: Clip.antiAlias,
                    elevation: 0,
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(color: Color(0xFFEDE4E2)),
                    ),
                    child: InkWell(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PackageDetailScreen(
                              api: widget.api, packageId: pkg.id),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 68,
                                height: 60,
                                child: CatalogPhoto(url: pkg.image),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(pkg.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14)),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${pkg.personCount} 人用 · 人均 HK\$${(pkg.personCount > 0 ? pkg.packagePrice / pkg.personCount : pkg.packagePrice).round()}/位',
                                    style: const TextStyle(
                                        color: CgColors.textSecondary,
                                        fontSize: 12),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    formatHkd(pkg.packagePrice),
                                    style: const TextStyle(
                                      color: CgColors.primary,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15,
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
              if (!widget.readOnly && _moreCoupons.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(context.tr('同店其他優惠券', 'More coupons from this store'),
                    style: const TextStyle(
                        fontSize: 15.5, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                for (final other in _moreCoupons)
                  CouponCard(
                    coupon: other,
                    compact: true,
                    onTap: () => openCouponPage(other),
                  ),
              ],
              if (_latestReviews.isNotEmpty ||
                  ((_shop?.rating ?? 0) > 0 && (_shop?.reviewCount ?? 0) > 0)) ...[
                const SizedBox(height: 12),
                Card(
                  margin: EdgeInsets.zero,
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Color(0xFFEDE4E2)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.star_rounded,
                                size: 18, color: CgColors.amber),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                context.tr('食客核銷評價', 'Verified reviews'),
                                style: const TextStyle(
                                    fontSize: 15, fontWeight: FontWeight.w800),
                              ),
                            ),
                            if (canOpenShop)
                              TextButton(
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => ShopReviewsScreen(
                                      api: widget.api,
                                      shop: _shop ??
                                          Shop.fromJson({
                                            'id': targetShopId,
                                            'shop_name': c.shopName,
                                          }),
                                    ),
                                  ),
                                ),
                                child: Text(context.tr('全部評價 >', 'All >')),
                              ),
                          ],
                        ),
                        if (_shop?.rating != null &&
                            (_shop?.reviewCount ?? 0) > 0) ...[
                          const SizedBox(height: 4),
                          DianpingRatingSummaryStrip(
                            overall: _shop!.rating!,
                            reviewCount: _shop!.reviewCount,
                            taste: _shop!.tasteRating,
                            ambience: _shop!.ambienceRating,
                            service: _shop!.serviceRating,
                            distribution: _ratingDistribution,
                            popularTags: _popularTags,
                            onTapAll: canOpenShop
                                ? () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => ShopReviewsScreen(
                                          api: widget.api,
                                          shop: _shop!,
                                        ),
                                      ),
                                    )
                                : null,
                          ),
                        ],
                        if (_latestReviews.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          for (var i = 0; i < _latestReviews.length; i++) ...[
                            if (i > 0) const SizedBox(height: 8),
                            DianpingReviewPreviewCard(
                              review: _latestReviews[i],
                              apiBaseUrl: widget.api.baseUrl,
                              onTapCard: canOpenShop
                                  ? () => Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => ShopReviewsScreen(
                                            api: widget.api,
                                            shop: _shop ??
                                                Shop.fromJson({
                                                  'id': targetShopId,
                                                  'shop_name': c.shopName,
                                                }),
                                          ),
                                        ),
                                      )
                                  : null,
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _stepPill(String num, String label) => Expanded(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: const BoxDecoration(
                color: Color(0xFFFFF1F1),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                num,
                style: const TextStyle(
                  color: CgColors.primary,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );

  Widget _couponMetaRow(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: CgColors.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
          ],
        ),
      );
}

typedef _SharedCoupon = ({Coupon coupon, String? key});

Future<_SharedCoupon> _loadSharedCoupon(ApiClient api, int id, {String? key}) async {
  final path = publicTrial ? '/trial/public-coupons/$id' : '/public-coupons/$id';
  final result = await api.get(path, query: key == null ? null : {'key': key})
      .timeout(const Duration(seconds: 12));
  final coupon = Coupon.fromJson(result['coupon'] as Map<String, dynamic>);
  if (coupon.id != id) throw const FormatException('Unexpected coupon');
  return (coupon: coupon, key: result['share_key'] as String?);
}

class SharedCouponScreen extends StatefulWidget {
  const SharedCouponScreen({super.key, required this.api, required this.couponId,
    this.shareKey});

  final ApiClient api;
  final int couponId;
  final String? shareKey;

  @override
  State<SharedCouponScreen> createState() => _SharedCouponScreenState();
}

class _SharedCouponScreenState extends State<SharedCouponScreen> {
  late Future<_SharedCoupon> _coupon = _load();

  Future<_SharedCoupon> _load() async {
    if (!publicTrial && widget.shareKey != null) {
      throw ApiException(404, 'Invalid share address');
    }
    return _loadSharedCoupon(widget.api, widget.couponId, key: widget.shareKey);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_SharedCoupon>(
    future: _coupon,
    builder: (context, snapshot) {
      if (snapshot.data case final share?) {
        return CouponDetailScreen(api: widget.api, coupon: share.coupon, fromShare: true,
          shareKey: share.key,
          readOnly: publicTrial || publicDemo);
      }
      final error = snapshot.error;
      final unavailable = error is ApiException && error.status == 404;
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('優惠券詳情', 'Coupon details'))),
        body: Center(child: Padding(
          padding: const EdgeInsets.all(24),
          child: error == null
              ? CgBrandLoader(
                  label: context.tr('正在載入優惠券…', 'Loading coupon…'),
                )
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(unavailable
                    ? context.tr('此優惠券連結暫不可用。', 'This coupon link is unavailable.')
                    : context.tr('未能載入優惠券。', 'Could not load the coupon.'),
                    textAlign: TextAlign.center),
                  if (!unavailable)
                    TextButton(
                      onPressed: () => setState(() => _coupon = _load()),
                      child: Text(context.tr('重試', 'Retry')),
                    ),
                ]),
        )),
      );
    },
  );
}

/// Shop detail: photos, info, branches, coupons from this shop.
class ShopDetailScreen extends StatefulWidget {
  const ShopDetailScreen({
    super.key,
    required this.api,
    required this.shop,
    required this.onOpenCoupon,
    this.launchExternal,
    this.isSharedLink = false,
    this.shareKey,
  });

  final ApiClient api;
  final Shop shop;
  final void Function(Coupon) onOpenCoupon;
  final Future<bool> Function(Uri)? launchExternal;
  final bool isSharedLink;
  final String? shareKey;

  @override
  State<ShopDetailScreen> createState() => _ShopDetailScreenState();
}

class _ShopDetailScreenState extends State<ShopDetailScreen> {
  bool _sharingShop = false;
  late Future<Map<String, dynamic>> _detail = _fetchDetail();

  Future<Map<String, dynamic>> _fetchDetail() {
    if (widget.isSharedLink) {
      final path = publicTrial
          ? '/trial/public-shops/${widget.shop.id}'
          : '/public-shops/${widget.shop.id}';
      return widget.api.get(
        path,
        query: widget.shareKey == null ? null : {'key': widget.shareKey!},
      );
    }
    return widget.api.shopDetails(widget.shop.id);
  }

  @override
  void initState() {
    super.initState();
    widget.api.reviewSubmitted.addListener(_onReview);
  }

  @override
  void dispose() {
    widget.api.reviewSubmitted.removeListener(_onReview);
    super.dispose();
  }

  void _onReview() {
    if (widget.api.reviewSubmitted.value?.shopId == widget.shop.id) _reload();
  }

  void _reload() {
    final result = _fetchDetail();
    setState(() { _detail = result; });
  }

  Future<void> _launch(Uri uri) async {
    try {
      final launched = await (widget.launchExternal?.call(uri) ??
          launchUrl(uri, mode: LaunchMode.externalApplication));
      if (launched) return;
    } catch (_) {
      // Stay on the shop screen if no system handler can open the link.
    }
    if (mounted) {
      showCgToast(context, context.tr('未能開啟連結', 'Could not open the link'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final initialShop = widget.shop;
    return Scaffold(
      appBar: AppBar(
        title: Text(initialShop.name),
        actions: [
          if (!widget.isSharedLink && initialShop.id > 0)
            IconButton(
              key: const ValueKey('shop-ask-qbot-btn'),
              tooltip: context.tr('問 Q仔同區推介', 'Ask Q仔 for nearby deals'),
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
              onPressed: () {
                final english = LanguageScope.of(context).english;
                final normArea = normalizeHkAreaForQBot(
                  initialShop.areaName,
                  address: initialShop.address,
                  english: english,
                );
                final hasCoords = initialShop.latitude != null &&
                    initialShop.longitude != null;
                final prompt = normArea.isNotEmpty
                    ? (english
                        ? 'Offers in $normArea?'
                        : '$normArea有咩精選優惠？')
                    : hasCoords
                        ? context.tr('附近有咩精選優惠？', 'What offers are nearby?')
                        : context.tr('比較2人套餐', 'Compare packages for 2');
                Navigator.of(context).pushNamed(
                  '/qbot',
                  arguments: {
                    'prompt': prompt,
                    'local': true,
                    'contextLabel': initialShop.name,
                    if (normArea.isEmpty && hasCoords)
                      'position': {
                        'lat': initialShop.latitude!,
                        'lng': initialShop.longitude!,
                      },
                  },
                );
              },
            ),
          IconButton(
            key: const ValueKey('shop-share-btn'),
            tooltip: context.tr('分享商舖', 'Share shop'),
            icon: const Icon(Icons.share_outlined),
            onPressed: () async {
              if (_sharingShop || initialShop.id <= 0) return;
              setState(() => _sharingShop = true);
              try {
                Uri? link;
                var displayShopName = initialShop.name;
                if (publicTrial) {
                  final res = await api.get(
                    '/trial/public-shops/${initialShop.id}',
                    query: widget.shareKey == null
                        ? null
                        : {'key': widget.shareKey!},
                  );
                  final rawShop = res['shop'];
                  if (rawShop is! Map<String, dynamic>) {
                    if (context.mounted) {
                      showCgToast(
                        context,
                        context.tr(
                          '只有試用目錄內的公開商舖可分享。',
                          'Only public shops in the trial catalog can be shared.',
                        ),
                      );
                    }
                    return;
                  }
                  final pubName = (rawShop['shop_name'] as String? ?? '').trim();
                  if (!widget.isSharedLink &&
                      initialShop.name != 'Coupon!Go' &&
                      pubName != initialShop.name) {
                    if (context.mounted) {
                      showCgToast(
                        context,
                        context.tr(
                          '只有試用目錄內的公開商舖可分享。',
                          'Only public shops in the trial catalog can be shared.',
                        ),
                      );
                    }
                    return;
                  }
                  if (pubName.isNotEmpty) displayShopName = pubName;
                  final key = res['share_key'] as String?;
                  link = customerShareUri(
                    'shop',
                    key != null && key.isNotEmpty
                        ? '${initialShop.id}-$key'
                        : '${initialShop.id}',
                  );
                } else {
                  link = customerShareUri('shop', '${initialShop.id}');
                }
                link ??= Uri.parse(publicPortalLink());
                if (!context.mounted) return;
                final english = context.tr('zh', 'en') == 'en';
                await showCustomerShare(
                  context,
                  title: context.tr('分享商舖', 'Share shop'),
                  uri: link,
                  badgeLabel: context.tr('好店推薦', 'Recommended'),
                  sharePitch: english
                      ? '[Coupon!Go] Check out $displayShopName'
                      : '【Coupon!Go 好店推薦】$displayShopName',
                  message: context.tr(
                    '把這間心水好店分享給朋友。',
                    'Share this shop with friends.',
                  ),
                );
              } catch (_) {
                if (context.mounted) {
                  showCgToast(
                    context,
                    publicTrial
                        ? context.tr(
                            '只有試用目錄內的公開商舖可分享。',
                            'Only public shops in the trial catalog can be shared.',
                          )
                        : context.tr('此商舖暫不能分享。', 'This shop is unavailable for sharing.'),
                  );
                }
              } finally {
                if (mounted) setState(() => _sharingShop = false);
              }
            },
          ),
          FavoriteControl(api: api, id: initialShop.id, shop: true, initial: initialShop.isFavorite),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _detail,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Column(children: [SkeletonBox(height: 200)]),
            );
          }
          if (snap.hasError || !snap.hasData) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(context.tr('未能載入商店資料', 'Could not load store details')),
                  TextButton(onPressed: _reload, child: Text(context.tr('重試', 'Retry'))),
                ],
              ),
            );
          }
          final data = snap.data!;
          final shop = data['shop'] is Map<String, dynamic>
              ? Shop.fromJson(data['shop'] as Map<String, dynamic>)
              : initialShop;
          final phone = shop.phone.trim().isEmpty ? initialShop.phone : shop.phone;
          final dialNumber = phone.replaceAll(RegExp(r'[\s().-]'), '');
          final canDial = RegExp(r'^\+?[0-9]+$').hasMatch(dialNumber);
          final coupons = ((data['coupons'] as List?) ?? [])
              .map((e) => Coupon.fromJson(e))
              .toList();
          final shopPackages = ((data['packages'] as List?) ?? [])
              .whereType<Map<String, dynamic>>()
              .map(Package.fromJson)
              .toList();
          final stampCard = data['stamp_card'] is Map
              ? Map<String, dynamic>.from(data['stamp_card'] as Map)
              : null;
          final branches = (data['branches'] as List?) ?? [];
          final recentReviews = (data['latest_reviews'] as List? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(Review.fromJson)
              .toList();
          final rawDist = data['rating_distribution'];
          final ratingDistribution = <int, int>{
            if (rawDist is Map)
              for (final entry in rawDist.entries)
                if (int.tryParse('${entry.key}') != null)
                  int.parse('${entry.key}'):
                      (entry.value as num?)?.toInt() ?? 0,
          };
          final rawTags = data['popular_tags'];
          final popularTags = <({String tag, int count})>[
            if (rawTags is List)
              for (final item in rawTags)
                if (item is Map && '${item['tag'] ?? ''}'.trim().isNotEmpty)
                  (
                    tag: '${item['tag']}'.trim(),
                    count: (item['count'] as num?)?.toInt() ?? 0,
                  )
                else if (item is String && item.trim().isNotEmpty)
                  (tag: item.trim(), count: 0),
          ];
          final allShopPhotos = <String>[
            if (shop.image.trim().isNotEmpty) shop.image.trim(),
            for (final g in shop.gallery)
              if (g.isNotEmpty && g != shop.image.trim()) g,
          ];
          final score = shop.rating?.toStringAsFixed(1);
          void openReviews() => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ShopReviewsScreen(api: api, shop: shop),
              ));
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (allShopPhotos.isNotEmpty) ...[
                      GestureDetector(
                        onTap: () => showReviewPhotoLightbox(
                          context,
                          allShopPhotos,
                          initialIndex: 0,
                          apiBaseUrl: api.baseUrl,
                          caption: shop.name,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: SizedBox(
                            height: 196,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                CatalogPhoto(
                                    url: allShopPhotos.first, height: 196),
                                Positioned(
                                  right: 12,
                                  bottom: 10,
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
                                        const Icon(Icons.photo_library_outlined,
                                            size: 13, color: Colors.white),
                                        const SizedBox(width: 4),
                                        Text(
                                          context.tr(
                                            '實拍相冊 (${allShopPhotos.length})',
                                            '${allShopPhotos.length} photos',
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
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (allShopPhotos.length > 1) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 68,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: allShopPhotos.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: 8),
                            itemBuilder: (_, idx) => GestureDetector(
                              onTap: () => showReviewPhotoLightbox(
                                context,
                                allShopPhotos,
                                initialIndex: idx,
                                apiBaseUrl: api.baseUrl,
                                caption: shop.name,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: SizedBox(
                                  width: 92,
                                  height: 68,
                                  child: CatalogPhoto(
                                    url: allShopPhotos[idx],
                                    apiBaseUrl: api.baseUrl,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                    ],
                    // 門店核心名片卡
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: CgColors.cardBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(shop.name,
                                    style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800)),
                              ),
                              if (score != null && shop.reviewCount > 0)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFF8E1),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.star_rounded,
                                          size: 16, color: CgColors.amber),
                                      const SizedBox(width: 3),
                                      Text(
                                        score,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${shop.areaName} · ${shop.categoryName}',
                            style: const TextStyle(
                                color: CgColors.textSecondary, fontSize: 13),
                          ),
                          if (shop.address.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.only(top: 2),
                                  child: Icon(Icons.location_on_outlined,
                                      size: 16, color: CgColors.textSecondary),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                    child: Text(shop.address,
                                        style: const TextStyle(fontSize: 13))),
                                const SizedBox(width: 8),
                                InkWell(
                                  key: const ValueKey('shop-copy-address'),
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () {
                                    Clipboard.setData(
                                        ClipboardData(text: shop.address));
                                    showCgToast(
                                      context,
                                      context.tr('已複製地址', 'Address copied'),
                                    );
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFAF6F5),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                          color: const Color(0xFFEDE2DF)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.copy_rounded,
                                            size: 12,
                                            color: CgColors.textSecondary),
                                        const SizedBox(width: 3),
                                        Text(
                                          context.tr('複製', 'Copy'),
                                          style: const TextStyle(
                                            fontSize: 11,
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
                          ],
                          if (!const bool.fromEnvironment('PUBLIC_TRIAL') &&
                              phone.trim().isNotEmpty)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              leading: const Icon(Icons.call_outlined,
                                  size: 18, color: CgColors.primary),
                              title: Text(phone,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              onTap: canDial
                                  ? () =>
                                      _launch(Uri(scheme: 'tel', path: dialNumber))
                                  : null,
                            ),
                          if (shop.announcement.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF8EE),
                                borderRadius: BorderRadius.circular(10),
                                border:
                                    Border.all(color: const Color(0xFFF3DFC1)),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Padding(
                                    padding: EdgeInsets.only(top: 1),
                                    child: Icon(
                                        Icons.directions_subway_rounded,
                                        size: 15,
                                        color: Color(0xFF9A5B00)),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      shop.announcement,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        height: 1.4,
                                        color: Color(0xFF7A4500),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (shop.businessHours.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFAF7F6),
                                borderRadius: BorderRadius.circular(10),
                                border:
                                    Border.all(color: const Color(0xFFEDE2DF)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final entry
                                      in shop.businessHours.entries)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 1.5),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const Padding(
                                            padding: EdgeInsets.only(top: 2),
                                            child: Icon(
                                                Icons.access_time_rounded,
                                                size: 14,
                                                color: CgColors.textSecondary),
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              '${entry.key}：${entry.value}',
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                color: CgColors.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                          if (shop.description.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(shop.description,
                                style: const TextStyle(
                                    color: CgColors.textSecondary,
                                    fontSize: 13)),
                          ],
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 6, children: [
                            if (shopMapsUri(shop) case final map?)
                              OutlinedButton.icon(
                                onPressed: () => _launch(map),
                                icon: const Icon(Icons.directions_outlined,
                                    size: 18),
                                label: Text(context.tr('地圖導航', 'Directions')),
                              ),
                            OutlinedButton.icon(
                              onPressed: () => Navigator.of(context)
                                  .push(MaterialPageRoute<void>(
                                builder: (_) =>
                                    PackageListScreen(api: api, shopId: shop.id),
                              )),
                              icon: const Icon(Icons.restaurant_menu_outlined,
                                  size: 18),
                              label: Text(context.tr('店舖套餐', 'Shop packages')),
                            ),
                          ]),
                        ],
                      ),
                    ),
                    // 跨模組聯動：本店專屬印花卡進度橫幅
                    if (stampCard != null) ...[
                      const SizedBox(height: 12),
                      Material(
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () async {
                            final cid = stampCard['campaign_id'] as int? ?? 0;
                            if (cid <= 0) return;
                            await Navigator.of(context)
                                .push(MaterialPageRoute<void>(
                              builder: (_) => StampCardDetailScreen(
                                  api: api, campaignId: cid),
                            ));
                            if (mounted) _reload();
                          },
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Color(0xFFB81D24), Color(0xFFD93B30)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(Icons.pets_rounded,
                                      color: Colors.white, size: 24),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (stampCard['title'] as String?) ??
                                            context.tr('本店印花卡', 'Store stamp card'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '已集 ${stampCard['stamps_collected'] ?? 0}/${stampCard['target_stamps'] ?? 5} 枚 · ${(stampCard['reward_title'] as String?) ?? ''}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.92),
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Text(
                                    context.tr('去集印', 'Collect'),
                                    style: const TextStyle(
                                      color: CgColors.primary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                    // 本店最抵結帳試算器
                    if (shopPackages.isNotEmpty || coupons.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _ShopSavingsCalculator(
                        coupons: coupons,
                        packages: shopPackages,
                        onOpenCoupon: widget.onOpenCoupon,
                        onOpenPackage: (pkg) => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                PackageDetailScreen(api: api, packageId: pkg.id),
                          ),
                        ),
                      ),
                    ],
                    // 內嵌本店堂食套餐專區
                    if (shopPackages.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Text(context.tr('本店堂食套餐', 'Dine-in packages'),
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w800)),
                          const Spacer(),
                          TextButton(
                            onPressed: () => Navigator.of(context)
                                .push(MaterialPageRoute<void>(
                              builder: (_) =>
                                  PackageListScreen(api: api, shopId: shop.id),
                            )),
                            child: Text(context.tr('查看全部 >', 'View all >')),
                          ),
                        ],
                      ),
                      for (final pkg in shopPackages.take(4))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Card(
                            margin: EdgeInsets.zero,
                            clipBehavior: Clip.antiAlias,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: const BorderSide(color: CgColors.cardBorder),
                            ),
                            child: InkWell(
                              onTap: () => Navigator.of(context)
                                  .push(MaterialPageRoute<void>(
                                builder: (_) => PackageDetailScreen(
                                    api: api, packageId: pkg.id),
                              )),
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: SizedBox(
                                        width: 72,
                                        height: 64,
                                        child: CatalogPhoto(url: pkg.image),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(pkg.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 14)),
                                          const SizedBox(height: 3),
                                          Text(
                                            '${pkg.personCount} 人用 · 人均 HK\$${(pkg.personCount > 0 ? pkg.packagePrice / pkg.personCount : pkg.packagePrice).round()}/位',
                                            style: const TextStyle(
                                                color: CgColors.textSecondary,
                                                fontSize: 12),
                                          ),
                                          const SizedBox(height: 4),
                                          Row(
                                            children: [
                                              Text(
                                                formatHkd(pkg.packagePrice),
                                                style: const TextStyle(
                                                  color: CgColors.primary,
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 15,
                                                  fontFeatures: [
                                                    FontFeature.tabularFigures()
                                                  ],
                                                ),
                                              ),
                                              if (pkg.originalPrice >
                                                  pkg.packagePrice) ...[
                                                const SizedBox(width: 6),
                                                Text(
                                                  formatHkd(pkg.originalPrice),
                                                  style: const TextStyle(
                                                    decoration: TextDecoration
                                                        .lineThrough,
                                                    color:
                                                        CgColors.textSecondary,
                                                    fontSize: 11,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: CgColors.primary,
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: Text(
                                        context.tr('搶購', 'Buy'),
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                    // 適用分店
                    if (branches.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(context.tr('分店', 'Branches'),
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: CgColors.cardBorder),
                        ),
                        child: Column(
                          children: [
                            for (final row in branches)
                              OfferBranchTile(
                                api: api,
                                branch: OfferBranch.fromJson(row),
                                onOpenCoupon: widget.onOpenCoupon,
                                launchMap: _launch,
                              ),
                          ],
                        ),
                      ),
                    ],
                    // 本店優惠券
                    const SizedBox(height: 14),
                    Text(context.tr('本店優惠券', 'Store coupons'),
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    for (final coupon in coupons)
                      CouponCard(
                        coupon: coupon,
                        compact: true,
                        onTap: () => widget.onOpenCoupon(coupon),
                      ),
                    if (coupons.isEmpty)
                      Text(context.tr('暫時沒有優惠券。', 'No coupons right now.'),
                          style:
                              const TextStyle(color: CgColors.textSecondary)),
                    // 評分與近期評價
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: CgColors.cardBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading:
                                const Icon(Icons.star, color: CgColors.amber),
                            title: Text(
                                context.tr('評分與評價', 'Ratings and reviews'),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            subtitle: Text(score == null || shop.reviewCount == 0
                                ? context.tr('暫無評價', 'No reviews yet')
                                : context.tr('$score / 5 · ${shop.reviewCount} 則評價',
                                    '$score / 5 · ${shop.reviewCount} reviews')),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: openReviews,
                          ),
                          if (score != null && shop.reviewCount > 0) ...[
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: DianpingRatingSummaryStrip(
                                overall: shop.rating!,
                                reviewCount: shop.reviewCount,
                                taste: shop.tasteRating,
                                ambience: shop.ambienceRating,
                                service: shop.serviceRating,
                                distribution: ratingDistribution,
                                popularTags: popularTags,
                                onTapAll: openReviews,
                              ),
                            ),
                          ],
                          if (recentReviews.isNotEmpty) ...[
                            const Divider(height: 8),
                            Padding(
                              padding: const EdgeInsets.only(top: 6, bottom: 8),
                              child: Text(
                                  context.tr('近期評價', 'Recent reviews'),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13)),
                            ),
                            for (var i = 0; i < recentReviews.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              DianpingReviewPreviewCard(
                                review: recentReviews[i],
                                apiBaseUrl: api.baseUrl,
                                onTapCard: openReviews,
                              ),
                            ],
                            const SizedBox(height: 8),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Browse stores and coupons under the same published category.
class CategoryScreen extends StatefulWidget {
  const CategoryScreen({super.key, required this.api, required this.categoryId,
    required this.onOpenCoupon});

  final ApiClient api;
  final int categoryId;
  final void Function(Coupon) onOpenCoupon;

  @override
  State<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends State<CategoryScreen> {
  final _shops = <Shop>[];
  Map? _category;
  int? _next;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _loadShops();
  }

  Future<void> _loadShops({bool more = false}) async {
    if (_loading || (more && _next == null)) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final data = await widget.api.get('/discover/shops', query: {
        'category_id': '${widget.categoryId}',
        if (more) 'after_id': '$_next',
      });
      if (!mounted) return;
      final rows = (data['shops'] as List).whereType<Map<String, dynamic>>();
      setState(() {
        _category = data['category'] as Map?;
        if (!more) _shops.clear();
        _shops.addAll(rows.map(Shop.fromJson));
        _next = data['next_after_id'] as int?;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final name = _category?['name'] as String? ?? '分類';
    final english = _category?['name_en'] as String?;
    final titleEn = english?.isNotEmpty == true
        ? english!
        : (_category == null ? 'Category' : name);
    return DefaultTabController(
      length: 2,
      animationDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : null,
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
          title: Text(
            t(name, titleEn),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          actions: [
            IconButton(
              key: const ValueKey('category-ask-qbot-btn'),
              tooltip: t('問 Q仔同類優惠', 'Ask Q仔 for similar deals'),
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
              onPressed: () {
                final english = LanguageScope.of(context).english;
                final firstShop = _shops.isNotEmpty ? _shops.first : null;
                final pos = lastDiscoveryPosition;
                final prompt = buildCategoryQBotPrompt(
                  name,
                  titleEn,
                  sampleArea: firstShop?.areaName ?? '',
                  sampleAddress: firstShop?.address ?? '',
                  english: english,
                );
                Navigator.of(context).pushNamed(
                  '/qbot',
                  arguments: {
                    'prompt': prompt,
                    'local': true,
                    'contextLabel': t(name, titleEn),
                    if (firstShop == null && pos != null)
                      'position': {'lat': pos.lat, 'lng': pos.lng},
                  },
                );
              },
            ),
          ],
          bottom: TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            labelStyle: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 14,
            ),
            unselectedLabelStyle: const TextStyle(
              fontWeight: FontWeight.w500,
              fontSize: 14,
            ),
            indicatorColor: CgColors.amber,
            indicatorWeight: 3,
            tabs: [
              Tab(text: t('商戶', 'Shops')),
              Tab(text: t('優惠券', 'Coupons')),
            ],
          ),
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: TabBarView(children: [
              RefreshIndicator(
                onRefresh: _loadShops,
                child: ListView.builder(
                  key: const PageStorageKey('category-shops'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  itemCount: _shops.length + 1,
                  itemBuilder: (context, index) {
                    if (index == _shops.length) {
                      if (_loading) {
                        return const Padding(padding: EdgeInsets.all(16),
                            child: Center(child: CircularProgressIndicator()));
                      }
                      if (_failed || _next != null) {
                        return Center(child: TextButton(
                          onPressed: () => _loadShops(more: _next != null),
                          child: Text(_failed ? t('重試', 'Retry') : t('載入更多商戶', 'More shops')),
                        ));
                      }
                      return _shops.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 48),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 60,
                                      height: 60,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFFFF1F0),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.storefront_outlined,
                                        size: 28,
                                        color: CgColors.primary,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      t('這個分類暫時未有商戶。',
                                          'No shops in this category yet.'),
                                      style: const TextStyle(
                                        color: CgColors.textSecondary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : const SizedBox.shrink();
                    }
                    final shop = _shops[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: ShopDiscoveryCard(
                        shop: shop,
                        apiBaseUrl: widget.api.baseUrl,
                        onOpenBranches: shop.branchCount > 0
                            ? () => Navigator.of(context).push(MaterialPageRoute<void>(
                                  builder: (_) => BranchResults(
                                    api: widget.api, shopId: shop.id, keyword: shop.name,
                                    onOpenCoupon: widget.onOpenCoupon,
                                  ),
                                ))
                            : null,
                        onOpen: () => Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => ShopDetailScreen(
                            api: widget.api, shop: shop, onOpenCoupon: widget.onOpenCoupon),
                        )),
                      ),
                    );
                  },
                ),
              ),
              CouponResults(
                api: widget.api,
                load: () => widget.api.classification(categoryId: widget.categoryId),
                onOpenCoupon: widget.onOpenCoupon,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Limited-time list page with off-peak flash waves and countdown banner.
class LimitedTimeScreen extends StatefulWidget {
  const LimitedTimeScreen(
      {super.key, required this.api, required this.onOpenCoupon});

  final ApiClient api;
  final void Function(Coupon) onOpenCoupon;

  @override
  State<LimitedTimeScreen> createState() => _LimitedTimeScreenState();
}

class _LimitedTimeScreenState extends State<LimitedTimeScreen> {
  String _waveTab = 'all';
  bool _availableNowOnly = false;
  String _sortBy = 'default';
  bool _freeOnly = false;

  Future<List<dynamic>> _loadFilteredLimited() async {
    final rows = await widget.api.limitedTime();
    if (_waveTab == 'all') return rows;
    return rows.where((raw) {
      if (raw is! Map<String, dynamic>) return true;
      final c = Coupon.fromJson(raw);
      final hay = '${c.name} ${c.timeSlots.join(' ')}';
      if (_waveTab == 'offpeak') {
        return hay.contains('下午茶') ||
            hay.contains('閒時') ||
            hay.contains('14:') ||
            hay.contains('15:') ||
            hay.contains('16:') ||
            c.timeSlots.isNotEmpty;
      }
      if (_waveTab == 'late') {
        return hay.contains('尾市') ||
            hay.contains('晚市') ||
            hay.contains('夜') ||
            hay.contains('20:') ||
            hay.contains('21:') ||
            c.daysLeft <= 7 ||
            (c.remaining > 0 && c.remaining <= 8);
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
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
            const Icon(Icons.bolt_rounded, size: 20, color: CgColors.amber),
            const SizedBox(width: 4),
            Text(
              context.tr('限時', 'Limited Time'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const ValueKey('limited-ask-qbot-btn'),
            tooltip: context.tr('問 Q仔限時優惠', 'Ask Q仔 about flash deals'),
            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
            onPressed: () {
              final english = LanguageScope.of(context).english;
              Navigator.of(context).pushNamed(
                '/qbot',
                arguments: {
                  'prompt': buildLimitedTimeQBotPrompt(
                    _waveTab,
                    english: english,
                  ),
                  'local': true,
                  'contextLabel': context.tr('限時秒殺', 'Flash deals'),
                },
              );
            },
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: Column(children: [
            _OffPeakFlashHeader(
              selectedTab: _waveTab,
              onSelectTab: (t) => setState(() => _waveTab = t),
            ),
            Container(
              key: const ValueKey('limited-quick-filters'),
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => setState(
                            () => _availableNowOnly = !_availableNowOnly),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: _availableNowOnly
                                ? const Color(0xFFE5F4E9)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: _availableNowOnly
                                  ? const Color(0xFF176836)
                                  : CgColors.warmBorder,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.schedule_rounded,
                                size: 13,
                                color: _availableNowOnly
                                    ? const Color(0xFF176836)
                                    : CgColors.textSecondary,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                context.tr('現在可用', 'Available now'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _availableNowOnly
                                      ? const Color(0xFF176836)
                                      : CgColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    for (final (key, zh, en) in const [
                      ('best_value', '最抵折扣', 'Best deal'),
                      ('low_stock', '即將搶完', 'Low stock'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => setState(() =>
                              _sortBy = _sortBy == key ? 'default' : key),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: _sortBy == key
                                  ? const Color(0xFF3A2B29)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: _sortBy == key
                                    ? const Color(0xFF3A2B29)
                                    : CgColors.warmBorder,
                              ),
                            ),
                            child: Text(
                              context.tr(zh, en),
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
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => setState(() => _freeOnly = !_freeOnly),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: _freeOnly
                              ? const Color(0xFFFFF1F1)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: _freeOnly
                                ? CgColors.primary
                                : CgColors.warmBorder,
                          ),
                        ),
                        child: Text(
                          context.tr('免費領取', 'Free only'),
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
                  ],
                ),
              ),
            ),
            _LimitedBargainPreview(api: widget.api),
            _LimitedNotification(
                key: ValueKey(widget.api.isLoggedIn), api: widget.api),
            Expanded(
                child: CouponResults(
                    key: ValueKey(_waveTab),
                    api: widget.api,
                    availableNowOnly: _availableNowOnly,
                    sortBy: _sortBy,
                    freeOnly: _freeOnly,
                    onRelaxFilter: (field) => setState(() {
                          if (field == 'now') _availableNowOnly = false;
                          if (field == 'free') _freeOnly = false;
                        }),
                    load: _loadFilteredLimited,
                    onOpenCoupon: widget.onOpenCoupon)),
          ]),
        ),
      ),
    );
  }
}

class _OffPeakFlashHeader extends StatefulWidget {
  const _OffPeakFlashHeader({
    required this.selectedTab,
    required this.onSelectTab,
  });

  final String selectedTab;
  final ValueChanged<String> onSelectTab;

  @override
  State<_OffPeakFlashHeader> createState() => _OffPeakFlashHeaderState();
}

class _OffPeakFlashHeaderState extends State<_OffPeakFlashHeader> {
  Timer? _tick;
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextReduce = MediaQuery.disableAnimationsOf(context);
    if (nextReduce != _reduceMotion) {
      _reduceMotion = nextReduce;
      _syncTick();
    } else if (_tick == null && !_reduceMotion) {
      _syncTick();
    }
  }

  void _syncTick() {
    _tick?.cancel();
    _tick = null;
    if (_reduceMotion) return;
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hk = DateTime.now().toUtc().add(const Duration(hours: 8));
    final activeIdx = hk.hour < 14
        ? 0
        : hk.hour < 18
            ? 1
            : 2;
    final waves = [
      ('11:00', context.tr('午市快閃', 'Lunch Flash')),
      ('14:30', context.tr('下午茶閒時', 'Off-peak Tea')),
      ('20:30', context.tr('尾市盲袋搶', 'Late Rescue')),
    ];
    final nextCutoffHour = activeIdx == 0
        ? 14
        : activeIdx == 1
            ? 18
            : 23;
    final targetEnd =
        DateTime.utc(hk.year, hk.month, hk.day, nextCutoffHour, 59);
    final left = targetEnd.difference(hk);
    final countdown = left.isNegative ? '00:15:00' : formatCountdown(left);

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF2B1715), Color(0xFF6B1A1D)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.local_fire_department_rounded,
                  size: 16, color: Color(0xFFFFD54F)),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  context.tr('香港分時段閃電搶 · 閒時低至 5 折',
                      'HK Off-Peak Flash Drops · Up to 50% off'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.30),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0x66FFD54F)),
                ),
                child: Text(
                  countdown,
                  style: const TextStyle(
                    color: Color(0xFFFFE082),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < waves.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: Builder(builder: (context) {
                    final waveKey = i == 0
                        ? 'all'
                        : i == 1
                            ? 'offpeak'
                            : 'late';
                    final isSelected = widget.selectedTab == waveKey;
                    final isLive = i == activeIdx;
                    return InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => widget.onSelectTab(waveKey),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFFF6E3B4)
                              : isLive
                                  ? Colors.white.withValues(alpha: 0.18)
                                  : Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                          border: isSelected
                              ? Border.all(
                                  color: const Color(0xFFFFD54F), width: 1.2)
                              : null,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  waves[i].$1,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: isSelected
                                        ? const Color(0xFF6B1014)
                                        : const Color(0xFFFFE082),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                                if (isLive) ...[
                                  const SizedBox(width: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 4, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? const Color(0xFFCE2E39)
                                          : const Color(0xFFFFD54F),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      context.tr('搶購中', 'LIVE'),
                                      style: TextStyle(
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w800,
                                        color: isSelected
                                            ? Colors.white
                                            : const Color(0xFF4A2000),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            Text(
                              waves[i].$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isSelected
                                    ? const Color(0xFF2B1715)
                                    : Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              for (final (key, label) in [
                ('all', context.tr('全部限時', 'All flash')),
                ('offpeak', context.tr('閒時特惠', 'Off-peak')),
                ('late', context.tr('尾市搶購', 'Late deals')),
              ])
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  showCheckmark: false,
                  label: Text(label),
                  selected: widget.selectedTab == key,
                  selectedColor: const Color(0xFFFFE082),
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  side: BorderSide(
                    color: widget.selectedTab == key
                        ? const Color(0xFFFFE082)
                        : Colors.white.withValues(alpha: 0.25),
                  ),
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: widget.selectedTab == key
                        ? const Color(0xFF4A2000)
                        : Colors.white,
                  ),
                  onSelected: (_) => widget.onSelectTab(key),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LimitedBargainPreview extends StatefulWidget {
  const _LimitedBargainPreview({required this.api});

  final ApiClient api;

  @override
  State<_LimitedBargainPreview> createState() => _LimitedBargainPreviewState();
}

class _LimitedBargainPreviewState extends State<_LimitedBargainPreview> {
  late Future<List<BargainCampaign>> _campaigns = _load();

  Future<List<BargainCampaign>> _load() async =>
      (await widget.api.bargainCampaigns())
          .map((row) => BargainCampaign.fromJson(row))
          .where((c) => c.status == 'active' && !c.isSoldOut &&
              (c.expiresAt?.isAfter(DateTime.now()) ?? true))
          .take(6)
          .toList();

  void _refresh() {
    final result = _load();
    setState(() { _campaigns = result; });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<BargainCampaign>>(
        future: _campaigns,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(12),
              child: SkeletonBox(height: 64),
            );
          }
          if (snap.hasError) {
            return ListTile(
              title: Text(context.tr('未能載入砍價活動', 'Could not load bargains')),
              trailing: TextButton(
                onPressed: _refresh, child: Text(context.tr('重試', 'Retry')),
              ),
            );
          }
          final campaigns = snap.data!;
          if (campaigns.isEmpty) return const SizedBox.shrink();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SectionHeader(
                title: context.tr('限時砍價', 'Flash bargains'),
                onViewAll: () => _open(BargainListScreen(api: widget.api)),
              ),
              SizedBox(
                height: 200,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: campaigns.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => _BargainHomeCard(
                    campaign: campaigns[i],
                    onTap: () => _open(BargainCampaignScreen(
                        api: widget.api, campaign: campaigns[i])),
                  ),
                ),
              ),
            ],
          );
        },
      );
}

class _LimitedNotification extends StatefulWidget {
  const _LimitedNotification({super.key, required this.api});
  final ApiClient api;
  @override
  State<_LimitedNotification> createState() => _LimitedNotificationState();
}

class _LimitedNotificationState extends State<_LimitedNotification> {
  bool enabled = false, busy = false, failed = false;
  @override
  void initState() {
    super.initState();
    if (widget.api.isLoggedIn) load();
  }

  Future<void> load() async {
    setState(() { busy = true; failed = false; });
    try {
      final data = await widget.api.get('/get-profile');
      if (mounted) setState(() => enabled = data['limited_time_notify'] as bool);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> change(bool value) async {
    if (!widget.api.isLoggedIn) {
      if (await guestLoginPrompt(context) && mounted) {
        await Navigator.of(context).pushNamed('/login');
      }
      return;
    }
    setState(() => busy = true);
    try {
      final data = await widget.api.post('/limited-time-notification', query: {'enabled': '$value'});
      if (mounted) setState(() => enabled = data['limited_time_notification'] as bool);
    } catch (_) {
      if (mounted) showCgToast(context, context.tr('未能儲存通知設定','Could not save notification settings'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = context.tr('限時優惠券通知', 'Limited-time coupon notifications');
    if (failed) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFEDE2DF)),
          ),
          child: ListTile(
            title: Text(label),
            trailing: TextButton(
              onPressed: load,
              child: Text(context.tr('重試', 'Retry')),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFFFF8F6), Colors.white],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFF0DAD6)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x081A1A1A),
              blurRadius: 8,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: SwitchListTile(
          secondary: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFFFEEEC),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.notifications_active_outlined,
              size: 19,
              color: CgColors.primary,
            ),
          ),
          title: Text(
            label,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
          subtitle: Text(
            context.tr('在此查看限時優惠券', 'Find limited-time coupons here'),
            style: const TextStyle(
              fontSize: 12.5,
              color: CgColors.textSecondary,
            ),
          ),
          value: enabled,
          onChanged: busy ? null : change,
        ),
      ),
    );
  }
}

/// Feature 2A: Curated multi-coupon bundle pass on HomeScreen.
class _LunchPassBanner extends StatefulWidget {
  const _LunchPassBanner({
    required this.api,
    required this.coupons,
    required this.onOpenCoupon,
  });

  final ApiClient api;
  final List<Coupon> coupons;
  final ValueChanged<Coupon> onOpenCoupon;

  @override
  State<_LunchPassBanner> createState() => _LunchPassBannerState();
}

class _LunchPassBannerState extends State<_LunchPassBanner> {
  bool _claiming = false;

  Future<void> _openBundleSheet() async {
    final t = context.tr;
    final bundle = widget.coupons.take(3).toList();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE0D4D0),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(Icons.layers_rounded,
                        color: CgColors.primary, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t('商圈多券組合包（${bundle.length} 張免費券）',
                            'District Multi-Coupon Pass (${bundle.length} free)'),
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  t('一次領齊商圈精選堂食現金/折扣券，到店任選使用。',
                      'Collect curated district vouchers into your Q Wallet in one tap.'),
                  style: const TextStyle(
                      fontSize: 12.5, color: CgColors.textSecondary),
                ),
                const SizedBox(height: 12),
                for (final c in bundle)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBF9),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: CgColors.warmBorder),
                    ),
                    child: InkWell(
                      onTap: () {
                        Navigator.pop(ctx);
                        widget.onOpenCoupon(c);
                      },
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFECEA),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              context.tr(c.amountText, c.amountTextEnglish),
                              style: const TextStyle(
                                color: CgColors.primary,
                                fontWeight: FontWeight.w800,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(c.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5)),
                                if (c.shopName.isNotEmpty)
                                  Text(c.shopName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: CgColors.textSecondary)),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              size: 18, color: CgColors.textSecondary),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CgColors.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 48),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: _claiming
                      ? null
                      : () async {
                          if (!widget.api.isLoggedIn) {
                            Navigator.pop(ctx);
                            if (await guestLoginPrompt(context) &&
                                mounted) {
                              await Navigator.of(context).pushNamed('/login');
                            }
                            return;
                          }
                          setSheet(() => _claiming = true);
                          var ok = 0;
                          final claimedIds = <int>[];
                          for (final c in bundle) {
                            try {
                              await widget.api.claimCoupon(c.id);
                              ok++;
                              claimedIds.add(c.id);
                            } catch (_) {
                              // Skip already-claimed or per-user limit reached.
                            }
                          }
                          if (!mounted || !ctx.mounted) return;
                          setSheet(() => _claiming = false);
                          Navigator.pop(ctx);
                          if (ok > 0) {
                            showCgToast(
                              context,
                              t('已成功打包領取 $ok 張優惠券',
                                  'Collected $ok coupon(s) to Q Wallet'),
                            );
                            if (claimedIds.isNotEmpty) {
                              unawaited(openClaimedCouponWallet(
                                context,
                                widget.api,
                                couponId: claimedIds.first,
                              ));
                            }
                          } else {
                            showCgToast(
                              context,
                              t('這些券你已領過或暫不可領',
                                  'Already claimed or unavailable right now'),
                            );
                          }
                        },
                  child: Text(
                    _claiming
                        ? t('正在打包領取…', 'Collecting…')
                        : t('一鍵免費全領 (${bundle.length} 張)',
                            'Collect all ${bundle.length} free'),
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final bundle = widget.coupons.take(3).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFFFF4F0), Color(0xFFFFFBF8)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFF2D2CA)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFD93440), Color(0xFFB3222D)],
                ),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.layers_rounded,
                  color: Color(0xFFFFE082), size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('商圈多券組合包 · ${bundle.length} 張聯領',
                        'District Pass · ${bundle.length}-voucher bundle'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    bundle.map((c) => context.tr(c.amountText, c.amountTextEnglish)).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, color: CgColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: CgColors.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                minimumSize: const Size(88, 38),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                shape: const StadiumBorder(),
              ),
              onPressed: _openBundleSheet,
              child: Text(
                t('一鍵全領', 'Bundle'),
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Feature 2B: Best-deal checkout savings calculator inside ShopDetailScreen.
class _ShopSavingsCalculator extends StatefulWidget {
  const _ShopSavingsCalculator({
    required this.coupons,
    required this.packages,
    required this.onOpenCoupon,
    required this.onOpenPackage,
  });

  final List<Coupon> coupons;
  final List<Package> packages;
  final ValueChanged<Coupon> onOpenCoupon;
  final ValueChanged<Package> onOpenPackage;

  @override
  State<_ShopSavingsCalculator> createState() => _ShopSavingsCalculatorState();
}

class _ShopSavingsCalculatorState extends State<_ShopSavingsCalculator> {
  double _spend = 200;
  int _party = 2;
  bool _includeServiceCharge = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    Coupon? bestCoupon;
    double bestCouponSave = 0;
    for (final c in widget.coupons) {
      if (c.remaining <= 0) continue;
      if (_spend < c.minSpend) continue;
      double save = 0;
      if (c.type == 'Cash' && c.cashAmount != null) {
        save = c.cashAmount!;
      } else if (c.type == 'Discount' && c.percentage != null) {
        save = _spend * (100 - c.percentage!) / 100.0;
      } else if (c.type == 'Price' &&
          c.regularPrice != null &&
          c.discountPrice != null) {
        save = c.regularPrice! - c.discountPrice!;
      }
      if (save > bestCouponSave) {
        bestCouponSave = save;
        bestCoupon = c;
      }
    }

    Package? bestPkg;
    double bestPkgSave = 0;
    for (final p in widget.packages) {
      if (p.stockLeft <= 0) continue;
      if (p.personCount <= _party + 1 && p.saveAmount > bestPkgSave) {
        bestPkgSave = p.saveAmount;
        bestPkg = p;
      }
    }
    if (bestPkg == null) {
      for (final p in widget.packages) {
        if (p.stockLeft > 0 && p.saveAmount > bestPkgSave) {
          bestPkgSave = p.saveAmount;
          bestPkg = p;
        }
      }
    }

    final bestPackage = bestPkg;
    final bestCpn = bestCoupon;
    final pickPackage = bestPackage != null && bestPkgSave >= bestCouponSave;
    final bestSavings = pickPackage ? bestPkgSave : bestCouponSave;
    final hasWinner = pickPackage || bestCpn != null;
    final svcFactor = _includeServiceCharge ? 1.1 : 1.0;
    final netSpend = pickPackage
        ? (bestPackage.packagePrice * svcFactor)
        : ((_spend * svcFactor) - bestCouponSave).clamp(0.0, double.infinity);
    final perHead = _party > 0 ? netSpend / _party : netSpend;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFFF6F3), Color(0xFFFFFFFF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF0D4CD)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.calculate_rounded,
                  size: 18, color: CgColors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  t('本店最抵結帳試算器', 'Best-Deal Checkout Calculator'),
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
              if (bestSavings > 0)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE5F4E9),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    t('可省 ${formatHkd(bestSavings)}',
                        'Save ${formatHkd(bestSavings)}'),
                    style: const TextStyle(
                      color: Color(0xFF176836),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(t('預計消費：', 'Est. spend:'),
                  style: const TextStyle(
                      fontSize: 12, color: CgColors.textSecondary)),
              for (final amt in const [100.0, 200.0, 350.0, 500.0])
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  showCheckmark: false,
                  label: Text('\$${amt.round()}'),
                  selected: _spend == amt,
                  selectedColor: CgColors.primary,
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: _spend == amt ? Colors.white : CgColors.textPrimary,
                  ),
                  onSelected: (_) => setState(() => _spend = amt),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(t('用餐人數：', 'Party:'),
                  style: const TextStyle(
                      fontSize: 12, color: CgColors.textSecondary)),
              for (final n in const [1, 2, 4])
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  showCheckmark: false,
                  label: Text(t('$n 人', '${n}p')),
                  selected: _party == n,
                  selectedColor: const Color(0xFF3A2B29),
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: _party == n ? Colors.white : CgColors.textPrimary,
                  ),
                  onSelected: (_) => setState(() => _party = n),
                ),
              FilterChip(
                key: const ValueKey('shop-allin-toggle'),
                visualDensity: VisualDensity.compact,
                showCheckmark: false,
                selected: _includeServiceCharge,
                selectedColor: const Color(0xFF1F1815),
                backgroundColor: Colors.white,
                side: BorderSide(
                  color: _includeServiceCharge
                      ? const Color(0xFF1F1815)
                      : CgColors.warmBorder,
                ),
                label: Text(t('含加一 +10%', '+10% Svc')),
                labelStyle: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color:
                      _includeServiceCharge ? Colors.white : CgColors.textPrimary,
                ),
                onSelected: (v) => setState(() => _includeServiceCharge = v),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: CgColors.warmBorder),
            ),
            child: hasWinner
                ? Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              pickPackage
                                  ? t('最抵推薦套餐：${bestPackage.name}',
                                      'Best package: ${bestPackage.name}')
                                  : t('最抵推薦優惠券：${bestCpn!.name}',
                                      'Best coupon: ${bestCpn.name}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              pickPackage
                                  ? t('套餐價 ${formatHkd(bestPackage.packagePrice)} · 折後人均 HK\$${perHead.round()}/位',
                                      '${formatHkd(bestPackage.packagePrice)} · HK\$${perHead.round()}/pax')
                                  : t('折後實付 ${formatHkd(netSpend)} · 人均 HK\$${perHead.round()}/位',
                                      'Net ${formatHkd(netSpend)} · HK\$${perHead.round()}/pax'),
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  color: CgColors.textSecondary,
                                  fontFeatures: [FontFeature.tabularFigures()]),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CgColors.primary,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          minimumSize: const Size(84, 38),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          shape: const StadiumBorder(),
                        ),
                        onPressed: () {
                          if (pickPackage) {
                            widget.onOpenPackage(bestPackage);
                          } else if (bestCpn != null) {
                            widget.onOpenCoupon(bestCpn);
                          }
                        },
                        child: Text(
                          pickPackage
                              ? t('看套餐', 'Package')
                              : t('去領券', 'Claim'),
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  )
                : Text(
                    t('提高預算金額（例如 HK\$200 以上）可解鎖滿減券優惠',
                        'Increase estimated spend to unlock min-spend voucher savings'),
                    style: const TextStyle(
                        fontSize: 12, color: CgColors.textSecondary),
                  ),
          ),
        ],
      ),
    );
  }
}

class _HomeSavingsVaultStrip extends StatelessWidget {
  const _HomeSavingsVaultStrip({
    required this.pointsBalance,
    required this.cashbackWithdrawable,
    required this.cashbackPending,
    required this.onOpenMall,
    required this.onOpenSecondary,
    required this.onOpenStamps,
  });

  final int? pointsBalance;
  final double? cashbackWithdrawable;
  final double? cashbackPending;
  final VoidCallback onOpenMall;
  final VoidCallback onOpenSecondary;
  final VoidCallback onOpenStamps;

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final ptsRatio =
        pointsBalance != null ? (pointsBalance! / 500).clamp(0.08, 1.0) : 0.3;
    final cashRatio = cashbackWithdrawable != null
        ? (cashbackWithdrawable! / 50.0).clamp(0.06, 1.0)
        : 0.25;
    return Padding(
      key: const ValueKey('home-savings-vault'),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onOpenMall,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFFFBF2), Color(0xFFFFF3DF)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFEAD7AE)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.monetization_on_rounded,
                            size: 16, color: Color(0xFFD99000)),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            pointsBalance != null
                                ? t('$pointsBalance 積分', '$pointsBalance pts')
                                : t('Q Point 賞金', 'Q Point Rewards'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF5A3700),
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded,
                            size: 16, color: Color(0xFF8A5300)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: ptsRatio,
                        minHeight: 4,
                        backgroundColor: const Color(0xFFF3E4C2),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFFE5A910)),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      t('領券核銷儲分換好禮', 'Earn & redeem rewards'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF8A5300)),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: InkWell(
              onTap: cashbackEnabled ? onOpenSecondary : onOpenStamps,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFF2FBF6), Color(0xFFE7F6EE)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFBBE4CC)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          cashbackEnabled
                              ? Icons.savings_rounded
                              : Icons.pets_rounded,
                          size: 16,
                          color: Color(0xFF126A3A),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            cashbackEnabled
                                ? (cashbackWithdrawable != null
                                    ? t(
                                        '返現 ${formatHkd(cashbackWithdrawable!)}',
                                        'Cashback ${formatHkd(cashbackWithdrawable!)}',
                                      )
                                    : t('消費賺現金返現', 'Earn Cashback'))
                                : t('集印花賞好禮', 'Stamp Cards'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF104F2C),
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded,
                            size: 16, color: Color(0xFF126A3A)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: cashbackEnabled ? cashRatio : 0.4,
                        minHeight: 4,
                        backgroundColor: const Color(0xFFCDEBD9),
                        valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFF178046)),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      cashbackEnabled
                          ? ((cashbackPending ?? 0) > 0
                              ? t('待解鎖 ${formatHkd(cashbackPending!)}',
                                  '${formatHkd(cashbackPending!)} pending')
                              : t('滿 HK\$50 隨時提現', 'Withdraw from HK\$50'))
                          : t('儲滿印花免費換領', 'Collect stamps to claim'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF176836)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MustEatRankingSection extends StatelessWidget {
  const _MustEatRankingSection({
    required this.shops,
    required this.onOpenShop,
    required this.onViewNearby,
  });

  final List<Shop> shops;
  final void Function(Shop) onOpenShop;
  final VoidCallback onViewNearby;

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    return Column(
      key: const ValueKey('home-must-eat-ranking'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF2DF),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.workspace_premium_rounded,
                    size: 16, color: Color(0xFFB36B00)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  t('香港高分必吃榜', 'Hong Kong Must-Eat'),
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              TextButton(
                onPressed: onViewNearby,
                child: Text(t('附近更多 >', 'More nearby >')),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 222,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: shops.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, index) {
              final shop = shops[index];
              final medalColors = switch (index) {
                0 => const [Color(0xFFF6C445), Color(0xFFD48806)],
                1 => const [Color(0xFFD9DEE4), Color(0xFF8C97A4)],
                2 => const [Color(0xFFE3A675), Color(0xFFB35C22)],
                _ => const [Color(0xFF5D4A48), Color(0xFF3E302E)],
              };
              final subScores = [
                if (shop.tasteRating != null)
                  t('口味 ${shop.tasteRating!.toStringAsFixed(1)}',
                      'Taste ${shop.tasteRating!.toStringAsFixed(1)}'),
                if (shop.serviceRating != null)
                  t('服務 ${shop.serviceRating!.toStringAsFixed(1)}',
                      'Service ${shop.serviceRating!.toStringAsFixed(1)}'),
              ];
              return RepaintBoundary(
                child: SizedBox(
                  width: 220,
                  child: CgHoverSurface(
                    borderRadius: BorderRadius.circular(16),
                    child: Card(
                      margin: EdgeInsets.zero,
                      elevation: 0,
                      color: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: CgColors.warmBorder),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => onOpenShop(shop),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            AspectRatio(
                              aspectRatio: 16 / 9,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  CatalogPhoto(url: shop.image),
                                  Positioned(
                                    left: 8,
                                    top: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                            colors: medalColors),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'TOP ${index + 1}',
                                        style: TextStyle(
                                          color: index == 1
                                              ? const Color(0xFF222933)
                                              : Colors.white,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (shop.rating != null)
                                    Positioned(
                                      left: 8,
                                      bottom: 7,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 7, vertical: 2.5),
                                        decoration: BoxDecoration(
                                          color: Colors.black
                                              .withValues(alpha: 0.72),
                                          borderRadius:
                                              BorderRadius.circular(7),
                                        ),
                                        child: Text(
                                          '★ ${shop.rating!.toStringAsFixed(1)}'
                                          '${shop.reviewCount > 0 ? ' (${shop.reviewCount})' : ''}',
                                          style: const TextStyle(
                                            color: Color(0xFFFFE082),
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    shop.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: CgColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      if (shop.areaName.isNotEmpty)
                                        shop.areaName,
                                      if (shop.categoryName.isNotEmpty)
                                        shop.categoryName,
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: CgColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  if (subScores.isNotEmpty)
                                    Text(
                                      subScores.join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF8A5300),
                                      ),
                                    )
                                  else if (shop.hasCoupon || shop.hasPackage)
                                    Wrap(
                                      spacing: 5,
                                      children: [
                                        if (shop.hasCoupon)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFF1F1),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              t('有優惠券', 'Coupons'),
                                              style: const TextStyle(
                                                color: CgColors.primary,
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        if (shop.hasPackage)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFF5E6),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              t('有堂食套餐', 'Packages'),
                                              style: const TextStyle(
                                                color: Color(0xFF995400),
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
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
            },
          ),
        ),
      ],
    );
  }
}

class _CouponEarningsEstimateBar extends StatefulWidget {
  const _CouponEarningsEstimateBar({required this.coupon});

  final Coupon coupon;

  @override
  State<_CouponEarningsEstimateBar> createState() =>
      _CouponEarningsEstimateBarState();
}

class _CouponEarningsEstimateBarState extends State<_CouponEarningsEstimateBar> {
  late double _bill;
  int _party = 2;

  @override
  void initState() {
    super.initState();
    _bill = _defaultBill(widget.coupon);
  }

  @override
  void didUpdateWidget(covariant _CouponEarningsEstimateBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coupon.id != widget.coupon.id ||
        oldWidget.coupon.minSpend != widget.coupon.minSpend) {
      _bill = _defaultBill(widget.coupon);
    }
  }

  double _defaultBill(Coupon c) {
    final orig = c.comparableOriginalPrice;
    if (orig != null && orig > 0) return orig.ceilToDouble();
    return c.minSpend > 0 ? c.minSpend.ceilToDouble() : 200;
  }

  List<double> _billPresets(Coupon c) {
    final base = c.minSpend > 0 ? c.minSpend.ceilToDouble() : 200.0;
    return [base, base + 100, base + 250];
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.coupon;
    final t = context.tr;
    final orig = c.comparableOriginalPrice;
    final disc = c.discountPrice;
    final headline = (orig != null && disc != null && orig > disc)
        ? t('預計立省 ${formatHkd(orig - disc)}',
            'Est. save ${formatHkd(orig - disc)}')
        : (c.type == 'Cash' && c.cashAmount != null)
            ? t('預計立省 ${formatHkd(c.cashAmount!)}',
                'Est. save ${formatHkd(c.cashAmount!)}')
            : t('享 ${c.amountText}', 'Enjoy ${c.amountTextEnglish}');

    final isCash = c.type == 'Cash' && (c.cashAmount ?? 0) > 0;
    final isDiscount = c.type == 'Discount' &&
        (c.percentage ?? 0) > 0 &&
        (c.percentage ?? 100) < 100;
    final isPrice = orig != null && disc != null && orig > disc;
    final showCalculator = isCash || isDiscount || isPrice;

    final qualifies = _bill >= c.minSpend;
    double save = 0;
    if (qualifies) {
      if (isCash) {
        save = c.cashAmount!;
      } else if (isDiscount) {
        save = _bill * (100 - c.percentage!) / 100.0;
      } else if (isPrice) {
        save = orig - disc;
      }
    }
    final netPay = (_bill - save).clamp(0.0, double.infinity);
    final perPax = _party > 0 ? netPay / _party : netPay;

    return Container(
      key: const ValueKey('coupon-savings-estimate'),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFFFBF2), Color(0xFFF3FBF6)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE7DDD2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.savings_outlined,
                      size: 16, color: Color(0xFF9A640A)),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      headline,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF5A3700),
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                t('· 領券核銷賺 Q Point 積分', '· Earn Q Points on redeem'),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: CgColors.textSecondary,
                ),
              ),
              if (cashbackEnabled && c.cashbackEligible)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE7F6EE),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFFB3E2C7)),
                  ),
                  child: Text(
                    t('合資格回贈', 'Cashback eligible'),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF116435),
                    ),
                  ),
                ),
            ],
          ),
          if (showCalculator) ...[
            const SizedBox(height: 8),
            Container(
              key: const ValueKey('coupon-bill-calculator'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE9DFD3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        t('模擬買單', 'Bill sim'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: CgColors.textSecondary,
                        ),
                      ),
                      for (final amt in _billPresets(c))
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          showCheckmark: false,
                          label: Text('\$${amt.round()}'),
                          selected: _bill == amt,
                          selectedColor: CgColors.primary,
                          labelStyle: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _bill == amt
                                ? Colors.white
                                : CgColors.textPrimary,
                          ),
                          onSelected: (_) => setState(() => _bill = amt),
                        ),
                      for (final n in const [1, 2, 4])
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          showCheckmark: false,
                          label: Text(t('$n人', '${n}p')),
                          selected: _party == n,
                          selectedColor: CgColors.editorialInk,
                          labelStyle: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _party == n
                                ? Colors.white
                                : CgColors.textPrimary,
                          ),
                          onSelected: (_) => setState(() => _party = n),
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    qualifies
                        ? t(
                            '折後實付 HK\$${netPay.round()} · 人均 HK\$${perPax.round()}/位',
                            'Pay HK\$${netPay.round()} · HK\$${perPax.round()}/pax',
                          )
                        : t(
                            '再加點 HK\$${(c.minSpend - _bill).ceil()} 即達使用門檻',
                            'Add HK\$${(c.minSpend - _bill).ceil()} to reach min spend',
                          ),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: CgColors.editorialInk,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
