import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../api_client.dart';
import '../language.dart';
import '../theme.dart';
import '../widgets/widgets.dart';

/// Q Point 商城（對齊概念圖 1）：頂部積分卡、精選輪播、搜尋、分類圖標、排序篩選與獎賞網格。
class PointsMallScreen extends StatelessWidget {
  const PointsMallScreen({super.key, required this.api});
  final ApiClient api;
  @override
  Widget build(BuildContext context) =>
      ApiSessionView(api: api, child: _MallBody(api: api));
}

class _MallBody extends StatefulWidget {
  const _MallBody({required this.api});
  final ApiClient api;
  @override
  State<_MallBody> createState() => _PointsMallScreenState();
}

class _PointsMallScreenState extends State<_MallBody> {
  int _generation = 0;
  final _searchCtrl = TextEditingController();
  final _pageCtrl = PageController();
  Timer? _searchDebounce;
  Timer? _bannerTimer;

  int? _balance;
  List<Map<String, dynamic>> _featured = [];
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;
  String _category = 'all';
  String _sort = 'recommended';
  bool _affordableOnly = false;
  int _bannerPage = 0;

  static const _categories = [
    ('all', '全部獎賞', 'All', Icons.grid_view_rounded),
    ('food', '美食飲品', 'Food', Icons.local_cafe_outlined),
    ('digital', '數碼電子', 'Tech', Icons.headphones_outlined),
    ('home', '家電生活', 'Home', Icons.kitchen_outlined),
    ('voucher', '品牌禮券', 'Vouchers', Icons.card_giftcard_outlined),
    ('auto', '汽車出行', 'Auto', Icons.directions_car_outlined),
  ];

  static const _sorts = [
    ('recommended', '推薦', 'Featured'),
    ('points_asc', '積分由低至高', 'Low to high'),
    ('newest', '最新上架', 'Newest'),
    ('ending_soon', '即將完結', 'Ending soon'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
    final isTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (!isTest) {
      _bannerTimer = Timer.periodic(const Duration(milliseconds: 4500), (_) {
        if (!mounted || _featured.length <= 1 || !_pageCtrl.hasClients) return;
        final next = (_bannerPage + 1) % _featured.length;
        _pageCtrl.animateToPage(
          next,
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
        );
      });
    }
  }

  @override
  void dispose() {
    _bannerTimer?.cancel();
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _searchDebounce?.cancel();
    final api = widget.api;
    final generation = ++_generation;
    final session = api.sessionRevision;
    bool current() =>
        mounted &&
        generation == _generation &&
        identical(widget.api, api) &&
        api.sessionRevision == session;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await api.pointsMall(
        category: _category,
        q: _searchCtrl.text,
        sort: _sort,
      );
      if (!current()) return;
      final bal = data['balance'];
      setState(() {
        _balance = bal is int ? bal : null;
        _featured = ((data['featured'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _items = ((data['items'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } on ApiException catch (e) {
      if (current()) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    } catch (_) {
      if (current()) {
        setState(() {
          _error = '未能載入 Q Point 商城，請重試';
          _loading = false;
        });
      }
    }
  }

  String _fmtPts(int? v) {
    if (v == null) return '—';
    final s = v.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  Future<void> _openOrders([int? orderId]) async {
    if (!widget.api.isLoggedIn) {
      showCgToast(context, context.tr('請先登錄查看兌換記錄', 'Please sign in to view orders'));
      return;
    }
    final api = widget.api;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ApiSessionView(
          api: api, child: _MallOrdersScreen(api: api, orderId: orderId)),
    ));
  }

  Future<void> _openItemSheet(Map<String, dynamic> item) async {
    final cost = (item['points_cost'] as num?)?.toInt() ?? 0;
    var stock = (item['stock_left'] as num?)?.toInt() ?? 0;
    final title = context.tr(
        '${item['title'] ?? ''}', '${item['title_en'] ?? item['title'] ?? ''}');
    final shortfall = cost - (_balance ?? cost);
    final api = widget.api;
    final session = api.sessionRevision;
    bool current() =>
        mounted && identical(widget.api, api) && session == api.sessionRevision;
    Widget sessionSurface(BuildContext surface, WidgetBuilder builder) =>
        ListenableBuilder(
            listenable: api,
            builder: (_, __) {
              if (current()) return builder(surface);
              return SafeArea(
                  child: Center(
                      child: TextButton(
                onPressed: () => Navigator.pop(surface),
                child: Text(surface.tr('登入狀態已變更，關閉', 'Sign-in changed. Close')),
              )));
            });
    bool busy = false;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheet) => sessionSurface(
          sheet,
          (ctx) => StatefulBuilder(
                builder: (ctx, setSheet) => SingleChildScrollView(
                    child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox(
                              width: 76,
                              height: 76,
                              child:
                                  CatalogPhoto(url: '${item['image'] ?? ''}'),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title,
                                    style: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.bold)),
                                const SizedBox(height: 4),
                                Text('${item['subtitle'] ?? ''}',
                                    style: const TextStyle(
                                        color: CgColors.textSecondary,
                                        fontSize: 13)),
                                const SizedBox(height: 6),
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 4,
                                  children: [
                                    const Icon(Icons.monetization_on,
                                        size: 18, color: Color(0xFFE5A910)),
                                    const SizedBox(width: 4),
                                    Text('${_fmtPts(cost)} Q Point',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 16,
                                            color: CgColors.primary)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            backgroundColor: CgColors.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24)),
                          ),
                          onPressed: busy || stock <= 0 || shortfall > 0
                              ? null
                              : () async {
                                  if (!current()) {
                                    Navigator.pop(ctx);
                                    return;
                                  }
                                  if (!widget.api.isLoggedIn) {
                                    Navigator.pop(ctx);
                                    showCgToast(
                                        context,
                                        context.tr(
                                            '請先登錄後兌換獎賞', 'Sign in to redeem'));
                                    return;
                                  }
                                  setSheet(() => busy = true);
                                  try {
                                    final res = await api.redeemMallItem(
                                        (item['id'] as num).toInt());
                                    if (!mounted || !current()) return;
                                    _load();
                                    if (!ctx.mounted ||
                                        ModalRoute.of(ctx)?.isCurrent != true) {
                                      return;
                                    }
                                    Navigator.pop(ctx);
                                    final orderId = res['order']?['id'];
                                    final code =
                                        res['order']?['redemption_code'] ?? '';
                                    showDialog(
                                      context: context,
                                      builder: (dialog) => sessionSurface(
                                          dialog,
                                          (d) => AlertDialog(
                                                scrollable: true,
                                                title: Text(
                                                    d.tr('兌換成功', 'Redeemed')),
                                                content: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(title),
                                                    const SizedBox(height: 8),
                                                    Text(
                                                        '${d.tr('兌換碼', 'Code')}: $code',
                                                        style: const TextStyle(
                                                            fontWeight:
                                                                FontWeight.bold,
                                                            fontSize: 16,
                                                            color: CgColors
                                                                .primary)),
                                                  ],
                                                ),
                                                actions: [
                                                  TextButton.icon(
                                                    onPressed: () {
                                                      if (!current()) return;
                                                      Clipboard.setData(
                                                          ClipboardData(
                                                              text: '$code'));
                                                      showCgToast(
                                                          d,
                                                          d.tr('已複製兌換碼',
                                                              'Code copied'));
                                                    },
                                                    icon: const Icon(Icons.copy,
                                                        size: 16),
                                                    label: Text(d.tr(
                                                        '複製兌換碼', 'Copy code')),
                                                  ),
                                                  if (orderId is int)
                                                    TextButton(
                                                        onPressed: () {
                                                          Navigator.pop(d);
                                                          if (current()) {
                                                            _openOrders(
                                                                orderId);
                                                          }
                                                        },
                                                        child: Text(d.tr(
                                                            '查看這筆兌換',
                                                            'View this order'))),
                                                  TextButton(
                                                    onPressed: () =>
                                                        Navigator.pop(d),
                                                    child:
                                                        Text(d.tr('確定', 'OK')),
                                                  ),
                                                ],
                                              )),
                                    );
                                  } catch (error) {
                                    if (!mounted || !current()) return;
                                    final message = error is ApiException
                                        ? error.message
                                        : context.tr('連線未完成，請核對兌換記錄。',
                                            'Connection interrupted. Check your orders.');
                                    final soldOut = message.contains('已換罄');
                                    if (soldOut) _load();
                                    if (!ctx.mounted ||
                                        ModalRoute.of(ctx)?.isCurrent != true) {
                                      return;
                                    }
                                    setSheet(() {
                                      busy = false;
                                      if (soldOut) stock = 0;
                                    });
                                    showCgToast(context, message);
                                  }
                                },
                          child: busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : Text(
                                  stock <= 0
                                      ? context.tr('已換罄', 'Sold out')
                                      : shortfall > 0
                                          ? context.tr('尚差 $shortfall 分',
                                              '$shortfall more points needed')
                                          : context.tr('立即兌換', 'Redeem now'),
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                )),
              )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final affordableCount = _balance == null
        ? 0
        : _items
            .where((item) =>
                ((item['points_cost'] as num?)?.toInt() ?? 0) <= _balance!)
            .length;
    final visibleItems = (!_affordableOnly || _balance == null)
        ? _items
        : _items
            .where((item) =>
                ((item['points_cost'] as num?)?.toInt() ?? 0) <= _balance!)
            .toList();
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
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
                    8, MediaQuery.paddingOf(context).top + 4, 8, 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 880),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              tooltip: t('返回', 'Back'),
                              icon: const Icon(Icons.arrow_back_ios_new,
                                  color: Colors.white, size: 20),
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                            Expanded(
                              child: Text(
                                t('Q Point 商城', 'Q Point Mall'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800),
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('mall-ask-qbot-btn'),
                              tooltip: t('問 Q仔換領推薦', 'Ask Q仔 for reward picks'),
                              icon: const Icon(Icons.smart_toy_outlined,
                                  color: Colors.white, size: 21),
                              onPressed: () => Navigator.of(context).pushNamed(
                                '/qbot',
                                arguments: {
                                  'prompt': t('Q Point 商城有咩換？', 'What can I redeem in Q Point Mall?'),
                                  'local': true,
                                  'contextLabel': t('Q Point 商城', 'Q Point Mall'),
                                },
                              ),
                            ),
                            IconButton(
                              tooltip: t('兌換記錄', 'Redemption orders'),
                              icon: const Icon(Icons.receipt_long_outlined,
                                  color: Colors.white),
                              onPressed: _openOrders,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 14),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                  color: const Color(0x99F7D47A), width: 1.2),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(t('我的 Q Point', 'My Q Points'),
                                          style: const TextStyle(
                                              color: Color(0xFFFFEAB5),
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600)),
                                      const SizedBox(height: 4),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.monetization_on,
                                              color: Color(0xFFFFD54F),
                                              size: 26),
                                          const SizedBox(width: 8),
                                          Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(
                                            _fmtPts(_balance),
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 30,
                                              fontWeight: FontWeight.w800,
                                              fontFeatures: [
                                                FontFeature.tabularFigures()
                                              ],
                                            ),
                                          ))),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                        color: const Color(0x66F7D47A)),
                                  ),
                                  child: const Icon(Icons.card_giftcard_rounded,
                                      color: Color(0xFFFFE082), size: 28),
                                ),
                              ],
                            ),
                          ),
                        ),
                    if (_balance != null && _items.isNotEmpty)
                      Builder(builder: (context) {
                        final bal = _balance!;
                        final locked = _items
                            .where((it) =>
                                ((it['points_cost'] as num?)?.toInt() ?? 0) >
                                bal)
                            .toList()
                          ..sort((a, b) =>
                              (((a['points_cost'] as num?)?.toInt() ?? 0))
                                  .compareTo(
                                      ((b['points_cost'] as num?)?.toInt() ??
                                          0)));
                        final nextItem = locked.firstOrNull;
                        final nextCost =
                            (nextItem?['points_cost'] as num?)?.toInt() ?? bal;
                        final progress = nextItem == null || nextCost <= 0
                            ? 1.0
                            : (bal / nextCost).clamp(0.05, 0.99);
                        final nextTitle = nextItem == null
                            ? ''
                            : t('${nextItem['title'] ?? ''}',
                                '${nextItem['title_en'] ?? nextItem['title'] ?? ''}');
                        return Container(
                          key: const ValueKey('mall-unlock-meter'),
                          margin: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.18)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                nextItem == null
                                    ? t('已解鎖全部 $affordableCount 款心水獎賞',
                                        'All $affordableCount rewards unlocked')
                                    : t(
                                        '已解鎖 $affordableCount 款 · 再賺 ${_fmtPts(nextCost - bal)} 分換「$nextTitle」',
                                        '$affordableCount unlocked · ${_fmtPts(nextCost - bal)} more pts for $nextTitle',
                                      ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFFFFEAB5),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 5),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: progress,
                                  minHeight: 4.5,
                                  backgroundColor:
                                      Colors.white.withValues(alpha: 0.2),
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                          Color(0xFFFFD54F)),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    if (_featured.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 64 + MediaQuery.textScalerOf(context).scale(60),
                        child: PageView.builder(
                          controller: _pageCtrl,
                          onPageChanged: (i) => setState(() => _bannerPage = i),
                          itemCount: _featured.length,
                          itemBuilder: (_, idx) {
                            final f = _featured[idx];
                            return Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: InkWell(
                                onTap: () => _openItemSheet(f),
                                borderRadius: BorderRadius.circular(16),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF230C0C),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: FractionallySizedBox(
                                          widthFactor: 0.72,
                                          heightFactor: 1.0,
                                          child: CatalogPhoto(
                                              key: ValueKey(f['id']),
                                              url: '${f['image'] ?? ''}'),
                                        ),
                                      ),
                                      Container(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: [
                                              const Color(0xFF230C0C),
                                              const Color(0xFF230C0C)
                                                  .withValues(alpha: 0.94),
                                              const Color(0xFF230C0C)
                                                  .withValues(alpha: 0.42),
                                              Colors.transparent,
                                            ],
                                            stops: const [0.0, 0.34, 0.62, 1.0],
                                            begin: Alignment.centerLeft,
                                            end: Alignment.centerRight,
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 16, vertical: 12),
                                        child: Align(
                                          alignment: Alignment.centerLeft,
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                                maxWidth: 260),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Text(
                                                  t('${f['title'] ?? ''}',
                                                      '${f['title_en'] ?? f['title'] ?? ''}'),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 17,
                                                      fontWeight:
                                                          FontWeight.bold),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  '${_fmtPts((f['points_cost'] as num?)?.toInt())} Q Point',
                                                  maxLines: 1, overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                      color: Color(0xFFFFD54F),
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600),
                                                ),
                                                const SizedBox(height: 8),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 12,
                                                      vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        const Color(0xFFF6E3B4),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            14),
                                                  ),
                                                  child: Text(
                                                    t('立即兌換 >', 'Redeem >'),
                                                    style: const TextStyle(
                                                        color:
                                                            Color(0xFF5A2E00),
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.bold),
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
                            );
                          },
                        ),
                      ),
                      if (_featured.length > 1) ...[
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var i = 0; i < _featured.length; i++)
                              Container(
                                width: i == _bannerPage ? 14 : 6,
                                height: 6,
                                margin: const EdgeInsets.symmetric(horizontal: 3),
                                decoration: BoxDecoration(
                                  color: i == _bannerPage
                                      ? Colors.white
                                      : Colors.white54,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ],
                    ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                    child: Column(
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: [
                              BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.05),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2)),
                            ],
                          ),
                          child: TextField(
                            controller: _searchCtrl,
                            onChanged: (_) {
                              _generation++;
                              setState(() {});
                              _searchDebounce?.cancel();
                              _searchDebounce = Timer(
                                  const Duration(milliseconds: 300), _load);
                            },
                            decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.search,
                                  color: CgColors.textSecondary),
                              suffixIcon: _searchCtrl.text.isNotEmpty
                                  ? IconButton(
                                      tooltip: t('清除搜尋', 'Clear search'),
                                      icon: const Icon(Icons.close,
                                          size: 18,
                                          color: CgColors.textSecondary),
                                      onPressed: () {
                                        _searchCtrl.clear();
                                        setState(() {});
                                        _load();
                                      },
                                    )
                                  : null,
                              hintText: t('搜尋心水獎賞', 'Search rewards'),
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 12),
                            ),
                          ),
                        ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 62 + MediaQuery.textScalerOf(context).scale(20),
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _categories.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (_, idx) {
                          final (key, zh, en, icon) = _categories[idx];
                          final active = _category == key;
                          return InkWell(
                            onTap: () {
                              if (_category == key) return;
                              setState(() => _category = key);
                              _load();
                            },
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              width: 20 + MediaQuery.textScalerOf(context).scale(52),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: active ? CgColors.primary : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                    color: active
                                        ? CgColors.primary
                                        : const Color(0xFFEDE2DF)),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(icon,
                                      size: 24,
                                      color: active
                                          ? Colors.white
                                          : CgColors.primary),
                                  const SizedBox(height: 6),
                                  Text(
                                    t(zh, en),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: active
                                            ? Colors.white
                                            : CgColors.textPrimary),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 20 + MediaQuery.textScalerOf(context).scale(20),
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          if (_balance != null)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                key: const ValueKey('mall-affordable-only'),
                                label: Text(t('我夠分換 ($affordableCount)',
                                    'Can redeem ($affordableCount)')),
                                selected: _affordableOnly,
                                showCheckmark: false,
                                backgroundColor: Colors.white,
                                selectedColor: const Color(0xFF176836),
                                shape: StadiumBorder(
                                  side: BorderSide(
                                    color: _affordableOnly
                                        ? const Color(0xFF176836)
                                        : const Color(0xFFB3E2C7),
                                  ),
                                ),
                                labelStyle: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  color: _affordableOnly
                                      ? Colors.white
                                      : const Color(0xFF116435),
                                ),
                                onSelected: (_) => setState(
                                    () => _affordableOnly = !_affordableOnly),
                              ),
                            ),
                          for (final (key, zh, en) in _sorts)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(t(zh, en)),
                                selected: _sort == key,
                                showCheckmark: false,
                                backgroundColor: Colors.white,
                                selectedColor: CgColors.primary,
                                shape: StadiumBorder(
                                  side: BorderSide(
                                    color: _sort == key
                                        ? CgColors.primary
                                        : const Color(0xFFEDE2DF),
                                  ),
                                ),
                                labelStyle: TextStyle(
                                  fontSize: 12,
                                  fontWeight: _sort == key
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _sort == key
                                      ? Colors.white
                                      : CgColors.textPrimary,
                                ),
                                onSelected: (_) {
                                  if (_sort == key) return;
                                  setState(() => _sort = key);
                                  _load();
                                },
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
            ),
            if (_loading && _items.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: SkeletonBox(height: 220),
                ),
              )
            else if (_error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Text(_error!),
                      const SizedBox(height: 8),
                      ElevatedButton(
                          onPressed: _load, child: Text(t('重試', 'Retry'))),
                    ],
                  ),
                ),
              ),
            if (visibleItems.isEmpty && !_loading && _error == null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(36),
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
                          child: const Icon(Icons.card_giftcard_outlined,
                              size: 28, color: CgColors.primary),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _affordableOnly
                              ? t('現有積分暫未解鎖心水獎賞，逛逛全部看看',
                                  'More points needed for current rewards')
                              : t('暫時沒有符合條件的獎賞', 'No matching rewards'),
                          style: const TextStyle(
                            color: CgColors.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_affordableOnly) ...[
                          const SizedBox(height: 10),
                          OutlinedButton(
                            onPressed: () =>
                                setState(() => _affordableOnly = false),
                            child: Text(t('查看全部獎賞', 'View all rewards')),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            if (visibleItems.isNotEmpty)
              SliverLayoutBuilder(
                key: const ValueKey('mall-results'),
                builder: (context, constraints) {
                  final hPad = ((constraints.crossAxisExtent - 880) / 2)
                      .clamp(14.0, double.infinity);
                  final usable = constraints.crossAxisExtent - hPad * 2;
                  final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                  final cols = ((usable + 12) / (160 * scale + 12)).floor().clamp(1, 3);
                  final cardWidth = (usable - (cols - 1) * 12) / cols;
                  final baseText = _balance != null ? 124 : 98;
                  final cardExtent = (cardWidth * 0.72).ceilToDouble() +
                      (baseText * scale).ceilToDouble();
                  return SliverPadding(
                    padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 24),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        mainAxisExtent: cardExtent,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final item = visibleItems[index];
                          final badge = '${item['badge'] ?? ''}';
                          final cost =
                              (item['points_cost'] as num?)?.toInt() ?? 0;
                          final bal = _balance;
                          final ready = bal != null && bal >= cost;
                          return RepaintBoundary(
                            child: CgHoverSurface(
                              borderRadius: BorderRadius.circular(16),
                              child: Card(
                                margin: EdgeInsets.zero,
                                elevation: 0,
                                color: Colors.white,
                                clipBehavior: Clip.antiAlias,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: BorderSide(
                                      color: ready
                                          ? const Color(0xFFBBE4CC)
                                          : const Color(0xFFEDE2DF)),
                                ),
                                child: InkWell(
                                  onTap: () => _openItemSheet(item),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            CatalogPhoto(
                                                key: ValueKey(item['id']),
                                                url: '${item['image'] ?? ''}'),
                                            Positioned(
                                              left: 0,
                                              right: 0,
                                              bottom: 0,
                                              height: 36,
                                              child: IgnorePointer(
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      begin:
                                                          Alignment.topCenter,
                                                      end: Alignment
                                                          .bottomCenter,
                                                      colors: [
                                                        Colors.transparent,
                                                        Colors.black.withValues(
                                                            alpha: 0.22),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            if (badge.isNotEmpty)
                                              Positioned(
                                                top: 8,
                                                right: 8,
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 8,
                                                      vertical: 3),
                                                  decoration: BoxDecoration(
                                                    gradient:
                                                        const LinearGradient(
                                                      colors: [
                                                        Color(0xFFD93440),
                                                        Color(0xFFB3222D)
                                                      ],
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            999),
                                                  ),
                                                  child: Text(
                                                    badge,
                                                    style: const TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w700),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            11, 9, 11, 10),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              t('${item['title'] ?? ''}',
                                                  '${item['title_en'] ?? item['title'] ?? ''}'),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: CgColors.textPrimary),
                                            ),
                                            const SizedBox(height: 6),
                                            Row(
                                              children: [
                                                const Icon(
                                                    Icons.monetization_on,
                                                    size: 16,
                                                    color: Color(0xFFE5A910)),
                                                const SizedBox(width: 4),
                                                Expanded(
                                                  child: Text(
                                                    _fmtPts(cost),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: CgColors.primary,
                                                      fontSize: 15.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      fontFeatures: [
                                                        FontFeature
                                                            .tabularFigures()
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                if (ready)
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 7,
                                                        vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                          0xFFE6F5EC),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              999),
                                                    ),
                                                    child: Text(
                                                      t('✓ 積分足夠', '✓ Ready'),
                                                      style: const TextStyle(
                                                          color:
                                                              Color(0xFF176836),
                                                          fontSize: 10,
                                                          fontWeight:
                                                              FontWeight.w700),
                                                    ),
                                                  )
                                                else
                                                  Text(
                                                    t('剩 ${item['stock_left'] ?? 0}',
                                                        '${item['stock_left'] ?? 0} left'),
                                                    style: const TextStyle(
                                                        color: CgColors
                                                            .textSecondary,
                                                        fontSize: 10.5),
                                                  ),
                                              ],
                                            ),
                                            if (bal != null &&
                                                !ready &&
                                                cost > 0) ...[
                                              const SizedBox(height: 5),
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: ClipRRect(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              999),
                                                      child:
                                                          LinearProgressIndicator(
                                                        value: (bal / cost)
                                                            .clamp(0.05, 0.98),
                                                        minHeight: 3.5,
                                                        backgroundColor:
                                                            const Color(
                                                                0xFFF3ECEA),
                                                        valueColor:
                                                            const AlwaysStoppedAnimation<
                                                                Color>(
                                                          Color(0xFFE5A910),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 5),
                                                  Text(
                                                    t('差 ${_fmtPts(cost - bal)}',
                                                        '-${_fmtPts(cost - bal)}'),
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Color(0xFF8A5300),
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
                        },
                        childCount: visibleItems.length,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _MallOrdersScreen extends StatefulWidget {
  const _MallOrdersScreen({required this.api, this.orderId});
  final int? orderId;
  final ApiClient api;

  @override
  State<_MallOrdersScreen> createState() => _MallOrdersScreenState();
}

class _MallOrdersScreenState extends State<_MallOrdersScreen> {
  List<Map<String, dynamic>> _orders = [];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  int _generation = 0;
  Future<void> _load() async {
    final api = widget.api;
    setState(() {
      _loading = true;
      _failed = false;
    });
    final generation = ++_generation;
    final session = api.sessionRevision;
    bool current() =>
        mounted &&
        identical(api, widget.api) &&
        generation == _generation &&
        session == api.sessionRevision;
    try {
      final data = await api.mallOrders();
      if (!current()) return;
      setState(() {
        _orders = ((data['orders'] as List?) ?? const [])
            .whereType<Map>()
            .where(
                (row) => widget.orderId == null || row['id'] == widget.orderId)
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (_) {
      if (current()) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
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
        title: Text(
          t('兌換記錄', 'Mall Orders'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: _loading
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: const [
                SkeletonBox(height: 88),
                SizedBox(height: 10),
                SkeletonBox(height: 88),
              ],
            )
          : _failed ? Center(child: TextButton(
              onPressed: _load, child: Text(t('重新載入兌換記錄', 'Reload orders'))))
          : _orders.isEmpty
              ? Center(
                  child: Text(
                    t('暫無商城兌換記錄', 'No mall orders yet'),
                    style: const TextStyle(color: CgColors.textSecondary),
                  ),
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 880),
                    child: ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: _orders.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, idx) {
                        final o = _orders[idx];
                        final orderId = o['id'];
                        return Card(
                          key: ValueKey('mall-order-$orderId'),
                          elevation: 0,
                          color: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: Color(0xFFEDE2DF)),
                          ),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 6),
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: 50,
                                height: 50,
                                child: CatalogPhoto(url: '${o['image'] ?? ''}'),
                              ),
                            ),
                            title: Text(
                              '${o['title'] ?? ''}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('-${o['points_spent']} pts'),
                                if ((o['redemption_code'] ?? '').toString().isNotEmpty)
                                  Text("${t('兌換碼', 'Code')}: ${o['redemption_code']}"),
                              ],
                            ),
                            trailing: (o['redemption_code'] ?? '').toString().isEmpty ? null :
                                IconButton(
                                  tooltip: t('複製兌換碼', 'Copy code'),
                                  icon: const Icon(Icons.copy_rounded,
                                      size: 18, color: CgColors.textSecondary),
                                  onPressed: () {
                                    Clipboard.setData(ClipboardData(
                                        text: '${o['redemption_code'] ?? ''}'));
                                    showCgToast(
                                        context, t('已複製兌換碼', 'Code copied'));
                                  },
                                ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
    );
  }
}
