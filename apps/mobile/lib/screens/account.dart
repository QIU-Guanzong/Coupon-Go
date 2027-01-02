import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api_client.dart';
import '../app_config.dart';
import '../feature_flags.dart';
import '../language.dart';
export 'qbot.dart' show QBotScreen;
export 'guest_auth.dart' show AuthScreen;
import '../models.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import '../widgets/wallet_updates.dart';
import 'cashback.dart';
import 'coupon_gift.dart';
import 'customer.dart' show CouponDetailScreen, ShopDetailScreen, couponBranchScopeText;
import 'reviews_admin.dart';
import 'merchant_staff.dart';

/// Q Wallet combines points, orders and the existing coupon actions.
class WalletExpiryAlertSpec {
  const WalletExpiryAlertSpec({
    required this.totalSoonCount,
    required this.urgent3dCount,
    required this.giftableExpiringCount,
    required this.isUrgent72h,
    required this.headline,
    required this.subline,
  });

  final int totalSoonCount;
  final int urgent3dCount;
  final int giftableExpiringCount;
  final bool isUrgent72h;
  final String headline;
  final String subline;
}

WalletExpiryAlertSpec? buildWalletExpiryAlertSpec({
  required List<WalletItem> items,
  required DateTime now,
  required bool english,
}) {
  final soon = <(WalletItem item, int daysLeft)>[];
  for (final item in items) {
    if (!item.canPresent) continue;
    final days = hongKongDaysLeft(item.validTo, now);
    if (days != null && days >= 0 && days <= 14) {
      soon.add((item, days));
    }
  }
  if (soon.isEmpty) return null;
  soon.sort((a, b) => a.$2 != b.$2
      ? a.$2.compareTo(b.$2)
      : a.$1.id.compareTo(b.$1.id));
  final urgent3dCount = soon.where((e) => e.$2 <= 3).length;
  final giftableExpiringCount = soon
      .where((e) => e.$1.status == 1 && e.$1.giftEligible)
      .length;
  final lead = soon.first;
  final isUrgent72h = urgent3dCount > 0;
  final headline = isUrgent72h
      ? (english
          ? '$urgent3dCount pass(es) expire within 72h'
          : '緊急到期提醒 · $urgent3dCount 張券 72 小時內到期')
      : (english
          ? '${soon.length} pass(es) expire within 14 days'
          : '到期優先提醒 · ${soon.length} 張券 14 日內到期');
  final whenText = lead.$2 == 0
      ? (english ? 'Expires today' : '今天到期')
      : (english ? 'Soonest in ${lead.$2} d' : '最快剩 ${lead.$2} 日');
  final subline = '${lead.$1.couponName} · $whenText';
  return WalletExpiryAlertSpec(
    totalSoonCount: soon.length,
    urgent3dCount: urgent3dCount,
    giftableExpiringCount: giftableExpiringCount,
    isUrgent72h: isUrgent72h,
    headline: headline,
    subline: subline,
  );
}

class WalletScreen extends StatefulWidget {
  const WalletScreen({
    super.key,
    required this.api,
    this.active = true,
    this.guest = false,
    required this.onShowQr,
    this.onOpenFavorites,
    this.onInviteFriends,
    this.onRequireSignIn,
    this.showProfile = false,
    this.showPoints = true,
    this.showForUse = false,
    this.initialStatus = 1,
    this.initialPendingReviews = false,
    this.focusCouponId,
    this.focusWalletItemId,
    this.focusOrderId,
    this.onOpenCorporate,
    this.onOpenMyReviews,
    this.onOpenBrowsingHistory,
    this.onOpenSupport,
    this.onOpenRefunds,
  });

  final ApiClient api;
  final bool active;
  final bool guest;
  final Future<void> Function(WalletItem) onShowQr;
  final VoidCallback? onOpenFavorites, onInviteFriends, onRequireSignIn;
  final VoidCallback? onOpenCorporate,
      onOpenMyReviews,
      onOpenBrowsingHistory,
      onOpenSupport,
      onOpenRefunds;
  final bool showProfile, showPoints, showForUse, initialPendingReviews;
  final int initialStatus;
  final int? focusCouponId, focusWalletItemId, focusOrderId;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> with WalletUpdates<WalletScreen> {
  int? _balance, _expiring, _expiryDays, _orderCount, _refundCount, _availableCount, _usedCount;
  int? _expiringCoupons;
  String? _name;
  List<Map<String, dynamic>>? _transactions;
  double? _cashbackWithdrawable, _cashbackPending;
  List<WalletItem> _items = [], _used = [];
  bool _loading = false, _moreBusy = false, _pendingReviews = false, _usedComplete = false;
  int _request = 0, _overviewRequest = 0, _page = 1, _pages = 1, _status = 1;
  String _useFilter = 'all';
  String _useQuery = '';
  final _useSearchCtrl = TextEditingController();
  bool _error = false;
  late int _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.sessionRevision;
    _status = widget.initialStatus;
    _pendingReviews = widget.initialPendingReviews;
    widget.api.addListener(_sessionChanged);
    if (widget.active) _refresh();
  }

  void _sessionChanged() {
    if (_session == widget.api.sessionRevision) return;
    _session = widget.api.sessionRevision;
    _reset();
    if (widget.active && !widget.guest) unawaited(_refresh());
  }

  void _reset() {
    _request++;
    _overviewRequest++;
    setState(() {
      _balance = _expiring =
          _expiryDays = _orderCount = _refundCount = _availableCount = _usedCount = null;
      _expiringCoupons = null;
      _name = null;
      _transactions = null;
      _cashbackPending = _cashbackWithdrawable = null;
      _items = [];
      _used = [];
      _page = _pages = 1;
      _status = widget.initialStatus;
      _useFilter = 'all';
      _useQuery = '';
      _useSearchCtrl.clear();
      _pendingReviews = widget.initialPendingReviews;
      _loading = _moreBusy = _usedComplete = _error = false;
    });
  }

  @override
  void didUpdateWidget(WalletScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = !identical(widget.api, oldWidget.api);
    if (changed) {
      oldWidget.api.removeListener(_sessionChanged);
      _session = widget.api.sessionRevision;
      widget.api.addListener(_sessionChanged);
    }
    if (changed || widget.guest != oldWidget.guest) _reset();
    if (widget.active && !widget.guest && (changed || !oldWidget.active || oldWidget.guest)) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _useSearchCtrl.dispose();
    widget.api.removeListener(_sessionChanged);
    super.dispose();
  }

  @override
  bool get walletPageActive => widget.active && !widget.guest;

  @override
  Future<void> syncWallet() async {
    if (_loading || _moreBusy) return;
    await refreshOnReceiptChange(widget.api, () async {
      await _refresh(quiet: true);
      return mounted && !_error;
    });
  }

  bool get _focused => widget.focusCouponId != null ||
      widget.focusWalletItemId != null || widget.focusOrderId != null;

  Future<void> _refresh({bool quiet = false}) async {
    if (widget.guest) return;
    if (_focused || widget.showForUse) {
      await _load(quiet: quiet);
    } else {
      await Future.wait([_load(quiet: quiet), _loadOverview()]);
    }
  }

  Future<void> _loadOverview() async {
    final token = ++_overviewRequest, session = _session, api = widget.api;
    bool current() => _current(api, session) && token == _overviewRequest;
    Future<void> load<T>(
      Future<T> Function() get,
      void Function(T) apply,
    ) async {
      try {
        final value = await get();
        if (current()) setState(() => apply(value));
      } catch (_) {
        // A failed read must never turn a balance or count into zero.
      }
    }

    await Future.wait([
      load(api.points, (data) {
        _balance = data['balance'] as int?;
        _expiring = data['expiring_soon'] as int?;
        _expiryDays = data['expiring_soon_days'] as int?;
        final rows = data['transactions'];
        _transactions = rows is List ? rows.whereType<Map<String, dynamic>>().toList() : null;
      }),
      if (widget.showProfile)
        load(api.orders, (rows) {
          final orders = rows
              .whereType<Map<String, dynamic>>()
              .map(PackageOrder.fromJson)
              .where((e) => e.id > 0)
              .toList();
          _orderCount = orders.length;
          _refundCount = orders.where((order) => order.hasRefundActivity).length;
        }),
      if (widget.showProfile)
        load(() => api.get('/me'), (data) {
          if (data['consent_required'] == true) return;
          _name = (data['name'] as String? ?? data['registered_name'] as String?)?.trim();
        }),
      if (_status != 1)
        load(() => api.wallet(status: 1), (data) {
          _availableCount = data['total'] as int?;
        }),
      load(() => _loadUsed(api, current), (result) {
        if (result == null) return;
        _used = result.$1;
        _usedCount = result.$2;
        _usedComplete = true;
      }),
      if (cashbackEnabled)
        load(api.cashback, (data) {
          final pending = (data['pending_balance'] as num?)?.toDouble();
          _cashbackPending = pending == null
              ? null
              : pending + ((data['tracked_balance'] as num?)?.toDouble() ?? 0);
          _cashbackWithdrawable = (data['withdrawable_balance'] as num?)?.toDouble();
        }),
    ]);
  }

  Future<(List<WalletItem>, int)?> _loadUsed(
    ApiClient api,
    bool Function() current,
  ) async {
    final first = await api.wallet(status: 2);
    if (!current()) return null;
    final used = _walletRows(first, 2);
    final pages = first['total_pages'] as int? ?? 1;
    for (var page = 2; page <= pages; page++) {
      final data = await api.wallet(status: 2, page: page);
      if (!current()) return null;
      used.addAll(_walletRows(data, 2));
    }
    final seen = <int>{};
    final unique = used.where((item) => seen.add(item.id)).toList();
    // The reader cannot safely publish a partial pending-review count.
    final total = first['total'] as int? ?? unique.length;
    if (unique.length != total) return null;
    return (unique, total);
  }

  bool _current(ApiClient api, int session) =>
      mounted &&
      !widget.guest &&
      identical(widget.api, api) &&
      api.sessionRevision == session &&
      _session == session;

  List<WalletItem> _walletRows(Map<String, dynamic> data, int status) => (data['items'] as List)
      .whereType<Map<String, dynamic>>()
      .map(WalletItem.fromJson)
      .where((item) => item.id > 0 && item.status == status)
      .toList();

  Future<void> _load({bool quiet = false}) async {
    final request = ++_request, api = widget.api, session = _session, status = _status;
    if (widget.guest || status == 2) return;
    bool current() => _current(api, session) && request == _request && _status == status;
    setState(() {
      if (!quiet) _loading = true;
      _error = _moreBusy = false;
    });
    try {
      final wallet = await api.wallet(status: status);
      if (!current()) return;
      final pages = wallet['total_pages'] as int? ?? 1;
      final focus = widget.focusCouponId;
      final last = _focused ? pages : (quiet ? _page : 1).clamp(1, pages);
      List<WalletItem> matching(Map<String, dynamic> data) {
        final items = _walletRows(data, status);
        if (widget.focusOrderId case final orderId?) {
          return items.where((item) => item.orderId == orderId).toList();
        }
        if (!_focused) return items;
        return items.where((item) =>
          !item.isPackage &&
          (focus == null || item.couponId == focus) &&
          (widget.focusWalletItemId == null || item.id == widget.focusWalletItemId)
        ).toList();
      }

      final items = matching(wallet);
      for (var page = 2; page <= last; page++) {
        if (_focused && widget.focusOrderId == null && items.isNotEmpty) break;
        final more = await api.wallet(status: status, page: page);
        if (!current()) return;
        items.addAll(matching(more));
      }
      setState(() {
        final seen = <int>{};
        _items = items.where((item) => seen.add(item.id)).toList();
        _page = last;
        _pages = pages;
        _loading = false;
        if (status == 1) {
          _expiringCoupons = wallet['expiring_count'] as int?;
          _availableCount = wallet['total'] as int? ?? (pages == 1 ? _items.length : null);
        }
      });
    } catch (_) {
      if (current()) {
        setState(() {
          _error = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _more() async {
    if (_moreBusy) return;
    final request = _request, api = widget.api, session = _session, status = _status;
    bool current() => _current(api, session) && request == _request && _status == status;
    setState(() => _moreBusy = true);
    try {
      final data = await api.wallet(status: status, page: _page + 1);
      if (!current()) return;
      final known = _items.map((item) => item.id).toSet();
      setState(() {
        _items.addAll(
          _walletRows(data, status).where((item) => known.add(item.id)),
        );
        _page++;
        _pages = data['total_pages'] as int? ?? _pages;
      });
    } catch (_) {
      if (mounted && current()) {
        showCgToast(
          context,
          context.tr(
            '未能載入下一頁，請重試。',
            'Could not load the next page. Try again.',
          ),
        );
      }
    } finally {
      if (current()) setState(() => _moreBusy = false);
    }
  }

  void _select(int status, {bool pending = false}) {
    if (widget.guest) {
      widget.onRequireSignIn?.call();
      return;
    }
    if (widget.showProfile) {
      unawaited(
        _openWallet(status: status, pending: pending, showPoints: false),
      );
      return;
    }
    if (_status == status && _pendingReviews == pending) return;
    ++_request;
    setState(() {
      if (_status != status) _items = [];
      _status = status;
      _pendingReviews = pending;
      _page = _pages = 1;
      _error = _loading = _moreBusy = false;
    });
    if (status != 2) {
      unawaited(_load());
    } else if (!_usedComplete) {
      unawaited(_loadOverview());
    }
  }

  Future<void> _open(String route) async {
    if (widget.guest && (route == '/orders' || route == '/notifications')) {
      widget.onRequireSignIn?.call();
      return;
    }
    await Navigator.of(context).pushNamed(route);
    if (mounted && !widget.guest) unawaited(_refresh());
  }

  Future<void> _pointsHistory() async {
    if (widget.guest) {
      widget.onRequireSignIn?.call();
      return;
    }
    final api = widget.api, session = _session, transactions = _transactions;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _WalletHistory(
          api: api,
          session: session,
          initialPoints: transactions,
          points: true,
        ),
      ),
    );
  }

  Future<void> _exchangePoints() async {
    if (widget.guest) {
      widget.onRequireSignIn?.call();
      return;
    }
    final api = widget.api, session = _session, balance = _balance;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _PointsExchange(
          api: api,
          session: session,
          initialBalance: balance,
          onExchanged: (balance) {
            if (!_current(api, session)) return;
            ++_overviewRequest;
            setState(() => _balance = balance);
            _select(1);
            unawaited(_refresh());
          },
        ),
      ),
    );
  }

  Future<void> _records() async {
    if (widget.guest) {
      widget.onRequireSignIn?.call();
      return;
    }
    final api = widget.api, session = _session;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _WalletHistory(api: api, session: session),
      ),
    );
  }

  String _couponStatus(BuildContext context, WalletItem item) {
    if (item.giftStatus == 'sent') return context.tr('已轉贈', 'Gifted');
    if (item.refundStatus == 'refunded') return context.tr('已退款', 'Refunded');
    if (item.refundStatus == 'requested') {
      return context.tr('退款處理中', 'Refund in progress');
    }
    if (item.presentationState == 'not_started') return context.tr('尚未開始', 'Not started');
    if (item.presentationState == 'needs_review') return context.tr('券資料待核對', 'Voucher details need review');
    if (item.status == 2) return context.tr('已使用', 'Used');
    final base = item.status == 1 ? context.tr('未使用', 'Unused') : context.tr('已失效', 'Expired');
    return item.refundStatus == 'rejected'
        ? '$base · ${context.tr('退款未成功', 'Refund unsuccessful')}'
        : base;
  }

  Future<void> _refund(WalletItem item) async {
    final api = widget.api, session = _session;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('申請退款', 'Request a refund')),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ctx.tr(
                '${item.couponName} · 訂單共 ${item.orderQuantity} 份。只有整筆訂單及其所有券都符合退款條件才可申請。',
                '${item.couponName} · ${item.orderQuantity} in this order. The entire order and all its vouchers must be eligible.',
              )),
              if (publicTrial)
                Text(ctx.tr('訂單未扣款。', 'This order was not charged.'))
              else if (item.orderPaidAmount case final amount?)
                Text(ctx.tr('整單實付 ${formatHkd(amount)}',
                    'Paid for the entire order: ${formatHkd(amount)}')),
            ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('取消', 'Cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(minimumSize: const Size(80, 44)),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('確認退款', 'Confirm refund')),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current(api, session)) return;
    try {
      await api.refundOrder(item.orderId!);
      if (!mounted || !_current(api, session)) return;
      showCgToast(context, context.tr('退款申請已提交', 'Refund request sent'));
      await _refresh();
    } on ApiException catch (error) {
      if (mounted && _current(api, session)) {
        final detail = error.message == '訂單已有券使用，無法退款'
            ? context.tr('訂單已有券使用，無法退款',
                'A voucher from this order has already been used. Refund unavailable.')
            : context.tr('未能提交退款，請查看訂單狀態。',
                'Could not request a refund. Check your order status.');
        showCgToast(context, detail);
      }
    }
  }

  Future<void> _gift(WalletItem item) async {
    final api = widget.api, session = _session;
    await showDialog<void>(
      context: context,
      builder: (_) => CouponGiftDialog(api: api, item: item, session: session),
    );
    if (_current(api, session)) await _refresh();
  }

  Widget _couponTile(BuildContext context, WalletItem item) {
    final canGift = couponGiftAvailable && item.status == 1 &&
        (item.giftEligible || item.giftStatus == 'pending');
    final validTo = widget.showForUse ? item.validTo?.toUtc().add(const Duration(hours: 8)) : null;
    final canShow = item.canPresent;
    final activeTicket = item.status == 1;
    final daysLeft = hongKongDaysLeft(item.validTo);
    final expiringSoon =
        activeTicket && daysLeft != null && daysLeft >= 0 && daysLeft <= 14;
    Future<void> openQr() async {
      final api = widget.api, session = _session;
      await widget.onShowQr(item);
      if (_current(api, session)) await _refresh();
    }

    final tile = ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      onTap: activeTicket && canShow ? openQr : null,
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: !activeTicket
              ? CgColors.pageBg
              : item.isPackage
                  ? const Color(0xFFFFF5E1)
                  : const Color(0xFFFFF1F1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: !activeTicket
                ? const Color(0xFFE5E5E5)
                : item.isPackage
                    ? const Color(0xFFF3D59B)
                    : const Color(0xFFF7D4D6),
          ),
        ),
        child: Icon(
          item.isPackage
              ? Icons.restaurant_menu_rounded
              : Icons.confirmation_number_rounded,
          size: 21,
          color: !activeTicket
              ? CgColors.textSecondary
              : item.isPackage
                  ? const Color(0xFFB77400)
                  : CgColors.primary,
        ),
      ),
      title: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(item.couponName,
              style:
                  const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          if (item.isPackage && activeTicket)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF5E1),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFF3D59B)),
              ),
              child: Text(
                context.tr('套餐', 'Package'),
                style: const TextStyle(
                  color: Color(0xFF9C5E00),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if (item.source == 'gift' && activeTicket)
            Container(
              key: ValueKey('wallet-received-badge-${item.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF0F3),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFF3B8C6)),
              ),
              child: Text(
                context.tr('好友贈送', 'Friend gift'),
                style: const TextStyle(
                  color: Color(0xFFA61E4D),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if (expiringSoon)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: const Color(0xFFFFEAE8),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                daysLeft == 0
                    ? context.tr('今日到期', 'Ends today')
                    : context.tr('剩 $daysLeft 日', '${daysLeft}d left'),
                style: const TextStyle(
                  color: CgColors.primary,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Text(
          '${item.shopName} · ${_couponStatus(context, item)}'
          '${item.giftStatus == 'pending' ? ' · ${context.tr('待好友領取', 'Gift pending')}' : ''}'
          '${item.orderNeedsReview ? ' · ${context.tr('券資料待核對', 'Voucher details need review')}' : item.isPackage ? ' · ${context.tr('套餐券', 'Package vouchers')} ×${item.quantity}' : ''}'
          '${validTo == null ? '' : '\n${context.tr('有效期至', 'Valid until')} ${validTo.toIso8601String().split('T').first}'}',
          style: const TextStyle(
              color: CgColors.textSecondary, fontSize: 12.5, height: 1.35),
        ),
      ),
      trailing: item.status == 1
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.canRefund)
                  IconButton(
                    tooltip: context.tr('申請退款', 'Request a refund'),
                    onPressed: () => _refund(item),
                    icon: const Icon(Icons.assignment_return_outlined,
                        color: CgColors.textSecondary),
                  ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CgColors.primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    minimumSize: const Size(66, 40),
                    maximumSize: const Size(98, 50),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: !canShow ? null : openQr,
                  child: Text(context.tr('出示', 'Show'),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            )
          : item.status == 2 && !item.reviewed
              ? TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF9A5B00),
                    backgroundColor: const Color(0xFFFFF6E3),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    shape: const StadiumBorder(
                      side: BorderSide(color: Color(0xFFF2D7A4)),
                    ),
                  ),
                  onPressed: () async {
                    final api = widget.api, session = _session;
                    final ok = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => ReviewFormScreen(api: api, item: item),
                      ),
                    );
                    if (ok == true && _current(api, session)) await _refresh();
                  },
                  child: Text(
                    context.tr('去評價', 'Review'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                )
              : null,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ClipPath(
        clipper: const CgTicketClipper(horizontalStubWidth: 100, notchRadius: 7),
        child: CustomPaint(
          foregroundPainter: const CgTicketBorderPainter(horizontalStubWidth: 100, notchRadius: 7),
          child: Material(color: CgColors.warmSurface, child: Column(children: [
            tile,
            Wrap(alignment: WrapAlignment.end, children: [
              if (activeTicket && !item.isPackage)
                TextButton(key: ValueKey('wallet-branches-${item.id}'),
                  onPressed: () => _branches(item),
                  child: Text(context.tr('適用分店', 'Valid branches'))),
              if (canGift)
                TextButton.icon(key: ValueKey('wallet-gift-${item.id}'),
                  icon: const Icon(Icons.card_giftcard_outlined, size: 17),
                  onPressed: () => _gift(item),
                  label: Text(item.giftStatus == 'pending'
                      ? context.tr('管理轉贈', 'Manage gift')
                      : context.tr('轉贈好友', 'Gift to a friend'))),
            ]),
          ])),
        ),
      ),
    );
  }

  Future<void> _branches(WalletItem item) async {
    final api = widget.api, session = _session;
    try {
      final detail = await api.couponDetails(item.couponId);
      if (!mounted || !_current(api, session)) return;
      final coupon = Coupon.fromJson(detail['coupon']);
      if (coupon.id != item.couponId) throw const FormatException();
      final names = coupon.branches.where((b) => b.name.isNotEmpty)
          .map((b) => [b.name, b.address].where((s) => s.isNotEmpty).join(' · '));
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('適用分店', 'Valid branches')),
        content: SingleChildScrollView(child: Text(names.isEmpty
            ? couponBranchScopeText(ctx, coupon) : names.join('\n'))),
      ));
    } catch (_) {
      if (mounted && _current(api, session)) showCgToast(context, context.tr('未能載入分店，請重試。', 'Could not load branches.'));
    }
  }

  Widget _countEntry(
    String id,
    IconData icon,
    String label,
    int? count,
    VoidCallback tap, {
    bool selected = false,
  }) {
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          key: ValueKey('wallet-order-$id'),
          onTap: tap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: selected
                        ? const Color(0xFFFFECEA)
                        : const Color(0xFFFAF6F5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected
                          ? const Color(0xFFF2BCB8)
                          : const Color(0xFFEFE6E4),
                    ),
                  ),
                  child: Icon(
                    icon,
                    size: 20,
                    color: selected ? CgColors.primary : CgColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color:
                            selected ? CgColors.primary : CgColors.textPrimary,
                      ),
                ),
                if (count != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    '$count',
                    key: ValueKey('wallet-order-count-$id'),
                    style: const TextStyle(
                      color: CgColors.primary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
        child: Row(
          children: [
            Container(
              width: 3.5,
              height: 15,
              decoration: BoxDecoration(
                color: CgColors.primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
          ],
        ),
      );

  Widget _tile(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback? onTap,
  ) =>
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 1),
        leading: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: const Color(0xFFFFF4F2),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 19, color: CgColors.primary),
        ),
        title: Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 14.5,
          ),
        ),
        trailing: const Icon(
          Icons.chevron_right_rounded,
          size: 19,
          color: CgColors.textSecondary,
        ),
        onTap: onTap,
      );

  Widget _pointsCard(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFD93440), Color(0xFFA51A24)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(26)),
        boxShadow: [
          BoxShadow(
            color: Color(0x1F8F1821),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        12 + MediaQuery.paddingOf(context).top,
        16,
        18,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                key: const ValueKey('wallet-points-history'),
                onTap: _pointsHistory,
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                        color: const Color(0x88F7D47A), width: 1.1),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.tr('Q Wallet 積分', 'Q Wallet points'),
                              style: const TextStyle(
                                color: Color(0xFFFFEAB5),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              context.tr(
                                "${_balance ?? '—'} 分",
                                "${_balance ?? '—'} points",
                              ),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 32,
                                fontWeight: FontWeight.w800,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            if (_expiring != null && _expiryDays != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                context.tr(
                                  '$_expiryDays 日內到期：$_expiring 分',
                                  '$_expiring points expire within $_expiryDays days',
                                ),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.28)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              context.tr('積分流水', 'Activity'),
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(width: 2),
                            const Icon(Icons.chevron_right_rounded,
                                size: 16, color: Colors.white),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!widget.guest) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    InkWell(
                      onTap: () =>
                          Navigator.of(context).pushNamed('/points-mall'),
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 7),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.monetization_on,
                                size: 15, color: Color(0xFFE5A910)),
                            const SizedBox(width: 5),
                            Text(
                              context.tr('Q Point 商城', 'Q Point Mall'),
                              style: const TextStyle(
                                color: CgColors.primary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () => Navigator.of(context).pushNamed('/stamps'),
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 7),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.pets,
                                size: 15, color: Color(0xFFFFE082)),
                            const SizedBox(width: 5),
                            Text(
                              context.tr('我的印花卡', 'Stamp Cards'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (!widget.guest && (_expiring ?? 0) > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: TextButton.icon(
                    key: const ValueKey('wallet-expiring-rewards'),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFFFEAB5),
                      minimumSize: const Size(44, 40),
                    ),
                    onPressed: _exchangePoints,
                    icon: const Icon(Icons.bolt_rounded,
                        size: 16, color: Color(0xFFFFD54F)),
                    label:
                        Text(context.tr('查看可兌換優惠', 'View redeemable offers')),
                  ),
                ),
              if (cashbackEnabled) ...[
                const SizedBox(height: 10),
                InkWell(
                  onTap: widget.guest
                      ? null
                      : () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => CashbackScreen(api: widget.api),
                            ),
                          );
                          if (mounted) await _refresh();
                        },
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.tr(
                                '回贈可提現',
                                'Cashback available to withdraw',
                              ),
                              style: const TextStyle(color: Colors.white),
                            ),
                            Text(
                              _cashbackWithdrawable == null
                                  ? '—'
                                  : formatHkd(_cashbackWithdrawable!),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              context.tr(
                                '${_cashbackPending == null ? '—' : formatHkd(_cashbackPending!)} 待確認或解鎖',
                                '${_cashbackPending == null ? '—' : formatHkd(_cashbackPending!)} awaiting confirmation or unlock',
                              ),
                              style: const TextStyle(color: Colors.white),
                            ),
                            if (!widget.guest)
                              Text(
                                  context.tr(
                                      '查看回贈明細', 'View cashback activity'),
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                      if (!widget.guest)
                        const Icon(Icons.chevron_right, color: Colors.white),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openWallet({
    int status = 1,
    bool pending = false,
    bool showPoints = true,
    bool forUse = false,
  }) async {
    if (widget.guest) {
      widget.onRequireSignIn?.call();
      return;
    }
    final api = widget.api, session = _session;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => _ProfileWalletRoute(
          api: api,
          session: session,
          title: showPoints ? 'Q Wallet' : context.tr('我的優惠券', 'My coupons'),
          child: WalletScreen(
            api: api,
            onShowQr: widget.onShowQr,
            initialStatus: status,
            initialPendingReviews: pending,
            showForUse: forUse,
            showPoints: showPoints,
          ),
        ),
      ),
    );
    if (_current(api, session)) await _refresh();
  }

  Widget _pointsRules() => ValueListenableBuilder<AppConfig>(
        valueListenable: widget.api.appConfig,
        builder: (context, config, _) {
          final rules = [
            if (config.pointsClaim case final points?) context.tr('領券 +$points', 'Claim +$points'),
            if (config.pointsRedeem case final points?)
              context.tr('核銷免費券 +$points', 'Use a free coupon +$points'),
            if (config.pointsReview case final points?)
              context.tr('評價 +$points', 'Review +$points'),
            if (config.pointsExpireMonths case final months?)
              context.tr('$months 個月到期', 'Expires after $months months'),
          ];
          return rules.isEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    rules.join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                );
        },
      );

  Widget _myPage(BuildContext context) {
    final name = _name != null && _name!.isNotEmpty ? _name : null;
    final label = name ??
        (widget.guest ? context.tr('未登入', 'Not signed in') : context.tr('我的帳戶', 'My account'));
    final unreviewedCount =
        _usedComplete ? _used.where((item) => !item.reviewed).length : 0;
    final wide = MediaQuery.sizeOf(context).width >= 620;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView(
          key: const ValueKey('my-page'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            12,
            (wide ? 12 : 12 + MediaQuery.paddingOf(context).top),
            12,
            24,
          ),
          children: [
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFB31B1B), Color(0xFFD63228)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: const Color(0xFFF7D47A), width: 1.8),
                    ),
                    child: CircleAvatar(
                      radius: 24,
                      backgroundColor: Colors.white,
                      foregroundColor: CgColors.primary,
                      child: name == null
                          ? const Icon(Icons.person_outline)
                          : Text(name.characters.first.toUpperCase(),
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 18)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            widget.guest
                                ? context.tr('訪客瀏覽中', 'Guest mode')
                                : context.tr('香港本地優惠會員', 'HK Local Member'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.guest && widget.onRequireSignIn != null)
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: CgColors.primary,
                        elevation: 0,
                        minimumSize: const Size(64, 38),
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                      ),
                      onPressed: widget.onRequireSignIn,
                      child: Text(context.tr('登入', 'Sign in'),
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                    )
                  else if (!widget.guest)
                    InkWell(
                      onTap: () => _openWallet(),
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 11, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.monetization_on,
                                size: 15, color: Color(0xFFE5A910)),
                            const SizedBox(width: 4),
                            Text(
                              '${_balance ?? '—'}',
                              style: const TextStyle(
                                color: CgColors.primary,
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const Icon(Icons.chevron_right,
                                size: 16, color: CgColors.textSecondary),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
        if (!widget.guest)
          Container(
            key: const ValueKey('my-savings-overview'),
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFFFFBF4), Color(0xFFF6FBF8)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: CgColors.warmBorder),
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _openWallet(),
                    child: Column(
                      children: [
                        Text(
                          '${_balance ?? '—'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF9A640A),
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Q Point',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: CgColors.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 28, child: VerticalDivider(width: 1)),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _openWallet(showPoints: false, forUse: true),
                    child: Column(
                      children: [
                        Text(
                          '${_availableCount ?? '—'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: CgColors.primary,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          context.tr('待用優惠券', 'Vouchers'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: CgColors.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 28, child: VerticalDivider(width: 1)),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: cashbackEnabled
                        ? () => Navigator.of(context)
                            .pushNamed('/cashback')
                        : () => _openWallet(status: 2, showPoints: false),
                    child: Column(
                      children: [
                        Text(
                          cashbackEnabled
                              ? (_cashbackWithdrawable == null
                                  ? '—'
                                  : formatHkd(_cashbackWithdrawable!))
                              : '${_usedCount ?? '—'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF116435),
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          cashbackEnabled
                              ? context.tr('可提現返現', 'Cashback')
                              : context.tr('已核銷', 'Redeemed'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: CgColors.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        Card(
          child: Column(
            children: [
              _section(context.tr('我的訂單', 'My orders')),
              Row(
                children: [
                  _countEntry(
                    'all',
                    Icons.receipt_long,
                    context.tr('全部', 'All'),
                    _orderCount,
                    () => _open('/orders'),
                  ),
                  _countEntry(
                    'unused',
                    Icons.confirmation_number_outlined,
                    context.tr('待使用', 'To use'),
                    _availableCount,
                    () => _select(1),
                  ),
                  _countEntry(
                    'used',
                    Icons.check_circle_outline,
                    context.tr('已使用', 'Used'),
                    _usedCount,
                    () => _select(2),
                  ),
                  _countEntry(
                    'review',
                    Icons.rate_review_outlined,
                    context.tr('待評價', 'To review'),
                    _usedComplete ? unreviewedCount : null,
                    () => _select(2, pending: true),
                  ),
                  if (widget.onOpenRefunds != null)
                    _countEntry(
                      'refund',
                      Icons.assignment_return_outlined,
                      context.tr('退款', 'Refunds'),
                      _refundCount,
                      () {
                        if (widget.guest) {
                          widget.onRequireSignIn?.call();
                          return;
                        }
                        widget.onOpenRefunds!();
                      },
                    ),
                ],
              ),
              if (!widget.guest && unreviewedCount > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: Material(
                    color: const Color(0xFFFFF8EB),
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _select(2, pending: true),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 9),
                        child: Row(
                          children: [
                            const Icon(Icons.star_rounded,
                                size: 18, color: Color(0xFFD9901A)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                context.tr(
                                  '你有 $unreviewedCount 張已核銷券待評價 · 寫評價賺 Q Point',
                                  '$unreviewedCount redeemed voucher(s) ready to review for Q Points',
                                ),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF7A4B00),
                                ),
                              ),
                            ),
                            const Icon(Icons.chevron_right,
                                size: 18, color: Color(0xFF7A4B00)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => _open('/orders'),
                      child: Text(context.tr('購買記錄', 'Purchases')),
                    ),
                  ),
                  Expanded(
                    child: TextButton(
                      onPressed: _records,
                      child: Text(context.tr('使用記錄', 'Usage history')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Card(
          elevation: 0,
          color: Colors.white,
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFEDE2DF)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _section(context.tr('我的資產', 'My assets')),
              Row(
                children: [
                  Expanded(
                    child: _assetTile(
                      context,
                      key: const ValueKey('my-q-wallet'),
                      icon: Icons.account_balance_wallet_outlined,
                      label: 'Q Wallet',
                      value: _balance != null
                          ? context.tr('$_balance 分', '$_balance points')
                          : null,
                      onTap: () => _openWallet(),
                    ),
                  ),
                  Expanded(
                    child: _assetTile(
                      context,
                      key: const ValueKey('my-coupons'),
                      icon: Icons.confirmation_number_outlined,
                      label: context.tr('我的優惠券', 'My coupons'),
                      value: _availableCount != null
                          ? context.tr(
                              '$_availableCount 張待使用',
                              '$_availableCount to use',
                            )
                          : null,
                      onTap: () => _openWallet(showPoints: false, forUse: true),
                    ),
                  ),
                ],
              ),
              const Divider(height: 1, indent: 14, endIndent: 14),
              Row(
                children: [
                  Expanded(
                    child: _assetTile(
                      context,
                      key: const ValueKey('my-points-mall'),
                      icon: Icons.storefront_rounded,
                      label: context.tr('Q Point 商城', 'Q Point Mall'),
                      value: context.tr('兌換精選禮品', 'Redeem rewards'),
                      onTap: () =>
                          Navigator.of(context).pushNamed('/points-mall'),
                    ),
                  ),
                  Expanded(
                    child: _assetTile(
                      context,
                      key: const ValueKey('my-stamp-cards'),
                      icon: Icons.pets_outlined,
                      label: context.tr('印花卡', 'Stamp cards'),
                      value: context.tr('集印花換優惠券', 'Collect & claim'),
                      onTap: () => Navigator.of(context).pushNamed('/stamps'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (widget.onOpenFavorites != null ||
            widget.onOpenMyReviews != null ||
            widget.onOpenBrowsingHistory != null)
          Card(
            elevation: 0,
            color: Colors.white,
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFFEDE2DF)),
            ),
            child: Column(
              children: [
                if (widget.onOpenFavorites != null)
                  _tile(
                    context,
                    Icons.favorite_border,
                    context.tr('收藏', 'Favorites'),
                    widget.onOpenFavorites,
                  ),
                if (widget.onOpenMyReviews != null)
                  _tile(
                    context,
                    Icons.rate_review_outlined,
                    context.tr('我的評價', 'My reviews'),
                    widget.onOpenMyReviews,
                  ),
                if (widget.onOpenBrowsingHistory != null)
                  _tile(
                    context,
                    Icons.history,
                    context.tr('瀏覽記錄', 'Browsing history'),
                    widget.onOpenBrowsingHistory,
                  ),
              ],
            ),
          ),
        Card(
          elevation: 0,
          color: Colors.white,
          margin: const EdgeInsets.only(bottom: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFEDE2DF)),
          ),
          child: Column(
            children: [
              _section(context.tr('常用服務', 'Quick links')),
              if (widget.onInviteFriends != null)
                _tile(
                  context,
                  Icons.person_add_outlined,
                  context.tr('邀請好友', 'Invite friends'),
                  widget.onInviteFriends,
                ),
              if (widget.onOpenSupport != null)
                _tile(
                  context,
                  Icons.support_agent,
                  context.tr('聯絡支援', 'Contact support'),
                  widget.onOpenSupport,
                ),
              _tile(
                context,
                Icons.help_outline,
                context.tr('新手指南與常見問題', 'Guide and FAQs'),
                () => _open('/guide'),
              ),
              _tile(
                context,
                Icons.notifications_none,
                context.tr('通知', 'Notifications'),
                () => _open('/notifications'),
              ),
              _tile(
                context,
                Icons.settings_outlined,
                context.tr('設定', 'Settings'),
                () => _open('/settings'),
              ),
            ],
          ),
        ),
        if (widget.onOpenCorporate != null)
          Card(
            elevation: 0,
            color: Colors.white,
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFFEDE2DF)),
            ),
            child: _tile(
              context,
              Icons.storefront_outlined,
              context.tr('企業服務', 'Business services'),
              widget.onOpenCorporate,
            ),
          ),
          ],
        ),
      ),
    );
  }

  Widget _assetTile(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String label,
    String? value,
    required VoidCallback onTap,
  }) =>
      InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFFF1F0), Color(0xFFFFF8EE)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF2D7D3)),
                ),
                child: Icon(icon, size: 20, color: CgColors.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (value != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: CgColors.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_focused || widget.showForUse) {
      final forUse = widget.showForUse;
      final wide = MediaQuery.sizeOf(context).width >= 620;
      final now = DateTime.now();
      bool isExpiringSoon(WalletItem item) {
        final days = hongKongDaysLeft(item.validTo, now);
        if (!item.canPresent || days == null) return false;
        return days >= 0 && days <= 14;
      }

      final pkgCount = _items.where((i) => i.isPackage).length;
      final couponCount = _items.where((i) => !i.isPackage).length;
      final giftableCount = couponGiftAvailable
          ? _items
              .where((i) =>
                  i.status == 1 && (i.giftEligible || i.giftStatus == 'pending'))
              .length
          : 0;
      final receivedCount = _items.where((i) => i.source == 'gift').length;
      final expiringCount = _expiringCoupons ?? _items.where(isExpiringSoon).length;
      final filterQuery = _useQuery.trim().toLowerCase();
      final filteredByTab = !forUse || _useFilter == 'all'
          ? _items
          : switch (_useFilter) {
              'package' => _items.where((i) => i.isPackage).toList(),
              'coupon' => _items.where((i) => !i.isPackage).toList(),
              'giftable' => _items
                  .where((i) =>
                      i.status == 1 &&
                      (i.giftEligible || i.giftStatus == 'pending'))
                  .toList(),
              'received' => _items.where((i) => i.source == 'gift').toList(),
              'expiring' => _items.where(isExpiringSoon).toList(),
              _ => _items,
            };
      final visibleItems = (!forUse || filterQuery.isEmpty)
          ? filteredByTab
          : filteredByTab
              .where((i) =>
                  i.couponName.toLowerCase().contains(filterQuery) ||
                  i.shopName.toLowerCase().contains(filterQuery))
              .toList();

      WalletItem? expressItem;
      int redeemableCount = 0;
      if (forUse &&
          !widget.guest &&
          !_loading &&
          !_error &&
          _useFilter == 'all' &&
          filterQuery.isEmpty) {
        final redeemable = _items
            .where((i) => i.canPresent)
            .toList();
        redeemableCount = redeemable.length;
        if (redeemable.isNotEmpty) {
          redeemable.sort((a, b) {
            final ad = a.validTo;
            final bd = b.validTo;
            if (ad == null && bd == null) return 0;
            if (ad == null) return 1;
            if (bd == null) return -1;
            return ad == bd ? a.id.compareTo(b.id) : ad.compareTo(bd);
          });
          expressItem = redeemable.first;
        }
      }

      Widget filterPill(String key, String label) {
        final active = _useFilter == key;
        return Padding(
          key: switch (key) {
            'expiring' => const ValueKey('wallet-expiry-filter'),
            'giftable' => const ValueKey('wallet-giftable-filter'),
            'received' => const ValueKey('wallet-received-filter'),
            _ => null,
          },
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
              onTap: () => setState(() => _useFilter = key),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: active ? Colors.white : CgColors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        );
      }

      Widget headerAction(IconData icon, String label, VoidCallback onTap, {Key? actionKey}) {
        return InkWell(
          key: actionKey,
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: Colors.white),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return RefreshIndicator(
        onRefresh: _refresh,
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (forUse && widget.active && notification.depth == 0 &&
                notification is ScrollUpdateNotification &&
                notification.metrics.extentAfter < 200 &&
                !_loading && !_error && !_moreBusy && _page < _pages) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && widget.active && !_loading && !_error &&
                    !_moreBusy && _page < _pages) {
                  unawaited(_more());
                }
              });
            }
            return false;
          },
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                    forUse ? 12 : 16, forUse ? 10 : 16, forUse ? 12 : 16, 24),
                children: [
                  if (forUse) ...[
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFB31B1B), Color(0xFFD63228)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(wide ? 20 : 18),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.white.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(
                                        Icons.confirmation_number_rounded,
                                        color: Colors.white,
                                        size: 19),
                                  ),
                                  const SizedBox(width: 10),
                                  Flexible(
                                    child: Text(
                                      context.tr('待使用優惠券', 'Coupons to use'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  if (!widget.guest && !_loading) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF6E3B4),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '${_items.length}',
                                        style: const TextStyle(
                                          color: Color(0xFF5A2E00),
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          fontFeatures: [
                                            FontFeature.tabularFigures()
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              if (!widget.guest)
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    headerAction(
                                      Icons.smart_toy_outlined,
                                      expiringCount > 0
                                          ? context.tr('問 Q仔到期攻略 ($expiringCount)', 'Expiry Plan ($expiringCount)')
                                          : context.tr('問 Q仔卡包管家', 'Q仔 Wallet Concierge'),
                                      () => Navigator.of(context).pushNamed(
                                        '/qbot',
                                        arguments: {
                                          'prompt': expiringCount > 0
                                              ? context.tr('我有咩券快到期？', 'Which of my coupons are expiring soon?')
                                              : context.tr('我個錢包有咩未用嘅券？', 'What unused coupons are in my wallet?'),
                                          'local': true,
                                          'contextLabel': 'Q Wallet',
                                        },
                                      ),
                                      actionKey: const ValueKey('wallet-ask-qbot-btn'),
                                    ),
                                    headerAction(
                                      Icons.receipt_long_outlined,
                                      context.tr('我的訂單', 'Orders'),
                                      () => _open('/orders'),
                                    ),
                                    headerAction(
                                      Icons.history_rounded,
                                      context.tr('使用記錄', 'History'),
                                      _records,
                                    ),
                                  ],
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            context.tr(
                              '到店向店員出示 QR 碼或六位驗證碼即可極速核銷',
                              'Show QR or 6-digit code at counter to redeem',
                            ),
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.9),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (expressItem != null)
                      Builder(builder: (context) {
                        final urgentItem = expressItem!;
                        final daysLeft =
                            hongKongDaysLeft(urgentItem.validTo, now);
                        final expiryHint = daysLeft == null
                            ? context.tr('到店即可掃碼核銷', 'Ready to scan at counter')
                            : daysLeft <= 0
                                ? context.tr('今天到期，記得使用', 'Expires today')
                                : context.tr('剩 $daysLeft 日到期',
                                    'Expires in $daysLeft days');
                        return Padding(
                          key: const ValueKey('wallet-express-qr'),
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (redeemableCount >= 3)
                                Container(
                                  height: 7,
                                  margin: const EdgeInsets.symmetric(
                                      horizontal: 22),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF0D7B4),
                                    borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(10)),
                                    border: Border.all(
                                        color: const Color(0xFFE2C38E),
                                        width: 0.7),
                                  ),
                                ),
                              if (redeemableCount >= 2)
                                Container(
                                  height: 8,
                                  margin: const EdgeInsets.symmetric(
                                      horizontal: 11),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFE7C8),
                                    borderRadius: const BorderRadius.vertical(
                                        top: Radius.circular(12)),
                                    border: Border.all(
                                        color: const Color(0xFFE8CA96),
                                        width: 0.8),
                                  ),
                                ),
                              ClipPath(
                                clipper: const CgTicketClipper(
                                  borderRadius: 18,
                                  notchRadius: 8,
                                  horizontalStubWidth: 106,
                                ),
                                child: CustomPaint(
                                  foregroundPainter:
                                      const CgTicketBorderPainter(
                                    borderRadius: 18,
                                    notchRadius: 8,
                                    horizontalStubWidth: 106,
                                    borderColor: Color(0xFFE6C88C),
                                    perforationColor: Color(0xFFE2BF7D),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.all(13),
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          Color(0xFFFFFCF5),
                                          Color(0xFFFFF2DF)
                                        ],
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
                                            color: const Color(0xFFFFE5B4),
                                            borderRadius:
                                                BorderRadius.circular(11),
                                          ),
                                          child: const Icon(
                                              Icons.qr_code_2_rounded,
                                              color: Color(0xFF7D4900),
                                              size: 22),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                context.tr(
                                                    redeemableCount >= 2
                                                        ? '活體票夾 · 最急待用 ($redeemableCount)'
                                                        : '最急待用 · 一鍵亮碼',
                                                    'Express QR · Use next'),
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  color: Color(0xFF9A640A),
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                urgentItem.couponName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: CgColors.textPrimary,
                                                ),
                                              ),
                                              Text(
                                                '${urgentItem.shopName} · $expiryHint',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: CgColors.textSecondary,
                                                ),
                                              ),
                                              if (urgentItem.giftStatus == 'pending')
                                                Text(context.tr('待好友領取，仍可出示', 'Gift pending · You can still use this coupon')),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        FilledButton(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: CgColors.primary,
                                            minimumSize: const Size(84, 38),
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 12, vertical: 8),
                                          ),
                                          onPressed: () async {
                                            final api = widget.api,
                                                session = _session;
                                            await widget.onShowQr(urgentItem);
                                            if (_current(api, session)) {
                                              await _refresh();
                                            }
                                          },
                                          child: Text(
                                            context.tr('立即出示', 'Show QR'),
                                            style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    if (!widget.guest && !_loading && !_error && (_availableCount ?? _items.length) >= 4)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TextField(
                          key: const ValueKey('wallet-use-search'),
                          controller: _useSearchCtrl,
                          onChanged: (v) => setState(() => _useQuery = v),
                          decoration: InputDecoration(
                            hintText: context.tr('搜尋商戶或優惠券名稱…',
                                'Search shop or coupon…'),
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 19),
                            suffixIcon: _useQuery.isNotEmpty
                                ? IconButton(
                                    tooltip: context.tr('清除搜尋', 'Clear search'),
                                    onPressed: () {
                                      _useSearchCtrl.clear();
                                      setState(() => _useQuery = '');
                                    },
                                    icon: const Icon(Icons.close_rounded,
                                        size: 18),
                                  )
                                : null,
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide:
                                  const BorderSide(color: CgColors.warmBorder),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide:
                                  const BorderSide(color: CgColors.warmBorder),
                            ),
                          ),
                        ),
                      ),
                    if (!widget.guest && !_loading && !_error && _items.isNotEmpty)
                      Builder(builder: (context) {
                        final expiryAlert = buildWalletExpiryAlertSpec(
                          items: _items,
                          now: now,
                          english: context.tr('zh', 'en') == 'en',
                        );
                        if (expiryAlert == null) {
                          return const SizedBox.shrink();
                        }
                        final bg = expiryAlert.isUrgent72h
                            ? const Color(0xFFFFF3F1)
                            : const Color(0xFFFFFAF0);
                        final border = expiryAlert.isUrgent72h
                            ? const Color(0xFFF2C2BA)
                            : const Color(0xFFE7D3AD);
                        final fg = expiryAlert.isUrgent72h
                            ? CgColors.primary
                            : const Color(0xFF7D4900);
                        return Container(
                          key: const ValueKey('wallet-expiry-priority-strip'),
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: border),
                          ),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    expiryAlert.headline,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: fg,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    expiryAlert.subline,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: CgColors.textSecondary,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  InkWell(
                                    key: const ValueKey(
                                        'wallet-expiry-strip-filter'),
                                    borderRadius: BorderRadius.circular(999),
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() => _useFilter =
                                          _useFilter == 'expiring'
                                              ? 'all'
                                              : 'expiring');
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: _useFilter == 'expiring'
                                            ? fg
                                            : Colors.white,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(color: border),
                                      ),
                                      child: Text(
                                        _useFilter == 'expiring'
                                            ? context.tr('顯示全部 ✓', 'All ✓')
                                            : context.tr('只看快到期', 'Expiring'),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                          color: _useFilter == 'expiring'
                                              ? Colors.white
                                              : fg,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (couponGiftAvailable &&
                                      expiryAlert.giftableExpiringCount > 0 &&
                                      _useFilter != 'giftable')
                                    InkWell(
                                      key: const ValueKey(
                                          'wallet-expiry-strip-giftable'),
                                      borderRadius: BorderRadius.circular(999),
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        setState(() => _useFilter = 'giftable');
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          border: Border.all(color: border),
                                        ),
                                        child: Text(
                                          context.tr('轉贈免浪費', 'Gift friend'),
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                            color: fg,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }),
                    if (!widget.guest && !_loading && !_error && _items.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              filterPill(
                                  'all',
                                  context.tr('全部 (${_items.length})',
                                      'All (${_items.length})')),
                              if (pkgCount > 0)
                                filterPill(
                                    'package',
                                    context.tr('套餐券 ($pkgCount)',
                                        'Packages ($pkgCount)')),
                              if (couponCount > 0)
                                filterPill(
                                    'coupon',
                                    context.tr('優惠券 ($couponCount)',
                                        'Coupons ($couponCount)')),
                              if (giftableCount > 0)
                                filterPill(
                                    'giftable',
                                    context.tr('可轉贈 ($giftableCount)',
                                        'Giftable ($giftableCount)')),
                              if (receivedCount > 0)
                                filterPill(
                                    'received',
                                    context.tr('好友贈送 ($receivedCount)',
                                        'Friend gifts ($receivedCount)')),
                              if (expiringCount > 0)
                                filterPill(
                                    'expiring',
                                    context.tr('即將到期 ($expiringCount)',
                                        'Expiring ($expiringCount)')),
                            ],
                          ),
                        ),
                      ),
                  ],
                  if (widget.guest) ...[
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: CgColors.cardBorder),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            const Icon(Icons.lock_outline,
                                size: 36, color: CgColors.primary),
                            const SizedBox(height: 10),
                            Text(
                              context.tr(
                                  '登入後可出示你的優惠券。', 'Sign in to show your coupons.'),
                              textAlign: TextAlign.center,
                            ),
                            if (widget.onRequireSignIn != null) ...[
                              const SizedBox(height: 10),
                              ElevatedButton(
                                onPressed: widget.onRequireSignIn,
                                child: Text(context.tr('登入', 'Sign in')),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ] else if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        children: [
                          SkeletonBox(height: 112),
                          SizedBox(height: 10),
                          SkeletonBox(height: 112),
                        ],
                      ),
                    )
                  else if (_error) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            Text(context.tr(
                                '未能載入優惠券', 'Could not load coupons')),
                            const SizedBox(height: 8),
                            ElevatedButton(
                              onPressed: _refresh,
                              child: Text(context.tr('重試', 'Retry')),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ] else if (_items.isEmpty)
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: CgColors.cardBorder),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 28),
                        child: Column(
                          children: [
                            const Icon(Icons.confirmation_number_outlined,
                                size: 42, color: CgColors.textSecondary),
                            const SizedBox(height: 10),
                            Text(
                              forUse || widget.focusOrderId != null
                                  ? context.tr('暫時沒有可出示的優惠券。',
                                      'No coupons available to show.')
                                  : context.tr('錢包內沒有可出示的此款優惠券',
                                      'This coupon is not available to show'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  color: CgColors.textSecondary),
                            ),
                            if (forUse) ...[
                              const SizedBox(height: 14),
                              ElevatedButton.icon(
                                onPressed: () => Navigator.of(context)
                                    .pushNamed('/packages'),
                                icon: const Icon(Icons.restaurant_menu_rounded,
                                    size: 17),
                                label: Text(context.tr(
                                    '瀏覽堂食套餐', 'Browse dine-in packages')),
                              ),
                            ],
                          ],
                        ),
                      ),
                    )
                  else if (visibleItems.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            Text(context.tr(
                                '此分類暫無待使用優惠券', 'No vouchers in this filter')),
                            const SizedBox(height: 8),
                            TextButton(
                              onPressed: () {
                                _useSearchCtrl.clear();
                                setState(() {
                                  _useFilter = 'all';
                                  _useQuery = '';
                                });
                              },
                              child: Text(context.tr('查看全部', 'Show all')),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    for (final item in visibleItems) _couponTile(context, item),
                  if (forUse && !widget.guest && !_loading && !_error && _page < _pages)
                    TextButton(
                      onPressed: _moreBusy ? null : _more,
                      child: Text(context.tr('載入更多', 'Load more')),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (widget.showProfile) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: RefreshIndicator(onRefresh: _refresh, child: _myPage(context)),
        ),
      );
    }
    final used = _pendingReviews ? _used.where((item) => !item.reviewed).toList() : _used;
    final items = _status == 2 ? used : _items;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            children: [
              if (widget.showPoints) _pointsCard(context),
              if (widget.showPoints && publicTrial && !widget.guest)
                _tile(
                  context,
                  Icons.redeem_outlined,
                  context.tr('積分兌換', 'Redeem points'),
                  _exchangePoints,
                ),
              _section(context.tr('我的優惠券', 'My coupons')),
              Row(
                children: [
                  _countEntry(
                    'unused',
                    Icons.confirmation_number_outlined,
                    context.tr('待使用', 'To use'),
                    _availableCount,
                    () => _select(1),
                    selected: _status == 1,
                  ),
                  _countEntry(
                    'used',
                    Icons.check_circle_outline,
                    context.tr('已使用', 'Used'),
                    _usedCount,
                    () => _select(2),
                    selected: _status == 2 && !_pendingReviews,
                  ),
                  _countEntry(
                    'review',
                    Icons.rate_review_outlined,
                    context.tr('待評價', 'To review'),
                    _usedComplete ? _used.where((item) => !item.reviewed).length : null,
                    () => _select(2, pending: true),
                    selected: _status == 2 && _pendingReviews,
                  ),
                ],
              ),
              const Divider(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _pendingReviews
                            ? context.tr('待評價優惠券', 'Coupons to review')
                            : _status == 2
                                ? context.tr('已使用優惠券', 'Used coupons')
                                : _status == 3
                                    ? context.tr('已失效優惠券', 'Expired coupons')
                                    : context.tr('待使用優惠券', 'Coupons to use'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: () => _select(_status == 3 ? 1 : 3),
                      child: Text(
                        _status == 3 ? context.tr('待使用', 'To use') : context.tr('已失效', 'Expired'),
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.guest)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Text(
                        context.tr(
                          '登入後可查看你的訂單及優惠券。',
                          'Sign in to view your orders and coupons.',
                        ),
                      ),
                      if (widget.onRequireSignIn != null)
                        TextButton(
                          onPressed: widget.onRequireSignIn,
                          child: Text(context.tr('登入', 'Sign in')),
                        ),
                    ],
                  ),
                )
              else if (_loading)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SkeletonBox(height: 76),
                )
              else if (_error || (_status == 2 && !_usedComplete))
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Text(context.tr('未能載入優惠券。', 'Could not load coupons.')),
                      TextButton(
                        onPressed: _refresh,
                        child: Text(context.tr('重試', 'Retry')),
                      ),
                    ],
                  ),
                )
              else if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    context.tr('沒有符合條件的優惠券。', 'No coupons in this category.'),
                  ),
                )
              else
                for (final item in items) _couponTile(context, item),
              if (!widget.guest && !_loading && !_error && _status != 2 && _page < _pages)
                TextButton(
                  onPressed: _moreBusy ? null : _more,
                  child: Text(context.tr('載入更多', 'Load more')),
                ),
              const Divider(),
              if (widget.showPoints) ...[
                _tile(
                  context,
                  Icons.help_outline,
                  context.tr('積分規則與常見問題', 'Points rules and FAQs'),
                  () => _open('/guide'),
                ),
                _pointsRules(),
              ],
              const SizedBox(height: 14),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> openClaimedCouponWallet(
  BuildContext context,
  ApiClient api, {
  int? couponId,
  int? walletItemId,
}) async {
  if (!api.isLoggedIn || (couponId == null && walletItemId == null)) return;
  final session = api.sessionRevision;
  final navigator = Navigator.of(context);
  await navigator.push<void>(
    MaterialPageRoute(
      builder: (_) => _ProfileWalletRoute(
        api: api,
        session: session,
        title: 'Q Wallet',
        child: WalletScreen(
          api: api,
          showPoints: false,
          focusCouponId: couponId,
          focusWalletItemId: walletItemId,
          onShowQr: (item) async {
            if (context.mounted && api.sessionRevision == session) {
              await openWalletCouponQr(context, api, item);
            }
          },
        ),
      ),
    ),
  );
}

Future<void> openWalletCouponQr(
  BuildContext context,
  ApiClient api,
  WalletItem item, {
  bool fromCouponDetail = false,
  int? expectedSession,
}) async {
  final session = api.sessionRevision;
  if (!api.isLoggedIn ||
      (expectedSession != null && expectedSession != session)) {
    return;
  }
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => ListenableBuilder(
      listenable: api,
      builder: (context, _) => api.sessionRevision == session
          ? QrShowScreen(api: api, item: item, fromCouponDetail: fromCouponDetail)
          : Scaffold(
              appBar: AppBar(title: const Text('Q Wallet')),
              body: Center(child: Text(context.tr(
                '帳戶已切換，請返回。',
                'The account changed. Go back.',
              ))),
            ),
    ),
  ));
}

class _ProfileWalletRoute extends StatelessWidget {
  const _ProfileWalletRoute({
    required this.api,
    required this.session,
    required this.title,
    required this.child,
  });
  final ApiClient api;
  final int session;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: ListenableBuilder(
          listenable: api,
          builder: (context, _) => api.sessionRevision == session
              ? child
              : Center(
                  child: Text(
                    context.tr('帳戶已切換，請返回。', 'The account changed. Go back.'),
                  ),
                ),
        ),
      );
}

String _walletTime(dynamic raw) {
  final parsed = raw is String ? DateTime.tryParse(raw) : null;
  if (parsed == null) return '';
  // API timestamps without a suffix are UTC. Display Hong Kong civil time.
  final utc = parsed.isUtc
      ? parsed
      : DateTime.utc(
          parsed.year,
          parsed.month,
          parsed.day,
          parsed.hour,
          parsed.minute,
        );
  final value = utc.add(const Duration(hours: 8));
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}';
}

class _WalletHistory extends StatefulWidget {
  const _WalletHistory({
    required this.api,
    required this.session,
    this.points = false,
    this.initialPoints,
  });
  final ApiClient api;
  final int session;
  final bool points;
  final List<Map<String, dynamic>>? initialPoints;

  @override
  State<_WalletHistory> createState() => _WalletHistoryState();
}

class _WalletHistoryState extends State<_WalletHistory> {
  int get _session => widget.session;
  late Future<List<Map<String, dynamic>>> _history;

  @override
  void initState() {
    super.initState();
    _history = _fetch();
  }

  Future<List<Map<String, dynamic>>> _fetch() async {
    if (_session != widget.api.sessionRevision) return [];
    final rows = widget.points
        ? widget.initialPoints ?? (await widget.api.points())['transactions'] as List
        : await widget.api.records();
    final key = widget.points ? 'created_at' : 'scanned_at';
    return rows.whereType<Map<String, dynamic>>().toList()
      ..sort((a, b) => _walletTime(b[key]).compareTo(_walletTime(a[key])));
  }

  String _reason(BuildContext context, dynamic value) => switch (value) {
        'claim' => context.tr('領券', 'Coupon claimed'),
        'redeem' => context.tr('核銷', 'Coupon used'),
        'review' => context.tr('評價', 'Review'),
        'exchange' => context.tr('積分兌換', 'Points redeemed'),
        'expire' => context.tr('積分到期', 'Points expired'),
        'refund_clawback' => context.tr('退款調整', 'Refund adjustment'),
        'redeem_revoke' || 'revoke' => context.tr('撤銷核銷', 'Redemption reversed'),
        _ => context.tr('積分調整', 'Points adjustment'),
      };

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(
            widget.points
                ? context.tr('積分流水', 'Points activity')
                : context.tr('使用記錄', 'Usage history'),
          ),
        ),
        body: ListenableBuilder(
          listenable: widget.api,
          builder: (context, _) {
            if (_session != widget.api.sessionRevision) {
              return Center(
                child: Text(
                  context.tr('帳戶已切換，請返回。', 'The account changed. Go back.'),
                ),
              );
            }
            return FutureBuilder<List<Map<String, dynamic>>>(
              future: _history,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return Center(
                    child: CgBrandLoader(
                      label: context.tr('正在載入紀錄…', 'Loading history…'),
                    ),
                  );
                }
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: () => setState(() => _history = _fetch()),
                      child: Text(context.tr('未能載入，重試', 'Could not load. Retry')),
                    ),
                  );
                }
                final rows = snapshot.data ?? [];
                if (rows.isEmpty) {
                  return Center(
                    child: Text(context.tr('暫時沒有記錄。', 'No records yet.')),
                  );
                }
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 880),
                    child: ListView(
                      padding: const EdgeInsets.all(14),
                      children: [
                        for (final row in rows)
                          if (widget.points && row['delta'] is int)
                            Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: const BorderSide(
                                    color: CgColors.cardBorder),
                              ),
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: (row['delta'] as int) > 0
                                      ? const Color(0xFFE8F5E9)
                                      : const Color(0xFFF5F1F0),
                                  child: Icon(
                                    (row['delta'] as int) > 0
                                        ? Icons.add_circle_outline
                                        : Icons.remove_circle_outline,
                                    color: (row['delta'] as int) > 0
                                        ? CgColors.success
                                        : CgColors.textSecondary,
                                    size: 20,
                                  ),
                                ),
                                title: Text(_reason(context, row['reason']),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                subtitle: Text(_walletTime(row['created_at'])),
                                trailing: Text(
                                  '${(row['delta'] as int) > 0 ? '+' : ''}${row['delta']}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16,
                                    color: (row['delta'] as int) > 0
                                        ? CgColors.success
                                        : CgColors.textPrimary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ],
                                  ),
                                ),
                              ),
                            )
                          else if (!widget.points)
                            Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: const BorderSide(
                                    color: CgColors.cardBorder),
                              ),
                              child: ListTile(
                                leading: const CircleAvatar(
                                  backgroundColor: Color(0xFFFFF1F1),
                                  child: Icon(Icons.verified_outlined,
                                      color: CgColors.primary, size: 20),
                                ),
                                title: Text(row['coupon_name'] as String? ?? '',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                subtitle: Text(
                                  '${row['shop_name'] ?? ''} · ${_walletTime(row['scanned_at'])}',
                                ),
                                trailing: row['revoked'] == true
                                    ? Text(context.tr('已撤銷', 'Reversed'),
                                        style: const TextStyle(
                                            color: CgColors.primary,
                                            fontWeight: FontWeight.w600))
                                    : null,
                              ),
                            ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      );
}

class _PointsExchange extends StatefulWidget {
  const _PointsExchange({
    required this.api,
    required this.session,
    required this.initialBalance,
    required this.onExchanged,
  });
  final ApiClient api;
  final int session;
  final int? initialBalance;
  final ValueChanged<int?> onExchanged;

  @override
  State<_PointsExchange> createState() => _PointsExchangeState();
}

class _PointsExchangeState extends State<_PointsExchange> {
  int get _session => widget.session;
  late int? _balance = widget.initialBalance;
  late Future<Map<String, dynamic>> _options;
  final Set<int> _exchanged = {};
  ({int couponId, int walletId})? _latestReceipt;
  bool _busy = false;

  bool get _current => mounted && _session == widget.api.sessionRevision;

  @override
  void initState() {
    super.initState();
    _options = _current ? widget.api.get('/points/exchange-options') : Future.value({});
  }

  String? _exchangeState;
  bool _uncertain = false;

  Iterable<Map<String, dynamic>> _ledger(Map<String, dynamic> points) {
    final rows = points['transactions'];
    return rows is List ? rows.whereType<Map<String, dynamic>>() : const [];
  }

  Future<int?> _ledgerCursor() async {
    try {
      final points = await widget.api.points();
      if (points['transactions'] is! List) return null;
      var maxId = 0;
      for (final row in _ledger(points)) {
        final id = row['id'];
        if (id is int && id > maxId) maxId = id;
      }
      return maxId;
    } catch (_) {
      // A direct exchange response can still confirm success.
      return null;
    }
  }

  void _confirmed(int couponId, int? balance, int? walletId) {
    if (!_current) return;
    setState(() {
      _balance = balance;
      _exchanged.add(couponId);
      _latestReceipt = walletId != null && walletId > 0
          ? (couponId: couponId, walletId: walletId)
          : null;
      _exchangeState = 'redeemed';
      _uncertain = false;
    });
    widget.onExchanged(balance);
  }

  Future<void> _checkUncertain(int couponId, int cost, int? cursor) async {
    if (!_current) return;
    setState(() {
      _exchangeState = 'uncertain';
      _uncertain = true;
    });
    try {
      final points = await widget.api.points();
      if (!_current) return;
      int? walletId;
      // A receipt is useful only together with a newer debit for this coupon.
      // Keep uncertainty on gaps or failed reads; never resend the exchange.
      var page = 1;
      var lastPage = 1;
      do {
        final data = await widget.api.wallet(status: 1, page: page);
        if (!_current) return;
        final pages = data['total_pages'];
        final items = data['items'];
        if (pages is! int || pages < 1 || items is! List) return;
        lastPage = pages;
        for (final row in items.whereType<Map<String, dynamic>>()) {
          final candidate = row['id'];
          if (candidate is int && candidate > 0 && row['coupon_id'] == couponId &&
              row['status'] == 1 && row['source'] == 'exchange' && row['is_package'] != true) {
            walletId = candidate;
            break;
          }
        }
        page++;
      } while (walletId == null && page <= lastPage);
      final debit = cursor != null && _ledger(points).any((row) {
        final id = row['id'];
        return id is int && id > cursor && row['ref_id'] == couponId &&
            row['reason'] == 'exchange' && row['delta'] == -cost;
      });
      if (walletId != null && debit) {
        final balance = points['balance'];
        _confirmed(couponId, balance is int ? balance : null, walletId);
      }
    } catch (_) {
      // Without both readbacks, keep the original result uncertain.
    }
  }

  Future<void> _submit(int id, int cost) async {
    if (!_current || _busy || _uncertain || _exchanged.contains(id)) return;
    if (_balance != null && _balance! < cost) {
      setState(() => _exchangeState = 'insufficient');
      return;
    }
    setState(() {
      _busy = true;
      _exchangeState = null;
    });
    try {
      final cursor = await _ledgerCursor();
      if (!_current) return;
      try {
        final result = await widget.api.exchangePoints(id);
        if (!_current) return;
        final balance = result['balance'];
        final walletId = result['wallet_item_id'];
        _confirmed(id, balance is int ? balance : null, walletId is int ? walletId : null);
      } on ApiException catch (error) {
        if (!_current) return;
        if (error.status <= 0 || error.status >= 500) {
          await _checkUncertain(id, cost, cursor);
        } else {
          setState(() => _exchangeState = error.code == 'points_insufficient'
              ? 'insufficient'
              : 'failed');
        }
      } catch (_) {
        await _checkUncertain(id, cost, cursor);
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  String? _notice(BuildContext context) => switch (_exchangeState) {
        'insufficient' => context.tr('積分不足。', 'Not enough points.'),
        'redeemed' => context.tr('已兌換，優惠券已存入 Q Wallet。', 'Redeemed. Your coupon is in Q Wallet.'),
        'uncertain' =>
          context.tr('未能確認兌換結果，請返回錢包查看。', 'Could not confirm redemption. Check your wallet.'),
        'failed' =>
          context.tr('未能兌換，請重新查看可兌換優惠。', 'Could not redeem. Check the available rewards again.'),
        _ => null,
      };

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('積分兌換', 'Redeem points'))),
        body: ListenableBuilder(
          listenable: widget.api,
          builder: (context, _) {
            if (!_current) {
              return Center(
                child: Text(
                  context.tr('帳戶已切換，請返回。', 'The account changed. Go back.'),
                ),
              );
            }
            return FutureBuilder<Map<String, dynamic>>(
              future: _options,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return Center(
                    child: CgBrandLoader(
                      label: context.tr('正在載入可兌換獎賞…', 'Loading rewards…'),
                    ),
                  );
                }
                final cost = snapshot.data?['cost'];
                final coupons = snapshot.data?['coupons'];
                if (cost is! int || cost < 1 || coupons is! List) {
                  return Center(
                    child: TextButton(
                      onPressed: () => setState(
                        () => _options = widget.api.get('/points/exchange-options'),
                      ),
                      child: Text(
                        context.tr('未能載入可兌換優惠，重試', 'Could not load rewards. Retry'),
                      ),
                    ),
                  );
                }
                final available = coupons
                    .whereType<Map<String, dynamic>>()
                    .where(
                      (row) =>
                          row['id'] is int &&
                          (row['id'] as int) > 0 &&
                          row['is_paid'] != true &&
                          !((row['sale_price'] as num? ?? 0) > 0) &&
                          !_exchanged.contains(row['id']),
                    )
                    .toList();
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 880),
                    child: ListView(
                      padding: const EdgeInsets.all(14),
                      children: [
                        Card(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: const BorderSide(color: CgColors.cardBorder),
                          ),
                          child: ListTile(
                            leading: const Icon(Icons.monetization_on,
                                color: Color(0xFFE5A910), size: 28),
                            title: Text(
                              context.tr(
                                "積分餘額：${_balance ?? '—'}",
                                "Points balance: ${_balance ?? '—'}",
                              ),
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                            subtitle: Text(
                              context.tr(
                                  '每張優惠券 $cost 分', '$cost points per coupon'),
                            ),
                          ),
                        ),
                        if (_notice(context) case final notice?)
                          ListTile(
                              title: Semantics(
                                  liveRegion: true, child: Text(notice))),
                        if (_latestReceipt case final receipt?)
                          ListTile(
                            title: TextButton(
                              key: ValueKey(
                                  'wallet-exchange-show-${receipt.couponId}'),
                              onPressed: _busy || !_current
                                  ? null
                                  : () => openClaimedCouponWallet(
                                      context, widget.api,
                                      couponId: receipt.couponId,
                                      walletItemId: receipt.walletId),
                              child: Text(
                                  context.tr('去錢包出示', 'Show in wallet')),
                            ),
                          ),
                        if (available.isEmpty)
                          ListTile(
                            title: Text(
                              context.tr(
                                  '沒有可兌換的優惠。', 'No rewards available.'),
                            ),
                          ),
                        for (final row in available)
                          Card(
                            margin: const EdgeInsets.only(top: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side:
                                  const BorderSide(color: CgColors.cardBorder),
                            ),
                            child: ListTile(
                              title: Text(row['coupon_name'] as String? ?? '',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              subtitle: Text(row['shop_name'] as String? ?? ''),
                              trailing: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                    minimumSize: const Size(72, 44),
                                    maximumSize: const Size(112, 56)),
                                key: ValueKey('wallet-exchange-${row['id']}'),
                                onPressed: _busy || _uncertain
                                    ? null
                                    : () => _submit(row['id'] as int, cost),
                                child: Text(context.tr('兌換', 'Redeem')),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      );
}

/// QR screen: QR code, manual code and countdown from the issued code.
class QrShowScreen extends StatefulWidget {
  const QrShowScreen({super.key, required this.api, required this.item,
    this.fromCouponDetail = false});

  final ApiClient api;
  final WalletItem item;
  final bool fromCouponDetail;

  @override
  State<QrShowScreen> createState() => _QrShowScreenState();
}

class _QrShowScreenState extends State<QrShowScreen> {
  String? _code;
  late final int _codeSession = widget.api.sessionRevision;
  DateTime? _codeDeadline;
  String? _payload;
  int _secondsLeft = 0;
  int _totalSeconds = 0;
  Timer? _timer;
  Timer? _pollTimer;
  bool _justRefreshed = false;
  bool _highContrast = false;
  ({int? id, bool revoked, int status})? _receipt;
  bool _generating = false, _polling = false, _expired = false;
  String? _qrError;

  @override
  void initState() {
    super.initState();
    _generate();
    // UI_SPEC §8: replace the code with the receipt after redemption.
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (_receipt != null || _polling || !mounted) return;
      _polling = true;
      try {
        final result = await widget.api.get('/wallet/items/${widget.item.id}/status');
        if (!mounted) return;
        final reversedBeforePoll = result['revoked'] == true &&
            result['has_code'] == false && _code != null && !_generating;
        if ((result['status'] == 2 || reversedBeforePoll) &&
            ModalRoute.of(context)?.isCurrent == true) {
          _timer?.cancel();
          _pollTimer?.cancel();
          setState(() => _receipt = (
            id: result['redemption_id'] as int?,
            revoked: reversedBeforePoll,
            status: result['status'] as int,
          ));
        } else if (result['status'] == 3) {
          _timer?.cancel();
          _pollTimer?.cancel();
          setState(() { _expired = true; _payload = null; _code = null; _secondsLeft = 0; _qrError = '此優惠券已到期'; });
        }
      } catch (_) {
        // Retry the authoritative status on the next tick.
      } finally {
        _polling = false;
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pollTimer?.cancel();
    // Brightness is restored here. NOTE: there is no brightness plugin
    // wired in (no screen_brightness in the pub cache and no native
    // platform code); the page uses a full-white card on a bright
    // background instead. See the batch report — this needs the plugin
    // + a real-device check before it can be claimed as done.
    super.dispose();
  }

  Future<void> _generate({bool auto = false}) async {
    if (_generating || _receipt != null || _expired ||
        widget.api.sessionRevision != _codeSession) {
      return;
    }
    final requestedAt = DateTime.now();
    _timer?.cancel();
    setState(() { _generating = true; _qrError = null; _payload = null; _code = null; _secondsLeft = 0; });
    try {
      final data = await widget.api.generateQr(widget.item.id);
      if (!mounted || _expired || _receipt != null || widget.api.sessionRevision != _codeSession) return;
      final ttl = data['expires_in_seconds'];
      final payload = data['qr_payload'];
      final code = data['code'];
      if (ttl is! int || ttl <= 0) {
        setState(() => _qrError = context.tr(
            '未能確認兌換碼有效時間，請重試',
            'Could not confirm when the code expires. Try again.'));
        return;
      }
      if (payload is! String || payload.isEmpty || code is! String || !RegExp(r'^\d{6}$').hasMatch(code)) {
        setState(() => _qrError = context.tr('未能取得兌換碼，請重試', 'Could not get the coupon code. Try again.'));
        return;
      }
      var deadline = requestedAt.add(Duration(seconds: ttl));
      final validTo = widget.item.validTo;
      if (validTo != null && validTo.isBefore(deadline)) deadline = validTo;
      final seconds = (deadline.difference(DateTime.now()).inMilliseconds / 1000).ceil();
      if (seconds <= 0) {
        setState(() => _qrError = context.tr('兌換碼已到期，請重新取得', 'Code expired. Get a new code.'));
        return;
      }
      setState(() {
        _code = code;
        _payload = payload;
        _secondsLeft = seconds;
        _totalSeconds = _secondsLeft;
        if (auto) _justRefreshed = true;
      });
      if (auto) {
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) setState(() => _justRefreshed = false);
        });
      }
      _timer?.cancel();
      _codeDeadline = deadline;
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        final remaining = (deadline.difference(DateTime.now()).inMilliseconds / 1000).ceil();
        if (remaining <= 0) {
          t.cancel();
          _generate(auto: true); // expired: rotate a fresh code
          return;
        }
        if (mounted) setState(() => _secondsLeft = remaining);
      });
    } catch (e) {
      if (mounted) setState(() => _qrError = e is ApiException ? e.message : '無法取得兌換碼，請重試');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  String get _countdown => formatCountdown(
      Duration(seconds: _secondsLeft));

  String? get _validToText {
    final date = widget.item.validTo?.toUtc().add(const Duration(hours: 8)).toString().split(' ').first;
    return date == null ? null : context.tr('有效期至 $date', 'Valid until $date');
  }

  Future<void> _addCalendarReminder() async {
    final readyMsg = context.tr('已準備到期日曆提醒', 'Expiry reminder ready');
    final fallbackText =
        '[到期提醒] ${widget.item.shopName} — ${widget.item.couponName} (${_validToText ?? ''})';
    try {
      final ics = await widget.api
          .getRawText('/wallet/items/${widget.item.id}/calendar.ics');
      final uri = Uri.parse(
        'data:text/calendar;charset=utf-8,${Uri.encodeComponent(ics)}',
      );
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      ).catchError((_) => false);
      if (!launched) {
        await Clipboard.setData(ClipboardData(text: fallbackText));
      }
      if (!mounted) return;
      showCgToast(context, readyMsg);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: fallbackText));
      if (!mounted) return;
      showCgToast(context, readyMsg);
    }
  }

  Future<void> _openLockScreenPass() async {
    final failMsg =
        context.tr('未能讀取票根資料，請稍後再試', 'Could not load pass details.');
    try {
      final meta = await widget.api
          .get('/wallet/items/${widget.item.id}/pass-meta');
      if (!mounted) return;
      if (meta['pkpass_signed_ready'] == true) {
        final passUri = Uri.parse(
          '${widget.api.baseUrl}/api/v3/wallet/items/${widget.item.id}/pkpass',
        );
        await launchUrl(passUri, mode: LaunchMode.externalApplication);
        return;
      }
      final locCount = (meta['locations_count'] as num?)?.toInt() ?? 0;
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) => Container(
          decoration: const BoxDecoration(
            color: CgColors.pageBg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0D7CE),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: CgColors.primary,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.item.shopName,
                      style: const TextStyle(
                        color: Color(0xFFF6E3B4),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.item.couponName,
                      style: const TextStyle(
                        color: Color(0xFFFAF7F2),
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      sheetContext.tr(
                        '已綁定 $locCount 個分店地理圍欄座標 · ${_validToText ?? '有效'}',
                        '$locCount branch geofence pin(s) · ${_validToText ?? 'Active'}',
                      ),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                sheetContext.tr(
                  '可先把到期時間加入系統日曆，到期前 24 小時自動提醒你到店使用。結帳前請返回此頁出示動態防偽核銷碼。',
                  'Add this voucher expiry to your calendar for a 24-hour reminder. Return here at checkout for the live rotating code.',
                ),
                style: const TextStyle(
                  fontSize: 13,
                  color: CgColors.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  _addCalendarReminder();
                },
                icon: const Icon(Icons.event_available_rounded, size: 18),
                label: Text(
                  sheetContext.tr('一鍵加入日曆到期提醒', 'Add expiry to calendar'),
                ),
              ),
            ],
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      showCgToast(context, failMsg);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_receipt case final receipt?) {
      return RedemptionSuccessScreen(
        api: widget.api,
        item: widget.item,
        redemptionId: receipt.id,
        initiallyRevoked: receipt.revoked,
        initialStatus: receipt.status,
        fromCouponDetail: widget.fromCouponDetail,
      );
    }
    final progress =
        _totalSeconds == 0 ? 0.0 : _secondsLeft / _totalSeconds;
    final expiringSoon =
        _payload != null && _secondsLeft > 0 && _secondsLeft <= 15;
    final timerColor =
        expiringSoon ? const Color(0xFFD97706) : CgColors.primary;
    final foilPhase = ((_secondsLeft % 12) / 12.0) * 2 - 1;
    return Scaffold(
      backgroundColor: _highContrast ? Colors.white : CgColors.primary,
      appBar: AppBar(
        title: Text(context.tr('出示優惠券', 'Show coupon')),
        actions: [
          IconButton(
            key: const ValueKey('qr-ask-qbot-btn'),
            tooltip: context.tr('問 Q仔用券及轉贈指引', 'Redemption & gifting help'),
            icon: const Icon(Icons.help_outline_rounded, size: 20),
            onPressed: () => Navigator.of(context).pushNamed(
              '/qbot',
              arguments: {
                'prompt': context.tr('點樣用券', 'How do I use a coupon?'),
                'local': true,
                'contextLabel': widget.item.couponName,
              },
            ),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ClipPath(
              clipper: const CgTicketClipper(
                borderRadius: 22,
                notchRadius: 11,
                verticalSplitFraction: 0.24,
              ),
              child: CustomPaint(
                foregroundPainter: CgTicketBorderPainter(
                  borderRadius: 22,
                  notchRadius: 11,
                  verticalSplitFraction: 0.24,
                  borderColor: _highContrast
                      ? const Color(0xFFD6CEC7)
                      : Colors.white.withValues(alpha: 0.35),
                  perforationColor: const Color(0xFFD6C8BE),
                ),
                child: Container(
                  color: Colors.white,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 票頭：商戶 + 券名 + 有效期 + 高對比亮碼開關
                      Container(
                        width: double.infinity,
                        color: const Color(0xFFFFF8F5),
                        padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
                        child: Column(
                          children: [
                            if (_justRefreshed)
                              Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE8F5E9),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                    context.tr(
                                        'QR 碼已更新', 'QR code refreshed'),
                                    style: const TextStyle(
                                        color: CgColors.success,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12)),
                              ),
                            if (widget.item.shopName.isNotEmpty)
                              Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFEAE8),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  widget.item.shopName,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: CgColors.primary,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12),
                                ),
                              ),
                            Text(widget.item.couponName,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                    color: CgColors.editorialInk)),
                            if (_validToText case final validTo?) ...[
                              const SizedBox(height: 4),
                              Text(validTo,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: CgColors.textSecondary,
                                      fontSize: 12)),
                            ],
                          ],
                        ),
                      ),
                      // 動態防截圖防偽光柵條（每秒隨 _secondsLeft 自然流轉，無無限 AnimationController）
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
                        child: Container(
                          key: const ValueKey('qr-live-foil-strip'),
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            gradient: LinearGradient(
                              begin: Alignment(foilPhase - 0.8, -0.4),
                              end: Alignment(foilPhase + 0.8, 0.4),
                              colors: const [
                                Color(0xFFFFF4E3),
                                Color(0xFFFFE0A6),
                                Color(0xFFFDE9E7),
                                Color(0xFFFFF4E3),
                              ],
                            ),
                            border: Border.all(
                                color: CgColors.brassGold
                                    .withValues(alpha: 0.45)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    const Icon(Icons.verified_user_rounded,
                                        size: 14, color: Color(0xFF7D4900)),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        context.tr('LIVE PASS · 動態防偽核驗中',
                                            'LIVE PASS · Verified'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF6A3D00),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                key: const ValueKey(
                                    'qr-high-contrast-toggle'),
                                borderRadius: BorderRadius.circular(999),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(
                                      () => _highContrast = !_highContrast);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: _highContrast
                                        ? CgColors.editorialInk
                                        : Colors.white.withValues(alpha: 0.85),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    context.tr('高對比亮碼', 'Bright QR'),
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: _highContrast
                                          ? Colors.white
                                          : CgColors.editorialInk,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // 核銷二維碼與一鍵複製驗證碼區
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 6, 22, 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_payload != null)
                              Container(
                                padding: EdgeInsets.all(_highContrast ? 14 : 10),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: _highContrast
                                        ? CgColors.editorialInk
                                        : CgColors.cardBorder,
                                    width: _highContrast ? 1.8 : 1.0,
                                  ),
                                ),
                                child: QrImageView(
                                    data: _payload!,
                                    size: _highContrast ? 226 : 212,
                                    backgroundColor: Colors.white),
                              )
                        else if (_qrError != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            child: Text(_qrError!, textAlign: TextAlign.center),
                          )
                        else
                          const SkeletonBox(height: 212, width: 212),
                        const SizedBox(height: 14),
                        if (_code case final code?) ...[
                          Text(context.tr('六位驗證碼', '6-digit code'),
                              style: const TextStyle(
                                  color: CgColors.textSecondary, fontSize: 12)),
                          const SizedBox(height: 4),
                          Material(
                            color: const Color(0xFFFAF6F5),
                            borderRadius: BorderRadius.circular(14),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: const ValueKey('qr-copy-live-code'),
                              onTap: () {
                                if (_codeSession != widget.api.sessionRevision || _code != code || !(_codeDeadline?.isAfter(DateTime.now()) ?? false)) return;
                                HapticFeedback.lightImpact();
                                Clipboard.setData(ClipboardData(text: code));
                                showCgToast(
                                    context,
                                    context.tr(
                                        '已複製六位驗證碼', 'Code copied'));
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 18, vertical: 8),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(code,
                                            style: const TextStyle(
                                                fontSize: 30,
                                                fontWeight: FontWeight.w900,
                                                letterSpacing: 6,
                                                fontFeatures: [
                                                  FontFeature.tabularFigures()
                                                ])),
                                        const SizedBox(width: 6),
                                        const Icon(Icons.copy_rounded,
                                            size: 16, color: CgColors.primary),
                                      ],
                                    ),
                                    if (code.length == 6)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text(
                                          context.tr(
                                            '口報分組：${code.substring(0, 3)} · ${code.substring(3)}',
                                            'Read out: ${code.substring(0, 3)} · ${code.substring(3)}',
                                          ),
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: CgColors.textSecondary,
                                            fontFeatures: [
                                              FontFeature.tabularFigures()
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        // Show a countdown only after the server reports the actual expiry.
                        if (_payload != null) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: 32,
                                height: 32,
                                child: CircularProgressIndicator(
                                  value: progress,
                                  strokeWidth: 3.5,
                                  backgroundColor: const Color(0xFFE8E8E8),
                                  color: timerColor,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(_countdown,
                                  style: TextStyle(
                                      color: timerColor,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures()
                                      ])),
                            ],
                          ),
                          if (expiringSoon) ...[
                            const SizedBox(height: 6),
                            Container(
                              key: const ValueKey('qr-refreshing-soon'),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF4DC),
                                borderRadius: BorderRadius.circular(999),
                                border:
                                    Border.all(color: const Color(0xFFF0C775)),
                              ),
                              child: Text(
                                context.tr('即將自動換新碼', 'Refreshing soon'),
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF915900),
                                ),
                              ),
                            ),
                          ],
                        ],
                        const SizedBox(height: 10),
                        Text(
                            context.tr('請讓店員掃描 QR 碼以使用優惠券',
                                'Ask the staff to scan this QR code to use the coupon.'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: CgColors.textSecondary, fontSize: 13)),
                        if (_payload != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            key: const ValueKey('qr-reward-hint'),
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE7F6EE),
                              borderRadius: BorderRadius.circular(10),
                              border:
                                  Border.all(color: const Color(0xFFA9DBB9)),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.stars_rounded,
                                    size: 16, color: Color(0xFF176836)),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    context.tr(
                                      '核銷即賺 Q Point 積分與商戶印花',
                                      'Earn Q Points & stamps upon redemption',
                                    ),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF176836),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF8E1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                              context.tr(
                                  '請勿轉發 QR 碼。每次出示都會產生新碼。',
                                  'Do not share this QR code. A new one is created each time.'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 12)),
                        ),
                        const SizedBox(height: 6),
                        TextButton.icon(
                          onPressed: _generating || _expired
                              ? null
                              : () => _generate(),
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: Text(context.tr('取得新碼', 'Get a new code')),
                        ),
                        if (!_expired && _receipt == null) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                key: const ValueKey('qr-apple-wallet-btn'),
                                onPressed: _openLockScreenPass,
                                icon: const Icon(Icons.wallet_rounded, size: 16),
                                label: Text(
                                    context.tr('鎖屏票根卡包', 'Lock-screen pass')),
                              ),
                              OutlinedButton.icon(
                                key: const ValueKey('qr-calendar-reminder-btn'),
                                onPressed: _addCalendarReminder,
                                icon: const Icon(Icons.event_available_rounded,
                                    size: 16),
                                label: Text(
                                    context.tr('到期日曆提醒', 'Expiry reminder')),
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
        ),
      ),
    );
  }
}

/// Redemption receipt and review entry.
class RedemptionSuccessScreen extends StatefulWidget {
  const RedemptionSuccessScreen({super.key, required this.api, required this.item,
    this.redemptionId, this.initiallyRevoked = false, this.initialStatus = 2,
    this.fromCouponDetail = false});
  final ApiClient api;
  final WalletItem item;
  final int? redemptionId;
  final bool initiallyRevoked;
  final int initialStatus;
  final bool fromCouponDetail;
  @override
  State<RedemptionSuccessScreen> createState() => _ReceiptState();
}

class _ReceiptState extends State<RedemptionSuccessScreen> with WalletUpdates<RedemptionSuccessScreen> {
  late bool _revoked = widget.initiallyRevoked;
  late int _status = widget.initialStatus;
  late bool _reviewed = widget.item.reviewed;
  late int? _receiptId = widget.redemptionId;
  List<Coupon> _followUpOffers = const [];

  @override
  void initState() {
    super.initState();
    if (!widget.initiallyRevoked && widget.initialStatus == 2) {
      unawaited(_loadFollowUpOffers());
    }
  }

  Future<void> _loadFollowUpOffers() async {
    try {
      final data = await widget.api.home();
      if (!mounted) return;
      final popular = (data['popular_coupons'] as List?) ?? const [];
      final candidates = <Coupon>[
        for (final raw in popular.whereType<Map<String, dynamic>>())
          Coupon.fromJson(raw),
      ].where((c) => c.id != widget.item.couponId).toList();
      candidates.sort((a, b) {
        final aDiff = a.shopId != widget.item.shopId ? 0 : 1;
        final bDiff = b.shopId != widget.item.shopId ? 0 : 1;
        return aDiff.compareTo(bDiff);
      });
      if (candidates.isNotEmpty) {
        setState(() => _followUpOffers = candidates.take(2).toList());
      }
    } catch (_) {}
  }

  @override
  Future<void> syncWallet() async {
    final data = await widget.api.get('/wallet/items/${widget.item.id}/status',
        query: {if (widget.redemptionId != null) 'redemption_id': '${widget.redemptionId}'});
    if (!mounted) return;
    setState(() {
      _revoked = data['revoked'] == true;
      _status = data['status'] as int;
      _reviewed = data['reviewed'] == true;
      if (data.containsKey('redemption_id')) _receiptId = data['redemption_id'] as int?;
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = _revoked ? '商家已撤銷核銷' : '核銷成功';
    final used = !_revoked && _status == 2;
    final verified = used && _receiptId != null;
    final paid = widget.item.orderPaidAmount;
    return Scaffold(
      appBar: AppBar(title: const Text('核銷結果')),
      body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(_revoked ? Icons.undo : Icons.check_circle, size: 64,
                color: _revoked ? CgColors.textSecondary : CgColors.success),
            const SizedBox(height: 16),
            Semantics(liveRegion: true, child: Text(title, style: Theme.of(context).textTheme.headlineSmall)),
            const SizedBox(height: 12),
            Text(widget.item.couponName, textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            Text(widget.item.shopName, style: const TextStyle(color: CgColors.textSecondary)),
            if (verified) const Padding(
              padding: EdgeInsets.only(top: 8),
              child: VerifiedUseBadge(),
            ),
            if (used)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: ClipPath(
                  key: const ValueKey('redemption-receipt-ticket'),
                  clipper: const CgTicketClipper(
                    borderRadius: 16,
                    notchRadius: 8,
                    verticalSplitFraction: 0.62,
                  ),
                  child: CustomPaint(
                    foregroundPainter: const CgTicketBorderPainter(
                      borderColor: CgColors.warmBorder,
                      perforationColor: Color(0xFFD5B7AC),
                      borderRadius: 16,
                      notchRadius: 8,
                      verticalSplitFraction: 0.62,
                    ),
                    child: Material(
                      color: const Color(0xFFFFFAF4),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color:
                                        CgColors.primary.withValues(alpha: 0.1),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.receipt_long_rounded,
                                      color: CgColors.primary, size: 19),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _reviewed
                                        ? context.tr('核銷收據已歸檔 · 感謝評價',
                                            'Receipt saved · Thanks for reviewing')
                                        : context.tr('已享核銷優惠 · 10 秒評價賺積分',
                                            'Savings unlocked · Quick review for Q Points'),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13.5,
                                      color: CgColors.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Transform.rotate(
                                  angle: -0.06,
                                  child: Container(
                                    key: const ValueKey(
                                        'redemption-verified-seal'),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFF2F0),
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: CgColors.primary,
                                        width: 1.3,
                                      ),
                                    ),
                                    child: Text(
                                      context.tr('已核銷 · REDEEMED', 'REDEEMED'),
                                      style: const TextStyle(
                                        color: CgColors.primary,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            Text(
                              [
                                if (_receiptId != null)
                                  context.tr('核銷單號 #$_receiptId',
                                      'Receipt #$_receiptId'),
                                if (paid != null && paid > 0)
                                  context.tr(
                                      '實付 HK\$${paid.toStringAsFixed(0)}',
                                      'Paid HK\$${paid.toStringAsFixed(0)}'),
                                if (!_reviewed)
                                  context.tr(
                                      '完成簡評即可累積積分', 'Rate to earn Q Points'),
                              ].join(' · '),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: CgColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_revoked) Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(switch (_status) {
                1 => '優惠券已退回錢包，可重新出示。',
                3 => '優惠券已失效，可在錢包查看最新狀態。',
                _ => '這張券其後已再次使用。'
              }, textAlign: TextAlign.center)),
            const SizedBox(height: 24),
            if (used && !_reviewed)
              ElevatedButton(onPressed: () async {
                final done = await Navigator.of(context).push(MaterialPageRoute(builder: (_) =>
                    ReviewFormScreen(api: widget.api, item: widget.item, redemptionId: _receiptId)));
                if (mounted && done == true) setState(() => _reviewed = true);
              }, child: const Text('去評價')),
            if (verified && _reviewed && widget.item.shopId > 0)
              TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ShopReviewsScreen(api: widget.api, shop: Shop.fromJson({
                    'shop_id': widget.item.shopId, 'shop_name': widget.item.shopName,
                  })),
                )),
                child: Text(context.tr('查看商戶評價', 'View merchant reviews')),
              ),
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(widget.fromCouponDetail
                  ? context.tr('返回優惠券', 'Back to coupon')
                  : context.tr('返回錢包', 'Back to wallet')),
            ),
            if (used && _followUpOffers.isNotEmpty) ...[
              const SizedBox(height: 24),
              Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    const Icon(Icons.local_cafe_rounded,
                        size: 16, color: CgColors.primary),
                    const SizedBox(width: 6),
                    Text(
                      context.tr('飯後續攤 · 附近精選優惠', 'Next stop · Nearby offers'),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: CgColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              for (final offer in _followUpOffers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(color: CgColors.warmBorder),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => CouponDetailScreen(
                            api: widget.api,
                            coupon: offer,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 52,
                                height: 52,
                                child: CatalogPhoto(
                                  url: offer.image,
                                  apiBaseUrl: widget.api.baseUrl,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    offer.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      offer.shopName,
                                      if (offer.areaName.isNotEmpty) offer.areaName,
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: CgColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: CgColors.primary.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                offer.amountText,
                                style: const TextStyle(
                                  color: CgColors.primary,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ]),
        ),
      )),
    );
  }
}

/// Notifications: unread badge, mark-all-read, clear.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.api, this.guest = false});

  final ApiClient api;
  final bool guest;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AppNotification> _items = [];
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.guest) return;
    try {
      final data = await widget.api.notifications();
      if (!mounted) return;
      setState(() => _items = (data['notifications'] as List)
          .map((e) => AppNotification.fromJson(e))
          .toList());
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    }
  }

  List<AppNotification> get _visibleItems => switch (_filter) {
        'unread' => _items.where((n) => !n.isRead).toList(),
        'deals' => _items
            .where((n) =>
                n.type == 'order' ||
                n.targetCouponId != null ||
                n.targetShopId != null)
            .toList(),
        'rewards' => _items
            .where((n) => n.type == 'stamp' || n.type == 'review')
            .toList(),
        _ => _items,
      };

  @override
  Widget build(BuildContext context) {
    final unreadCount = _items.where((n) => !n.isRead).length;
    final visible = _visibleItems;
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
        title: Text(context.tr('通知', 'Notifications'),
            style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          if (!widget.guest)
            IconButton(
              key: const ValueKey('notifications-ask-qbot-btn'),
              tooltip: context.tr('問 Q仔未讀通知', 'Ask Q仔 about unread notifications'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.chat_bubble_outline_rounded,
                  size: 20, color: Colors.white),
              onPressed: () {
                Navigator.of(context).pushNamed(
                  '/qbot',
                  arguments: {
                    'prompt': context.tr(
                      '我有咩未讀通知？',
                      'Check my unread notifications',
                    ),
                    'local': true,
                    'contextLabel': context.tr('通知中心', 'Notifications'),
                  },
                );
              },
            ),
          if (!widget.guest) TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => ShopInvitationsScreen(api: widget.api))),
            child: const Text('店員邀請', style: TextStyle(color: Colors.white))),
          if (!widget.guest && unreadCount > 0) TextButton(
            onPressed: () async {
              await widget.api.markAllNotificationsRead();
              await _load();
              if (context.mounted) {
                showCgToast(
                  context,
                  context.tr('已將全部通知標示為已讀', 'All notifications marked as read'),
                );
              }
            },
            child: const Text('全部標示已讀',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
      body: _items.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Image.asset('assets/images/ic_notification_cat.png',
                      cacheHeight: 320,
                      height: 120,
                      errorBuilder: (_, __, ___) => const Icon(
                          Icons.notifications_none,
                          size: 64,
                          color: CgColors.textSecondary)),
                  const SizedBox(height: 12),
                  Text(widget.guest
                      ? context.tr('登入後可查看你的通知。', 'Sign in to view your notifications.')
                      : context.tr('沒有新通知。', 'No new notifications.')),
                ],
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Column(
                  children: [
                    if (!widget.guest)
                      Container(
                        key: const ValueKey('notifications-filter-bar'),
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final (id, label) in [
                                (
                                  'all',
                                  context.tr('全部 (${_items.length})',
                                      'All (${_items.length})')
                                ),
                                (
                                  'unread',
                                  context.tr('未讀 ($unreadCount)',
                                      'Unread ($unreadCount)')
                                ),
                                (
                                  'deals',
                                  context.tr('訂單 / 優惠', 'Orders & Deals')
                                ),
                                (
                                  'rewards',
                                  context.tr('印花 / 評價', 'Stamps & Reviews')
                                ),
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Material(
                                    color: _filter == id
                                        ? CgColors.primary
                                        : Colors.white,
                                    shape: StadiumBorder(
                                      side: BorderSide(
                                        color: _filter == id
                                            ? CgColors.primary
                                            : CgColors.warmBorder,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () => setState(() => _filter = id),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 13, vertical: 7),
                                        child: Text(
                                          label,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: _filter == id
                                                ? Colors.white
                                                : CgColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    Expanded(
                      child: visible.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    context.tr('此分類暫無通知',
                                        'No notifications in this filter.'),
                                    style: const TextStyle(
                                        color: CgColors.textSecondary),
                                  ),
                                  const SizedBox(height: 8),
                                  TextButton(
                                    onPressed: () =>
                                        setState(() => _filter = 'all'),
                                    child: Text(context.tr('顯示全部', 'Show all')),
                                  ),
                                ],
                              ),
                            )
                          : RefreshIndicator(
                              onRefresh: _load,
                              child: ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 4, 12, 16),
                                itemCount: visible.length,
                                itemBuilder: (_, i) {
                                  final n = visible[i];
                                  final icon = switch (n.type) {
                                    'order' => Icons.receipt_long_rounded,
                                    'stamp' => Icons.pets_rounded,
                                    'review' => Icons.star_rounded,
                                    'shop_member_invitation' =>
                                      Icons.badge_outlined,
                                    _ => Icons.notifications_active_outlined,
                                  };
                                  final actionable = n.type == 'order' ||
                                      n.type == 'stamp' ||
                                      n.type == 'shop_member_invitation' ||
                                      n.targetShopId != null ||
                                      n.targetCouponId != null;
                                  return RepaintBoundary(
                                    child: Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: CgHoverSurface(
                                        borderRadius: BorderRadius.circular(14),
                                        child: Card(
                                          margin: EdgeInsets.zero,
                                          elevation: 0,
                                          color: Colors.white,
                                          clipBehavior: Clip.antiAlias,
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(14),
                                            side: BorderSide(
                                              color: n.isRead
                                                  ? const Color(0xFFEDE2DF)
                                                  : CgColors.primary
                                                      .withValues(alpha: 0.38),
                                            ),
                                          ),
                                          child: Container(
                                            decoration: BoxDecoration(
                                              border: Border(
                                                left: BorderSide(
                                                  width: 4,
                                                  color: n.isRead
                                                      ? Colors.transparent
                                                      : CgColors.primary,
                                                ),
                                              ),
                                            ),
                                            child: ListTile(
                                              leading: Container(
                                                width: 40,
                                                height: 40,
                                                decoration: BoxDecoration(
                                                  color: n.isRead
                                                      ? const Color(0xFFF5F1F0)
                                                      : const Color(0xFFFFF0EE),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Icon(
                                                  icon,
                                                  size: 20,
                                                  color: n.isRead
                                                      ? CgColors.textSecondary
                                                      : CgColors.primary,
                                                ),
                                              ),
                                              title: Text(n.title,
                                                  style: TextStyle(
                                                      fontWeight: n.isRead
                                                          ? FontWeight.w600
                                                          : FontWeight.w800)),
                                              subtitle: Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 3),
                                                child: Text(n.body),
                                              ),
                                              trailing: n.isRead
                                                  ? (actionable
                                                      ? const Icon(
                                                          Icons.chevron_right,
                                                          color: CgColors
                                                              .textSecondary)
                                                      : null)
                                                  : const Icon(Icons.circle,
                                                      size: 10,
                                                      color: CgColors.primary),
                                              onTap: () async {
                                                final session = widget
                                                    .api.sessionRevision;
                                                if (!n.isRead) {
                                                  await widget.api
                                                      .markNotificationRead(
                                                          n.id);
                                                  _load();
                                                }
                                                if (!context.mounted ||
                                                    session !=
                                                        widget.api
                                                            .sessionRevision) {
                                                  return;
                                                }
                                                if (n.type ==
                                                    'shop_member_invitation') {
                                                  await Navigator.of(context)
                                                      .push(MaterialPageRoute(
                                                          builder: (_) =>
                                                              ShopInvitationsScreen(
                                                                  api: widget
                                                                      .api)));
                                                  if (mounted &&
                                                      session ==
                                                          widget.api
                                                              .sessionRevision) {
                                                    _load();
                                                  }
                                                } else if (n.type == 'stamp') {
                                                  Navigator.of(context)
                                                      .pushNamed('/stamps');
                                                } else if (n.type == 'order') {
                                                  Navigator.of(context)
                                                      .pushNamed('/orders');
                                                } else if (n.targetCouponId
                                                    case final cid?) {
                                                  await Navigator.of(context)
                                                      .push(
                                                    MaterialPageRoute<void>(
                                                      builder: (_) =>
                                                          CouponDetailScreen(
                                                        api: widget.api,
                                                        coupon: Coupon.fromJson(
                                                            {'id': cid}),
                                                        loadPublicDetails: true,
                                                      ),
                                                    ),
                                                  );
                                                } else if (n.targetShopId
                                                    case final sid?) {
                                                  await Navigator.of(context)
                                                      .push(
                                                    MaterialPageRoute<void>(
                                                      builder: (_) =>
                                                          ShopDetailScreen(
                                                        api: widget.api,
                                                        shop: Shop.fromJson(
                                                            {'id': sid}),
                                                        onOpenCoupon: (c) =>
                                                            Navigator.of(
                                                                    context)
                                                                .push(
                                                          MaterialPageRoute<
                                                              void>(
                                                            builder: (_) =>
                                                                CouponDetailScreen(
                                                                    api: widget
                                                                        .api,
                                                                    coupon: c),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  );
                                                }
                                              },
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
                  ],
                ),
              ),
            ),
    );
  }
}

/// Settings: profile, language, notification toggles, logout / delete.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.api, required this.onLogout});

  final ApiClient api;
  final VoidCallback onLogout;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

enum _DeleteAccountAction { withdraw, reviewCashback, confirm }

class _SettingsScreenState extends State<SettingsScreen> {
  bool _deleting = false;

  Future<void> _deleteAccount() async {
    if (_deleting || !widget.api.isLoggedIn) return;
    setState(() => _deleting = true);
    try {
      double? balance;
      double? minimum;
      double? dailyLimit;
      if (cashbackEnabled) {
        try {
          final cashback = await widget.api.cashback();
          balance = (cashback['withdrawable_balance'] as num?)?.toDouble();
          minimum = (cashback['min_withdraw_hkd'] as num?)?.toDouble();
          dailyLimit = (cashback['daily_withdraw_limit_hkd'] as num?)?.toDouble();
        } catch (_) {
          // An unavailable balance must never be treated as zero.
        }
      }
      if (!mounted || !widget.api.isLoggedIn ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      final t = context.tr;
      final currentBalance = balance;
      final canWithdraw = currentBalance != null && currentBalance > 0 &&
          minimum != null && minimum > 0 && currentBalance >= minimum;
      final action = await showDialog<_DeleteAccountAction>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(t('刪除帳戶', 'Delete account')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t(
                  '刪除後，免費優惠券、積分及待確認或追蹤中的返現會作廢。',
                  'Deleting your account voids free vouchers, points, and any pending or tracked cashback.',
                )),
                Text(t('未使用的付費優惠券，請先退款或使用。',
                    'Refund or use any unused paid vouchers first.')),
                Text(t('如有可提現返現，請先提現。',
                    'Withdraw any available cashback first.')),
                if (cashbackEnabled && currentBalance == null) ...[
                  const SizedBox(height: 12),
                  Text(t('暫時無法核對返現餘額，請先查看返現或稍後再試。',
                      'We could not check your balance. Review your cashback or try again later.')),
                ] else if (cashbackEnabled && currentBalance != null && currentBalance > 0) ...[
                  const SizedBox(height: 12),
                  Text(t('可提現餘額：${formatHkd(currentBalance)}',
                      'Available cashback: ${formatHkd(currentBalance)}')),
                  if (minimum != null && currentBalance < minimum)
                    Text(t('尚未達到 ${formatHkd(minimum)} 提現門檻。',
                        'Below the ${formatHkd(minimum)} withdrawal minimum.')),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(t('取消', 'Cancel')),
            ),
            if (cashbackEnabled && (currentBalance == null || currentBalance > 0))
              TextButton(
                onPressed: () => Navigator.pop(dialog, canWithdraw
                    ? _DeleteAccountAction.withdraw
                    : _DeleteAccountAction.reviewCashback),
                child: Text(canWithdraw
                    ? t('去提現', 'Withdraw cashback')
                    : t('查看返現', 'Review cashback')),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, _DeleteAccountAction.confirm),
              child: Text(t('繼續刪除', 'Continue to delete')),
            ),
          ],
        ),
      );
      if (!mounted || !widget.api.isLoggedIn) return;
      switch (action) {
        case _DeleteAccountAction.withdraw:
          await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => WithdrawScreen(
              api: widget.api,
              balance: currentBalance,
              minWithdrawHkd: minimum!,
              dailyWithdrawLimitHkd: dailyLimit ?? CashbackLimits.dailyWithdrawLimitHkd,
            ),
          ));
          return;
        case _DeleteAccountAction.reviewCashback:
          await Navigator.of(context).pushNamed('/cashback');
          return;
        case _DeleteAccountAction.confirm:
          break;
        case null:
          return;
      }
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(t('確認刪除帳戶？', 'Confirm account deletion?')),
          content: Text(t('提交後，你將無法再登入此帳戶。',
              'You will no longer be able to sign in to this account.')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialog).colorScheme.error,
                foregroundColor: Theme.of(dialog).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(t('確認刪除', 'Confirm deletion')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || !widget.api.isLoggedIn) return;
      await widget.api.post('/delete-account', body: {});
      await widget.api.clearToken();
      if (mounted) widget.onLogout();
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.status == 409) {
        await _showDeletionBlocker(error);
      } else {
        showCgToast(context, context.tr('未能刪除帳戶，請重試。', 'Could not delete your account. Try again.'));
      }
    } catch (_) {
      if (mounted) {
        showCgToast(context, context.tr('未能刪除帳戶，請重試。', 'Could not delete your account. Try again.'));
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _showDeletionBlocker(ApiException error) async {
    final t = context.tr;
    final english = switch (error.code) {
      'unused_paid_voucher' => 'Refund or use any unused paid vouchers first.',
      'payment_in_flight' => 'Cancel or pay for the pending order in My orders.',
      'refund_in_flight' => 'Check the refund in My orders. Delete your account once the refund is complete.',
      'withdrawal_in_flight' => 'Check your withdrawal history. Delete your account once the withdrawal is complete.',
      'withdrawable_cashback' => 'Withdraw your available cashback first.',
      'withdrawal_unreconciled' => 'Give support the withdrawal reference so they can reconcile the payment.',
      'cashback_adjustment' => 'Give support the cashback reference so they can reconcile the balance.',
      'merchant_application' => 'Wait for your merchant application decision or ask support to withdraw it.',
      'active_shop' => 'Close the shop in the merchant dashboard or ask support to arrange a transfer.',
      'unsettled_merchant_funds' => 'Review the funds in the merchant dashboard. Delete your account after settlement.',
      'merchant_orders' => 'Complete or refund outstanding orders in the merchant dashboard.',
      'admin_role' => 'Transfer and remove this account’s administrator access in admin settings.',
      _ => error.message,
    };
    final hasOrder = const {'unused_paid_voucher', 'payment_in_flight', 'refund_in_flight'}.contains(error.code);
    final hasWithdrawal = cashbackEnabled && error.code == 'withdrawable_cashback';
    final hasHistory = error.code == 'withdrawal_in_flight';
    final navigate = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('暫時無法刪除帳戶', 'Can’t delete account yet')),
        content: Text(t(error.message, english)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t('關閉', 'Close')),
          ),
          if (hasOrder || hasWithdrawal || hasHistory)
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(hasOrder
                  ? t('查看訂單', 'View orders')
                  : hasWithdrawal
                      ? t('去提現', 'Withdraw cashback')
                      : t('查看提現紀錄', 'View withdrawal history')),
            ),
        ],
      ),
    );
    if (navigate == true && mounted && widget.api.isLoggedIn) {
      if (hasOrder) {
        await Navigator.of(context).pushNamed('/orders');
      } else {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => hasWithdrawal
              ? WithdrawScreen(api: widget.api)
              : WithdrawalHistoryScreen(api: widget.api),
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final language = LanguageScope.of(context);
    final t = context.tr;
    final draft = language.draft;
    return Scaffold(
      appBar: AppBar(title: Text(t('設置','Settings'))),
      body: Stack(children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: [
                Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: CgColors.cardBorder),
                  ),
                  child: Column(
                    children: [
                      ListTile(
                          leading: const Icon(Icons.language_outlined,
                              color: CgColors.primary),
                          title: Text(t('語言', 'Languages')),
                          subtitle: Text((draft ?? language.english)
                              ? 'English'
                              : '繁體中文'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () =>
                              setState(() => language.draft = language.english)),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.help_outline,
                            color: CgColors.primary),
                        title: Text(t('新手指南 / 常見問題', 'Guide and FAQs')),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).pushNamed('/guide'),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.info_outline,
                            color: CgColors.primary),
                        title: Text(t('關於 Coupon GO!', 'About Coupon GO!')),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const CouponGoAboutScreen())),
                      ),
                    ],
                  ),
                ),
                if (widget.api.isLoggedIn && !publicTrial) ...[
                  const SizedBox(height: 12),
                  Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: CgColors.cardBorder),
                    ),
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.logout,
                              color: CgColors.primary),
                          title: Text(t('登出', 'Log out'),
                              style: const TextStyle(color: CgColors.primary)),
                          onTap: () async {
                            await widget.api.clearToken();
                            if (mounted) widget.onLogout();
                          },
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: Icon(Icons.delete_outline,
                              color: Theme.of(context).colorScheme.error),
                          title: Text(t('刪除帳戶', 'Delete account'),
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error)),
                          enabled: !_deleting,
                          onTap: _deleting ? null : _deleteAccount,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      if (draft != null) ...[
        ModalBarrier(color: Colors.black38, dismissible: true,
          onDismiss: () => setState(() => language.draft = null)),
        Align(alignment: Alignment.bottomCenter, child: Material(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
          child: SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final english in [true,false]) ListTile(
              title: Text(english ? 'English' : '繁體中文'),
              trailing: Icon(draft == english ? Icons.radio_button_checked : Icons.radio_button_off),
              onTap: () => setState(() => language.draft = english)),
            Padding(padding: const EdgeInsets.all(12), child: FilledButton(
              onPressed: () async { await language.commit(draft); if (mounted) setState(() {}); },
              child: Text(t('提交','Submit')))),
          ])),
        )),
      ],
      ]),
    );
  }
}

/// Legal document links will be shown only when real published documents are available.
class CouponGoAboutScreen extends StatelessWidget {
  const CouponGoAboutScreen({super.key});

  Widget _featurePill(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF6F0),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFFE8DFD3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: CgColors.primary),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Color(0xFF3E322B),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('關於 Coupon GO!', 'About Coupon GO!'))),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: [
                Container(
                  key: const ValueKey('about-brand-hero'),
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: CgColors.cardBorder),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x0A2B1D16),
                        blurRadius: 16,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFBF4),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFFF0C96B),
                                width: 1.8,
                              ),
                            ),
                            child: Image.asset(
                              'assets/images/img_logo_cropped.png',
                              cacheWidth: 180,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const Icon(
                                Icons.pets_rounded,
                                color: CgColors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const CgBrandWordmark(
                                  tone: CgBrandTone.onSurface,
                                  fontSize: 20,
                                  showHkBadge: true,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  context.tr(
                                    '香港本地餐飲、團購套餐及生活優惠通行證',
                                    'Hong Kong Local Dining, Set-Meal & Lifestyle Pass',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: CgColors.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _featurePill(
                            Icons.place_outlined,
                            context.tr('全港 15 大熱門商圈', '15 HK Districts'),
                          ),
                          _featurePill(
                            Icons.fact_check_outlined,
                            context.tr('1823 公眾假期透明加一', 'Transparent HK Holiday Fees'),
                          ),
                          _featurePill(
                            Icons.qr_code_2_rounded,
                            context.tr('Live Pass 動態核銷碼', 'Live Pass Dynamic QR'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: CgColors.cardBorder),
                  ),
                  child: ListTile(
                    title: Text(context.tr('開源授權', 'Open source licenses')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => showLicensePage(
                        context: context, applicationName: 'Coupon GO!'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Guide + FAQ (local, behaviour-based).
class GuideScreen extends StatefulWidget {
  const GuideScreen({super.key, this.api});

  final ApiClient? api;

  @override
  State<GuideScreen> createState() => _GuideScreenState();
}

class _GuideScreenState extends State<GuideScreen> {
  String _faqQuery = '';
  String _topic = 'all';

  Future<void> _openFaqSearch() async {
    var draft = _faqQuery;
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('搜尋常見問題', 'Search FAQs')),
        content: TextFormField(
          initialValue: draft,
          onChanged: (value) => draft = value,
          autofocus: true,
          decoration: InputDecoration(
            hintText: context.tr(
                '輸入關鍵字（如 QR、積分、退款）', 'Keyword (e.g. QR, points)'),
          ),
          onFieldSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: Text(context.tr('清除', 'Clear')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, draft),
            child: Text(context.tr('搜尋', 'Search')),
          ),
        ],
      ),
    );
    if (res != null && mounted) {
      setState(() => _faqQuery = res);
    }
  }

  String _qrLifetime(BuildContext context, int seconds) => seconds % 60 == 0
      ? context.tr('兌換碼最長有效期：${seconds ~/ 60} 分鐘。',
          'Maximum code lifetime: ${seconds ~/ 60} min.')
      : context.tr('兌換碼最長有效期：$seconds 秒。',
          'Maximum code lifetime: $seconds sec.');

  static const _faqs = [
    (
      '如何領取優惠券？', 'How do I claim a coupon?',
      '在首頁或優惠券詳情點「立即領取」，優惠券便會存入 Q Wallet。',
      'Tap Claim on Home or the coupon details page to save it to Q Wallet.',
    ),
    (
      '如何使用優惠券？', 'How do I use a coupon?',
      '在底欄點「用券」，選擇優惠券出示 QR 碼給店員掃描。',
      'Open Use coupons, then show your coupon’s QR code to the staff.',
    ),
    (
      '積分可以怎樣用？', 'What are points for?',
      '在 Q Wallet 查看積分餘額及可兌換的優惠。',
      'Check Q Wallet for your points balance and available rewards.',
    ),
    (
      'QR 碼有效期多久？', 'How long is the QR code valid?',
      '以出示頁上的倒數為準；到期後請重新出示。',
      'Use the countdown on the code screen. Show a fresh code if it expires.',
    ),
    (
      '商戶如何發券？', 'How do merchants issue coupons?',
      '切換到企業版，填寫優惠資料，檢查並提交審核。',
      'Switch to the business workspace, enter the offer details, and submit them for review.',
    ),
    (
      '忘記密碼怎麼辦？', 'What if I forget my password?',
      '在登入頁選擇「忘記密碼」，以電郵驗證碼重設。',
      'Select Forgot password on the login screen and use the code sent to your email.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final config = widget.api?.appConfig;
    if (config == null) return _guide(context, const AppConfig());
    return ValueListenableBuilder<AppConfig>(
      valueListenable: config,
      builder: (context, rules, _) => _guide(context, rules),
    );
  }

  Widget _stepRow(IconData icon, int step, String title) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: CgColors.primary,
                shape: BoxShape.circle,
              ),
              child: Text(
                '$step',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Icon(icon, size: 18, color: CgColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );

  Widget _guide(BuildContext context, AppConfig rules) {
    final query = _faqQuery.trim().toLowerCase();
    var filtered = _faqs.toList();
    if (_topic != 'all') {
      filtered = switch (_topic) {
        'use' => [_faqs[0], _faqs[1]],
        'points' => [_faqs[2]],
        'qr' => [_faqs[3]],
        'account' => [_faqs[4], _faqs[5]],
        _ => filtered,
      };
    }
    if (query.isNotEmpty) {
      filtered = filtered
          .where((item) =>
              item.$1.toLowerCase().contains(query) ||
              item.$2.toLowerCase().contains(query) ||
              item.$3.toLowerCase().contains(query) ||
              item.$4.toLowerCase().contains(query))
          .toList();
    }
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
        title: Text(context.tr('新手指南 / 常見問題', 'Guide and FAQs'),
            style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            key: const ValueKey('guide-faq-search'),
            tooltip: context.tr('搜尋常見問題', 'Search FAQs'),
            icon: const Icon(Icons.search_rounded),
            onPressed: _openFaqSearch,
          ),
        ],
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
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.tr('消費三步', 'Three steps to use an offer'),
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 16)),
                      const SizedBox(height: 8),
                      _stepRow(Icons.search_rounded, 1,
                          context.tr('1. 搜尋或瀏覽優惠券', '1. Find a coupon')),
                      _stepRow(Icons.local_offer_outlined, 2,
                          context.tr('2. 領取存入 Q Wallet', '2. Claim it in Q Wallet')),
                      _stepRow(Icons.qr_code_2_rounded, 3,
                          context.tr('3. 到店出示 QR 碼核銷', '3. Show the QR code in store')),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(context.tr('常見問題', 'FAQs'),
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 16)),
                  ),
                  if (query.isNotEmpty)
                    InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => setState(() => _faqQuery = ''),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        child: Text(
                          context.tr('「$_faqQuery」✕', '"$_faqQuery" ✕'),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: CgColors.primary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                key: const ValueKey('guide-faq-topics'),
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (id, zh, en) in const [
                    ('all', '全部', 'All'),
                    ('use', '領取與用券', 'Claim & Use'),
                    ('points', '積分', 'Points'),
                    ('qr', 'QR 碼', 'QR Code'),
                    ('account', '商戶與帳戶', 'Merchant & Account'),
                  ])
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => setState(() => _topic = id),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 11, vertical: 5),
                        decoration: BoxDecoration(
                          color: _topic == id
                              ? CgColors.primary
                              : Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: _topic == id
                                ? CgColors.primary
                                : const Color(0xFFEDE2DF),
                          ),
                        ),
                        child: Text(
                          context.tr(zh, en),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _topic == id
                                ? Colors.white
                                : CgColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (filtered.isEmpty)
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFEDE2DF)),
                  ),
                  child: Column(
                    children: [
                      Text(
                        context.tr('找不到相關問題', 'No matching FAQs'),
                        style: const TextStyle(
                            color: CgColors.textSecondary,
                            fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () => setState(() {
                          _faqQuery = '';
                          _topic = 'all';
                        }),
                        child: Text(context.tr('清除搜尋', 'Clear search')),
                      ),
                    ],
                  ),
                )
              else
                Card(
                  elevation: 0,
                  color: Colors.white,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Color(0xFFEDE2DF)),
                  ),
                  child: Column(
                    children: [
                      for (final item in filtered)
                        ExpansionTile(
                          title: Text(context.tr(item.$1, item.$2),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          children: [
                            ListTile(title: Text(context.tr(item.$3, item.$4))),
                            if (item == _faqs[2]) ...[
                              if (rules.pointsClaim case final points?)
                                ListTile(
                                    title: Text(context.tr('領券 +$points 積分',
                                        'Claiming a coupon: +$points points'))),
                              if (rules.pointsRedeem case final points?)
                                ListTile(
                                    title: Text(context.tr('核銷 +$points 積分',
                                        'Redeeming a coupon: +$points points'))),
                              if (rules.pointsReview case final points?)
                                ListTile(
                                    title: Text(context.tr('合資格評價 +$points 積分',
                                        'Eligible review: +$points points'))),
                            ],
                            if (item == _faqs[3] && rules.qrTtlSeconds != null)
                              ListTile(
                                  title: Text(
                                      _qrLifetime(context, rules.qrTtlSeconds!))),
                          ],
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              Container(
                key: const ValueKey('guide-ask-qbot'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF8E8),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFF0D9A7)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.auto_awesome_rounded,
                        size: 20, color: Color(0xFF8A5300)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.tr(
                            '仲有疑問？直接問 Q 仔幫手', 'Still have questions? Ask QBot'),
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF704200),
                        ),
                      ),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(84, 38),
                        shape: const StadiumBorder(),
                        backgroundColor: Colors.white,
                      ),
                      onPressed: () =>
                          Navigator.of(context).pushNamed('/qbot'),
                      child: Text(context.tr('問 Q 仔', 'Ask QBot')),
                    ),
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
