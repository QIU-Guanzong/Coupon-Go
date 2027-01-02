import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../api_client.dart';
import '../language.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import 'account.dart' show openClaimedCouponWallet;

/// 印花卡列表頁（對齊概念圖 3 & 4）：進行中/已完成切換、貓爪/禮盒印花進度條、換領記錄。
class StampCardsScreen extends StatelessWidget {
  const StampCardsScreen({super.key, required this.api});
  final ApiClient api;

  @override
  Widget build(BuildContext context) => ApiSessionView(
      api: api, child: _StampCardsScreenBody(api: api));
}

class _StampCardsScreenBody extends StatefulWidget {
  const _StampCardsScreenBody({required this.api});
  final ApiClient api;

  @override
  State<_StampCardsScreenBody> createState() => _StampCardsScreenState();
}

class _StampCardsScreenState extends State<_StampCardsScreenBody> {
  List<Map<String, dynamic>> _inProgress = [];
  List<Map<String, dynamic>> _completed = [];
  bool _loading = true;
  bool _showCompleted = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await widget.api.stampCards();
      if (!mounted) return;
      setState(() {
        final cards = [
          for (final group in ['completed', 'in_progress', 'claimed'])
            ...((data[group] as List?) ?? const []).whereType<Map<String, dynamic>>(),
        ];
        int priority(Map card) => card['status'] == 'completed' ? 0
            : (card['target_stamps'] ?? 0) - (card['stamps_collected'] ?? 0) == 1 ? 1 : 2;
        _inProgress = cards.where((c) => c['status'] != 'claimed').toList()
          ..sort((a, b) {
            final byStatus = priority(a).compareTo(priority(b));
            return byStatus != 0 ? byStatus : (a['campaign_id'] as int).compareTo(b['campaign_id'] as int);
          });
        _completed = cards.where((c) => c['status'] == 'claimed').toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openDetail(int campaignId) async {
    final api = widget.api;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          StampCardDetailScreen(api: api, campaignId: campaignId),
    ));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final list = _showCompleted ? _completed : _inProgress;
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
                    colors: [Color(0xFFD93440), Color(0xFFA81B25)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius:
                      BorderRadius.vertical(bottom: Radius.circular(26)),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x1F8F1821),
                      blurRadius: 16,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                padding: EdgeInsets.fromLTRB(
                    8, MediaQuery.paddingOf(context).top + 4, 14, 20),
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
                                t('印花卡', 'Stamp Cards'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800),
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('stamps-ask-qbot-btn'),
                              tooltip: t('問 Q仔印花攻略', 'Ask Q仔 about Stamp Cards'),
                              onPressed: () => Navigator.of(context).pushNamed(
                                '/qbot',
                                arguments: {
                                  'prompt': t('有咩印花卡活動？', 'What stamp card campaigns are active?'),
                                  'local': true,
                                  'contextLabel': t('印花卡專區', 'Stamp Cards'),
                                },
                              ),
                              icon: const Icon(
                                Icons.smart_toy_outlined,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 8),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Colors.white, Color(0xFFFFFBF4)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                                color: const Color(0xFFF2D7A4), width: 1.3),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x14000000),
                                blurRadius: 12,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    colors: [
                                      Color(0xFFFFF0EE),
                                      Color(0xFFFFF6E3)
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                      color: const Color(0xFFF5D8B8)),
                                ),
                                child: const Icon(Icons.pets_rounded,
                                    color: CgColors.primary, size: 25),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(t('我的印花', 'My Stamps'),
                                        style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                            color: CgColors.textPrimary)),
                                    const SizedBox(height: 2),
                                    Text(t('集齊印花 · 換領獎賞', 'Collect & redeem'),
                                        style: const TextStyle(
                                            color: CgColors.textSecondary,
                                            fontSize: 12)),
                                  ],
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: () =>
                                    setState(() => _showCompleted = true),
                                icon: const Icon(Icons.card_giftcard_rounded,
                                    size: 16),
                                label: Text(t('換領記錄', 'Claimed')),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 6),
                                  foregroundColor: CgColors.primary,
                                  backgroundColor: const Color(0xFFFFF6F5),
                                  side: const BorderSide(
                                      color: Color(0xFFEBC9C5)),
                                  shape: const StadiumBorder(),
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
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: const Color(0xFFEDE2DF)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _TabPill(
                              label:
                                  '${t('進行中', 'In progress')} (${_inProgress.length})',
                              selected: !_showCompleted,
                              onTap: () =>
                                  setState(() => _showCompleted = false),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: _TabPill(
                              label:
                                  '${t('已換領', 'Claimed')} (${_completed.length})',
                              selected: _showCompleted,
                              onTap: () =>
                                  setState(() => _showCompleted = true),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_loading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: SkeletonBox(height: 180),
                ),
              )
            else if (list.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 32, vertical: 40),
                  child: Center(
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
                          child: const Icon(Icons.pets_outlined,
                              size: 30, color: CgColors.primary),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _showCompleted
                              ? t('尚無已換領的印花卡', 'No claimed rewards yet')
                              : t('暫時沒有進行中的印花卡', 'No active stamp cards'),
                          style: const TextStyle(
                            color: CgColors.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final card = list[index];
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 880),
                        child: _StampCardSummary(
                          card: card,
                          onTap: () =>
                              _openDetail((card['campaign_id'] as num).toInt()),
                        ),
                      ),
                    );
                  },
                  childCount: list.length,
                ),
              ),
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                    child: InkWell(
                      onTap: () => Navigator.of(context).pushNamed('/nearby'),
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFB71C1C), Color(0xFFE05248)],
                          ),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(t('更多印花獎賞', 'More Stamp Rewards'),
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold)),
                                  const SizedBox(height: 4),
                                  Text(
                                    t('發掘更多合作商戶，賺取印花！',
                                        'Discover partner shops and earn stamps!'),
                                    style: const TextStyle(
                                        color: Colors.white70, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.card_giftcard,
                                color: Color(0xFFFFD54F), size: 32),
                            const SizedBox(width: 8),
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.2),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.chevron_right,
                                  color: Colors.white, size: 20),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill(
      {required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: selected
              ? const LinearGradient(
                  colors: [Color(0xFFD93440), Color(0xFFB81F2B)],
                )
              : null,
          color: selected ? null : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          boxShadow: selected
              ? const [
                  BoxShadow(
                    color: Color(0x26CE2E39),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : CgColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _StampCardSummary extends StatelessWidget {
  const _StampCardSummary({required this.card, required this.onTap});
  final Map<String, dynamic> card;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final target = (card['target_stamps'] as num?)?.toInt() ?? 5;
    final collected = (card['stamps_collected'] as num?)?.toInt() ?? 0;
    final daysLeft = (card['days_left'] as num?)?.toInt() ?? 0;
    final ratio = target > 0 ? (collected / target).clamp(0.0, 1.0) : 0.0;
    final campaignId = card['campaign_id'];
    return RepaintBoundary(
      key: ValueKey('stamp-next-action-$campaignId'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: CgHoverSurface(
          borderRadius: BorderRadius.circular(20),
          child: ClipPath(
            clipper: const CgTicketClipper(
              borderRadius: 20,
              notchRadius: 8,
              verticalSplitFraction: 0.36,
            ),
            child: CustomPaint(
              foregroundPainter: CgTicketBorderPainter(
                borderRadius: 20,
                notchRadius: 8,
                verticalSplitFraction: 0.36,
                borderColor: collected >= target
                    ? const Color(0xFFB3E2C7)
                    : CgColors.warmBorder,
                perforationColor: const Color(0xFFDDCFC4),
              ),
              child: Material(
                color: Colors.white,
                child: InkWell(
                  onTap: onTap,
                  child: Column(
                    children: [
            SizedBox(
              height: 88,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CatalogPhoto(url: '${card['cover_image'] ?? ''}'),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.black.withValues(alpha: 0.78),
                          Colors.black.withValues(alpha: 0.25),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: const Color(0xFFF6C667), width: 1.5),
                          ),
                          child: CircleAvatar(
                            radius: 20,
                            backgroundColor: Colors.white,
                            child: ClipOval(
                              child: SizedBox(
                                width: 36,
                                height: 36,
                                child: CatalogPhoto(
                                    url: '${card['shop_image'] ?? ''}'),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${card['shop_name'] ?? ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w800)),
                              const SizedBox(height: 2),
                              Text('${card['rule_text'] ?? ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 11.5)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                                color: const Color(0x88FFD54F), width: 1),
                          ),
                          child: Text(
                            context.tr('尚餘 $daysLeft 日', '$daysLeft d left'),
                            style: const TextStyle(
                                color: Color(0xFFFFE082),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()]),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            LinearProgressIndicator(
              value: ratio,
              minHeight: 3,
              backgroundColor: const Color(0xFFF6ECE9),
              valueColor: const AlwaysStoppedAnimation<Color>(CgColors.primary),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (var i = 0; i < target; i++)
                              _StampCircle(
                                filled: i < collected,
                                size: 29,
                                index: i,
                                isFinalReward: i == target - 1,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF7EC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFF2D7A4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              context.tr('集齊 $target 個', '$target stamps'),
                              style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: CgColors.textSecondary,
                                  fontFeatures: [FontFeature.tabularFigures()]),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              '${card['reward_title'] ?? ''}',
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  color: CgColors.primary,
                                  fontWeight: FontWeight.w800),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: collected >= target
                          ? const Color(0xFFE7F6EE)
                          : const Color(0xFFFFF8F6),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      card['status'] == 'claimed' ? context.tr('已換領', 'Reward claimed')
                          : card['status'] == 'completed' ? context.tr('可換領', 'Ready to claim')
                          : target - collected == 1 ? context.tr('差一印', 'One stamp to go')
                          : context.tr(
                              '還差 ${target - collected} 個印花即可免費換領',
                              '${target - collected} more stamps to unlock reward',
                            ),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: collected >= target
                            ? const Color(0xFF116435)
                            : CgColors.primary,
                      ),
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
    ),
    ),
    );
  }
}

class _StampCircle extends StatelessWidget {
  const _StampCircle({
    required this.filled,
    this.size = 30,
    this.index = 0,
    this.isFinalReward = false,
  });
  final bool filled;
  final double size;
  final int index;
  final bool isFinalReward;

  @override
  Widget build(BuildContext context) {
    final tilt = filled ? ((index % 3) - 1) * 0.08 : 0.0;
    final stampBody = Container(
      width: size,
      height: size,
      padding: filled ? const EdgeInsets.all(2.2) : EdgeInsets.zero,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: filled
            ? const LinearGradient(
                colors: [CgColors.primary, CgColors.primaryDark],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : null,
        color: filled ? null : CgColors.warmSurface,
        border: Border.all(
          color: filled ? const Color(0xFFF6C667) : const Color(0xFFDDD0C4),
          width: 1.5,
        ),
        boxShadow: filled
            ? const [
                BoxShadow(
                  color: Color(0x26C82832),
                  blurRadius: 5,
                  offset: Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: filled
          ? Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.42),
                  width: 0.9,
                ),
              ),
              child: Center(
                child: Icon(
                  isFinalReward
                      ? Icons.card_giftcard_rounded
                      : Icons.pets_rounded,
                  size: size * 0.48,
                  color: Colors.white,
                ),
              ),
            )
          : Center(
              child: isFinalReward
                  ? Icon(
                      Icons.card_giftcard_rounded,
                      size: size * 0.48,
                      color: CgColors.brassGold,
                    )
                  : Text(
                      '${index + 1}',
                      style: TextStyle(
                        fontSize: size * 0.36,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFFA7988A),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
            ),
    );
    final child = tilt == 0.0
        ? stampBody
        : Transform.rotate(angle: tilt, child: stampBody);
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: filled ? 0.85 : 1.0, end: 1.0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      builder: (_, s, w) => Transform.scale(scale: s, child: w),
      child: child,
    );
  }
}

/// 印花卡詳情頁（對齊概念圖 2）
class StampCardDetailScreen extends StatelessWidget {
  const StampCardDetailScreen({super.key, required this.api, required this.campaignId});
  final ApiClient api;
  final int campaignId;

  @override
  Widget build(BuildContext context) => ApiSessionView(
      api: api, child: _StampCardDetailScreenBody(api: api, campaignId: campaignId));
}

class _StampCardDetailScreenBody extends StatefulWidget {
  const _StampCardDetailScreenBody({required this.api, required this.campaignId});
  final ApiClient api;
  final int campaignId;

  @override
  State<_StampCardDetailScreenBody> createState() => _StampCardDetailScreenState();
}

class _StampCardDetailScreenState extends State<_StampCardDetailScreenBody> {
  Map<String, dynamic>? _card;
  List<Map<String, dynamic>> _events = [];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await widget.api.stampCardDetail(widget.campaignId);
      if (!mounted) return;
      setState(() {
        _card = Map<String, dynamic>.from(data['card'] as Map);
        _events = ((data['events'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _earn() async {
    if (!widget.api.isLoggedIn) {
      showCgToast(context, context.tr('請先登錄後集印花', 'Sign in to earn stamps'));
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await widget.api.earnStamp(widget.campaignId);
      if (!mounted) return;
      showCgToast(context, '${res['message'] ?? '已獲得 1 個印花'}');
      await _load();
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _claim() async {
    final session = widget.api.sessionRevision;
    setState(() => _busy = true);
    try {
      final res = await widget.api.claimStampReward(widget.campaignId);
      if (!mounted) return;
      if (session != widget.api.sessionRevision) return;
      showCgToast(context, '${res['message'] ?? '換領成功'}');
      final walletId = res['wallet_item_id'];
      if (walletId is int && walletId > 0) {
        await openClaimedCouponWallet(context, widget.api, walletItemId: walletId);
        if (!mounted || session != widget.api.sessionRevision) return;
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final c = _card;
    if (_loading || c == null) {
      return Scaffold(
        appBar: AppBar(title: Text(t('印花卡詳情', 'Stamp Card'))),
        body: Center(
          child: _loading
              ? CgBrandLoader(label: t('正在載入印花卡…', 'Loading stamp card…'))
              : TextButton(
                  onPressed: _load,
                  child: Text(t('重新載入印花卡', 'Reload stamp card')),
                ),
        ),
      );
    }
    final target = (c['target_stamps'] as num?)?.toInt() ?? 5;
    final collected = (c['stamps_collected'] as num?)?.toInt() ?? 0;
    final daysLeft = (c['days_left'] as num?)?.toInt() ?? 0;
    final status = '${c['status'] ?? 'in_progress'}';
    final canClaim = status == 'completed';

    final walletItemId = (c['reward_wallet_item_id'] as num?)?.toInt();
    final remaining = (target - collected).clamp(0, target);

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
          t('印花卡詳情', 'Stamp Card Detail'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: t('分享印花卡', 'Share stamp card'),
            icon: const Icon(Icons.ios_share_outlined),
            onPressed: () {
              final text =
                  '${c['shop_name'] ?? ''} · ${c['title'] ?? ''}：${c['rule_text'] ?? ''}，集齊 $target 個換領 ${c['reward_title'] ?? ''}';
              Clipboard.setData(ClipboardData(text: text));
              showCgToast(context, t('已複製印花卡優惠資訊', 'Stamp card info copied'));
            },
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 96),
        children: [
          SizedBox(
            height: 150,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CatalogPhoto(url: '${c['cover_image'] ?? ''}'),
                Container(
                  color: Colors.black.withValues(alpha: 0.45),
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: Colors.white,
                        child: ClipOval(
                          child: SizedBox(
                            width: 46,
                            height: 46,
                            child: CatalogPhoto(url: '${c['shop_image'] ?? ''}'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${c['shop_name'] ?? ''}',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold)),
                            const SizedBox(height: 4),
                            Text('${c['rule_text'] ?? ''}',
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 13)),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: CgColors.primary,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(t('尚餘 $daysLeft 日', '$daysLeft d left'),
                            style: const TextStyle(
                                color: Colors.white, fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            key: const ValueKey('stamp-detail-ticket'),
            padding: const EdgeInsets.all(16),
            child: ClipPath(
              clipper: const CgTicketClipper(
                borderRadius: 20,
                notchRadius: 8,
                verticalSplitFraction: 0.68,
              ),
              child: CustomPaint(
                foregroundPainter: const CgTicketBorderPainter(
                  borderRadius: 20,
                  notchRadius: 8,
                  verticalSplitFraction: 0.68,
                  borderColor: Color(0xFFF2D7A4),
                  perforationColor: Color(0xFFE6C88C),
                ),
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        alignment: WrapAlignment.center,
                        children: [
                          for (var i = 0; i < target; i++)
                            _StampCircle(
                              filled: i < collected,
                              size: 42,
                              index: i,
                              isFinalReward: i == target - 1,
                            ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text(
                        t('集齊 $target 個印花 · 換領 ${c['reward_title'] ?? ''}',
                            'Collect $target stamps for ${c['reward_title'] ?? ''}'),
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        status == 'claimed'
                            ? walletItemId == null ? t('已換領獎賞', 'Reward claimed') : t('已換領優惠券，可隨時到卡包出示使用',
                                'Reward claimed and ready in Q Wallet')
                            : remaining == 0
                                ? t('已集齊全部印花，可換領獎賞',
                                    'All stamps collected! Claim your reward now')
                                : t('尚差 $remaining 個印花即可換領獎賞',
                                    '$remaining more stamp(s) to unlock reward'),
                        style: TextStyle(
                          fontSize: 12,
                          color: remaining == 0
                              ? CgColors.success
                              : CgColors.textSecondary,
                          fontWeight: remaining == 0
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t('獎賞詳情', 'Reward Details'),
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  _detailRow(t('獎賞內容', 'Reward'), '${c['reward_title'] ?? ''}'),
                  _detailRow(t('換領條件', 'Condition'),
                      t('集齊 $target 個印花', 'Collect $target stamps')),
                  _detailRow(t('有效期至', 'Valid until'),
                      '${c['valid_to'] ?? ''}'.split('T').first),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${t('交易記錄', 'Stamp History')} (${_events.length})',
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  if (_events.isEmpty)
                    Text(t('暫無集印花記錄', 'No stamps earned yet'),
                        style: const TextStyle(color: CgColors.textSecondary))
                  else
                    for (final ev in _events)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${'${ev['created_at'] ?? ''}'.split('T').first}  ${ev['note'] ?? ''}',
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            Text('+${ev['delta']} ${t('印花', 'stamp')}',
                                style: const TextStyle(
                                    color: CgColors.primary,
                                    fontWeight: FontWeight.bold)),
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
      bottomNavigationBar: SafeArea(
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: (status == 'claimed' && walletItemId == null)
                        ? Colors.grey
                        : CgColors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24)),
                  ),
                  onPressed: _busy
                      ? null
                      : status == 'claimed'
                          ? (walletItemId != null
                              ? () => openClaimedCouponWallet(
                                    context,
                                    widget.api,
                                    walletItemId: walletItemId,
                                  )
                              : null)
                          : (canClaim ? _claim : _earn),
                  icon: Icon(status == 'claimed'
                      ? Icons.confirmation_number_outlined
                      : canClaim
                          ? Icons.card_giftcard
                          : Icons.add_circle_outline),
                  label: Text(
                    status == 'claimed'
                        ? (walletItemId != null
                            ? t('前往卡包查看優惠券', 'View coupon in Q Wallet')
                            : t('已換領獎賞', 'Reward claimed'))
                        : canClaim
                            ? t('立即換領獎賞', 'Claim reward')
                            : t('領取一個印花', 'Collect one stamp'),
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _detailRow(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            SizedBox(
                width: 90,
                child: Text(k,
                    style: const TextStyle(color: CgColors.textSecondary))),
            Expanded(child: Text(v)),
          ],
        ),
      );
}
