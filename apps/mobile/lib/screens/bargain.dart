import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../api_client.dart';
import '../language.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import 'account.dart';

const _isolatedPublicSession = bool.fromEnvironment('PUBLIC_TRIAL');

const List<(String, String, String)> kBargainRallyPresets = [
  ('cut', '幫我砍一刀', 'Help cut price'),
  ('dinner', '約飯夾單開餐', 'Dinner squad'),
  ('last_cut', '差最後幾刀到底價', 'Final cuts to floor'),
  ('treat', '砍成請飲嘢', 'Treat on me'),
];

String buildBargainInviteMessage({
  required String presetId,
  required String campaignName,
  required String shopName,
  required double originalPrice,
  required double currentPrice,
  required double floorPrice,
  required double remainingToFloor,
  required String shareLink,
  required bool english,
  bool includeLink = true,
}) {
  final title = campaignName.trim().isEmpty
      ? (english ? 'Coupon GO! Bargain Deal' : 'Coupon GO! 砍價套餐')
      : campaignName.trim();
  final shopSuffix = shopName.trim().isEmpty ? '' : ' (${shopName.trim()})';
  final link = shareLink.trim();
  if (english) {
    final lead = switch (presetId) {
      'dinner' => '[Coupon GO! Dinner Squad]$shopSuffix $title',
      'last_cut' => '[Coupon GO! Final Cuts Needed]$shopSuffix $title',
      'treat' => '[Coupon GO! Help Cut — Drinks On Me]$shopSuffix $title',
      _ => '[Coupon GO! Help Cut Price]$shopSuffix $title',
    };
    final priceLine =
        'Was ${formatHkd(originalPrice)}, now ${formatHkd(currentPrice)} — only ${formatHkd(remainingToFloor)} left to floor ${formatHkd(floorPrice)}!';
    return includeLink && link.isNotEmpty
        ? '$lead\n$priceLine\nTap to help cut: $link'
        : '$lead\n$priceLine';
  }
  final lead = switch (presetId) {
    'dinner' => '【Coupon GO! 約飯夾單開餐】$title$shopSuffix',
    'last_cut' => '【Coupon GO! 差最後幾刀到底價】$title$shopSuffix',
    'treat' => '【Coupon GO! 幫手砍成請飲嘢】$title$shopSuffix',
    _ => '【Coupon GO! 幫我砍一刀】$title$shopSuffix',
  };
  final priceLine =
      '原價 ${formatHkd(originalPrice)}，現價 ${formatHkd(currentPrice)}，仲差 ${formatHkd(remainingToFloor)} 就到底價 ${formatHkd(floorPrice)}！';
  return includeLink && link.isNotEmpty
      ? '$lead\n$priceLine\n點開即幫手減價：$link'
      : '$lead\n$priceLine';
}

/// Bargain 2C screens (line E): list (§4.1) / campaign start (§4.2),
/// my bargain (§4.3) + friend help (§4.4), group-formed result.
/// Amounts are HKD; all prices/statuses come from the server.
///
/// Flow: pick a campaign -> start (stock locked, prepay of the original
/// price) -> share the link -> friends help cut the price -> floor price
/// or helper limit reached -> buy at the cut price -> package coupon
/// lands in Q Wallet (existing redeem loop). Timeout / unformed = full
/// refund + stock released. Terminal copy never suggests a refund is
/// withheld or a fee deducted.
///
/// 未登录可浏览砍价列表与详情（只读）；点「发起砍价 / 砍一刀」时先登录，
/// 登录后回原界面。
Future<bool> _requireLogin(BuildContext context, ApiClient api) async {
  if (api.isLoggedIn) return true;
  final result = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => AuthScreen(
        api: api,
        onAuthed: () => Navigator.of(context).pop(true),
      ),
    ),
  );
  return result == true && api.isLoggedIn;
}

/// List (§4.1): 2-col cards, same as the home cards, plus
/// 「已有 N 人在砍」. My sessions stay on top.
class BargainListScreen extends StatefulWidget {
  const BargainListScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<BargainListScreen> createState() => _BargainListScreenState();
}

class _BargainListScreenState extends State<BargainListScreen> {
  List<BargainCampaign> _campaigns = [];
  List<BargainSession> _mine = [];
  String _filter = 'all';
  bool _loading = true;
  bool _error = false;

  List<BargainCampaign> get _filteredCampaigns {
    return switch (_filter) {
      'deep' => _campaigns
          .where((c) =>
              c.originalPrice > 0 && (c.floorPrice / c.originalPrice) <= 0.65)
          .toList(),
      'group' => _campaigns.where((c) => c.personCount >= 2).toList(),
      'ending' =>
          _campaigns.where((c) => !c.isSoldOut && c.stockLeft <= 5).toList(),
      _ => _campaigns,
    };
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final mineFuture = widget.api.isLoggedIn
          ? widget.api
              .myBargainSessions()
              .then((rows) => rows
                  .map((e) => BargainSession.fromJson(e as Map<String, dynamic>))
                  .toList())
              .catchError((Object _) => <BargainSession>[],
                  test: (e) => e is ApiException)
          : Future<List<BargainSession>>.value(const <BargainSession>[]);
      final results = await Future.wait<Object>([
        widget.api.bargainCampaigns(),
        mineFuture,
      ]);
      final list = results[0] as List<dynamic>;
      final mine = results[1] as List<BargainSession>;
      if (!mounted) return;
      setState(() {
        _campaigns = list
            .map((e) => BargainCampaign.fromJson(e as Map<String, dynamic>))
            .toList();
        _mine = mine;
        _loading = false;
        _error = false;
      });
    } on ApiException catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  void _openCampaign(BargainCampaign c) {
    Navigator.of(context)
        .push(MaterialPageRoute(
            builder: (_) => BargainCampaignScreen(api: widget.api, campaign: c)))
        .then((_) => _load());
  }

  void _openSession(BargainSession s) {
    Navigator.of(context)
        .push(MaterialPageRoute(
            builder: (_) =>
                BargainDetailScreen(api: widget.api, sessionId: s.id)))
        .then((_) => _load());
  }

  @override
  Widget build(BuildContext context) {
    final visibleCampaigns = _filteredCampaigns;
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFD93440), Color(0xFFE85A24)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.content_cut_rounded, size: 18, color: Color(0xFFFFE082)),
            SizedBox(width: 6),
            Text('砍價', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          IconButton(
            key: const ValueKey('bargain-ask-qbot-btn'),
            tooltip: '問 Q仔砍價攻略與比價',
            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
            onPressed: () => Navigator.of(context).pushNamed(
              '/qbot',
              arguments: {
                'prompt': '有咩砍價優惠？',
                'local': true,
                'contextLabel': '砍價專區',
              },
            ),
          ),
        ],
      ),
      body: _loading
          ? const _LoadingList()
          : _error
              ? _ErrorView(onRetry: _load)
              : _campaigns.isEmpty && _mine.isEmpty
                  ? _EmptyView(
                      message: '暫時沒有砍價活動。',
                      actionLabel: '重新整理',
                      onAction: _load,
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: CustomScrollView(
                        slivers: [
                          if (_mine.isNotEmpty)
                            SliverToBoxAdapter(
                              child: Center(
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 880),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        14, 14, 14, 0),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(Icons.bolt_rounded,
                                                size: 18,
                                                color: CgColors.orange),
                                            const SizedBox(width: 4),
                                            const Expanded(
                                              child: Text('我的砍價',
                                                  style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      fontSize: 16)),
                                            ),
                                            InkWell(
                                              key: const ValueKey(
                                                  'bargain-my-progress-qbot-btn'),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              onTap: () =>
                                                  Navigator.of(context)
                                                      .pushNamed(
                                                '/qbot',
                                                arguments: <String, Object?>{
                                                  'prompt': context.tr(
                                                      '我發起嘅砍價進度',
                                                      'Check my bargain progress'),
                                                  'local': true,
                                                  'contextLabel': context.tr(
                                                      '我的砍價', 'My bargains'),
                                                },
                                              ),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                        vertical: 4),
                                                decoration: BoxDecoration(
                                                  color:
                                                      const Color(0xFFFAF7F2),
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          999),
                                                  border: Border.all(
                                                    color: const Color(
                                                            0xFFC8922A)
                                                        .withValues(
                                                            alpha: 0.45),
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    const Icon(
                                                        Icons
                                                            .chat_bubble_outline_rounded,
                                                        size: 12,
                                                        color:
                                                            Color(0xFF8A5300)),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      context.tr(
                                                          '問 Q仔進度', 'Ask Q仔'),
                                                      style: const TextStyle(
                                                        fontSize: 11.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color:
                                                            Color(0xFF704200),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        ..._mine.map((s) => Card(
                                              elevation: 0,
                                              color: Colors.white,
                                              margin:
                                                  const EdgeInsets.only(top: 8),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                                side: const BorderSide(
                                                    color: Color(0xFFEDE2DF)),
                                              ),
                                              child: ListTile(
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 14,
                                                        vertical: 4),
                                                leading: Container(
                                                  width: 40,
                                                  height: 40,
                                                  decoration: BoxDecoration(
                                                    gradient:
                                                        const LinearGradient(
                                                      colors: [
                                                        Color(0xFFFFF0EC),
                                                        Color(0xFFFFE4DC),
                                                      ],
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            12),
                                                  ),
                                                  child: const Icon(
                                                      Icons.content_cut,
                                                      color: CgColors.primary,
                                                      size: 20),
                                                ),
                                                title: Text(
                                                  s.campaign?.name ??
                                                      '砍價 #${s.id}',
                                                  style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w800),
                                                ),
                                                subtitle: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    const SizedBox(height: 3),
                                                    Text(
                                                      '${s.statusText} · 現價 ${formatHkd(s.currentPrice)} · ${s.helperCount}/${s.helperLimit} 人助力',
                                                      style: const TextStyle(
                                                          fontSize: 12.5),
                                                    ),
                                                    const SizedBox(height: 7),
                                                    ClipRRect(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              999),
                                                      child:
                                                          LinearProgressIndicator(
                                                        value: s.cutProgress,
                                                        minHeight: 6,
                                                        backgroundColor:
                                                            const Color(
                                                                0xFFF2E8E5),
                                                        color: CgColors.orange,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                trailing: const Icon(
                                                    Icons.chevron_right_rounded,
                                                    color:
                                                        CgColors.textSecondary),
                                                onTap: () => _openSession(s),
                                              ),
                                            )),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          SliverToBoxAdapter(
                            child: Center(
                              child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 880),
                                child: Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(14, 14, 14, 10),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 12),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [
                                          Color(0xFFFFF5F0),
                                          Color(0xFFFFFDF9)
                                        ],
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                      ),
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(
                                          color: const Color(0xFFF3D5C8)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(
                                                Icons
                                                    .local_fire_department_rounded,
                                                size: 18,
                                                color: CgColors.orange),
                                            const SizedBox(width: 5),
                                            Expanded(
                                              child: Text(
                                                  context.tr(
                                                      '砍價套餐', 'Bargain offers'),
                                                  style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      fontSize: 16)),
                                            ),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2.5),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFFECEA),
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                context.tr(
                                                    '${_campaigns.length} 場熱搶',
                                                    '${_campaigns.length} active'),
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  color: CgColors.primary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          key: const ValueKey(
                                              'bargain-how-it-works'),
                                          children: [
                                            for (final (i, label) in [
                                              (
                                                0,
                                                context.tr('① 選套餐開砍',
                                                    '1. Pick deal')
                                              ),
                                              (
                                                1,
                                                context.tr('② 分享好友助砍',
                                                    '2. Friends cut')
                                              ),
                                              (
                                                2,
                                                context.tr('③ 底價鎖定核銷',
                                                    '3. Pay floor')
                                              ),
                                            ]) ...[
                                              if (i > 0)
                                                const Padding(
                                                  padding: EdgeInsets.symmetric(
                                                      horizontal: 3),
                                                  child: Icon(
                                                    Icons.chevron_right_rounded,
                                                    size: 14,
                                                    color:
                                                        CgColors.textSecondary,
                                                  ),
                                                ),
                                              Expanded(
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 6,
                                                      vertical: 5),
                                                  decoration: BoxDecoration(
                                                    color: Colors.white,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            10),
                                                    border: Border.all(
                                                        color: const Color(
                                                            0xFFF3DCD4)),
                                                  ),
                                                  child: Text(
                                                    label,
                                                    textAlign: TextAlign.center,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color:
                                                          CgColors.textPrimary,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                            _isolatedPublicSession
                                                ? context.tr('數量有限，先到先得。',
                                                    'Limited stock, first come first served.')
                                                : context.tr(
                                                    '分享助力砍價，數量有限，先到先得。',
                                                    'Share a bargain to lower the price. Stock is limited.'),
                                            style: const TextStyle(
                                                color: CgColors.textSecondary,
                                                fontSize: 13)),
                                        const SizedBox(height: 2),
                                        Text(
                                            context.tr('發起後鎖定 1 份庫存，不會扣款。',
                                                'Starting reserves one item. You will not be charged.'),
                                            style: const TextStyle(
                                                color: CgColors.textSecondary,
                                                fontSize: 12)),
                                        if (_campaigns.isNotEmpty) ...[
                                          const SizedBox(height: 10),
                                          SizedBox(
                                            key: const ValueKey(
                                                'bargain-quick-filters'),
                                            height: 32,
                                            child: ListView(
                                              scrollDirection: Axis.horizontal,
                                              children: [
                                                for (final (code, zh, en)
                                                    in const [
                                                  ('all', '全部砍價', 'All'),
                                                  ('deep', '底價 ≤65折', 'Deep cut'),
                                                  ('group', '多人聚餐', 'Group'),
                                                  ('ending', '庫存緊張', 'Low stock'),
                                                ])
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                            right: 7),
                                                    child: InkWell(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              999),
                                                      onTap: () => setState(
                                                          () => _filter = code),
                                                      child: Container(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                                horizontal: 11,
                                                                vertical: 5),
                                                        decoration:
                                                            BoxDecoration(
                                                          color: _filter == code
                                                              ? CgColors.orange
                                                              : Colors.white,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(
                                                                      999),
                                                          border: Border.all(
                                                            color: _filter ==
                                                                    code
                                                                ? CgColors
                                                                    .orange
                                                                : const Color(
                                                                    0xFFF0D5CA),
                                                          ),
                                                        ),
                                                        child: Text(
                                                          context.tr(zh, en),
                                                          style: TextStyle(
                                                            fontSize: 11.5,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: _filter ==
                                                                    code
                                                                ? Colors.white
                                                                : CgColors
                                                                    .textPrimary,
                                                          ),
                                                        ),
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
                                ),
                              ),
                            ),
                          ),
                          if (visibleCampaigns.isEmpty)
                            SliverToBoxAdapter(
                              child: Center(
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 880),
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Column(
                                      children: [
                                        Text(
                                          _campaigns.isEmpty
                                              ? '暫時沒有砍價活動。'
                                              : context.tr(
                                                  '此分類暫無砍價活動。',
                                                  'No bargains in this filter.'),
                                          style: const TextStyle(
                                              color: CgColors.textSecondary),
                                        ),
                                        if (_campaigns.isNotEmpty &&
                                            _filter != 'all')
                                          TextButton(
                                            onPressed: () =>
                                                setState(() => _filter = 'all'),
                                            child: Text(context.tr(
                                                '查看全部砍價', 'Show all')),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else
                            SliverLayoutBuilder(
                              builder: (context, constraints) {
                                final hPad =
                                    ((constraints.crossAxisExtent - 880) / 2)
                                        .clamp(12.0, double.infinity);
                                final usable =
                                    constraints.crossAxisExtent - hPad * 2;
                                final cols = usable >= 640 ? 3 : 2;
                                final cardWidth =
                                    (usable - (cols - 1) * 10) / cols;
                                final textScale = MediaQuery.textScalerOf(
                                            context)
                                        .scale(14) /
                                    14;
                                final bodyAllowance =
                                    (188 * textScale.clamp(1.0, 1.35))
                                        .ceilToDouble();
                                final cardExtent =
                                    (cardWidth * 9 / 16).ceilToDouble() +
                                        bodyAllowance;
                                return SliverPadding(
                                  padding:
                                      EdgeInsets.symmetric(horizontal: hPad),
                                  sliver: SliverGrid(
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: cols,
                                      mainAxisExtent: cardExtent,
                                      crossAxisSpacing: 10,
                                      mainAxisSpacing: 10,
                                    ),
                                    delegate: SliverChildBuilderDelegate(
                                      (_, i) => _BargainCard(
                                        campaign: visibleCampaigns[i],
                                        onTap: () =>
                                            _openCampaign(visibleCampaigns[i]),
                                      ),
                                      childCount: visibleCampaigns.length,
                                    ),
                                  ),
                                );
                              },
                            ),
                          const SliverToBoxAdapter(
                              child: SizedBox(height: 24)),
                        ],
                      ),
                    ),
    );
  }
}

/// 砍价卡片（列表 2 列 / 首页横滑共用样式）：商户图、套餐名、当前价大、
/// 底价小灰、已有 N 人在砍、剩余时间、「去砍价」强调色实心。
class _BargainCard extends StatelessWidget {
  const _BargainCard({required this.campaign, required this.onTap});

  final BargainCampaign campaign;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final timeLeft = campaign.timeLeft;
    return RepaintBoundary(
      child: CgHoverSurface(
        borderRadius: BorderRadius.circular(18),
        child: Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFEDE2DF)),
          ),
          child: InkWell(
            onTap: onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CatalogPhoto(url: campaign.image),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 28,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.36),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (campaign.originalPrice > campaign.floorPrice)
                        Positioned(
                          left: 8,
                          top: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFFD93440), Color(0xFFE85A24)],
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              context.tr(
                                '最多省 ${formatHkd(campaign.originalPrice - campaign.floorPrice)}',
                                'Up to ${formatHkd(campaign.originalPrice - campaign.floorPrice)} off',
                              ),
                              style: const TextStyle(
                                color: Colors.white,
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
              padding: const EdgeInsets.fromLTRB(11, 9, 11, 0),
              child: Text(
                campaign.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 3, 11, 0),
              child: Text(
                campaign.shopName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: CgColors.textSecondary, fontSize: 12),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 5, 11, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatHkd(campaign.originalPrice),
                    style: const TextStyle(
                        color: CgColors.primary,
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF2EE),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '底價 ${formatHkd(campaign.floorPrice)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: CgColors.orange,
                            fontWeight: FontWeight.w700,
                            fontSize: 10.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 4, 11, 0),
              child: Text(
                '已有 ${campaign.helperCount} 人在砍'
                '${timeLeft == null ? '' : ' · 剩 ${formatCountdown(timeLeft)}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: CgColors.textSecondary, fontSize: 11.5),
              ),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 0, 11, 10),
              child: SizedBox(
                width: double.infinity,
                height: 40,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CgColors.orange,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: EdgeInsets.zero,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: campaign.isSoldOut ? null : onTap,
                  child: Text(
                    campaign.isSoldOut ? '已售罄' : '去砍價',
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 13.5),
                  ),
                ),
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

/// Campaign detail before starting (§4.2): big image, original price,
/// floor price (prominent), 3-step rules, stock note, prepay note,
/// 「立即发起砍价」.
class BargainCampaignScreen extends StatefulWidget {
  const BargainCampaignScreen(
      {super.key, required this.api, required this.campaign});

  final ApiClient api;
  final BargainCampaign campaign;

  @override
  State<BargainCampaignScreen> createState() => _BargainCampaignScreenState();
}

class _BargainCampaignScreenState extends State<BargainCampaignScreen> {
  bool _busy = false;

  Future<void> _start() async {
    final c = widget.campaign;
    if (_busy || c.isSoldOut) return;
    final ok = await _requireLogin(context, widget.api);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final data = await widget.api.startBargain(c.id);
      if (!mounted) return;
      final session =
          BargainSession.fromJson(data['session'] as Map<String, dynamic>);
      showCgToast(context, '砍價已發起，分享給好友一起砍到底價');
      await Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) =>
              BargainDetailScreen(api: widget.api, sessionId: session.id)));
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showCgToast(context, e.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.campaign;
    final timeLeft = c.timeLeft;
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFD93440), Color(0xFFE85A24)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title: const Text('砍價', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            key: const ValueKey('bargain-detail-ask-qbot-btn'),
            tooltip: '問 Q仔砍價規則',
            icon: const Icon(Icons.help_outline_rounded, size: 20),
            onPressed: () => Navigator.of(context).pushNamed(
              '/qbot',
              arguments: {
                'prompt': '砍價點玩',
                'local': true,
                'contextLabel': c.name,
              },
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  height: 224,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CatalogPhoto(url: c.image),
                      Positioned(
                        left: 12,
                        bottom: 12,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: const Color(0x66FFD54F)),
                          ),
                          child: Text(
                            '剩餘庫存 ${c.stockLeft} 份',
                            style: const TextStyle(
                              color: Color(0xFFFFE082),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: Color(0xFFEDE2DF)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.name,
                          style: const TextStyle(
                              fontSize: 21, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text('${c.shopName} · ${c.personCount} 人餐',
                          style:
                              const TextStyle(color: CgColors.textSecondary)),
                      const SizedBox(height: 14),
                      ClipPath(
                        clipper: const CgTicketClipper(
                          borderRadius: 16,
                          notchRadius: 7,
                          verticalSplitFraction: 0.56,
                        ),
                        child: CustomPaint(
                          foregroundPainter: const CgTicketBorderPainter(
                            borderRadius: 16,
                            notchRadius: 7,
                            verticalSplitFraction: 0.56,
                            borderColor: Color(0xFFF3D5C8),
                            perforationColor: Color(0xFFEBC8B8),
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Color(0xFFFFF4F0), Color(0xFFFFFBF4)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    const Text('底價 ',
                                        style: TextStyle(
                                            color: CgColors.primary,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14)),
                                    Text(formatHkd(c.floorPrice),
                                        style: const TextStyle(
                                            color: CgColors.primary,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 28,
                                            fontFeatures: [
                                              FontFeature.tabularFigures()
                                            ])),
                                    const SizedBox(width: 10),
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Text(
                                          '原價 ${formatHkd(c.originalPrice)}',
                                          style: const TextStyle(
                                              decoration:
                                                  TextDecoration.lineThrough,
                                              color: CgColors.textSecondary)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                _BargainMilestoneGauge(
                                  stage: 0,
                                  helperLimit: c.helperLimit,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (timeLeft != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text('剩餘時間 ${formatCountdown(timeLeft)}',
                              style: const TextStyle(
                                  color: CgColors.textSecondary)),
                        ),
                      const SizedBox(height: 10),
                      Text('數量有限，先到先得，剩餘庫存 ${c.stockLeft} 份',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text('已有 ${c.helperCount} 人在砍 · ${c.helperLimit} 人成團',
                          style:
                              const TextStyle(color: CgColors.textSecondary)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: Color(0xFFEDE2DF)),
                ),
                child: const Padding(
                  padding: EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('砍價規則',
                          style: TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 15)),
                      SizedBox(height: 8),
                      _RuleStep(
                          icon: Icons.payments_outlined,
                          text: '付款後發起砍價，先付原價鎖定庫存'),
                      _RuleStep(
                          icon: Icons.share_outlined,
                          text: '分享給好友助力，每人幫你砍一刀'),
                      _RuleStep(
                          icon: Icons.replay_rounded,
                          text: '價格降到底價或時間到，差額自動退回'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                  context.tr(
                      '預付金額為 ${formatHkd(c.originalPrice)}，差額按砍價結果處理。',
                      'The recorded prepayment is ${formatHkd(c.originalPrice)}. Any price difference depends on the bargain result.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: CgColors.orange,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: (_busy || c.isSoldOut) ? null : _start,
                  child: Text(
                    _busy
                        ? context.tr('處理中…', 'Processing…')
                        : c.isSoldOut
                            ? context.tr('已售罄', 'Sold out')
                            : context.tr('立即發起砍價', 'Start bargain'),
                    style: const TextStyle(
                        fontSize: 15.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                  context.tr('此操作只更新訂單記錄，不會扣款。',
                      'This only updates the order record and will not charge you.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: CgColors.textSecondary, fontSize: 12)),
            ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BargainMilestoneGauge extends StatelessWidget {
  const _BargainMilestoneGauge({
    required this.stage,
    required this.helperLimit,
  });

  final int stage;
  final int helperLimit;

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final steps = [
      (0, t('① 原價鎖位', '1. Reserved')),
      (1, t('② $helperLimit人助砍', '2. $helperLimit cuts')),
      (2, t('③ 底價成交', '3. Floor price')),
    ];
    return Row(
      key: const ValueKey('bargain-milestone-gauge'),
      children: [
        for (var i = 0; i < steps.length; i++) ...[
          if (i > 0)
            Container(
              width: 12,
              height: 1.5,
              color: stage >= i ? CgColors.orange : const Color(0xFFE7CFC6),
            ),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: stage >= i ? CgColors.orange : Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: stage >= i
                      ? CgColors.orange
                      : const Color(0xFFEBD6CD),
                ),
              ),
              child: Text(
                steps[i].$2,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: stage >= i ? Colors.white : CgColors.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _RuleStep extends StatelessWidget {
  const _RuleStep({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: const Color(0xFFFFF2EE),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, color: CgColors.orange, size: 17),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13.5))),
        ],
      ),
    );
  }
}

/// Detail = my bargain (§4.3) + friend help page (§4.4) in one.
/// [sessionId] comes from a fresh start or from the shared link.
class BargainDetailScreen extends StatefulWidget {
  const BargainDetailScreen(
      {super.key, required this.api, required this.sessionId});

  final ApiClient api;
  final int sessionId;

  @override
  State<BargainDetailScreen> createState() => _BargainDetailScreenState();
}

class _BargainDetailScreenState extends State<BargainDetailScreen> {
  BargainSession? _session;
  bool _loading = true;
  bool _error = false;
  bool _busy = false;
  Timer? _tick;
  int _secondsLeft = 0;
  String _selectedRallyPreset = 'cut';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _startTick() {
    _tick?.cancel();
    if (_secondsLeft <= 0) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_secondsLeft <= 0) {
        _tick?.cancel();
        return;
      }
      setState(() => _secondsLeft--);
    });
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final data = await widget.api.bargainSession(widget.sessionId);
      if (!mounted) return;
      final session = BargainSession.fromJson(data);
      setState(() {
        _session = session;
        _loading = false;
        _error = false;
        _secondsLeft = session.secondsLeft > 0
            ? session.secondsLeft
            : (session.expiresAt == null
                ? 0
                : session.expiresAt!
                    .difference(DateTime.now())
                    .inSeconds
                    .clamp(0, 1 << 31));
      });
      _startTick();
    } on ApiException catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  Future<void> _help() async {
    final s = _session;
    if (s == null || _busy) return;
    final ok = await _requireLogin(context, widget.api);
    if (!ok || !mounted) return;
    if (s.alreadyHelped) {
      showCgToast(context, '你已經幫 TA 砍過啦');
      return;
    }
    setState(() => _busy = true);
    try {
      final deviceId = await widget.api.deviceId();
      final data = await widget.api.helpBargain(s.id, deviceId);
      if (!mounted) return;
      final updated =
          BargainSession.fromJson(data['session'] as Map<String, dynamic>);
      final cut = (data['cut_amount'] as num?)?.toDouble() ?? 0.0;
      setState(() => _session = updated);
      await _showHelpSuccess(cut, updated);
      _load();
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 助力成功反馈：缩放动效 300ms（≤ 800ms），显示砍了多少，
  /// 下方「我也要发起砍价」。
  Future<void> _showHelpSuccess(double cut, BargainSession updated) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (d) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.8, end: 1.0),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutBack,
        builder: (ctx, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: AlertDialog(
          title: const Text('砍價成功'),
          content: Text('你幫 TA 砍了 ${formatHkd(cut)}！'
              '${updated.status == 'success' ? '已砍到底價。' : ''}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(d).pop(),
              child: const Text('知道了'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.of(d).pop();
                final campaign = updated.campaign;
                if (campaign != null) {
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => BargainCampaignScreen(
                          api: widget.api, campaign: campaign)));
                } else {
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => BargainListScreen(api: widget.api)));
                }
              },
              child: const Text('我也要發起砍價'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _purchase() async {
    final s = _session;
    if (s == null || _busy) return;
    // 现在购买：以当前价结算，差额退回，退款金额在确认页明示。
    final refund =
        (s.paidAmount - s.currentPrice).clamp(0.0, 1 << 30).toDouble();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('現在購買', 'Buy now')),
        content: Text(context.tr(
            '按現價 ${formatHkd(s.currentPrice)} 確認。差價 ${formatHkd(refund)} 會反映在訂單記錄，不會扣款或返還款項。',
            'Confirm at the current price of ${formatHkd(s.currentPrice)}. The ${formatHkd(refund)} difference will be recorded without a charge or money transfer.',
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(context.tr('確認購買', 'Confirm purchase')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final data = await widget.api.purchaseBargain(s.id);
      if (!mounted) return;
      final updated =
          BargainSession.fromJson(data['session'] as Map<String, dynamic>);
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => BargainResultScreen(
              api: widget.api, session: updated, purchase: data)));
      _load();
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _inviteMessage(BargainSession s, {required bool includeLink}) =>
      buildBargainInviteMessage(
        presetId: _selectedRallyPreset,
        campaignName: s.campaign?.name ?? '',
        shopName: s.campaign?.shopName ?? '',
        originalPrice: s.originalPrice,
        currentPrice: s.currentPrice,
        floorPrice: s.floorPrice,
        remainingToFloor: s.remainingToFloor,
        shareLink: s.shareLink,
        english: LanguageScope.of(context).english,
        includeLink: includeLink,
      );

  Future<void> _nativeShareInvite(
      BuildContext buttonContext, BargainSession s) async {
    final message = _inviteMessage(s, includeLink: true);
    final box = buttonContext.findRenderObject() as RenderBox?;
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: message,
          sharePositionOrigin:
              box == null ? null : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: message));
      if (!mounted) return;
      showCgToast(
        context,
        context.tr('已複製助砍召集令！', 'Bargain rally invite copied!'),
      );
    }
  }

  void _share() {
    final s = _session;
    if (s == null) return;
    Clipboard.setData(ClipboardData(text: _inviteMessage(s, includeLink: true)));
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('分享給好友助力'),
        content: SelectableText(
            '連結已複製，發給好友打開 App 即可助力：\n${s.shareLink}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  void _openOtherBargains() {
    Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => BargainListScreen(api: widget.api)));
  }

  PreferredSizeWidget _bargainAppBar(String title) => AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFD93440), Color(0xFFE85A24)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
      );

  @override
  Widget build(BuildContext context) {
    final s = _session;
    if (_loading) {
      return Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _bargainAppBar('砍價'),
        body: const _LoadingList(),
      );
    }
    if (_error || s == null) {
      return Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _bargainAppBar('砍價'),
        body: _ErrorView(onRetry: _load),
      );
    }
    final isOwner = s.isOwner;
    final ended = s.status == 'failed' || s.status == 'expired';
    final success = s.status == 'success';
    final active = s.status == 'active';
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: _bargainAppBar('砍價'),
      body: RefreshIndicator(
        onRefresh: _load,
        child: Center(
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
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 发起人（好友助力页可见）
                        if (s.initiatorName.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF5F0),
                              borderRadius: BorderRadius.circular(12),
                              border:
                                  Border.all(color: const Color(0xFFF3D5C8)),
                            ),
                            child: Row(
                              children: [
                                _Avatar(
                                    name: s.initiatorName,
                                    avatar: s.initiatorAvatar),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    context.tr(
                                        '${s.initiatorName} 邀請你幫忙砍價',
                                        '${s.initiatorName} invited you to help lower the price'),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(s.campaign?.name ?? '砍價',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 20)),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${s.campaign?.shopName ?? ''} · ${s.campaign?.personCount ?? 2} 人餐',
                                    style: const TextStyle(
                                        color: CgColors.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Builder(builder: (context) {
                              final (sealLabel, sealFg, sealBg) = success
                                  ? (
                                      context.tr('已到底價 · FLOOR', 'FLOOR'),
                                      const Color(0xFF176836),
                                      const Color(0xFFE7F5EC),
                                    )
                                  : active
                                      ? (
                                          context.tr('助力砍價中 · LIVE', 'LIVE'),
                                          CgColors.orange,
                                          const Color(0xFFFFF4EE),
                                        )
                                      : (
                                          context.tr('已結束 · ENDED', 'ENDED'),
                                          CgColors.textSecondary,
                                          const Color(0xFFF3F0EE),
                                        );
                              return Transform.rotate(
                                angle: -0.05,
                                child: Container(
                                  key: const ValueKey('bargain-status-seal'),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 9, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: sealBg,
                                    borderRadius: BorderRadius.circular(8),
                                    border:
                                        Border.all(color: sealFg, width: 1.5),
                                  ),
                                  child: Text(
                                    sealLabel,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w900,
                                      color: sealFg,
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                        const SizedBox(height: 14),
                        // 价格 + 进度（原价 → 底价；已砍多少、还差多少取接口字段）
                        ClipPath(
                          key: const ValueKey('bargain-session-ticket'),
                          clipper: const CgTicketClipper(
                            borderRadius: 16,
                            notchRadius: 7,
                            verticalSplitFraction: 0.72,
                          ),
                          child: CustomPaint(
                            foregroundPainter: const CgTicketBorderPainter(
                              borderRadius: 16,
                              notchRadius: 7,
                              verticalSplitFraction: 0.72,
                              borderColor: Color(0xFFF3D5C8),
                              perforationColor: Color(0xFFEBC8B8),
                            ),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    Color(0xFFFFF4F0),
                                    Color(0xFFFFFCF8)
                                  ],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                              ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.end,
                                children: [
                                  Text(formatHkd(s.currentPrice),
                                      style: const TextStyle(
                                          color: CgColors.primary,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 32,
                                          fontFeatures: [
                                            FontFeature.tabularFigures()
                                          ])),
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 5),
                                    child: Text(
                                      '原價 ${formatHkd(s.originalPrice)} · 底價 ${formatHkd(s.floorPrice)}',
                                      style: const TextStyle(
                                          color: CgColors.textSecondary,
                                          fontSize: 12.5),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                    value: s.cutProgress,
                                    minHeight: 9,
                                    backgroundColor: const Color(0xFFF0E4E0),
                                    color: CgColors.orange),
                              ),
                              const SizedBox(height: 9),
                              Row(
                                children: [
                                  Text('已砍 ${formatHkd(s.cutTotal)}',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: CgColors.primary)),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      '還差 ${formatHkd(s.remainingToFloor)} 到底價',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: CgColors.textSecondary,
                                          fontSize: 12.5),
                                    ),
                                  ),
                                  Text(
                                    '${s.helperCount}/${s.helperLimit} 人助力',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12.5),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              _BargainMilestoneGauge(
                                stage: s.status == 'success' ||
                                        s.remainingToFloor <= 0
                                    ? 2
                                    : s.helperCount > 0
                                        ? 1
                                        : 0,
                                helperLimit: s.helperLimit,
                              ),
                            ],
                          ),
                        ),
                        ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: active
                                    ? const Color(0xFFFFF2EE)
                                    : success
                                        ? const Color(0xFFE6F5EC)
                                        : const Color(0xFFF3F0EF),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                s.statusText,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: active
                                      ? CgColors.orange
                                      : success
                                          ? const Color(0xFF176836)
                                          : CgColors.textSecondary,
                                ),
                              ),
                            ),
                            if (active && _secondsLeft > 0)
                              Text(
                                '倒計時 ${formatCountdown(Duration(seconds: _secondsLeft))}',
                                style: const TextStyle(
                                    color: CgColors.textSecondary,
                                    fontSize: 12.5,
                                    fontFeatures: [
                                      FontFeature.tabularFigures()
                                    ]),
                              ),
                            if (s.stockLocked && active)
                              const Text(
                                '已為你鎖定 1 份庫存',
                                style: TextStyle(
                                    color: CgColors.textSecondary,
                                    fontSize: 12.5),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                // 终态
                if (success) ...[
                  const SizedBox(height: 14),
                  _TerminalCard(
                    icon: Icons.check_circle_rounded,
                    title: '已購買，套餐券在錢包',
                    lines: [
                      if (s.refunds.isNotEmpty)
                        ...s.refunds.map((r) =>
                            '${r.reasonText} ${formatHkd(r.amount)} · ${r.statusText}'),
                      context.tr('退款只更新訂單記錄，不會退回款項。',
                          'A refund only updates the order record; no money is returned.'),
                    ],
                  ),
                ],
                if (ended) ...[
                  const SizedBox(height: 14),
                  _TerminalCard(
                    icon: Icons.info_outline_rounded,
                    title: '砍價已結束',
                    lines: [
                      ...s.refunds.map((r) =>
                          '${r.reasonText} ${formatHkd(r.amount)} · ${r.statusText}'),
                      context.tr('退款只更新訂單記錄，不會退回款項。',
                          'A refund only updates the order record; no money is returned.'),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        shape: const StadiumBorder(),
                      ),
                      onPressed: _openOtherBargains,
                      child: const Text('去看看其他砍價'),
                    ),
                  ),
                ],
                if (active && !_isolatedPublicSession) ...[
                  const SizedBox(height: 14),
                  // 发起人：分享为主；好友：帮忙砍一刀为主；归属未知时两者都显示。
                  if (isOwner != false)
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CgColors.orange,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: const StadiumBorder(),
                        ),
                        onPressed: _share,
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: const Text('分享給好友',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ),
                  if (isOwner != false) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      key: const ValueKey('bargain-rally-presets'),
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final (presetId, zhLabel, enLabel)
                            in kBargainRallyPresets)
                          InkWell(
                            key: ValueKey('bargain-rally-preset-$presetId'),
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => setState(
                                () => _selectedRallyPreset = presetId),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: _selectedRallyPreset == presetId
                                    ? CgColors.primary
                                    : const Color(0xFFFAF7F2),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: _selectedRallyPreset == presetId
                                      ? CgColors.primary
                                      : const Color(0xFFE5D5CE),
                                ),
                              ),
                              child: Text(
                                context.tr(zhLabel, enLabel),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: _selectedRallyPreset == presetId
                                      ? Colors.white
                                      : CgColors.textPrimary,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Material(
                      color: const Color(0xFFFFF8F2),
                      shape: StadiumBorder(
                        side: BorderSide(
                            color: CgColors.orange.withValues(alpha: 0.45)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: const ValueKey('bargain-whatsapp-rally'),
                        onTap: () {
                          Clipboard.setData(ClipboardData(
                              text: _inviteMessage(s, includeLink: true)));
                          showCgToast(
                              context,
                              context.tr('已複製 WhatsApp 助砍召集令！',
                                  'WhatsApp rally invite copied!'));
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 11),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.forum_outlined,
                                  size: 16, color: CgColors.orange),
                              const SizedBox(width: 6),
                              Text(
                                context.tr('一鍵複製 WhatsApp 助砍召集令',
                                    'Copy WhatsApp rally invite'),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: CgColors.orange,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Builder(
                      builder: (btnContext) => SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: OutlinedButton.icon(
                          key: const ValueKey('bargain-native-share-btn'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: CgColors.primary,
                            side: BorderSide(
                                color:
                                    CgColors.primary.withValues(alpha: 0.45)),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: () => _nativeShareInvite(btnContext, s),
                          icon: const Icon(Icons.ios_share_rounded, size: 16),
                          label: Text(
                            context.tr(
                                '系統分享 / WhatsApp 召集好友',
                                'Share via WhatsApp / System'),
                            style:
                                const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (isOwner != true) ...[
                    if (isOwner != false) const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CgColors.primary,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: const StadiumBorder(),
                        ),
                        onPressed: (s.alreadyHelped || _busy) ? null : _help,
                        icon: const Icon(Icons.content_cut_rounded, size: 18),
                        label: Text(
                          s.alreadyHelped ? '你已經幫 TA 砍過啦' : '幫 TA 砍一刀',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    if (s.alreadyHelped)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text('你已經幫 TA 砍過啦',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: CgColors.textSecondary)),
                      ),
                  ],
                  if (s.canPurchase) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          shape: const StadiumBorder(),
                        ),
                        onPressed: _busy ? null : _purchase,
                        child: Text(
                          context.tr(
                              '現在購買（以 ${formatHkd(s.currentPrice)} 結算）',
                              'Buy now for ${formatHkd(s.currentPrice)}'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ],
                if (active && _isolatedPublicSession) ...[
                  const SizedBox(height: 14),
                  Container(
                    key: const ValueKey('bargain-trial-isolation-notice'),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF8F2),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFF3D5C8)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.shield_outlined,
                                size: 17, color: CgColors.orange),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                context.tr('單瀏覽器體驗沙盒 · 庫存鎖位已生效',
                                    'Isolated trial sandbox · Stock reserved'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                  color: CgColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          context.tr(
                            '本瀏覽器為獨立私密空間，暫不設跨帳號好友助力；分享以下 WhatsApp 召集令即可邀請好友一齊砍至底價。',
                            'Each browser runs in its own private space without cross-user friend cuts; share the WhatsApp invite below so friends can cut the price together.',
                          ),
                          style: const TextStyle(
                            fontSize: 12.5,
                            height: 1.4,
                            color: CgColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 42,
                          child: OutlinedButton.icon(
                            key: const ValueKey('bargain-trial-copy-invite'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: CgColors.orange,
                              side: BorderSide(
                                  color:
                                      CgColors.orange.withValues(alpha: 0.5)),
                              shape: const StadiumBorder(),
                            ),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(
                                  text:
                                      _inviteMessage(s, includeLink: false)));
                              showCgToast(
                                  context,
                                  context.tr('已複製示例助砍召集文案！',
                                      'Sample rally invite copied!'));
                            },
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: Text(
                              context.tr('複製示例 WhatsApp 助砍文案',
                                  'Copy sample WhatsApp invite'),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Card(
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: const BorderSide(color: Color(0xFFEDE2DF)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.people_alt_outlined,
                                size: 18, color: CgColors.primary),
                            const SizedBox(width: 6),
                            Text(
                              context.tr('助力記錄', 'Bargain help history'),
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 15),
                            ),
                          ],
                        ),
                        if (s.helps.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              _isolatedPublicSession
                                  ? context.tr(
                                      '暫無助力記錄。', 'No help activity yet.')
                                  : context.tr(
                                      '分享給好友，每人幫你砍一刀。',
                                      'Share with friends so each one can help lower the price.'),
                              style: const TextStyle(
                                  color: CgColors.textSecondary),
                            ),
                          ),
                        ...s.helps.map((hp) => ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: _Avatar(
                                  name: hp.helperName, avatar: hp.avatar),
                              title: Text(hp.helperName,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700)),
                              subtitle: Text(
                                '${hp.createdAt == null ? '' : formatDateTime(hp.createdAt)}${hp.isNewUser ? ' · 新用戶助力' : ''}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFECEA),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '−${formatHkd(hp.cutAmount)}',
                                  style: const TextStyle(
                                      color: CgColors.primary,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12.5,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ]),
                                ),
                              ),
                            )),
                        const SizedBox(height: 8),
                        const Text(
                          '每人每單限助一次；新用戶（註冊 7 天內）助力砍得更多。未成團 / 超時全額原路退款。',
                          style: TextStyle(
                              color: CgColors.textSecondary, fontSize: 12),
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
    );
  }
}

/// 终态卡片：成功 / 已结束 + 退款明细。
class _TerminalCard extends StatelessWidget {
  const _TerminalCard(
      {required this.icon, required this.title, required this.lines});

  final IconData icon;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFFEDE2DF)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF0EE),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: CgColors.primary, size: 22),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 16)),
                ),
              ],
            ),
            ...lines.map((l) => Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(l,
                      style: const TextStyle(color: CgColors.textSecondary)),
                )),
          ],
        ),
      ),
    );
  }
}

/// 头像：有图用图，匿名用首字圆圈。
class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.avatar});

  final String name;
  final String avatar;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '匿' : name.characters.first;
    if (avatar.startsWith('http://') || avatar.startsWith('https://')) {
      return CircleAvatar(
        backgroundImage: NetworkImage(avatar),
        onBackgroundImageError: (_, __) {},
        child: Text(initial),
      );
    }
    return CircleAvatar(
      backgroundColor: CgColors.primary,
      foregroundColor: Colors.white,
      child: Text(initial,
          style: const TextStyle(fontWeight: FontWeight.w700)),
    );
  }
}

/// Group-formed result page: package coupon issued + price-cut refund.
class BargainResultScreen extends StatelessWidget {
  const BargainResultScreen(
      {super.key,
      required this.api,
      required this.session,
      required this.purchase});

  final ApiClient api;
  final BargainSession session;
  final Map<String, dynamic> purchase;

  @override
  Widget build(BuildContext context) {
    final refund = purchase['refund'] as Map<String, dynamic>?;
    final refundAmount = refund == null
        ? 0.0
        : (refund['amount'] as num?)?.toDouble() ?? 0.0;
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: AppBar(
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFD93440), Color(0xFFE85A24)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title:
            const Text('砍價成功', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFEDE2DF)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE6F5EC),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(Icons.check_circle_rounded,
                            color: Color(0xFF176836), size: 34),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '成團！以 ${formatHkd(session.currentPrice)} 拿下套餐',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 20),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        session.campaign?.name ?? '',
                        style: const TextStyle(color: CgColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Color(0xFFEDE2DF)),
                  ),
                  child: const ListTile(
                    leading: Icon(Icons.card_giftcard_rounded,
                        color: CgColors.primary),
                    title: Text('套餐券已存入 Q Wallet',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('到店出示 QR 碼即可核銷（與一般優惠券相同流程）。'),
                  ),
                ),
                if (refundAmount > 0)
                  Card(
                    elevation: 0,
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: const BorderSide(color: Color(0xFFEDE2DF)),
                    ),
                    child: ListTile(
                      leading: const Icon(Icons.replay_rounded,
                          color: CgColors.primary),
                      title: Text(
                        '差價 ${formatHkd(refundAmount)} · ${BargainRefund.fromJson(refund!).statusText}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(context.tr('退款只更新訂單記錄，不會退回款項。',
                          'A refund only updates the order record; no money is returned.')),
                    ),
                  ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: CgColors.primary,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () =>
                        Navigator.of(context).popUntil((r) => r.isFirst),
                    child: const Text('返回錢包查看套餐券',
                        style: TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 15)),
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

/// 加载态：骨架屏，不用转圈。
class _LoadingList extends StatelessWidget {
  const _LoadingList();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: const [
        SkeletonBox(height: 72),
        SizedBox(height: 12),
        SkeletonBox(height: 72),
        SizedBox(height: 12),
        SkeletonBox(height: 72),
      ],
    );
  }
}

/// 空态：一句话 + 一个动作按钮。
class _EmptyView extends StatelessWidget {
  const _EmptyView(
      {required this.message, required this.actionLabel, required this.onAction});

  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  minimumSize: const Size(160, 48)),
              onPressed: onAction,
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}

/// 错误态：一句话 + 重试。
class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off, size: 48, color: CgColors.textSecondary),
            const SizedBox(height: 12),
            const Text('網絡不穩定，請重試', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  minimumSize: const Size(160, 48)),
              onPressed: onRetry,
              child: const Text('重試'),
            ),
          ],
        ),
      ),
    );
  }
}
