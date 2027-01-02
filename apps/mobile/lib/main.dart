import 'screens/vendor_coupon_workspace.dart';
import 'screens/merchant_onboarding.dart';
import 'screens/merchant_reviews.dart';
import 'screens/merchant_usage.dart';
import 'screens/merchant_dashboard.dart';
import 'screens/trial_banner.dart';
import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb, LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback, LogicalKeyboardKey, rootBundle;
import 'package:flutter_localizations/flutter_localizations.dart';

import 'api_client.dart';
import 'feature_flags.dart';
import 'language.dart';
import 'package:share_plus/share_plus.dart';
import 'models.dart';
import 'screens/account.dart';
import 'screens/admin_v2.dart';
import 'screens/bargain.dart';
import 'screens/cashback.dart';
import 'screens/coupon_gift.dart';
import 'screens/customer.dart';
import 'screens/nearby.dart';
import 'screens/packages.dart';
import 'screens/personal_activity.dart';
import 'screens/points_mall.dart';
import 'screens/reviews_admin.dart';
import 'screens/stamp_cards.dart';
import 'screens/vendor.dart';
import 'share_links.dart';
import 'theme.dart';
import 'widgets/widgets.dart';

/// Enables mouse-drag horizontal & vertical scrolling alongside touch and trackpad on desktop Web.
class CgScrollBehavior extends MaterialScrollBehavior {
  const CgScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSize = 250
    ..maximumSizeBytes = 128 << 20;
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Coupon UI Fallback (Noto Sans HK)', 'Coupon UI Supplemental (Noto Sans SC)'], license);
  });
  runApp(const CouponGoApp());
}

class CouponGoApp extends StatefulWidget {
  const CouponGoApp({super.key, this.api});

  final ApiClient? api;

  @override
  State<CouponGoApp> createState() => _CouponGoAppState();
}

class _CouponGoAppState extends State<CouponGoApp> {
  late final _api = widget.api ?? ApiClient();
  final _language = AppLanguage();
  bool _ready = false;
  bool _authed = false;
  bool _vendorMode = false;
  bool _startupFailed = false;
  bool _changingTrialRole = false;
  Map<String, dynamic>? _initialProfile;
  int? _initialProfileRevision;
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final _trialRoleKey = GlobalKey<TrialBannerState>();

  @override
  void initState() {
    super.initState();
    _api.addListener(_sessionChanged);
    unawaited(_initialise());
  }

  Future<void> _initialise() async {
    if (mounted) setState(() { _startupFailed = false; _ready = false; });
    _initialProfile = null;
    _initialProfileRevision = null;
    try {
      if (publicTrial) {
        final boot = await Future.wait<Object?>([
          _language.load(),
          _api.post('/trial/session', query: const {'bootstrap': 'customer'}),
        ]);
        final session = boot[1]! as Map<String, dynamic>;
        if (session['mode'] != 'simulated' || session['reset'] is! bool) {
          throw const FormatException();
        }
        if (session['reset'] == true) {
          await _api.clearToken();
          await BrowsingHistory.clearTrial();
        }
        await _api.loadToken();
        String? activeRole;
        if (_api.isLoggedIn) {
          try {
            final profile = await _api.get('/me');
            final role = profile['role'];
            if (role == 'customer' || role == 'vendor') {
              activeRole = role as String;
              _initialProfile = profile;
              _initialProfileRevision = _api.sessionRevision;
            }
          } on ApiException catch (e) {
            if (e.status != 401 && e.status != 403) rethrow;
          }
        }
        if (!mounted) return;
        if (activeRole == null) {
          final bootToken = session['bootstrap_token'];
          final bootProfile = session['bootstrap_profile'];
          final attempt = _api.beginTrialRoleRequest();
          final String token;
          Map<String, dynamic>? seededProfile;
          if (bootToken is String && bootToken.isNotEmpty) {
            token = bootToken;
            if (bootProfile is Map<String, dynamic> &&
                bootProfile['role'] == 'customer') {
              seededProfile = bootProfile;
            }
          } else {
            token = await _api.requestTrialRole('customer');
          }
          final committed = await _api.commitTrialRole(token,
              attempt: attempt, isCurrent: () => mounted && !_ready);
          if (!committed || !mounted) return;
          activeRole = 'customer';
          if (seededProfile != null) {
            _initialProfile = seededProfile;
            _initialProfileRevision = _api.sessionRevision;
          }
        }
        _vendorMode = activeRole == 'vendor';
      } else {
        await Future.wait([_language.load(), _api.loadToken()]);
      }
      unawaited(_api.appConfig.load());
      if (mounted) setState(() { _ready = true; _authed = _api.isLoggedIn; });
    } catch (_) {
      if (mounted) setState(() => _startupFailed = true);
    }
  }

  Future<void> _trialRoleChanging() async {
    if (!mounted) return;
    setState(() {
      _changingTrialRole = true;
      _initialProfile = null;
      _initialProfileRevision = null;
    });
    // Wait until the old navigation tree is disposed before using the new identity.
    await WidgetsBinding.instance.endOfFrame;
  }

  void _trialRoleChangeFailed() {
    if (mounted) setState(() => _changingTrialRole = false);
  }

  void _trialRoleChanged(String role) {
    if (!mounted) return;
    setState(() {
      _changingTrialRole = false;
      _initialProfile = null;
      _initialProfileRevision = null;
      _authed = _api.isLoggedIn;
      _vendorMode = role == 'vendor';
    });
  }

  void _sessionChanged() {
    setState(() {
      if (_initialProfileRevision != _api.sessionRevision) {
        _initialProfile = null;
        _initialProfileRevision = null;
      }
      _authed = _api.isLoggedIn;
      if (!_authed) _vendorMode = false;
    });
  }

  @override
  void dispose() {
    _api.removeListener(_sessionChanged);
    if (widget.api == null) _api.dispose();
    _language.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      if (_startupFailed) {
        final english = _language.english;
        return MaterialApp(home: Scaffold(body: Center(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(english ? 'Could not connect. Please try again.' : '暫時無法連線，請重試。'),
            TextButton(onPressed: _initialise, child: Text(english ? 'Retry' : '重試')),
          ],
        ))));
      }
      return const Directionality(textDirection: TextDirection.ltr, child: SplashScreen());
    }
    return LanguageScope(language: _language, child: Builder(builder: (c) => MaterialApp(
      locale: LanguageScope.of(c).english ? const Locale('en') : const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'HK'),
      supportedLocales: const [Locale('en'), Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant', countryCode: 'HK')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      title: 'Coupon GO!',
      navigatorKey: _navigatorKey,
      scaffoldMessengerKey: _messengerKey,
      builder: (context, child) => publicTrial
          ? Column(verticalDirection: VerticalDirection.up, children: [
              Expanded(child: _changingTrialRole ? const SizedBox.shrink() : (child ?? const SizedBox.shrink())),
              TrialBanner(key: _trialRoleKey, api: _api, messengerKey: _messengerKey, onRoleChanging: _trialRoleChanging,
                  onRoleChangeFailed: _trialRoleChangeFailed, onRoleChanged: _trialRoleChanged)])
          : (child ?? const SizedBox.shrink()),
      theme: CgTheme.light(merchant: _vendorMode),
      scrollBehavior: const CgScrollBehavior(),
      home: HomeShell(
              api: _api,
              authed: _authed,
              vendorMode: _vendorMode,
              initialProfile: _initialProfile,
              initialProfileRevision: _initialProfileRevision,
              onTrialRoleSwitch: publicTrial
                  ? (context) => _trialRoleKey.currentState?.open(context) : null,
              onTrialRoleSelected: publicTrial
                  ? (role) async => await _trialRoleKey.currentState?.select(role)
                  : null,
              onAuthed: () => setState(() => _authed = true),
              onLogout: () => setState(() { _authed = false; _vendorMode = false; }),
              onToggleMode: () =>
                  setState(() => _vendorMode = !_vendorMode),
            ),
      onGenerateRoute: (settings) {
        final route = settings.name ?? '';
        final shared = sharedCouponRoute(route);
        if (shared != null) {
          return MaterialPageRoute<void>(settings: settings,
            builder: (_) => SharedCouponScreen(api: _api, couponId: shared.id,
              shareKey: shared.key));
        }
        final sharedPkg = sharedPackageRoute(route);
        if (sharedPkg != null) {
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => PackageDetailScreen.sharedLink(
              api: _api,
              packageId: sharedPkg.id,
              shareKey: sharedPkg.key,
            ),
          );
        }
        final sharedShop = sharedShopLinkRoute(route);
        if (sharedShop != null) {
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => ShopDetailScreen(
              api: _api,
              shop: Shop.fromJson({
                'shop_id': sharedShop.id,
                'shop_name': 'Coupon!Go',
              }),
              isSharedLink: true,
              shareKey: sharedShop.key,
              onOpenCoupon: (c) => _navigatorKey.currentState?.push(
                MaterialPageRoute<void>(
                  builder: (_) => CouponDetailScreen(
                    api: _api,
                    coupon: c,
                    loadPublicDetails: true,
                  ),
                ),
              ),
            ),
          );
        }
        final giftToken = couponGiftToken(route);
        if (giftToken != null) {
          return MaterialPageRoute<void>(settings: settings,
            builder: (_) => CouponGiftReceiveScreen(api: _api, token: giftToken,
              onOpenWallet: (context, itemId) => openClaimedCouponWallet(
                context, _api, walletItemId: itemId)));
        }
        if (publicTrial && route.startsWith('/p/') && route.indexOf('/', 3) < 0) {
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => PackageDetailScreen.publicTrial(
              api: _api,
              publicSlug: publicTrialPackageSlug(route) ?? '',
            ),
          );
        }
        // Public roles use the isolated customer/merchant gateway. Do not
        // expose administrative surfaces by URL; the application is distinct.
        if (publicTrial &&
            ((route == '/admin' || route.startsWith('/admin/')) &&
             route != '/admin/apply')) {
          return MaterialPageRoute(settings: settings, builder: (c) => Scaffold(
            appBar: AppBar(title: const Text('Coupon GO!')),
            body: Center(child: Text(c.tr('找不到此頁面。', 'Page not found.'))),
          ));
        }
        final couponPath = RegExp(r'^/vendor/coupons/([1-9][0-9]*)$').firstMatch(route);
        final couponId = couponPath == null ? null : int.tryParse(couponPath[1]!);
        if (couponId != null) {
          return MaterialPageRoute<String>(
            settings: settings,
            builder: (_) => VendorCouponDetail(api: _api, couponId: couponId),
          );
        }
        switch (settings.name) {
          case '/notifications':
            return MaterialPageRoute(
                builder: (_) => NotificationsScreen(api: _api, guest: !_authed));
          case '/settings':
            return MaterialPageRoute(
                builder: (_) => SettingsScreen(
                    api: _api, onLogout: () => setState(() { _authed = false; _vendorMode = false; })));
          case '/guide':
            return MaterialPageRoute(builder: (_) => GuideScreen(api: _api));
          case '/login':
            // 返现页 401 时的登录入口：登录成功后回原界面。
            return MaterialPageRoute(
                builder: (routeContext) => AuthScreen(
                    api: _api,
                    onAuthed: () {
                      setState(() => _authed = true);
                      Navigator.of(routeContext).pop();
                    }));
          case '/nearby': // line A: nearby shops (list + marker view)
            return MaterialPageRoute(
                builder: (_) => NearbyScreen(api: _api));
          case '/bargain':
          case '/bargains':
            return MaterialPageRoute(
                builder: (_) => BargainListScreen(api: _api));
          case '/bargain/session':
            return MaterialPageRoute(
                builder: (_) => BargainDetailScreen(
                    api: _api, sessionId: settings.arguments as int? ?? 0));
          case '/packages':
            return MaterialPageRoute(
                builder: (_) => PackageListScreen(api: _api));
          case '/wallet':
            return MaterialPageRoute(
                builder: (routeContext) => Scaffold(
                      appBar: AppBar(
                          title: Text(routeContext.tr('Q Wallet 卡包', 'Q Wallet'))),
                      body: WalletScreen(
                        api: _api,
                        guest: !_authed,
                        showPoints: false,
                        showForUse: true,
                        onShowQr: (item) =>
                            openWalletCouponQr(routeContext, _api, item),
                      ),
                    ));
          case '/orders':
          case '/orders/refunds':
            return MaterialPageRoute(
                builder: (_) => OrdersScreen(api: _api, guest: !_authed, initialTab: route == '/orders/refunds' ? 3 : 0));
          case '/package-details':
            return MaterialPageRoute(
                builder: (_) => PackageDetailScreen(
                    api: _api,
                    packageId: settings.arguments as int? ?? 0));
          case '/qbot':
            final qArgs = settings.arguments;
            final qMap = qArgs is Map ? qArgs : null;
            final rawPos = qMap?['position'];
            final ({double lat, double lng})? initPos = rawPos is Map &&
                    rawPos['lat'] is num &&
                    rawPos['lng'] is num
                ? (
                    lat: (rawPos['lat'] as num).toDouble(),
                    lng: (rawPos['lng'] as num).toDouble(),
                  )
                : null;
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => QBotScreen(
                api: _api,
                persistSession: true,
                initialPrompt: qMap?['prompt'] as String?,
                initialLocalLookup: qMap?['local'] == true,
                initialContextLabel: qMap?['contextLabel'] as String?,
                initialPosition: initPos,
              ),
            );
          case '/points-mall':
            return MaterialPageRoute(
                builder: (_) => PointsMallScreen(api: _api));
          case '/stamps':
            return MaterialPageRoute(
                builder: (_) => StampCardsScreen(api: _api));
          case '/cashback':
            if (!cashbackEnabled) return null;
            return MaterialPageRoute(
                builder: (_) => CashbackScreen(api: _api));
          case '/category':
            return MaterialPageRoute(
                builder: (routeContext) => CategoryScreen(
                      api: _api,
                      categoryId: settings.arguments as int? ?? 1,
                      onOpenCoupon: (c) => Navigator.of(routeContext).push(
                          MaterialPageRoute(
                              builder: (_) => CouponDetailScreen(
                                  api: _api,
                                  coupon: c,
                                  loadPublicDetails: true))),
                    ));
          case '/vendor/coupons':
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => VendorCouponWorkspace(api: _api),
            );
          case '/vendor/issue':
            return MaterialPageRoute(
                builder: (_) => IssueCouponScreen(api: _api));
          case '/vendor/settlements':
            return MaterialPageRoute(builder: (_) => SettlementsScreen(api: _api, merchant: true));
          case '/vendor/reviews':
            return MaterialPageRoute(
                settings: settings,
                builder: (_) => MerchantReviewsScreen(api: _api));
          case '/vendor/records':
            return MaterialPageRoute(builder: (_) => RedemptionRecordsScreen(api: _api));
          case '/vendor/scan':
            return MaterialPageRoute(builder: (_) => ScanScreen(api: _api));
          case '/vendor/usage':
            final days = settings.arguments;
            return MaterialPageRoute(
              builder: (_) => MerchantUsageScreen(
                api: _api,
                initialDays: days is int && const [7, 30, 90].contains(days) ? days : 30,
                legacyUsageBuilder: (_) => UsageScreen(api: _api),
              ),
            );
          case '/vendor/plans':
            return MaterialPageRoute(
                builder: (_) => SubscriptionScreen(api: _api));
          // Line F: admin v2 home. Line B's v1 dashboard moved to
          // '/admin/v1' (same switch cannot have two '/admin' cases);
          // AdminHomeScreen links to it (see screens/admin_v2.dart).
          case '/admin':
            return MaterialPageRoute(
                builder: (_) => AdminHomeScreen(api: _api));
          case '/admin/v1':
            return MaterialPageRoute(builder: (_) => AdminScreen(api: _api));
          case '/admin/apply':
            return MaterialPageRoute(
                builder: (_) => MerchantOnboardingScreen(api: _api));
          case '/admin/settlements':
            return MaterialPageRoute(
                builder: (_) => SettlementsScreen(api: _api));
          case '/admin/reconciliation':
            return MaterialPageRoute(
                builder: (_) => ReconciliationScreen(api: _api));
          case '/admin/invoices':
            return MaterialPageRoute(
                builder: (_) => InvoicesScreen(api: _api));
          case '/admin/content':
            return MaterialPageRoute(
                builder: (_) => ContentScreen(api: _api));
          case '/admin/roles':
            return MaterialPageRoute(
                builder: (_) => RolesScreen(api: _api));
          case '/admin/disputes':
            return MaterialPageRoute(
                builder: (_) => ReviewDisputesScreen(api: _api));
        }
        return null;
      },
    )));
  }
}

/// Seamless splash matching web/index.html #launch so startup has zero grey flicker.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains('Test');
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final animate = !isTest && !reduced;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -0.24),
          radius: 1.0,
          colors: [Color(0xFFFFFDF9), Color(0xFFFAF7F2), Color(0xFFF3ECE3)],
        ),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(
          inherit: false,
          fontFamily: 'Roboto',
          fontSize: 13,
          color: Color(0xFF1F1A17),
        ),
        child: Center(
          child: Container(
            constraints: const BoxConstraints(minWidth: 268, maxWidth: 320),
            margin: const EdgeInsets.symmetric(horizontal: 20),
            padding: const EdgeInsets.fromLTRB(32, 28, 32, 24),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: CgColors.warmBorder),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFB31B1B).withValues(alpha: 0.08),
                  blurRadius: 36,
                  offset: const Offset(0, 14),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 92,
                  height: 92,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFC82832).withValues(alpha: 0.20),
                      width: 2.5,
                    ),
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: const Color(0xFFF7D47A).withValues(alpha: 0.9),
                          width: 1.5),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFB31B1B).withValues(alpha: 0.14),
                          blurRadius: 24,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(10),
                    child: Image.asset(
                      'assets/images/img_logo_cropped.png',
                      cacheWidth: 180,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Icon(Icons.pets_rounded,
                          color: CgColors.primary, size: 36),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const CgBrandWordmark(
                  tone: CgBrandTone.onSurface,
                  fontSize: 25,
                  showTicketIcon: false,
                  showHkBadge: true,
                ),
                const SizedBox(height: 6),
              const Text(
                '香港本地飲食及生活優惠通行證',
                style: TextStyle(
                  inherit: false,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF8B7471),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: 168,
                height: 4,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: animate ? null : 0.65,
                    backgroundColor:
                        const Color(0xFFC8232C).withValues(alpha: 0.14),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                        Color(0xFFD63228)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                '正在載入香港本地優惠…',
                style: TextStyle(
                  inherit: false,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF5D4A48),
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

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.api,
    required this.authed,
    required this.vendorMode,
    required this.onAuthed,
    required this.onLogout,
    required this.onToggleMode,
    this.initialProfile,
    this.initialProfileRevision,
    this.onTrialRoleSwitch,
    this.onTrialRoleSelected,
  });

  final ApiClient api;
  final bool authed;
  final bool vendorMode;
  final VoidCallback onAuthed;
  final VoidCallback onLogout;
  final VoidCallback onToggleMode;
  final Map<String, dynamic>? initialProfile;
  final int? initialProfileRevision;
  final ValueChanged<BuildContext>? onTrialRoleSwitch;
  final Future<void> Function(String)? onTrialRoleSelected;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0, _vendorIndex = 0, _roleRequest = 0, _vendorTabRequest = 0;
  String? _role;
  String? _browseKey;
  bool _canRedeem = false, _canAnalytics = false;
  bool _consumedInitialProfile = false;
  final _visited = <int>{0};
  LocalHistoryEntry? _tabHistory;
  final _vendorScaffoldKey = GlobalKey<ScaffoldState>();

  void _clearTabHistory() {
    final entry = _tabHistory;
    _tabHistory = null;
    entry?.remove();
  }

  void _syncTabHistory() {
    if (!mounted) return;
    final activeTab = widget.vendorMode ? _vendorIndex : _index;
    if (activeTab == 0) {
      _clearTabHistory();
      return;
    }
    if (_tabHistory != null) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    late final LocalHistoryEntry entry;
    entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (!identical(_tabHistory, entry)) return;
        _tabHistory = null;
        _vendorTabRequest++;
        if (!mounted) return;
        setState(() {
          if (widget.vendorMode) {
            _vendorIndex = 0;
          } else {
            _index = 0;
          }
        });
      },
    );
    _tabHistory = entry;
    route.addLocalHistoryEntry(entry);
  }

  @override
  void initState() {
    super.initState();
    widget.api.addListener(_readRole);
    _readRole();
    final isTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (!isTest) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          precacheImage(
            const AssetImage('assets/images/img_logo_cropped.png'),
            context,
          ).catchError((Object _) {}),
        );
        unawaited(
          precacheImage(
            const AssetImage('assets/images/qbot_peeking.png'),
            context,
          ).catchError((Object _) {}),
        );
      });
    }
  }

  Future<void> _readRole() async {
    final request = ++_roleRequest;
    _vendorTabRequest++;
    if (widget.vendorMode && _vendorIndex != 0) _clearTabHistory();
    if (!_consumedInitialProfile &&
        widget.api.isLoggedIn &&
        widget.initialProfile != null &&
        widget.initialProfileRevision == widget.api.sessionRevision) {
      _consumedInitialProfile = true;
      final profile = widget.initialProfile!;
      final role = profile['role'];
      setState(() {
        _role = role is String ? role : null;
        _browseKey = profile['consent_required'] == true
            ? null
            : BrowsingHistory.keyFor(profile['id']);
        _canRedeem = false;
        _canAnalytics = false;
        _vendorIndex = 0;
      });
      return;
    }
    _consumedInitialProfile = true;
    setState(() { _role = null; _browseKey = null; _canRedeem = false; _canAnalytics = false; _vendorIndex = 0; });
    if (!widget.api.isLoggedIn) return;
    try {
      final profile = await widget.api.get('/me');
      final role = profile['role'];
      if (mounted && request == _roleRequest) {
        setState(() {
          _role = role is String ? role : null;
          _browseKey = profile['consent_required'] == true
              ? null : BrowsingHistory.keyFor(profile['id']);
        });
      }
    } catch (_) {
      // Leave privileged navigation hidden when role verification fails.
    }
  }

  final _homeScrollController = ScrollController();
  final _discoveryScrollController = ScrollController();

  @override
  void dispose() {
    _clearTabHistory();
    widget.api.removeListener(_readRole);
    _homeScrollController.dispose();
    _discoveryScrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(HomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api) {
      oldWidget.api.removeListener(_readRole);
      widget.api.addListener(_readRole);
      _readRole();
    }
    if (!widget.vendorMode) {
      _vendorIndex = 0;
      if (oldWidget.vendorMode) _vendorTabRequest++;
    }
    if (oldWidget.authed && !widget.authed) {
      _index = 0;
      _visited.clear();
      _visited.add(0);
    }
    if (oldWidget.vendorMode != widget.vendorMode ||
        (oldWidget.authed && !widget.authed)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncTabHistory());
    }
  }

  void _rememberVisit(RecentVisit visit) {
    final key = _browseKey;
    if (key == null || visit.id <= 0 || visit.name.trim().isEmpty ||
        visit.name.length > 160) {
      return;
    }
    unawaited(BrowsingHistory.remember(key, visit).catchError((Object _) {}));
  }

  Future<void> _openHistory(String key) async {
    final api = widget.api, revision = widget.api.sessionRevision;
    bool current() => mounted && widget.api == api &&
        api.sessionRevision == revision && _browseKey == key;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BrowsingHistoryScreen(
        storageKey: key,
        api: api,
        onOpen: (visit) async {
          if (!current()) return;
          if (visit.kind == VisitKind.coupon) {
            final detail = await api.couponDetails(visit.id);
            final raw = detail['coupon'];
            if (!mounted || !current()) return;
            if (raw is! Map<String, dynamic>) throw const FormatException();
            final coupon = Coupon.fromJson(raw);
            if (coupon.id != visit.id) throw const FormatException();
            final item = visit.ownedVoucher(detail, api.isLoggedIn);
            if (item != null) {
              await openWalletCouponQr(context, api, item, expectedSession: revision);
            } else {
              await _openCoupon(coupon);
            }
          } else {
            final raw = (await api.shopDetails(visit.id))['shop'];
            if (!current()) return;
            if (raw is! Map<String, dynamic>) throw const FormatException();
            final shop = Shop.fromJson(raw);
            if (shop.id != visit.id) throw const FormatException();
            await _openShop(shop);
          }
        },
      ),
    ));
  }

  Future<void> _openCoupon(Coupon c) async {
    _rememberVisit(RecentVisit(VisitKind.coupon, c.id, c.name));
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CouponDetailScreen(
            api: widget.api, coupon: c, loadPublicDetails: true)));
  }

  Future<void> _openShop(Shop s) async {
    _rememberVisit(RecentVisit(VisitKind.shop, s.id, s.name));
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ShopDetailScreen(
            api: widget.api, shop: s, onOpenCoupon: _openCoupon)));
  }

  void _openSearch() {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => SearchScreen(
            api: widget.api, onOpenCoupon: _openCoupon, onOpenShop: _openShop)));
  }

  Future<bool> _authenticate({bool vendor = false}) async {
    return await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (c) => AuthScreen(api: widget.api, vendor: vendor, onAuthed: () {
        widget.onAuthed();
        Navigator.pop(c, true);
      }),
    )) ?? false;
  }

  Future<void> _openCorporate() async {
    final choose = widget.onTrialRoleSelected;
    if (publicTrial && choose != null) {
      await choose(widget.vendorMode ? 'customer' : 'vendor');
      return;
    }
    if (!widget.vendorMode) {
      if (widget.api.isLoggedIn) {
        try {
          final api = widget.api;
          final session = api.sessionRevision;
          final user = await api.get('/me');
          if (!mounted || widget.api != api || api.sessionRevision != session) return;
          if (!['vendor', 'admin', 'merchant-admin'].contains(user['role']) && !await _authenticate(vendor: true)) return;
        } catch (_) {
          if (mounted) showCgToast(context, context.tr('未能確認企業帳戶，請重試', 'Could not verify your business account. Please retry.'));
          return;
        }
      } else if (!await _authenticate(vendor: true)) {
        return;
      }
      final session = widget.api.sessionRevision;
      try {
        final values = await Future.wait([widget.api.get('/merchant/shops'), widget.api.get('/me')]);
        final shops = values[0]['shops'];
        if (shops is! List) throw const FormatException();
        if (!mounted || session != widget.api.sessionRevision) return;
        setState(() {
          _canRedeem = shops.any((shop) => shop is Map && shop['can_redeem'] == true);
          _canAnalytics = values[1]['role'] == 'admin' || shops.any((shop) => shop is Map && shop['can_view_settlement'] == true);
        });
      } catch (_) {
        if (mounted && session == widget.api.sessionRevision) {
          showCgToast(context, context.tr('未能確認店舖權限，請重試。', 'Could not verify shop permissions. Try again.'));
        }
        return;
      }
    }
    if (mounted) widget.onToggleMode();
  }

  Future<void> _selectVendorTab(int index) async {
    final request = ++_vendorTabRequest;
    if (index == 1 || index == 2) {
      final session = widget.api.sessionRevision;
      try {
        final values = await Future.wait([widget.api.get('/merchant/shops'), widget.api.get('/me')]);
        final shops = values[0]['shops'];
        if (shops is! List) throw const FormatException();
        if (!mounted || session != widget.api.sessionRevision || request != _vendorTabRequest) return;
        final canRedeem = shops.any((shop) => shop is Map && shop['can_redeem'] == true);
        final canAnalytics = values[1]['role'] == 'admin' || shops.any((shop) => shop is Map && shop['can_view_settlement'] == true);
        setState(() { _canRedeem = canRedeem; _canAnalytics = canAnalytics; });
      } catch (_) {
        if (mounted && session == widget.api.sessionRevision && request == _vendorTabRequest) showCgToast(context, context.tr('未能確認店舖權限，請重試。', 'Could not verify shop permissions. Try again.'));
        return;
      }
    }
    if (!mounted || request != _vendorTabRequest) return;
    if (index == 1 && !_canRedeem) {
      showCgToast(context, context.tr('你沒有店舖核銷權限。', 'You do not have permission to redeem coupons at this shop.'));
      return;
    }
    if (index == 2 && !_canAnalytics) {
      showCgToast(context, context.tr('目前帳戶無法查看此數據。', 'This account cannot view these figures.'));
      return;
    }
    if (index != _vendorIndex) {
      unawaited(HapticFeedback.selectionClick());
    }
    setState(() => _vendorIndex = index);
    _syncTabHistory();
  }

  Future<void> _inviteFriends() async {
    // The website shares its own public address. Native builds can supply
    // PUBLIC_WEB_URL when their companion website is available.
    const configured = String.fromEnvironment('PUBLIC_WEB_URL');
    final rawLink = kIsWeb
        ? Uri.base.replace(query: null, fragment: null).toString().split('#').first.split('?').first
        : configured;
    final link = rawLink.isEmpty ? publicPortalLink() : rawLink;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('邀請好友', 'Invite friends')),
        content: SelectableText(link),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(context.tr('關閉', 'Close')),
          ),
          if (link.isNotEmpty)
            TextButton(
              onPressed: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: link));
                  if (dialogContext.mounted) {
                    showCgToast(dialogContext, dialogContext.tr('連結已複製', 'Link copied'));
                  }
                } catch (_) {
                  if (dialogContext.mounted) {
                    showCgToast(dialogContext, dialogContext.tr('未能複製，請手動選取連結', 'Select the link to copy it'));
                  }
                }
              },
              child: Text(context.tr('複製連結', 'Copy link')),
            ),
          if (link.isNotEmpty)
            TextButton(
              onPressed: () async {
                final box = dialogContext.findRenderObject() as RenderBox?;
                try {
                  await SharePlus.instance.share(ShareParams(
                    text: link,
                    sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
                  ));
                } catch (_) {
                  if (dialogContext.mounted) {
                    showCgToast(dialogContext, dialogContext.tr('請複製連結分享', 'Copy the link to share'));
                  }
                }
              },
              child: Text(context.tr('分享', 'Share')),
            ),
        ],
      ),
    );
  }

  void _openLimited() => Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => LimitedTimeScreen(api: widget.api, onOpenCoupon: _openCoupon),
  ));

  Future<void> _requireCustomerSignIn() async {
    final choose = widget.onTrialRoleSelected;
    if (publicTrial && choose != null) {
      await choose('customer');
    } else {
      await _authenticate();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.vendorMode) return _vendorShell();
    final pages = <Widget>[
      HomeScreen(
        api: widget.api,
        scrollController: _homeScrollController,
        onOpenCoupon: _openCoupon,
        onOpenShop: _openShop,
        onOpenSearch: _openSearch,
        onNotifications: () => Navigator.of(context).pushNamed('/notifications'),
        onOpenLimited: _openLimited,
      ),
      FavoritesScreen(
        api: widget.api, onOpenCoupon: _openCoupon, onOpenShop: _openShop,
        active: _index == 1, guest: !widget.authed),
      DiscoveryScreen(
        api: widget.api,
        scrollController: _discoveryScrollController,
        onOpenSearch: _openSearch,
        onOpenCoupon: _openCoupon,
        onOpenLimited: _openLimited,
        embedded: true,
      ),
      SafeArea(
        bottom: false,
        child: WalletScreen(
          active: _index == 3,
          guest: !widget.authed,
          api: widget.api,
          showForUse: true,
          onRequireSignIn: _requireCustomerSignIn,
          onShowQr: (item) => openWalletCouponQr(context, widget.api, item),
        ),
      ),
      WalletScreen(
        active: _index == 4,
        guest: !widget.authed,
        api: widget.api,
        showProfile: true,
        onOpenFavorites: () => _selectCustomerTab(1),
        onInviteFriends: _inviteFriends,
        onOpenCorporate: _openCorporate,
        onOpenMyReviews: !publicTrial || !widget.authed ? null : () {
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => MyReviewsScreen(api: widget.api),
          ));
        },
        onOpenBrowsingHistory: _browseKey == null ? null : () {
          final key = _browseKey;
          if (key != null) _openHistory(key);
        },
        onOpenRefunds: () => Navigator.of(context).pushNamed('/orders/refunds'),
        onRequireSignIn: _requireCustomerSignIn,
        onShowQr: (item) => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => QrShowScreen(api: widget.api, item: item))),
      ),
    ];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.slash): () {
          if (FocusManager.instance.primaryFocus?.context?.widget
              is! EditableText) {
            _openSearch();
          }
        },
      },
      child: Focus(
        canRequestFocus: false,
        child: Scaffold(
          drawer: _drawer(),
      body: IndexedStack(index: _index, children: [for (var i = 0; i < pages.length; i++) _visited.contains(i) ? pages[i] : const SizedBox.shrink()]),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          border: const Border(top: BorderSide(color: Color(0xFFECE2DF))),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: Theme(
              data: Theme.of(context).copyWith(
                splashFactory: NoSplash.splashFactory,
                splashColor: Colors.transparent,
                highlightColor: CgColors.primary.withValues(alpha: 0.06),
              ),
              child: BottomNavigationBar(
                currentIndex: _index,
                type: BottomNavigationBarType.fixed,
                backgroundColor: Colors.white,
                elevation: 0,
                selectedItemColor: CgColors.primary,
                unselectedItemColor: CgColors.textSecondary,
                selectedFontSize: 12,
                unselectedFontSize: 11,
                selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w700),
                onTap: (i) {
                  _selectCustomerTab(i);
                },
                items: [
                BottomNavigationBarItem(
                  icon: const _NavVectorIcon(
                      kind: _NavIconKind.home,
                      color: CgColors.textSecondary,
                      active: false),
                  activeIcon: const _NavVectorIcon(
                      kind: _NavIconKind.home,
                      color: CgColors.primary,
                      active: true),
                  label: context.tr('主頁', 'Home'),
                ),
                BottomNavigationBarItem(
                  icon: const _NavVectorIcon(
                      kind: _NavIconKind.heart,
                      color: CgColors.textSecondary,
                      active: false),
                  activeIcon: const _NavVectorIcon(
                      kind: _NavIconKind.heart,
                      color: CgColors.primary,
                      active: true),
                  label: context.tr('收藏', 'Collect'),
                ),
                BottomNavigationBarItem(
                  icon: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: CgColors.primary,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: CgColors.primary.withValues(alpha: 0.28),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: const _NavVectorIcon(
                      kind: _NavIconKind.discover,
                      color: Colors.white,
                      active: true,
                      size: 19,
                    ),
                  ),
                  activeIcon: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: CgColors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFFF7D47A),
                        width: 2.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: CgColors.primary.withValues(alpha: 0.36),
                          blurRadius: 9,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: const _NavVectorIcon(
                      kind: _NavIconKind.discover,
                      color: Colors.white,
                      active: true,
                      size: 20,
                    ),
                  ),
                  label: context.tr('發現', 'Discover'),
                ),
                BottomNavigationBarItem(
                  icon: const _NavVectorIcon(
                      kind: _NavIconKind.ticket,
                      color: CgColors.textSecondary,
                      active: false),
                  activeIcon: const _NavVectorIcon(
                      kind: _NavIconKind.ticket,
                      color: CgColors.primary,
                      active: true),
                  label: context.tr('用券', 'Use coupons'),
                ),
                BottomNavigationBarItem(
                  icon: const _NavVectorIcon(
                      kind: _NavIconKind.wallet,
                      color: CgColors.textSecondary,
                      active: false),
                  activeIcon: const _NavVectorIcon(
                      kind: _NavIconKind.wallet,
                      color: CgColors.primary,
                      active: true),
                  label: context.tr('我的', 'Me'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    ),
    ),
    );
  }

  void _selectCustomerTab(int index) {
    if (!mounted) return;
    if (index == _index) {
      final controller = switch (index) {
        0 => _homeScrollController,
        2 => _discoveryScrollController,
        _ => null,
      };
      final primary = PrimaryScrollController.maybeOf(context);
      final target = (controller != null && controller.hasClients)
          ? controller
          : (primary != null && primary.hasClients ? primary : null);
      if (target != null && target.offset > 0) {
        unawaited(HapticFeedback.lightImpact());
        if (MediaQuery.disableAnimationsOf(context)) {
          target.jumpTo(0);
        } else {
          target.animateTo(
            0,
            duration: const Duration(milliseconds: 360),
            curve: Curves.easeOutCubic,
          );
        }
      }
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    setState(() { _visited.add(index); _index = index; });
    _syncTabHistory();
  }

  Widget _vendorShell() {
    String tr(String zh, String en) => context.tr(zh, en);
    final tabs = [
      (
        icon: Icons.space_dashboard_outlined,
        selected: Icons.space_dashboard_rounded,
        label: tr('主頁', 'Home')
      ),
      (
        icon: Icons.qr_code_scanner_rounded,
        selected: Icons.qr_code_scanner_rounded,
        label: tr('掃碼', 'Scan')
      ),
      (
        icon: Icons.insert_chart_outlined_rounded,
        selected: Icons.insert_chart_rounded,
        label: tr('數據', 'Analytics')
      ),
      (
        icon: Icons.person_outline_rounded,
        selected: Icons.person_rounded,
        label: tr('我的', 'Account')
      ),
    ];
    void openMenu() => _vendorScaffoldKey.currentState?.openDrawer();
    return LayoutBuilder(builder: (context, layout) {
      final scheme = Theme.of(context).colorScheme;
      final dark = scheme.brightness == Brightness.dark;
      final wide = layout.maxWidth >= 1000 &&
          layout.maxHeight >= 450 &&
          MediaQuery.textScalerOf(context).scale(14) <= 19;
      return Scaffold(
        key: _vendorScaffoldKey,
        drawer: _drawer(),
        body: Row(
          children: [
            if (wide)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surface,
                  border: Border(right: BorderSide(
                    color: dark ? scheme.outlineVariant : CgColors.vendorBorder)),
                ),
                child: SafeArea(
                  right: false,
                  child: NavigationRail(
                    backgroundColor: scheme.surface,
                    extended: true,
                    minExtendedWidth: 208,
                    groupAlignment: -1,
                    selectedIndex: _vendorIndex,
                    onDestinationSelected: _selectVendorTab,
                    indicatorColor: dark ? scheme.surfaceContainerHighest : CgColors.statusPendingBg,
                    selectedIconTheme: IconThemeData(color: dark ? CgColors.vendorGold : CgColors.vendorLink),
                    selectedLabelTextStyle: TextStyle(
                        color: scheme.onSurface, fontWeight: FontWeight.w700),
                    leading: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 16, 6, 24),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(
                          child: CgBrandWordmark(
                            tone: dark
                                ? CgBrandTone.onCrimson
                                : CgBrandTone.onSurface,
                            fontSize: 15.5,
                            showHkBadge: false,
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          onPressed: openMenu,
                          tooltip: MaterialLocalizations.of(context)
                              .openAppDrawerTooltip,
                          icon: const Icon(Icons.menu_rounded),
                        ),
                      ]),
                    ),
                    destinations: [
                      for (final tab in tabs)
                        NavigationRailDestination(
                          icon: Icon(tab.icon),
                          selectedIcon: Icon(tab.selected),
                          label: Text(tab.label),
                        ),
                    ],
                  ),
                ),
              )
            else
              const SizedBox.shrink(),
            Expanded(
              child: IndexedStack(
                index: _vendorIndex == 0 ? 0 : 1,
                children: [
                  VendorHomeScreen(
                    api: widget.api,
                    showAdmin: _role == 'admin',
                    active: _vendorIndex == 0,
                    onOpenMenu: wide ? null : openMenu,
                    onOpenScan: () => _selectVendorTab(1),
                  ),
                  switch (_vendorIndex) {
                    1 => ScanScreen(api: widget.api),
                    2 => MerchantDashboardScreen(api: widget.api),
                    3 => VendorAccountScreen(api: widget.api),
                    _ => const SizedBox.shrink(),
                  },
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: wide
            ? null
            : BottomNavigationBar(
                currentIndex: _vendorIndex,
                type: BottomNavigationBarType.fixed,
                onTap: _selectVendorTab,
                items: [
                  for (final tab in tabs)
                    BottomNavigationBarItem(
                        icon: Icon(tab.icon),
                        activeIcon: Icon(tab.selected),
                        label: tab.label),
                ],
              ),
      );
    });
  }

  bool get _showVendorNotifications =>
      widget.vendorMode &&
      widget.authed &&
      widget.api.isLoggedIn &&
      (_role == 'vendor' || _role == 'merchant-admin');

  Drawer _drawer() {
    final theme = Theme.of(context);
    return Drawer(
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          DrawerHeader(
            decoration: BoxDecoration(
              gradient: widget.vendorMode
                  ? null
                  : const LinearGradient(
                      colors: [Color(0xFFB31B1B), Color(0xFFD63228)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
              color: widget.vendorMode ? theme.appBarTheme.backgroundColor : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: const Color(0xFFF7D47A), width: 2),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x26000000),
                            blurRadius: 8,
                            offset: Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Image.asset('assets/images/img_logo_cropped.png',
                          cacheWidth: 120,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const Icon(
                              Icons.pets_rounded,
                              color: CgColors.primary)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CgBrandWordmark(
                            tone: widget.vendorMode
                                ? CgBrandTone.onMerchantGold
                                : CgBrandTone.onCrimson,
                            fontSize: 17.5,
                            showTicketIcon: false,
                            showHkBadge: true,
                          ),
                          const SizedBox(height: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: widget.vendorMode
                                  ? CgColors.vendorInk.withValues(alpha: 0.10)
                                  : Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              widget.vendorMode
                                  ? context.tr('企業商戶工作台', 'Merchant Workspace')
                                  : context.tr('香港本地優惠會員', 'HK Local Member'),
                              style: TextStyle(
                                color: theme.appBarTheme.foregroundColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  context.tr('香港餐飲、水療與生活消費優惠', 'Hong Kong dining & lifestyle deals'),
                  style: TextStyle(
                    color: (theme.appBarTheme.foregroundColor ?? Colors.white)
                        .withValues(alpha: 0.86),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (widget.onTrialRoleSwitch != null)
            ListTile(
              leading: Icon(Icons.switch_account, color: theme.colorScheme.primary),
              title: Text(context.tr('切換身份', 'Switch identity')),
              onTap: () {
                Navigator.of(context).pop();
                widget.onTrialRoleSwitch?.call(context);
              },
            ),
          ListTile(
            leading: Icon(Icons.person, color: theme.colorScheme.primary),
            title: Text(widget.api.isLoggedIn ? context.tr('我的帳戶','Account') : context.tr('登錄','Login')),
            onTap: () {
              Navigator.of(context).pop();
              if (!widget.api.isLoggedIn) {
                _authenticate();
              } else {
                Navigator.of(context).pushNamed('/settings');
              }
            },
          ),
          if (_showVendorNotifications)
            ListTile(
              key: const Key('vendor-notifications'),
              leading: Icon(Icons.notifications_outlined,
                  color: theme.colorScheme.primary),
              title: Text(context.tr('通知', 'Notifications')),
              onTap: () {
                if (!_showVendorNotifications) return;
                final navigator = Navigator.of(context);
                navigator.pop();
                navigator.pushNamed('/notifications');
              },
            ),
          if (!widget.vendorMode) ...[
            ListTile(
              leading: Icon(Icons.content_cut, color: theme.colorScheme.primary),
              title: Text(context.tr('砍價', 'Bargains')),
              onTap: () {
                Navigator.of(context).pop();
                Navigator.of(context).pushNamed('/bargain');
              },
            ),
            ListTile(
              leading: Icon(Icons.restaurant_menu, color: theme.colorScheme.primary),
              title: Text(context.tr('套餐', 'Packages')),
              onTap: () {
                Navigator.of(context).pop();
                Navigator.of(context).pushNamed('/packages');
              },
            ),
          ],
          ListTile(
            leading: Icon(Icons.receipt_long, color: theme.colorScheme.primary),
            title: Text(context.tr('我的訂單', 'My orders')),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).pushNamed('/orders');
            },
          ),
          ListTile(
            leading: Icon(Icons.card_giftcard, color: theme.colorScheme.primary),
            title: Text(context.tr('邀請好友', 'Invite friends')),
            onTap: () {
              Navigator.of(context).pop();
              _inviteFriends();
            },
          ),
          ListTile(
            leading: Icon(Icons.settings, color: theme.colorScheme.primary),
            title: Text(context.tr('設置','Settings')),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).pushNamed('/settings');
            },
          ),
          ListTile(
            leading: Icon(Icons.store, color: theme.colorScheme.primary),
            title: Text(widget.vendorMode ? context.tr('切換到用戶版','Consumer') : context.tr('企業服務','Corporate')),
            onTap: () {
              Navigator.of(context).pop();
              _openCorporate();
            },
          ),
          if (!publicTrial || !widget.vendorMode)
          ListTile(
            leading:
                Icon(Icons.storefront, color: theme.colorScheme.primary),
            title: Text(context.tr('商戶入駐申請','Merchant application')),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).pushNamed('/admin/apply');
            },
          ),
          if (!publicTrial && ['admin', 'support', 'finance'].contains(_role))
            ListTile(
              leading: Icon(Icons.admin_panel_settings,
                  color: theme.colorScheme.primary),
              title: Text(context.tr('管理後台','Administration')),
              onTap: () {
                final role = _role;
                if (role == null) return;
                Navigator.of(context).pop();
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => AdminHomeScreen(api: widget.api, role: role)));
              },
            ),
          ListTile(leading: Icon(Icons.chat_outlined, color: theme.colorScheme.primary), title: const Text('Q仔'),
            onTap: () { Navigator.of(context).pop(); Navigator.of(context).pushNamed('/qbot'); }),
          ListTile(leading: Icon(Icons.card_giftcard_outlined, color: theme.colorScheme.primary), title: Text(context.tr('Q Point 商城', 'Q Point Mall')),
            onTap: () { Navigator.of(context).pop(); Navigator.of(context).pushNamed('/points-mall'); }),
          ListTile(leading: Icon(Icons.pets_outlined, color: theme.colorScheme.primary), title: Text(context.tr('印花卡', 'Stamp Cards')),
            onTap: () { Navigator.of(context).pop(); Navigator.of(context).pushNamed('/stamps'); }),
          ListTile(
            leading: Icon(Icons.help_outline, color: theme.colorScheme.primary),
            title: Text(context.tr('新手指南','Guide')),
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).pushNamed('/guide');
            },
          ),
        ],
      ),
    );
  }
}

String buildFavoritesAiPrompt({
  required List<String> shopNames,
  required List<String> couponNames,
  required bool english,
}) {
  final shops = shopNames
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toSet()
      .take(3)
      .toList();
  final coupons = couponNames
      .map((c) => c.trim())
      .where((c) => c.isNotEmpty)
      .toSet()
      .take(2)
      .toList();
  if (shops.isEmpty && coupons.isEmpty) {
    return english
        ? 'Compare packages for 2'
        : '比較二人套餐';
  }
  final parts = <String>[];
  if (shops.isNotEmpty) {
    parts.add(english
        ? shops.map((s) => '"$s"').join(', ')
        : shops.map((s) => '「$s」').join('、'));
  }
  if (coupons.isNotEmpty) {
    parts.add(english
        ? coupons.map((c) => '"$c"').join(', ')
        : coupons.map((c) => '「$c」').join('、'));
  }
  return english
      ? 'Compare best-value dining packages and deals related to ${parts.join(" / ")}'
      : '我收藏咗${parts.join("、")}，幫我比較附近同類最抵套餐優惠';
}

/// Favorites tab: favorite coupons + shops.
class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({
    super.key, required this.api, required this.onOpenCoupon,
    required this.onOpenShop, this.active = true, this.guest = false,
  });

  final ApiClient api;
  final Future<void> Function(Coupon) onOpenCoupon;
  final Future<void> Function(Shop) onOpenShop;
  final bool active;
  final bool guest;

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  List<Coupon> _coupons = [];
  List<Shop> _shops = [];
  bool _loading = true;
  bool _hasError = false;
  int _request = 0;
  int _tab = 0; // 0=all, 1=coupons, 2=shops
  bool _availableNowOnly = false;

  double _couponSavings(Coupon c) {
    if (c.type == 'Cash' && c.cashAmount != null && c.cashAmount! > 0) {
      return c.cashAmount!;
    }
    final orig = c.comparableOriginalPrice;
    final disc = c.discountPrice;
    if (orig != null && disc != null && orig > disc) {
      return orig - disc;
    }
    return 0;
  }

  Future<void> _copyShortlist() async {
    final buf = StringBuffer();
    buf.writeln(context.tr('【Coupon!Go 心水約飯清單】', '【Coupon!Go Dining Shortlist】'));
    var idx = 1;
    for (final s in _shops.take(3)) {
      final area = s.areaName.isNotEmpty ? ' · ${s.areaName}' : '';
      buf.writeln('${idx++}. ${s.name}$area');
    }
    for (final c in _coupons.take(4)) {
      buf.writeln('${idx++}. ${c.shopName} - ${c.name}');
    }
    buf.writeln(context.tr('邊間最啱食？覆個數字一齊去！', 'Which one looks best? Reply with a number!'));
    buf.write(publicPortalLink());
    try {
      await Clipboard.setData(ClipboardData(text: buf.toString()));
      if (!mounted) return;
      showCgToast(
        context,
        context.tr('已複製約飯清單，可貼到 WhatsApp 約朋友',
            'Shortlist copied — ready to paste in WhatsApp'),
      );
    } catch (_) {
      if (!mounted) return;
      showCgToast(context, context.tr('暫時未能複製清單', 'Could not copy shortlist'));
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(FavoritesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.active && !oldWidget.active) || widget.guest != oldWidget.guest) {
      _load();
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    if (widget.guest) {
      if (mounted) {
        setState(() {
          _coupons = [];
          _shops = [];
          _loading = false;
          _hasError = false;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _hasError = false;
    });
    try {
      final rows = await Future.wait([
        widget.api.get('/favorite-coupon-list'),
        widget.api.get('/get-collection-shops'),
      ]);
      if (!mounted || widget.guest || request != _request) return;
      setState(() {
        _coupons = (rows[0]['coupons'] as List)
            .map((e) => Coupon.fromJson(e))
            .toList();
        _shops = (rows[1]['shops'] as List)
            .map((e) => Shop.fromJson(e))
            .toList();
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _hasError = true;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final showCoupons = _tab == 0 || _tab == 1;
    final showShops = _tab == 0 || _tab == 2;
    final displayedCoupons = _availableNowOnly
        ? _coupons.where((c) => isCouponAvailableNowHk(c)).toList()
        : _coupons;
    final totalSavings =
        _coupons.fold<double>(0, (sum, c) => sum + _couponSavings(c));
    final liveCount =
        _coupons.where((c) => isCouponAvailableNowHk(c)).length;
    Widget tabPill(int id, String label) {
      final active = _tab == id;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Material(
          color: active ? CgColors.primary : Colors.white,
          shape: StadiumBorder(
            side: BorderSide(
              color: active ? CgColors.primary : CgColors.cardBorder,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => setState(() => _tab = id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: active ? Colors.white : CgColors.textPrimary,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final wide = MediaQuery.sizeOf(context).width >= 620;
    final topPad = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      body: RefreshIndicator(
        onRefresh: _load,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                Container(
                  margin: wide
                      ? const EdgeInsets.fromLTRB(12, 10, 12, 0)
                      : EdgeInsets.zero,
                  padding: EdgeInsets.fromLTRB(
                      16, (wide ? 14 : 12 + topPad), 16, 14),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFB31B1B), Color(0xFFD63228)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: wide
                        ? BorderRadius.circular(20)
                        : const BorderRadius.vertical(
                            bottom: Radius.circular(20)),
                    boxShadow: wide
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.08),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.favorite_rounded,
                            color: Colors.white, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.tr('收藏', 'Favorites'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            if (!widget.guest)
                              Text(
                                context.tr(
                                  '優惠券 ${_coupons.length} · 常去商戶 ${_shops.length}',
                                  '${_coupons.length} coupons · ${_shops.length} stores',
                                ),
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.88),
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                      InkWell(
                        onTap: () => Navigator.of(context).pushNamed('/nearby'),
                        borderRadius: BorderRadius.circular(18),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.35)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                context.tr('附近好店', 'Nearby'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(Icons.chevron_right,
                                  size: 15, color: Colors.white),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                if (_hasError)
                  Card(
                    child: ListTile(
                      title: Text(context.tr('未能載入收藏', 'Could not load favorites')),
                      trailing: TextButton(
                          onPressed: _load, child: Text(context.tr('重試', 'Retry'))),
                    ),
                  ),
                if (!widget.guest && !_loading && !_hasError)
                  Builder(builder: (context) {
                    final now = DateTime.now();
                    final expiringSaved = _coupons.where((c) {
                      final d = hongKongDaysLeft(c.validTo, now);
                      return c.remaining > 0 && d != null && d >= 0 && d <= 7;
                    }).toList()
                      ..sort((a, b) => (a.validTo ?? DateTime(2099))
                          .compareTo(b.validTo ?? DateTime(2099)));
                    if (expiringSaved.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    final first = expiringSaved.first;
                    final d = hongKongDaysLeft(first.validTo, now) ?? 0;
                    return Container(
                      key: const ValueKey('favorites-expiry-alert-strip'),
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFAF0),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFE7D3AD)),
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            context.tr(
                              '心水優惠快將截止 · ${expiringSaved.length} 張收藏券 7 日內到期（${first.name}，${d == 0 ? '今天截止' : '剩 $d 日'}）',
                              '${expiringSaved.length} saved deal(s) end within 7 days (${first.name})',
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF7D4900),
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          InkWell(
                            key: const ValueKey('favorites-expiry-open-btn'),
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => widget.onOpenCoupon(first),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(999),
                                border:
                                    Border.all(color: const Color(0xFFE2C38E)),
                              ),
                              child: Text(
                                context.tr('立即查看', 'View'),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF7D4900),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                if (!widget.guest)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          tabPill(0, context.tr('全部收藏', 'All')),
                          tabPill(
                              1,
                              context.tr('優惠券 (${_coupons.length})',
                                  'Coupons (${_coupons.length})')),
                          tabPill(
                              2,
                              context.tr('常去商戶 (${_shops.length})',
                                  'Stores (${_shops.length})')),
                          if (_coupons.isNotEmpty)
                            Material(
                              key: const ValueKey('favorites-available-now'),
                              color: _availableNowOnly
                                  ? const Color(0xFFE5F4E9)
                                  : Colors.white,
                              shape: StadiumBorder(
                                side: BorderSide(
                                  color: _availableNowOnly
                                      ? const Color(0xFF176836)
                                      : CgColors.cardBorder,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => setState(
                                    () => _availableNowOnly = !_availableNowOnly),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 7),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.schedule_rounded,
                                        size: 14,
                                        color: _availableNowOnly
                                            ? const Color(0xFF176836)
                                            : CgColors.textSecondary,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        context.tr('現在可用', 'Available now'),
                                        style: TextStyle(
                                          fontSize: 13,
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
                        ],
                      ),
                    ),
                  ),
                if (!widget.guest &&
                    !_loading &&
                    (_coupons.isNotEmpty || _shops.isNotEmpty))
                  Container(
                    key: const ValueKey('favorites-savings-strip'),
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF8E8),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFF0D9A7)),
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.savings_outlined,
                                size: 18, color: Color(0xFF8A5300)),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                _coupons.isEmpty
                                    ? context.tr(
                                        '已收藏 ${_shops.length} 間心水商戶',
                                        '${_shops.length} saved stores',
                                      )
                                    : totalSavings > 0
                                        ? context.tr(
                                            '已收藏 ${_coupons.length} 張券 · 估計共可省 HK\$${totalSavings.toStringAsFixed(0)}',
                                            '${_coupons.length} saved · est. HK\$${totalSavings.toStringAsFixed(0)} savings',
                                          )
                                        : context.tr(
                                            '已收藏 ${_coupons.length} 張優惠券',
                                            '${_coupons.length} saved coupons',
                                          ),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF704200),
                                ),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (liveCount > 0) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE5F4E9),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                      color: const Color(0xFFA9DBB9)),
                                ),
                                child: Text(
                                  context.tr(
                                    '$liveCount 張現正可用',
                                    '$liveCount live now',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF176836),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            InkWell(
                              key: const ValueKey('favorites-share-shortlist'),
                              onTap: _copyShortlist,
                              borderRadius: BorderRadius.circular(999),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                      color: const Color(0xFFD9BC7E)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.ios_share_rounded,
                                        size: 12.5, color: Color(0xFF704200)),
                                    const SizedBox(width: 4),
                                    Text(
                                      context.tr('複製約飯清單', 'Copy shortlist'),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF704200),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            InkWell(
                              key: const ValueKey('favorites-ask-qbot-btn'),
                              borderRadius: BorderRadius.circular(999),
                              onTap: () {
                                final en = LanguageScope.of(context).english;
                                Navigator.of(context).pushNamed(
                                  '/qbot',
                                  arguments: <String, Object?>{
                                    'prompt': buildFavoritesAiPrompt(
                                      shopNames:
                                          _shops.map((s) => s.name).toList(),
                                      couponNames:
                                          _coupons.map((c) => c.name).toList(),
                                      english: en,
                                    ),
                                    'local': true,
                                    'contextLabel':
                                        context.tr('我的收藏清單', 'My Favorites'),
                                  },
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: CgColors.primary,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                        Icons.chat_bubble_outline_rounded,
                                        size: 11.5,
                                        color: Colors.white),
                                    const SizedBox(width: 4),
                                    Text(
                                      context.tr('問 Q仔揀店', 'Ask Q仔'),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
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
                if (_loading && _coupons.isEmpty && _shops.isEmpty)
                  const SkeletonBox(height: 84),
                if (showCoupons) ...[
                  Row(
                    children: [
                      const Icon(Icons.confirmation_number_outlined,
                          size: 18, color: CgColors.primary),
                      const SizedBox(width: 6),
                      Text(context.tr('收藏優惠券', 'Saved coupons'),
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (!_loading && !_hasError && _coupons.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        widget.guest
                            ? context.tr('登入後可查看收藏的優惠券。',
                                'Sign in to view saved coupons.')
                            : context.tr('暫時沒有收藏的優惠券。', 'No saved coupons yet.'),
                        style: const TextStyle(color: CgColors.textSecondary),
                      ),
                    )
                  else if (!_loading &&
                      !_hasError &&
                      _availableNowOnly &&
                      displayedCoupons.isEmpty &&
                      _coupons.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              context.tr('現時未有即時可用嘅收藏券',
                                  'No saved coupons available right now.'),
                              style: const TextStyle(
                                  color: CgColors.textSecondary, fontSize: 13),
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                setState(() => _availableNowOnly = false),
                            child: Text(context.tr('顯示全部', 'Show all')),
                          ),
                        ],
                      ),
                    ),
                  for (final c in displayedCoupons)
                    CouponCard(
                      coupon: c,
                      compact: true,
                      onTap: () async {
                        await widget.onOpenCoupon(c);
                        if (mounted) await _load();
                      },
                    ),
                  const SizedBox(height: 16),
                ],
                if (showShops) ...[
                  Row(
                    children: [
                      const Icon(Icons.storefront_outlined,
                          size: 18, color: CgColors.primary),
                      const SizedBox(width: 6),
                      Text(context.tr('收藏商店', 'Saved stores'),
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (!_loading && !_hasError && _shops.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        widget.guest
                            ? context.tr('登入後可查看收藏的商店。',
                                'Sign in to view saved shops.')
                            : context.tr('暫時沒有收藏的商店。', 'No saved stores yet.'),
                        style: const TextStyle(color: CgColors.textSecondary),
                      ),
                    ),
                  for (final s in _shops)
                    RepaintBoundary(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: CgHoverSurface(
                          borderRadius: BorderRadius.circular(14),
                          child: Card(
                            margin: EdgeInsets.zero,
                            elevation: 0,
                            clipBehavior: Clip.antiAlias,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: const BorderSide(color: CgColors.cardBorder),
                            ),
                      child: InkWell(
                        onTap: () async {
                          await widget.onOpenShop(s);
                          if (mounted) await _load();
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: SizedBox(
                                  width: 64,
                                  height: 64,
                                  child: s.image.isNotEmpty
                                      ? CatalogPhoto(url: s.image)
                                      : const ColoredBox(
                                          color: Color(0xFFFFF3F1),
                                          child: Icon(Icons.storefront_rounded,
                                              color: CgColors.primary),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            s.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        if (s.rating != null && s.reviewCount > 0)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFF8E1),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(Icons.star_rounded,
                                                    size: 13,
                                                    color: CgColors.amber),
                                                const SizedBox(width: 2),
                                                Text(
                                                  s.rating!.toStringAsFixed(1),
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                    if (s.areaName.isNotEmpty ||
                                        s.categoryName.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        [
                                          if (s.areaName.isNotEmpty) s.areaName,
                                          if (s.categoryName.isNotEmpty)
                                            s.categoryName,
                                        ].join(' · '),
                                        style: const TextStyle(
                                            color: CgColors.primary,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600),
                                      ),
                                    ],
                                    if (s.address.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        s.address,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: CgColors.textSecondary,
                                            fontSize: 12),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.chevron_right,
                                  color: CgColors.textSecondary),
                            ],
                          ),
                        ),
                      ),
                    ),
                        ),
                      ),
                    ),
                ],
                if (!widget.guest &&
                    !_loading &&
                    !_hasError &&
                    _coupons.isEmpty &&
                    _shops.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          Navigator.of(context).pushNamed('/packages'),
                      icon: const Icon(Icons.local_offer_outlined, size: 17),
                      label: Text(context.tr('去逛熱門優惠', 'Browse hot deals')),
                    ),
                  ),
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

enum _NavIconKind { home, heart, discover, ticket, wallet }

/// Self-contained crisp vector bottom-nav icons painted directly onto Canvas so
/// they never depend on external bitmap assets or browser-cached icon fonts.
class _NavVectorIcon extends StatelessWidget {
  const _NavVectorIcon({
    required this.kind,
    required this.color,
    required this.active,
    this.size = 24,
  });

  final _NavIconKind kind;
  final Color color;
  final bool active;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _NavVectorPainter(kind: kind, color: color, active: active),
      ),
    );
  }
}

class _NavVectorPainter extends CustomPainter {
  const _NavVectorPainter({
    required this.kind,
    required this.color,
    required this.active,
  });

  final _NavIconKind kind;
  final Color color;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.save();
    canvas.scale(s, s);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    switch (kind) {
      case _NavIconKind.home:
        final p = Path()
          ..moveTo(3.5, 10.8)
          ..lineTo(12, 3.8)
          ..lineTo(20.5, 10.8)
          ..lineTo(20.5, 19.2)
          ..quadraticBezierTo(20.5, 20.5, 19.2, 20.5)
          ..lineTo(14.8, 20.5)
          ..lineTo(14.8, 14.5)
          ..lineTo(9.2, 14.5)
          ..lineTo(9.2, 20.5)
          ..lineTo(4.8, 20.5)
          ..quadraticBezierTo(3.5, 20.5, 3.5, 19.2)
          ..close();
        if (active) {
          canvas.drawPath(p, fill);
        } else {
          canvas.drawPath(p, stroke);
        }
      case _NavIconKind.heart:
        final p = Path()
          ..moveTo(12, 20.2)
          ..cubicTo(6.2, 16.2, 3.2, 12.6, 3.2, 8.8)
          ..cubicTo(3.2, 5.9, 5.4, 3.8, 8.1, 3.8)
          ..cubicTo(9.8, 3.8, 11.2, 4.7, 12, 6.0)
          ..cubicTo(12.8, 4.7, 14.2, 3.8, 15.9, 3.8)
          ..cubicTo(18.6, 3.8, 20.8, 5.9, 20.8, 8.8)
          ..cubicTo(20.8, 12.6, 17.8, 16.2, 12, 20.2)
          ..close();
        if (active) {
          canvas.drawPath(p, fill);
        } else {
          canvas.drawPath(p, stroke);
        }
      case _NavIconKind.discover:
        canvas.drawCircle(const Offset(12, 12), 8.6, stroke..strokeWidth = 1.8);
        final needle = Path()
          ..moveTo(15.6, 8.4)
          ..lineTo(13.4, 13.4)
          ..lineTo(8.4, 15.6)
          ..lineTo(10.6, 10.6)
          ..close();
        canvas.drawPath(needle, fill);
      case _NavIconKind.ticket:
        final p = Path()
          ..moveTo(4.2, 6.2)
          ..lineTo(19.8, 6.2)
          ..quadraticBezierTo(21, 6.2, 21, 7.4)
          ..lineTo(21, 9.8)
          ..arcToPoint(const Offset(21, 14.2),
              radius: const Radius.circular(2.2), clockwise: false)
          ..lineTo(21, 16.6)
          ..quadraticBezierTo(21, 17.8, 19.8, 17.8)
          ..lineTo(4.2, 17.8)
          ..quadraticBezierTo(3, 17.8, 3, 16.6)
          ..lineTo(3, 14.2)
          ..arcToPoint(const Offset(3, 9.8),
              radius: const Radius.circular(2.2), clockwise: false)
          ..lineTo(3, 7.4)
          ..quadraticBezierTo(3, 6.2, 4.2, 6.2)
          ..close();
        if (active) {
          canvas.drawPath(p, fill);
          final cut = Paint()
            ..color = Colors.white
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(const Offset(12, 8.4), const Offset(12, 10.2), cut);
          canvas.drawLine(const Offset(12, 13.8), const Offset(12, 15.6), cut);
        } else {
          canvas.drawPath(p, stroke);
          canvas.drawLine(
              const Offset(12, 8.5), const Offset(12, 10.3), stroke);
          canvas.drawLine(
              const Offset(12, 13.7), const Offset(12, 15.5), stroke);
        }
      case _NavIconKind.wallet:
        final body = RRect.fromRectAndRadius(
            const Rect.fromLTWH(3.2, 5.6, 17.6, 13.2), const Radius.circular(3));
        if (active) {
          canvas.drawRRect(body, fill);
          final clasp = Paint()..color = Colors.white;
          canvas.drawRRect(
              RRect.fromRectAndRadius(
                  const Rect.fromLTWH(13.8, 10.0, 7.0, 4.4),
                  const Radius.circular(1.8)),
              clasp);
          canvas.drawCircle(const Offset(16.2, 12.2), 1.1, fill);
        } else {
          canvas.drawRRect(body, stroke);
          canvas.drawRRect(
              RRect.fromRectAndRadius(
                  const Rect.fromLTWH(14.0, 10.0, 6.8, 4.4),
                  const Radius.circular(1.6)),
              stroke);
          canvas.drawCircle(const Offset(16.4, 12.2), 1.0, fill);
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NavVectorPainter old) =>
      old.kind != kind || old.color != color || old.active != active;
}
