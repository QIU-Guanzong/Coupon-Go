import 'package:flutter/material.dart';

import '../api_client.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/merchant_layout.dart';
import '../widgets/widgets.dart';
import 'merchant_review_shops.dart';

typedef HkPoliteReplyTemplate = ({String id, String label, String body});

class MerchantReviewRadar {
  const MerchantReviewRadar({
    required this.totalCount,
    required this.avgTaste,
    required this.avgAmbience,
    required this.avgService,
    required this.topPraiseLabel,
    required this.weakestDimensionLabel,
    required this.weakestScore,
    required this.pendingUrgentCount,
  });

  final int totalCount;
  final double avgTaste;
  final double avgAmbience;
  final double avgService;
  final String topPraiseLabel;
  final String? weakestDimensionLabel;
  final double? weakestScore;
  final int pendingUrgentCount;
}

MerchantReviewRadar? buildMerchantReviewRadar(
  List<Review> reviews, {
  required bool english,
}) {
  if (reviews.isEmpty) return null;
  int tasteN = 0, ambN = 0, svcN = 0, urgentUnreplied = 0;
  double tasteSum = 0, ambSum = 0, svcSum = 0;
  final tagCounts = <String, int>{};

  for (final r in reviews) {
    if (r.taste > 0) {
      tasteSum += r.taste;
      tasteN++;
    }
    if (r.ambience > 0) {
      ambSum += r.ambience;
      ambN++;
    }
    if (r.service > 0) {
      svcSum += r.service;
      svcN++;
    }
    if (r.replyText.trim().isEmpty && r.overall > 0 && r.overall < 4.0) {
      urgentUnreplied++;
    }
    for (final rawTag in r.tags) {
      final tag = rawTag.trim();
      if (tag.isNotEmpty) {
        tagCounts[tag] = (tagCounts[tag] ?? 0) + 1;
      }
    }
  }

  final fallbackMean = reviews.map((r) => r.overall).fold(0.0, (a, b) => a + b) / reviews.length;
  final avgTaste = tasteN > 0 ? tasteSum / tasteN : fallbackMean;
  final avgAmb = ambN > 0 ? ambSum / ambN : fallbackMean;
  final avgSvc = svcN > 0 ? svcSum / svcN : fallbackMean;

  final dims = <({String key, double score, String zh, String en})>[
    (key: 'taste', score: avgTaste, zh: '出品味道', en: 'Food & Taste'),
    (key: 'ambience', score: avgAmb, zh: '卡位環境', en: 'Ambience'),
    (key: 'service', score: avgSvc, zh: '樓面核銷服務', en: 'Service & QR'),
  ];

  String? topTag;
  int topTagCount = 0;
  for (final e in tagCounts.entries) {
    if (e.value > topTagCount || (e.value == topTagCount && (topTag == null || e.key.compareTo(topTag) < 0))) {
      topTag = e.key;
      topTagCount = e.value;
    }
  }
  final bestDim = dims.reduce((a, b) => a.score >= b.score ? a : b);
  final topPraise = topTag ?? (english ? bestDim.en : bestDim.zh);

  final weakestDim = dims.reduce((a, b) => a.score <= b.score ? a : b);
  final isWeak = weakestDim.score > 0 && weakestDim.score < 4.2;

  return MerchantReviewRadar(
    totalCount: reviews.length,
    avgTaste: avgTaste,
    avgAmbience: avgAmb,
    avgService: avgSvc,
    topPraiseLabel: topPraise,
    weakestDimensionLabel: isWeak ? (english ? weakestDim.en : weakestDim.zh) : null,
    weakestScore: isWeak ? weakestDim.score : null,
    pendingUrgentCount: urgentUnreplied,
  );
}

String _weakestReviewDimensionLabel(Review review, {required bool english}) {
  final dims = <(String, int)>[
    if (review.taste > 0) ('taste', review.taste),
    if (review.ambience > 0) ('ambience', review.ambience),
    if (review.service > 0) ('service', review.service),
  ];
  if (dims.isEmpty) {
    return english ? 'overall visit details' : '整體到店體驗細節';
  }
  dims.sort((a, b) => a.$2.compareTo(b.$2));
  return switch (dims.first.$1) {
    'taste' => english ? 'food quality & kitchen timing' : '出品火候與味道穩定度',
    'ambience' => english ? 'seating comfort & ambience' : '卡位環境整潔與舒適度',
    _ => english ? 'table service & QR scan speed' : '樓面招呼與掃碼核銷效率',
  };
}

String _strongestReviewHighlight(Review review, {required bool english}) {
  final cleanTags = review.tags
      .map((t) => t.trim())
      .where((t) => t.isNotEmpty)
      .take(2)
      .toList();
  if (cleanTags.isNotEmpty) {
    return english
        ? cleanTags.map((t) => '"$t"').join(' & ')
        : cleanTags.map((t) => '「$t」').join('、');
  }
  final coupon = review.couponName?.trim() ?? '';
  if (coupon.isNotEmpty) {
    return english ? '"$coupon"' : '《$coupon》';
  }
  final dims = <(String, int)>[
    if (review.taste > 0) ('taste', review.taste),
    if (review.ambience > 0) ('ambience', review.ambience),
    if (review.service > 0) ('service', review.service),
  ];
  if (dims.isNotEmpty) {
    dims.sort((a, b) => b.$2.compareTo(a.$2));
    return switch (dims.first.$1) {
      'taste' => english ? 'our signature dishes' : '我哋嘅招牌出品',
      'ambience' => english ? 'our store ambience' : '店內環境氣氛',
      _ => english ? 'our team\'s hospitality' : '團隊嘅貼心招呼',
    };
  }
  return english ? 'our food and service' : '我哋嘅出品同服務';
}

/// Zero-compute deterministic HK Cantonese / English polite review reply
/// templates tailored to overall rating, 3D sub-scores, diner name, and tags.
List<HkPoliteReplyTemplate> buildHkPoliteReplyTemplates(
  Review review, {
  String? shopName,
  required bool english,
}) {
  final rawUser = review.userName.trim();
  final dinerZh = rawUser.isEmpty ? '閣下' : rawUser;
  final greetLowZh = rawUser.isEmpty ? '您好，' : '$rawUser 您好，';
  final dinerEn = rawUser.isEmpty ? 'you' : rawUser;
  final greetLowEn = rawUser.isEmpty ? 'Hello, ' : 'Dear $rawUser, ';
  final storeSuffixZh =
      shopName != null && shopName.trim().isNotEmpty ? '（${shopName.trim()}）' : '';
  final score = review.overall;

  if (score <= 0 || score >= 4.0) {
    final highlight = _strongestReviewHighlight(review, english: english);
    final hasMinorDip = [review.taste, review.ambience, review.service]
        .any((v) => v > 0 && v <= 3);
    final polishNoteZh = hasMinorDip
        ? '我哋亦會繼續執正細節做到更好，'
        : '師傅同樓面收到您嘅鼓勵超滾動，';
    final polishNoteEn = hasMinorDip
        ? 'We will also keep fine-tuning every detail, and '
        : 'Our kitchen and floor team are thrilled by your kind words, and ';
    return [
      (
        id: 'warm_hk_thanks',
        label: english ? 'Warm HK Thanks' : '港味熱情致謝',
        body: english
            ? 'Thank you so much for supporting us, $dinerEn! So glad you enjoyed $highlight. ${polishNoteEn}we can\'t wait to welcome you back soon!'
            : '多謝晒 $dinerZh 捧場同五星支持！好開心您鍾意$highlight，$polishNoteZh下次經過記得再嚟搵我哋嘆返餐！',
      ),
      (
        id: 'street_invite',
        label: english ? 'Friendly Invite' : '街坊熟客邀約',
        body: english
            ? 'Cheers for visiting${shopName != null && shopName.trim().isNotEmpty ? ' ${shopName.trim()}' : ''}, $dinerEn! Glad the Coupon GO! QR redemption was smooth—bring your friends along next time for more great deals!'
            : '多謝 $dinerZh 支持小店$storeSuffixZh！用 Coupon GO! 掃碼核銷夠晒爽快，下次約埋班 friend 一齊過嚟試埋其他招牌優惠，隨時歡迎您！',
      ),
      (
        id: 'pro_courteous',
        label: english ? 'Polished & Crisp' : '得體專業致謝',
        body: english
            ? 'Thank you for taking the time to share your verified review! Our team will keep upholding our quality standards and looks forward to serving you again.'
            : '感謝 $dinerZh 抽出寶貴時間分享真實核銷食評！團隊會繼續用心保持水準，期待很快再次為您服務。',
      ),
    ];
  }

  final weakSpot = _weakestReviewDimensionLabel(review, english: english);
  if (score >= 3.0) {
    return [
      (
        id: 'mid_targeted_fix',
        label: english ? 'Thank & Improve' : '感謝意見・針對優化',
        body: english
            ? '${greetLowEn}thank you for your honest review! We noted room to improve on $weakSpot and have already briefed our manager to refine it. Hope to earn your full 5 stars next visit!'
            : '$greetLowZh多謝您嘅中肯評價同支持！留意到今次喺$weakSpot方面仲有進步空間，店長已即時同團隊跟進微調，希望下次再臨俾到您滿分體驗！',
      ),
      (
        id: 'mid_hk_sincere',
        label: english ? 'Sincere Invite' : '港味誠懇回訪',
        body: english
            ? 'Thanks for dining with us and sharing constructive feedback, $dinerEn! Neighborhood voices help us grow—we\'re tightening up our workflow and hope to welcome you back soon.'
            : '多謝 $dinerZh 幫襯同俾寶貴意見我哋！小店最重視街坊真實聲音，我哋會努力執正細節，誠邀您下次再過嚟試下我哋嘅改善成果！',
      ),
      (
        id: 'mid_pro_followup',
        label: english ? 'Polite Follow-up' : '簡潔禮貌跟進',
        body: english
            ? 'Thank you for your feedback. We have logged your comments with our store team for immediate optimization and look forward to serving you better next time.'
            : '感謝您的真實回饋！我們已記錄您的寶貴意見並與店舖團隊檢討優化，期待下次為您提供更稱心的體驗。',
      ),
    ];
  }

  return [
    (
      id: 'low_sincere_apology',
      label: english ? 'Sincere Apology' : '誠懇致歉・店長跟進',
      body: english
          ? '${greetLowEn}we sincerely apologize that your visit fell short! Regarding $weakSpot, our store manager has urgently reviewed the workflow with the on-duty team to fix this immediately.'
          : '$greetLowZh唔好意思令您今次體驗未如理想！就住$weakSpot嘅情況，店長已即時同當值團隊嚴肅檢討及改善流程，感謝您坦誠反映幫我哋做得更好。',
    ),
    (
      id: 'low_make_it_right',
      label: english ? 'Make It Right' : '重視口碑・誠邀再試',
      body: english
          ? '${greetLowEn}we are truly sorry we did not meet expectations this time. Every guest matters to us—we have stepped up quality checks and hope for a chance to serve you properly next time.'
          : '$greetLowZh非常抱歉今次未能令您滿意！我哋十分重視每位街坊客人嘅感受，已立刻加強培訓與品質把關，衷心希望下次有機會為您奉上應有水準。',
    ),
    (
      id: 'low_formal_review',
      label: english ? 'Formal Review' : '專人檢討・禮貌致意',
      body: english
          ? 'Thank you for bringing this to our attention. We apologize for the inconvenience caused; store management has followed up directly to prevent a recurrence.'
          : '感謝閣下反映真實情況，對於今次招待不周深感抱歉。店舖管理層已即時跟進改善，祝生活愉快。',
    ),
  ];
}

enum _ReviewFilter { all, pending, replied, low, disputed }

/// Merchant workspace with a scoped public-list fallback for older servers.
class MerchantReviewsScreen extends StatefulWidget {
  const MerchantReviewsScreen({
    super.key,
    required this.api,
    this.shopRoster,
    this.initialShopId,
    this.expectedSessionRevision,
    this.canAdministerAllShops = false,
    this.onFirstPagePending,
    this.onPendingChanged,
    this.onPrivateAccessDenied,
  });

  final ApiClient api;
  final List<Map<String, dynamic>>? shopRoster;
  final int? initialShopId;
  final int? expectedSessionRevision;
  final bool canAdministerAllShops;
  final ValueChanged<int>? onFirstPagePending;
  final VoidCallback? onPendingChanged;
  final VoidCallback? onPrivateAccessDenied;

  @override
  State<MerchantReviewsScreen> createState() => _MerchantReviewsScreenState();
}

class _MerchantReviewsScreenState extends State<MerchantReviewsScreen> {
  final Map<int, Map<int, Review>> _disputeReceipts = {};
  final Map<int, int> _firstPagePending = {};
  late final int _session;
  Map<int, String?> _shops = {};
  int? _shopId;
  int _generation = 0;
  int _page = 1;
  int _pages = 1;
  int? _total;
  int? _shopPending;
  bool _serverScoped = false;
  bool _merchantRouteMissing = false;
  bool _forbidden = false;
  ShopRating? _rating;
  bool _loading = true;
  bool _failed = false;
  String _sort = 'latest';
  _ReviewFilter _filter = _ReviewFilter.pending;
  List<Review> _rows = [];
  String? _operationSuccess;

  bool get _current => mounted && widget.api.sessionRevision == _session;
  bool _accept(int generation) => _current && _generation == generation;

  @override
  void initState() {
    super.initState();
    _session = widget.expectedSessionRevision ?? widget.api.sessionRevision;
    widget.api.addListener(_sessionChanged);
    _loadRoster();
  }

  @override
  void dispose() {
    widget.api.removeListener(_sessionChanged);
    super.dispose();
  }

  void _sessionChanged() {
    if (_current || !mounted) return;
    setState(() {
      _generation++;
      _shops = {};
      _shopId = null;
      _rows = [];
      _disputeReceipts.clear();
      _firstPagePending.clear();
      _total = null;
      _shopPending = null;
      _forbidden = false;
      _rating = null;
      _operationSuccess = null;
    });
  }

  Future<void> _loadRoster() async {
    final generation = ++_generation;
    if (!_current) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final supplied = widget.shopRoster;
      final rows = supplied ??
          ((await widget.api.get('/merchant/shops'))['shops'] as List)
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList();
      if (!_accept(generation)) return;
      final shops = MerchantReviewShopPicker.allowedShops(
        rows,
        canAdministerAllShops: supplied != null && widget.canAdministerAllShops,
      );
      final preferred = widget.initialShopId;
      setState(() {
        _shops = shops;
        _shopId = preferred != null && shops.containsKey(preferred)
            ? preferred
            : shops.keys.firstOrNull;
        _loading = _shopId != null;
      });
      if (_shopId != null) await _loadPage(page: 1);
    } catch (_) {
      if (_accept(generation)) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _loadRating(int shopId, int generation) async {
    try {
      final value = await widget.api.shopRating(shopId);
      if (_accept(generation)) {
        setState(() => _rating = ShopRating.fromJson(value));
      }
    } catch (_) {
      // A missing aggregate is omitted; it is not a zero rating.
    }
  }

  Future<void> _loadPage({
    int? page,
    bool refreshRating = true,
    bool keepConfirmation = false,
  }) async {
    final shop = _shopId;
    if (!_current || shop == null) return;
    final target = page ?? _page;
    final generation = ++_generation;
    final filter = _filter;
    final sort = _sort;
    setState(() {
      _loading = true;
      _failed = false;
      _forbidden = false;
      _rows = [];
      _total = null;
      if (keepConfirmation) _shopPending = null;
      if (!keepConfirmation) _operationSuccess = null;
    });
    try {
      Map<String, dynamic>? payload;
      if (!publicTrial && !_merchantRouteMissing) {
        try {
          payload = await widget.api.merchantReviews(
            shop,
            page: target,
            sort: sort,
            status: switch (filter) {
              _ReviewFilter.all => 'all',
              _ReviewFilter.disputed => 'disputed',
              _ => 'visible',
            },
            unreplied: switch (filter) {
              _ReviewFilter.pending => true,
              _ReviewFilter.replied => false,
              _ => null,
            },
            maxStars: filter == _ReviewFilter.low ? 2 : null,
          );
          if (!_accept(generation)) return;
          if (payload['shop_id'] != shop) {
            throw const FormatException('Merchant review scope mismatch');
          }
        } on ApiException catch (error) {
          if (!_accept(generation)) return;
          if (error.status != 404) rethrow;
          _merchantRouteMissing = true;
        }
      }
      final serverScoped = payload != null;
      payload ??= await widget.api.shopReviews(shop, page: target, sort: sort);
      if (!_accept(generation)) return;
      final received = (payload['reviews'] as List)
          .map(
              (item) => Review.fromJson(Map<String, dynamic>.from(item as Map)))
          .where((row) => row.id > 0 && row.shopId == shop)
          .where((row) => !serverScoped
              ? row.status.isEmpty || row.status == 'visible'
              : switch (filter) {
                  _ReviewFilter.all =>
                    row.status == 'visible' || row.status == 'disputed',
                  _ReviewFilter.disputed => row.status == 'disputed',
                  _ => row.status == 'visible',
                })
          .toList();
      final current = payload['current_page'];
      final pages = payload['total_pages'];
      final total = payload['total'];
      setState(() {
        final excluded = _disputeReceipts[shop] ?? const <int, Review>{};
        _serverScoped = serverScoped;
        if (!serverScoped) _shopPending = null;
        _rows = serverScoped
            ? received
            : received.where((row) => !excluded.containsKey(row.id)).toList();
        _page = current is int && current > 0 ? current : target;
        _pages = pages is int && pages >= _page ? pages : _page;
        _total = total is int && total >= 0 ? total : null;
        _loading = false;
      });
      if (refreshRating) _loadRating(shop, generation);
      if (serverScoped) {
        await _loadPending(shop, generation);
      } else {
        _publishFirstPagePending();
      }
    } catch (error) {
      if (!_accept(generation)) return;
      final denied =
          error is ApiException && (error.status == 401 || error.status == 403);
      setState(() {
        _loading = false;
        _failed = true;
        _forbidden = denied;
        _shopPending = null;
        _rating = null;
        _rows = [];
        if (denied) {
          _disputeReceipts.clear();
          _firstPagePending.clear();
        }
      });
      if (denied) widget.onPrivateAccessDenied?.call();
    }
  }

  Future<void> _loadPending(int shop, int generation) async {
    int? value;
    try {
      value = await widget.api.merchantReviewPendingCount(shopId: shop);
    } catch (_) {
      // An unavailable count cannot be inferred from one filtered page.
    }
    if (_accept(generation)) setState(() => _shopPending = value);
  }

  void _selectFilter(_ReviewFilter filter) {
    if (filter == _filter) return;
    setState(() {
      _filter = filter;
      _operationSuccess = null;
    });
    if ((!publicTrial && !_merchantRouteMissing) || _failed) {
      _loadPage(page: 1);
    }
  }

  void _publishFirstPagePending() {
    final shop = _shopId;
    if (!_current || shop == null || _page != 1 || _sort != 'latest') return;
    _firstPagePending[shop] =
        _rows.where((review) => review.replyText.isEmpty).length;
    widget.onFirstPagePending?.call(
        _firstPagePending.values.fold(0, (total, count) => total + count));
  }

  void _switchShop(int shop) {
    if (!_shops.containsKey(shop) || shop == _shopId) return;
    setState(() {
      _shopId = shop;
      _total = null;
      _shopPending = null;
      _rating = null;
      _page = 1;
      _pages = 1;
    });
    _loadPage(page: 1);
  }

  bool _onlyUrgentUnreplied = false;

  List<Review> get _visible {
    final base = _serverScoped
        ? _rows
        : _filter == _ReviewFilter.disputed
            ? (_disputeReceipts[_shopId]?.values.toList().reversed.toList() ?? <Review>[])
            : _rows.where((review) {
                return switch (_filter) {
                  _ReviewFilter.all => true,
                  _ReviewFilter.pending => review.replyText.isEmpty,
                  _ReviewFilter.replied => review.replyText.isNotEmpty,
                  _ReviewFilter.low => review.overall > 0 && review.overall <= 2,
                  _ReviewFilter.disputed => false,
                };
              }).toList();
    if (!_onlyUrgentUnreplied) return base;
    return base
        .where((r) => r.replyText.trim().isEmpty && r.overall > 0 && r.overall < 4.0)
        .toList();
  }

  String _filterLabel(BuildContext context, _ReviewFilter filter) =>
      switch (filter) {
        _ReviewFilter.all => context.tr('全部', 'All'),
        _ReviewFilter.pending => context.tr('待回覆', 'Awaiting reply'),
        _ReviewFilter.replied => context.tr('已回覆', 'Replied'),
        _ReviewFilter.low => context.tr('差評（≤2）', 'Low ratings (≤2)'),
        _ReviewFilter.disputed => context.tr('已申訴', 'Disputed'),
      };

  Future<void> _edit(Review review, {required bool dispute}) async {
    if (!_current || publicTrial || review.shopId != _shopId) return;
    final generation = _generation;
    final receipt = await showModalBottomSheet<Review>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => _ReviewActionSheet(
        api: widget.api,
        review: review,
        shopName: _shops[review.shopId],
        session: _session,
        dispute: dispute,
      ),
    );
    if (receipt == null ||
        !_accept(generation) ||
        receipt.id != review.id ||
        receipt.shopId != _shopId) {
      return;
    }
    setState(() {
      if (dispute) {
        if (!_serverScoped) {
          (_disputeReceipts[_shopId!] ??= {})[receipt.id] = receipt;
        }
        _rows.removeWhere((row) => row.id == receipt.id);
        // The receipt confirms this row only, not the current aggregate.
        _total = null;
        _rating = null;
      } else {
        _rows = [
          for (final row in _rows)
            if (row.id == receipt.id) receipt else row,
        ];
      }
      _operationSuccess = dispute
          ? context.tr('申訴已提交', 'Dispute submitted')
          : context.tr('回覆已發送', 'Reply sent');
    });
    if (_serverScoped) {
      widget.onPendingChanged?.call();
      await _loadPage(keepConfirmation: true);
    } else {
      _publishFirstPagePending();
      if (dispute) _loadRating(receipt.shopId, generation);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    final shop = _shopId;
    final count = _rows.where((row) => row.replyText.isEmpty).length;
    final title = c.tr('評價管理', 'Manage reviews');
    final reviews = _visible;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: CgTheme.listMaxWidth),
          child: !_current
              ? Center(
                  child: Text(c.tr('帳戶已切換，請返回重試。',
                      'The account changed. Go back and try again.')))
              : shop == null && !_loading && !_failed
                  ? Center(child: Text(c.tr('沒有可管理的門店。', 'No eligible shops.')))
                  : RefreshIndicator(
                      onRefresh: shop == null ? _loadRoster : _loadPage,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(CgTheme.pageInset),
                        children: [
                          if (_shops.length > 1)
                            DropdownButtonFormField<int>(
                              initialValue: shop,
                              isExpanded: true,
                              decoration: InputDecoration(
                                  labelText: c.tr('門店', 'Shop')),
                              onChanged: (id) {
                                if (id != null) _switchShop(id);
                              },
                              items: [
                                for (final entry in _shops.entries)
                                  DropdownMenuItem(
                                    value: entry.key,
                                    child: Text(entry.value ??
                                        c.tr('門店 #${entry.key}',
                                            'Shop #${entry.key}')),
                                  ),
                              ],
                            ),
                          if (_shops.length == 1 && _shops[shop] != null)
                            Text(_shops[shop]!,
                                style: Theme.of(c).textTheme.titleMedium),
                          if (!_loading && !_failed) ...[
                            const SizedBox(height: CgTheme.space12),
                            _ReviewSummary(
                              rating: _rating?.overall,
                              total: _total,
                              pending: _serverScoped ? _shopPending : count,
                              complete: _serverScoped,
                            ),
                          ],
                          const SizedBox(height: CgTheme.space12),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final filter in _ReviewFilter.values)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                        right: CgTheme.space8),
                                    child: ChoiceChip(
                                      label: Text(_filterLabel(c, filter)),
                                      selected: _filter == filter,
                                      onSelected: (_) => _selectFilter(filter),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: CgTheme.space12),
                          if ((_serverScoped ||
                                  _filter != _ReviewFilter.disputed) &&
                              shop != null)
                            DropdownButtonFormField<String>(
                              initialValue: _sort,
                              decoration: InputDecoration(
                                labelText: c.tr('排序', 'Sort'),
                              ),
                              onChanged: (value) {
                                if (value == null || value == _sort) return;
                                setState(() => _sort = value);
                                _loadPage(page: 1);
                              },
                              items: [
                                DropdownMenuItem(
                                    value: 'latest',
                                    child: Text(c.tr('最新', 'Latest'))),
                                DropdownMenuItem(
                                    value: 'helpful',
                                    child: Text(c.tr('最有用', 'Most helpful'))),
                              ],
                            ),
                          const SizedBox(height: CgTheme.space12),
                          if (_operationSuccess != null)
                            Semantics(
                                liveRegion: true,
                                child: Text(_operationSuccess!)),
                          if (!_serverScoped &&
                              !_loading &&
                              !_failed &&
                              _filter == _ReviewFilter.disputed)
                            Text(c.tr('此處只顯示本次開啟頁面時提交的申訴。',
                                'This view shows disputes submitted while this workspace is open.')),
                          if (_loading) ...[
                            const SkeletonBox(height: 124),
                            const SizedBox(height: CgTheme.space8),
                            const SkeletonBox(height: 124),
                          ] else if (_failed) ...[
                            Text(_forbidden
                                ? c.tr('無法管理此門店的評價。',
                                    'You cannot manage reviews for this shop.')
                                : c.tr('未能載入評價。', 'Could not load reviews.')),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton(
                                onPressed:
                                    shop == null ? _loadRoster : _loadPage,
                                child: Text(c.tr('重試', 'Try again')),
                              ),
                            ),
                          ] else ...[
                            if (reviews.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    vertical: CgTheme.space16),
                                child: Text(_serverScoped
                                    ? c.tr('沒有符合條件的評價。', 'No matching reviews.')
                                    : _filter == _ReviewFilter.disputed
                                        ? c.tr('本次沒有提交申訴。',
                                            'No disputes submitted here yet.')
                                        : c.tr('本頁沒有符合條件的評價。',
                                            'No matching reviews on this page.')),
                              ),
                            for (final review in reviews)
                              _MerchantReviewCard(
                                key: ValueKey('merchant-review-${review.id}'),
                                api: widget.api,
                                review: review,
                                onReply:
                                    publicTrial || review.status == 'disputed'
                                        ? null
                                        : () => _edit(review, dispute: false),
                                onDispute:
                                    publicTrial || review.status == 'disputed'
                                        ? null
                                        : () => _edit(review, dispute: true),
                              ),
                            if ((_serverScoped ||
                                    _filter != _ReviewFilter.disputed) &&
                                _pages > 1)
                              Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  TextButton(
                                    onPressed: _page > 1
                                        ? () => _loadPage(page: _page - 1)
                                        : null,
                                    child: Text(c.tr('上一頁', 'Previous')),
                                  ),
                                  Text(c.tr('第 $_page / $_pages 頁',
                                      'Page $_page of $_pages')),
                                  TextButton(
                                    onPressed: _page < _pages
                                        ? () => _loadPage(page: _page + 1)
                                        : null,
                                    child: Text(c.tr('下一頁', 'Next')),
                                  ),
                                ],
                              ),
                            if (buildMerchantReviewRadar(
                              _rows,
                              english: Localizations.localeOf(c).languageCode == 'en',
                            ) case final radar?) ...[
                              const SizedBox(height: CgTheme.space12),
                              Container(
                                key: const ValueKey('merchant-reviews-ai-radar'),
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
                                        const Icon(Icons.radar_rounded, size: 18, color: Color(0xFF9A640A)),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            c.tr('Q仔食評雷達診斷', 'Q仔 Review Radar'),
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w800,
                                              color: CgColors.vendorInk,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          c.tr('樣本 ${radar.totalCount} 則', '${radar.totalCount} reviews'),
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: CgColors.textSecondary,
                                            fontFeatures: [FontFeature.tabularFigures()],
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        for (final (lbl, val) in [
                                          (c.tr('出品', 'Taste'), radar.avgTaste),
                                          (c.tr('環境', 'Ambience'), radar.avgAmbience),
                                          (c.tr('服務', 'Service'), radar.avgService),
                                        ])
                                          Expanded(
                                            child: Column(
                                              children: [
                                                Text(
                                                  val.toStringAsFixed(1),
                                                  style: TextStyle(
                                                    fontSize: 17,
                                                    fontWeight: FontWeight.w900,
                                                    color: val < 3.8
                                                        ? CgColors.primary
                                                        : val < 4.2
                                                            ? const Color(0xFF9A640A)
                                                            : const Color(0xFF1F6E4A),
                                                    fontFeatures: const [FontFeature.tabularFigures()],
                                                  ),
                                                ),
                                                Text(
                                                  lbl,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: CgColors.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFE7F6EE),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: Text(
                                            c.tr('口碑亮點：${radar.topPraiseLabel}', 'Top praise: ${radar.topPraiseLabel}'),
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF1F6E4A),
                                            ),
                                          ),
                                        ),
                                        if (radar.weakestDimensionLabel != null && radar.weakestScore != null)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFF4DC),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              c.tr(
                                                '優先執正：${radar.weakestDimensionLabel} (${radar.weakestScore!.toStringAsFixed(1)})',
                                                'Focus: ${radar.weakestDimensionLabel} (${radar.weakestScore!.toStringAsFixed(1)})',
                                              ),
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF8C5300),
                                                fontFeatures: [FontFeature.tabularFigures()],
                                              ),
                                            ),
                                          ),
                                        if (radar.pendingUrgentCount > 0 || _onlyUrgentUnreplied)
                                          InkWell(
                                            key: const ValueKey('merchant-reviews-urgent-filter'),
                                            borderRadius: BorderRadius.circular(10),
                                            onTap: () => setState(() => _onlyUrgentUnreplied = !_onlyUrgentUnreplied),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                              decoration: BoxDecoration(
                                                color: _onlyUrgentUnreplied ? CgColors.primary : const Color(0xFFFFECEA),
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(color: CgColors.primary.withValues(alpha: 0.45)),
                                              ),
                                              child: Text(
                                                _onlyUrgentUnreplied
                                                    ? c.tr('已篩選待回覆中差評 (${radar.pendingUrgentCount}) ✕', 'Unreplied <4★ (${radar.pendingUrgentCount}) ✕')
                                                    : c.tr('優先處理待回覆中差評 (${radar.pendingUrgentCount})', 'Priority unreplied <4★ (${radar.pendingUrgentCount})'),
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: _onlyUrgentUnreplied ? Colors.white : CgColors.primary,
                                                  fontFeatures: const [FontFeature.tabularFigures()],
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
        ),
      ),
    );
  }
}

class _ReviewSummary extends StatelessWidget {
  const _ReviewSummary({
    required this.rating,
    required this.total,
    required this.pending,
    required this.complete,
  });
  final double? rating;
  final int? total;
  final int? pending;
  final bool complete;

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(CgTheme.space16),
          child: Wrap(
            spacing: CgTheme.space16,
            runSpacing: CgTheme.space8,
            children: [
              if (rating != null)
                Text(context.tr('${rating!.toStringAsFixed(1)} 分',
                    '${rating!.toStringAsFixed(1)} / 5')),
              if (total != null)
                Text(complete
                    ? context.tr('符合條件 $total 條', '$total matching reviews')
                    : context.tr('共 $total 條公開評價', '$total public reviews')),
              if (pending != null)
                Text(complete
                    ? context.tr('$pending 條待回覆', '$pending awaiting reply')
                    : context.tr('本頁 $pending 條待回覆',
                        '$pending awaiting reply on this page')),
            ],
          ),
        ),
      );
}

class _MerchantReviewCard extends StatefulWidget {
  const _MerchantReviewCard({
    super.key,
    required this.api,
    required this.review,
    this.onReply,
    this.onDispute,
  });

  final ApiClient api;
  final Review review;
  final VoidCallback? onReply;
  final VoidCallback? onDispute;

  @override
  State<_MerchantReviewCard> createState() => _MerchantReviewCardState();
}

class _MerchantReviewCardState extends State<_MerchantReviewCard> {
  bool _expanded = false;

  Uri? _imageUri(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    if (uri.hasAuthority && !uri.hasScheme) return null;
    final resolved = Uri.parse(widget.api.baseUrl).resolveUri(uri);
    if (!const {'http', 'https'}.contains(resolved.scheme) ||
        !resolved.hasAuthority ||
        resolved.userInfo.isNotEmpty) {
      return null;
    }
    return resolved;
  }

  Widget _image(Uri uri, {double? size}) => Image.network(
        uri.toString(),
        width: size,
        height: size,
        fit: size == null ? BoxFit.contain : BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => SizedBox(
          width: size,
          height: size ?? 120,
          child: const Icon(Icons.broken_image_outlined),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final review = widget.review;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final score = review.overall.toStringAsFixed(1);
    final created = review.createdAt;
    final replyAt = review.repliedAt;
    final withReply = review.replyText.isNotEmpty;
    final disputed = review.status == 'disputed';
    final photos = review.images.map(_imageUri).whereType<Uri>().toList();
    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.only(bottom: CgTheme.space12),
        child: CgHoverSurface(
          borderRadius: BorderRadius.circular(14),
          child: Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: CgColors.vendorBorder),
            ),
            child: Padding(
              padding: const EdgeInsets.all(CgTheme.space16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: CgTheme.space12,
              runSpacing: CgTheme.space4,
              children: [
                Text(
                    review.userName.trim().isEmpty
                        ? context.tr('顧客', 'Customer')
                        : review.userName,
                    style: theme.textTheme.titleMedium),
                if (review.overall > 0)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.star, size: 18, color: CgColors.amber),
                      Text('$score/5'),
                    ],
                  ),
                if (created != null)
                  Text(reviewLocalDate(created),
                      style: theme.textTheme.labelMedium),
                if (disputed)
                  MerchantStatusPill(
                    label: context.tr('申訴中', 'Under dispute'),
                    active: false,
                  ),
              ],
            ),
            if (review.taste > 0 &&
                review.ambience > 0 &&
                review.service > 0) ...[
              const SizedBox(height: CgTheme.space8),
              Text(
                  context.tr(
                    '口味 ${review.taste} · 環境 ${review.ambience} · 服務 ${review.service}',
                    'Taste ${review.taste} · Ambience ${review.ambience} · Service ${review.service}',
                  ),
                  style: theme.textTheme.bodySmall),
            ],
            if (review.couponName?.trim().isNotEmpty == true) ...[
              const SizedBox(height: CgTheme.space8),
              Text(review.couponName!),
            ],
            if (review.content.isNotEmpty) ...[
              const SizedBox(height: CgTheme.space8),
              LayoutBuilder(builder: (context, constraints) {
                final style = theme.textTheme.bodyMedium;
                final painter = TextPainter(
                  text: TextSpan(text: review.content, style: style),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 3,
                )..layout(maxWidth: constraints.maxWidth);
                final overflows = painter.didExceedMaxLines;
                painter.dispose();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(review.content,
                        style: style,
                        maxLines: _expanded ? null : 3,
                        overflow: _expanded
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis),
                    if (overflows)
                      TextButton(
                        onPressed: () => setState(() => _expanded = !_expanded),
                        child: Text(_expanded
                            ? context.tr('收合', 'Show less')
                            : context.tr('展開', 'Read more')),
                      ),
                  ],
                );
              }),
            ],
            if (photos.isNotEmpty) ...[
              const SizedBox(height: CgTheme.space12),
              Wrap(
                spacing: CgTheme.space8,
                runSpacing: CgTheme.space8,
                children: [
                  for (final photo in photos)
                    InkWell(
                      onTap: () => showDialog<void>(
                        context: context,
                        builder: (context) => Dialog(
                          child: Stack(
                            alignment: Alignment.topRight,
                            children: [
                              InteractiveViewer(child: _image(photo)),
                              IconButton.filled(
                                tooltip: context.tr('關閉', 'Close'),
                                onPressed: () => Navigator.pop(context),
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: _image(photo, size: 64),
                      ),
                    ),
                ],
              ),
            ],
            if (withReply) ...[
              const SizedBox(height: CgTheme.space12),
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.all(CgTheme.space12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        [
                          context.tr('商戶回覆', 'Merchant reply'),
                          if (replyAt != null) reviewLocalDate(replyAt),
                        ].join(' · '),
                        style: theme.textTheme.labelLarge),
                    const SizedBox(height: CgTheme.space4),
                    Text(review.replyText),
                  ],
                ),
              ),
            ],
            const SizedBox(height: CgTheme.space8),
            Wrap(
              spacing: CgTheme.space8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                    context.tr('有用 ${review.helpfulCount}',
                        'Helpful ${review.helpfulCount}'),
                    style: theme.textTheme.labelMedium),
                if (widget.onReply != null)
                  TextButton(
                    onPressed: widget.onReply,
                    child: Text(withReply
                        ? context.tr('修改回覆', 'Edit reply')
                        : context.tr('回覆', 'Reply')),
                  ),
                if (widget.onDispute != null || disputed)
                  TextButton(
                    onPressed: widget.onDispute,
                    child: Text(context.tr('申訴', 'Dispute')),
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
  }
}

class _ReviewActionSheet extends StatefulWidget {
  const _ReviewActionSheet({
    required this.api,
    required this.review,
    this.shopName,
    required this.session,
    required this.dispute,
  });

  final ApiClient api;
  final Review review;
  final String? shopName;
  final int session;
  final bool dispute;

  @override
  State<_ReviewActionSheet> createState() => _ReviewActionSheetState();
}

class _ReviewActionSheetState extends State<_ReviewActionSheet> {
  late final TextEditingController _text;
  bool _sending = false;
  String? _error;
  int _smartCursor = 0;

  void _applyTemplate(String body) {
    _text.value = TextEditingValue(
      text: body,
      selection: TextSelection.collapsed(offset: body.length),
    );
    setState(() {});
  }

  bool get _current => mounted && widget.api.sessionRevision == widget.session;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(
      text: widget.dispute ? '' : widget.review.replyText,
    );
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (!_current || _sending || publicTrial || body.isEmpty) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final payload = widget.dispute
          ? await widget.api.disputeReview(widget.review.id, body)
          : await widget.api.replyReview(widget.review.id, body);
      if (!_current) return;
      final receipt =
          Review.fromJson(Map<String, dynamic>.from(payload['review'] as Map));
      if (receipt.id != widget.review.id ||
          receipt.shopId != widget.review.shopId ||
          (widget.dispute
              ? receipt.status != 'disputed'
              : receipt.replyText.isEmpty)) {
        throw const FormatException('Unexpected review receipt');
      }
      setState(() => _sending = false);
      if (!mounted) return;
      Navigator.of(context).pop(receipt);
    } catch (error) {
      if (!_current) return;
      setState(() {
        _sending = false;
        _error = error is ApiException
            ? error.message
            : context.tr(
                '未能確認結果，請重試。', 'Could not confirm the result. Try again.');
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.api,
        builder: (context, _) => PopScope(
          canPop: !_current || !_sending,
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(CgTheme.space24),
                child: !_current
                    ? Column(
                        children: [
                          Text(context.tr('帳戶已切換。', 'The account changed.')),
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: Text(context.tr('關閉', 'Close')),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                              widget.dispute
                                  ? context.tr('申訴評價', 'Dispute review')
                                  : widget.review.replyText.isEmpty
                                      ? context.tr('回覆評價', 'Reply to review')
                                      : context.tr('修改回覆', 'Edit reply'),
                              style: Theme.of(context).textTheme.titleLarge),
                          const SizedBox(height: CgTheme.space12),
                          if (widget.review.content.isNotEmpty) ...[
                            Text(widget.review.content),
                            const SizedBox(height: CgTheme.space12),
                          ],
                          if (widget.dispute) ...[
                            Text(context.tr('申訴期間此評價暫不計入星級。',
                                'This review will not count toward the rating during the dispute.')),
                            const SizedBox(height: CgTheme.space12),
                          ] else ...[
                            Builder(
                              builder: (context) {
                                final templates = buildHkPoliteReplyTemplates(
                                  widget.review,
                                  shopName: widget.shopName,
                                  english: LanguageScope.of(context).english,
                                );
                                return Container(
                                  key: const ValueKey('merchant-reply-templates'),
                                  margin: const EdgeInsets.only(
                                      bottom: CgTheme.space12),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [
                                        Color(0xFFFFFCF5),
                                        Color(0xFFFFF6E4)
                                      ],
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: const Color(0xFFE7CE92)),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        alignment: WrapAlignment.spaceBetween,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(
                                                Icons.auto_awesome_rounded,
                                                size: 15,
                                                color: Color(0xFF9A640A),
                                              ),
                                              const SizedBox(width: 5),
                                              Flexible(
                                                child: Text(
                                                  context.tr(
                                                    '零算力港味禮貌回評模板',
                                                    'Zero-compute HK reply templates',
                                                  ),
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w800,
                                                    color: CgColors.vendorLink,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          InkWell(
                                            key: const ValueKey(
                                                'merchant-smart-hk-reply-btn'),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            onTap: _sending || templates.isEmpty
                                                ? null
                                                : () {
                                                    final pick = templates[
                                                        _smartCursor %
                                                            templates.length];
                                                    _smartCursor++;
                                                    _applyTemplate(pick.body);
                                                  },
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 9,
                                                      vertical: 3.5),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFFEFC7),
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                                border: Border.all(
                                                    color: const Color(
                                                        0xFFE0BE72)),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.bolt_rounded,
                                                    size: 13.5,
                                                    color: Color(0xFF7A4E00),
                                                  ),
                                                  const SizedBox(width: 3),
                                                  Text(
                                                    context.tr(
                                                      '一鍵生成港味回評',
                                                      '1-Tap HK Reply',
                                                    ),
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: Color(0xFF7A4E00),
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
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          for (var idx = 0;
                                              idx < templates.length;
                                              idx++)
                                            InkWell(
                                              key: ValueKey(
                                                  'merchant-reply-template-$idx'),
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              onTap: _sending
                                                  ? null
                                                  : () => _applyTemplate(
                                                      templates[idx].body),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                        vertical: 5),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius:
                                                      BorderRadius.circular(14),
                                                  border: Border.all(
                                                      color: const Color(
                                                          0xFFE8D19A)),
                                                ),
                                                child: Text(
                                                  templates[idx].label,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                    color: Color(0xFF7A4E00),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ],
                          TextField(
                            controller: _text,
                            onChanged: (_) => setState(() {}),
                            enabled: !_sending,
                            maxLength: 500,
                            minLines: 2,
                            maxLines: 4,
                            decoration: InputDecoration(
                              labelText: widget.dispute
                                  ? context.tr(
                                      '請輸入申訴原因', 'Reason for the dispute')
                                  : context.tr('回覆內容', 'Your reply'),
                            ),
                          ),
                          if (_error != null)
                            Text(_error!,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)),
                          Wrap(
                            spacing: CgTheme.space8,
                            alignment: WrapAlignment.end,
                            children: [
                              TextButton(
                                onPressed: _sending
                                    ? null
                                    : () => Navigator.pop(context),
                                child: Text(context.tr('取消', 'Cancel')),
                              ),
                              FilledButton(
                                onPressed: _sending || _text.text.trim().isEmpty
                                    ? null
                                    : _send,
                                child: Text(_sending
                                    ? context.tr('處理中…', 'Sending…')
                                    : widget.dispute
                                        ? context.tr('提交申訴', 'Submit dispute')
                                        : context.tr('發送回覆', 'Send reply')),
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
}
