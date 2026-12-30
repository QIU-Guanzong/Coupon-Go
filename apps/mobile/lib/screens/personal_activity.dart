import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api_client.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../theme.dart';
import '../models.dart';
import '../widgets/widgets.dart';

enum VisitKind { coupon, shop }

class RecentVisit {
  const RecentVisit(this.kind, this.id, this.name);

  final VisitKind kind;
  final int id;
  final String name;

  WalletItem? ownedVoucher(Map<String, dynamic> details, bool signedIn) =>
      signedIn && kind == VisitKind.coupon
          ? WalletItem.forPresentation(details['presentable_wallet_item'], id)
          : null;

  Map<String, Object> toJson() => {'kind': kind.name, 'id': id, 'name': name};

  static RecentVisit? fromJson(dynamic data) {
    if (data is! Map) return null;
    final id = data['id'];
    final name = data['name'];
    final kind = switch (data['kind']) {
      'coupon' => VisitKind.coupon,
      'shop' => VisitKind.shop,
      _ => null,
    };
    if (kind == null ||
        id is! int ||
        id <= 0 ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 160) {
      return null;
    }
    return RecentVisit(kind, id, name);
  }
}

/// This device only. Isolated sessions never share history with real accounts.
class BrowsingHistory {
  static const _trialPrefix = 'coupon_trial_recent_v1_';
  static const _accountPrefix = 'coupon_account_recent_v1_';
  static Future<void>? _writes;

  static String? keyFor(Object? id) {
    if (id is! int || id <= 0) return null;
    return '${publicTrial ? _trialPrefix : _accountPrefix}$id';
  }

  static List<RecentVisit> _load(SharedPreferences prefs, String key) {
    try {
      final raw = jsonDecode(prefs.getString(key) ?? '[]');
      if (raw is List) {
        return raw
            .map(RecentVisit.fromJson)
            .whereType<RecentVisit>()
            .take(20)
            .toList();
      }
    } on FormatException {
      // A damaged local cache doesn't prevent browsing.
    }
    return [];
  }

  static Future<List<RecentVisit>> read(String key) async {
    final pending = _writes;
    if (pending != null) await pending;
    return _load(await SharedPreferences.getInstance(), key);
  }

  static Future<void> remember(String key, RecentVisit visit) {
    final prev = _writes;
    final operation = (prev ?? Future<void>.value()).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final old = _load(prefs, key);
      final retained = <RecentVisit>[
        visit,
        ...old.where((row) => row.kind != visit.kind || row.id != visit.id)
      ].take(20);
      await prefs.setString(
          key, jsonEncode(retained.map((row) => row.toJson()).toList()));
    });
    final tail = operation.then<void>((_) {}, onError: (Object _) {});
    _writes = tail;
    tail.whenComplete(() {
      if (identical(_writes, tail)) _writes = null;
    });
    return operation;
  }

  static Future<void> clearTrial() async {
    final pending = _writes;
    if (pending != null) await pending;
    final prefs = await SharedPreferences.getInstance();
    for (final key
        in prefs.getKeys().where((k) => k.startsWith(_trialPrefix)).toList()) {
      await prefs.remove(key);
    }
  }
}

String buildBrowsingHistoryPrompt(
  List<RecentVisit> rows, {
  required bool english,
}) {
  final labels = <String>[];
  for (final row in rows) {
    final clean = row.name.trim();
    if (clean.isEmpty || labels.contains(clean)) continue;
    labels.add(clean);
    if (labels.length >= 3) break;
  }
  if (labels.isEmpty) {
    return english
        ? 'What dining packages and flash deals are popular nearby?'
        : '附近有咩高性價比嘅餐飲套餐同限時優惠推薦？';
  }
  final joined = english
      ? labels.map((e) => '"$e"').join(', ')
      : labels.map((e) => '「$e」').join('、');
  return english
      ? 'I recently viewed $joined. Compare similar or better-value dining packages.'
      : '我啱啱睇過$joined，幫我比較類似或者更抵食嘅套餐優惠。';
}

PreferredSizeWidget _crimsonAppBar(String title, {List<Widget>? actions}) =>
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

class BrowsingHistoryScreen extends StatefulWidget {
  const BrowsingHistoryScreen({
    super.key,
    required this.storageKey,
    required this.api,
    required this.onOpen,
    this.load = BrowsingHistory.read,
  });

  final String storageKey;
  final ApiClient api;
  final Future<void> Function(RecentVisit) onOpen;
  final Future<List<RecentVisit>> Function(String) load;

  @override
  State<BrowsingHistoryScreen> createState() => _BrowsingHistoryScreenState();
}

class _BrowsingHistoryScreenState extends State<BrowsingHistoryScreen> {
  late Future<List<RecentVisit>> _rows = widget.load(widget.storageKey);
  bool _opening = false;
  VisitKind? _kindFilter;
  late final int _revision;

  void _identityChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _revision = widget.api.sessionRevision;
    widget.api.addListener(_identityChanged);
  }

  @override
  void dispose() {
    widget.api.removeListener(_identityChanged);
    super.dispose();
  }

  Future<void> _open(RecentVisit visit) async {
    if (_opening || _revision != widget.api.sessionRevision) return;
    setState(() => _opening = true);
    try {
      await widget.onOpen(visit);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
          context.tr('暫時無法開啟，請重試。', 'Could not open this item. Try again.'),
        )));
      }
    } finally {
      if (mounted) {
        setState(() {
          _opening = false;
          _rows = widget.load(widget.storageKey);
        });
      }
    }
  }

  Widget _historyCard(BuildContext context, RecentVisit row) => RepaintBoundary(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: CgHoverSurface(
            borderRadius: BorderRadius.circular(18),
            child: Card(
              elevation: 0,
              color: Colors.white,
              margin: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: const BorderSide(color: Color(0xFFEDE2DF)),
              ),
              child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFFFF1EF), Color(0xFFFFE5E0)],
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    row.kind == VisitKind.coupon
                        ? Icons.local_offer_outlined
                        : Icons.storefront_outlined,
                    color: CgColors.primary,
                    size: 20,
                  ),
                ),
                title: Text(row.name,
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(
                  row.kind == VisitKind.coupon
                      ? context.tr('優惠券 · 點擊查看詳情', 'Coupon · Tap to view')
                      : context.tr('商戶 · 點擊逛店', 'Store · Tap to browse'),
                  style: const TextStyle(
                      color: CgColors.textSecondary, fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right_rounded,
                    color: CgColors.textSecondary),
                onTap: _opening ? null : () => _open(row),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _crimsonAppBar(context.tr('瀏覽記錄', 'Browsing history')),
        body: _revision != widget.api.sessionRevision
            ? Center(
                child: Text(context.tr(
                    '請返回後再開啟。', 'Go back and open this page again.')))
            : FutureBuilder<List<RecentVisit>>(
                future: _rows,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(
                        child: Text(context.tr(
                            '未能載入記錄。', 'Could not load history.')));
                  }
                  final rows = snapshot.data;
                  if (rows == null) {
                    return ListView(
                      padding: const EdgeInsets.all(16),
                      children: const [
                        SkeletonBox(height: 76),
                        SizedBox(height: 10),
                        SkeletonBox(height: 76),
                      ],
                    );
                  }
                  if (rows.isEmpty) {
                    return Center(
                        child: Text(context.tr(
                            '暫時沒有瀏覽記錄。', 'No recently viewed items.')));
                  }
                  final couponCount =
                      rows.where((r) => r.kind == VisitKind.coupon).length;
                  final shopCount =
                      rows.where((r) => r.kind == VisitKind.shop).length;
                  final visibleRows = _kindFilter == null
                      ? rows
                      : rows.where((r) => r.kind == _kindFilter).toList();
                  Widget filterPill(VisitKind? kind, String label) {
                    final active = _kindFilter == kind;
                    return ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      showCheckmark: false,
                      label: Text(label),
                      selected: active,
                      selectedColor: CgColors.primary,
                      backgroundColor: Colors.white,
                      side: BorderSide(
                        color: active
                            ? CgColors.primary
                            : const Color(0xFFE6D8D5),
                      ),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: active ? Colors.white : CgColors.textPrimary,
                      ),
                      onSelected: (_) => setState(() => _kindFilter = kind),
                    );
                  }

                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: ListView(
                        padding: const EdgeInsets.all(14),
                        children: [
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFAF7F2),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: const Color(0xFFC8922A)
                                    .withValues(alpha: 0.45),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.explore_outlined,
                                    size: 16, color: Color(0xFF8A5300)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    context.tr(
                                      '猶豫緊揀邊間？交俾 Q仔按你足跡比價',
                                      'Compare similar deals from your history',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF5C3D0E),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                InkWell(
                                  key: const ValueKey('history-ask-qbot-btn'),
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: () {
                                    final en =
                                        LanguageScope.of(context).english;
                                    Navigator.of(context).pushNamed(
                                      '/qbot',
                                      arguments: <String, Object?>{
                                        'prompt': buildBrowsingHistoryPrompt(
                                            rows,
                                            english: en),
                                        'local': true,
                                        'contextLabel': context.tr(
                                            '最近瀏覽足跡', 'Browsing history'),
                                      },
                                    );
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: CgColors.primary,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      context.tr('問 Q仔比價', 'Ask Q仔'),
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            key: const ValueKey('history-kind-filters'),
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                filterPill(
                                  null,
                                  context.tr('全部 (${rows.length})',
                                      'All (${rows.length})'),
                                ),
                                filterPill(
                                  VisitKind.coupon,
                                  context.tr('優惠券 ($couponCount)',
                                      'Coupons ($couponCount)'),
                                ),
                                filterPill(
                                  VisitKind.shop,
                                  context.tr('商戶 ($shopCount)',
                                      'Stores ($shopCount)'),
                                ),
                              ],
                            ),
                          ),
                          if (visibleRows.isEmpty)
                            Card(
                              elevation: 0,
                              color: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                                side: const BorderSide(
                                    color: Color(0xFFEDE2DF)),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        context.tr('此分類暫無瀏覽記錄',
                                            'No history in this category'),
                                        style: const TextStyle(
                                            color: CgColors.textSecondary),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          setState(() => _kindFilter = null),
                                      child: Text(
                                          context.tr('查看全部', 'View all')),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            for (final row in visibleRows)
                              _historyCard(context, row),
                        ],
                      ),
                    ),
                  );
                },
              ),
      );
}

class MyReviewsScreen extends StatefulWidget {
  const MyReviewsScreen({super.key, required this.api});
  final ApiClient api;

  @override
  State<MyReviewsScreen> createState() => _MyReviewsScreenState();
}

class _MyReviewsScreenState extends State<MyReviewsScreen> {
  List<Map<String, dynamic>>? _reviews;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    widget.api.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.api.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request, revision = widget.api.sessionRevision;
    setState(() {
      _reviews = null;
      _failed = false;
    });
    if (!widget.api.isLoggedIn) {
      setState(() => _reviews = []);
      return;
    }
    bool current() =>
        mounted &&
        request == _request &&
        widget.api.sessionRevision == revision;
    try {
      final raw = (await widget.api.get('/reviews/mine'))['reviews'];
      if (raw is! List || raw.any((r) => r is! Map<String, dynamic>)) {
        throw const FormatException();
      }
      if (current()) {
        setState(() => _reviews = raw.cast<Map<String, dynamic>>());
      }
    } catch (_) {
      if (current()) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _crimsonAppBar(
          context.tr('我的評價', 'My reviews'),
          actions: [
            if (_reviews != null)
              IconButton(
                key: const ValueKey('my-reviews-ask-qbot-btn'),
                tooltip: context.tr('問 Q仔食評賺分規則', 'Ask Q仔 about review points'),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                onPressed: () => Navigator.of(context).pushNamed(
                  '/qbot',
                  arguments: <String, Object?>{
                    'prompt': context.tr('Q Point 積分規則點計？', 'How do Q Points work?'),
                    'local': true,
                    'contextLabel': context.tr('我的評價', 'My reviews'),
                  },
                ),
              ),
          ],
        ),
        body: _failed
            ? Center(
                child: TextButton(
                    onPressed: _load,
                    child: Text(
                        context.tr('未能載入，重試', 'Could not load. Retry'))))
            : _reviews == null
                ? ListView(
                    padding: const EdgeInsets.all(16),
                    children: const [
                      SkeletonBox(height: 96),
                      SizedBox(height: 10),
                      SkeletonBox(height: 96),
                    ],
                  )
                : _reviews!.isEmpty
                    ? Center(
                        child:
                            Text(context.tr('暫時沒有評價。', 'No reviews yet.')))
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 880),
                            child: ListView.builder(
                              padding: const EdgeInsets.all(CgTheme.pageInset),
                              itemCount: _reviews!.length + 1,
                              itemBuilder: (_, index) {
                                if (index == 0) {
                                  final repliedCount = _reviews!
                                      .where((r) =>
                                          r['reply_text'] is String &&
                                          (r['reply_text'] as String)
                                              .isNotEmpty)
                                      .length;
                                  return Container(
                                    key: const ValueKey('my-reviews-summary'),
                                    margin: const EdgeInsets.only(bottom: 12),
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
                                        const Icon(Icons.rate_review_outlined,
                                            size: 18, color: Color(0xFF8A5300)),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            repliedCount > 0
                                                ? context.tr(
                                                    '共 ${_reviews!.length} 條真實點評 · 已獲掌櫃回覆 $repliedCount 條',
                                                    '${_reviews!.length} reviews · $repliedCount merchant replies',
                                                  )
                                                : context.tr(
                                                    '共 ${_reviews!.length} 條真實點評',
                                                    '${_reviews!.length} verified reviews',
                                                  ),
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF704200),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }
                                final row = _reviews![index - 1];
                                final date = DateTime.tryParse(
                                        '${row['created_at'] ?? ''}')
                                    ?.toLocal();
                                final score = row['overall'];
                                final content = row['content'];
                                final reply = row['reply_text'];
                                return RepaintBoundary(
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: CgHoverSurface(
                                      borderRadius: BorderRadius.circular(18),
                                      child: Card(
                                        elevation: 0,
                                        color: Colors.white,
                                        margin: EdgeInsets.zero,
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(18),
                                          side: const BorderSide(
                                              color: Color(0xFFEDE2DF)),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.all(16),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Container(
                                                    width: 30,
                                                    height: 30,
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                          0xFFFFF1EF),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              9),
                                                    ),
                                                    child: const Icon(
                                                        Icons
                                                            .storefront_outlined,
                                                        size: 17,
                                                        color:
                                                            CgColors.primary),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Expanded(
                                                    child: Text(
                                                      row['shop_name'] is String
                                                          ? row['shop_name']
                                                              as String
                                                          : context.tr(
                                                              '商店', 'Shop'),
                                                      style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          fontSize: 15.5),
                                                    ),
                                                  ),
                                                  if (score is num &&
                                                      score >= 1 &&
                                                      score <= 5)
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 9,
                                                          vertical: 3),
                                                      decoration: BoxDecoration(
                                                        color: const Color(
                                                            0xFFFFF8E1),
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(999),
                                                        border: Border.all(
                                                            color: const Color(
                                                                0xFFF3E2B3)),
                                                      ),
                                                      child: Text(
                                                        context.tr(
                                                            '$score / 5 分',
                                                            '$score / 5'),
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          fontSize: 12,
                                                          color:
                                                              Color(0xFF8A5300),
                                                        ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                              if (date != null) ...[
                                                const SizedBox(height: 5),
                                                Text(
                                                  MaterialLocalizations.of(
                                                          context)
                                                      .formatShortDate(date),
                                                  style: const TextStyle(
                                                      color: CgColors
                                                          .textSecondary,
                                                      fontSize: 12),
                                                ),
                                              ],
                                              if (content is String &&
                                                  content.isNotEmpty) ...[
                                                const SizedBox(height: 8),
                                                Text(content),
                                              ],
                                              if (reply is String &&
                                                  reply.isNotEmpty) ...[
                                                const SizedBox(height: 10),
                                                Container(
                                                  width: double.infinity,
                                                  padding:
                                                      const EdgeInsets.all(12),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        const Color(0xFFFAF6F5),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            12),
                                                    border: Border.all(
                                                        color: const Color(
                                                            0xFFEDE2DF)),
                                                  ),
                                                  child: Text(
                                                    context.tr('商戶回覆：$reply',
                                                        'Merchant reply: $reply'),
                                                    style: const TextStyle(
                                                        fontSize: 13),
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
                              },
                            ),
                          ),
                        ),
                      ),
      );
}
