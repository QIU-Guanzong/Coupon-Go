import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../api_client.dart';
import '../language.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import 'account.dart' show openClaimedCouponWallet;

/// 印花卡列表頁（對齊概念圖 3 & 4）：進行中/已完成切換、貓爪/禮盒印花進度條、換領記錄。
class StampCardsScreen extends StatefulWidget {
  const StampCardsScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<StampCardsScreen> createState() => _StampCardsScreenState();
}

class _StampCardsScreenState extends State<StampCardsScreen> {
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
        _inProgress = ((data['in_progress'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _completed = ((data['completed'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openDetail(int campaignId) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          StampCardDetailScreen(api: widget.api, campaignId: campaignId),
    ));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final list = _showCompleted ? _completed : _inProgress;
    return Scaffold(
      backgroundColor: const Color(0xFFFDF7F5),
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFFB31B1B), Color(0xFFD63228)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius:
                      BorderRadius.vertical(bottom: Radius.circular(24)),
                ),
                padding: EdgeInsets.fromLTRB(
                    8, MediaQuery.paddingOf(context).top + 4, 14, 18),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 880),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_back_ios_new,
                                  color: Colors.white),
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                            Expanded(
                              child: Text(
                                t('印花卡', 'Stamp Cards'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                            Image.asset(
                              'assets/images/qbot_peeking.png',
                              height: 44,
                              errorBuilder: (_, __, ___) =>
                                  const SizedBox(width: 44),
                            ),
                          ],
                        ),
                    const SizedBox(height: 8),
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                            color: const Color(0xFFF2D7A4), width: 1.2),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF1F1),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.pets,
                                color: CgColors.primary, size: 26),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(t('我的印花', 'My Stamps'),
                                    style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold)),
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
                            icon: const Icon(Icons.card_giftcard, size: 16),
                            label: Text(t('換領記錄', 'Claimed')),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: CgColors.primary,
                              side: const BorderSide(color: Color(0xFFE7CFCB)),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20)),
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
                    child: Row(
                      children: [
                        Expanded(
                          child: _TabPill(
                            label:
                                '${t('進行中', 'In progress')} (${_inProgress.length})',
                            selected: !_showCompleted,
                            onTap: () => setState(() => _showCompleted = false),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _TabPill(
                            label: '${t('已完成', 'Completed')} (${_completed.length})',
                            selected: _showCompleted,
                            onTap: () => setState(() => _showCompleted = true),
                          ),
                        ),
                      ],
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
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      _showCompleted
                          ? t('尚未完成任何印花卡', 'No completed stamp cards yet')
                          : t('暫時沒有進行中的印花卡', 'No active stamp cards'),
                      style: const TextStyle(color: CgColors.textSecondary),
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
      borderRadius: BorderRadius.circular(22),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? CgColors.primary : Colors.white,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
              color: selected ? CgColors.primary : const Color(0xFFE5D4D0)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: selected ? Colors.white : CgColors.textPrimary,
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
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: InkWell(
        onTap: onTap,
        child: Column(
          children: [
            SizedBox(
              height: 82,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CatalogPhoto(url: '${card['cover_image'] ?? ''}'),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.black.withValues(alpha: 0.72),
                          Colors.black.withValues(alpha: 0.15),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        CircleAvatar(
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
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold)),
                              Text('${card['rule_text'] ?? ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 11)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: CgColors.primary,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            context.tr('尚餘 $daysLeft 日', '$daysLeft d left'),
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (var i = 0; i < target; i++)
                          _StampCircle(filled: i < collected, size: 28),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        context.tr('集齊 $target 個', '$target stamps'),
                        style: const TextStyle(
                            fontSize: 11, color: CgColors.textSecondary),
                      ),
                      Text(
                        '${card['reward_title'] ?? ''}',
                        style: const TextStyle(
                            fontSize: 12,
                            color: CgColors.primary,
                            fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StampCircle extends StatelessWidget {
  const _StampCircle({required this.filled, this.size = 30});
  final bool filled;
  final double size;

  @override
  Widget build(BuildContext context) {
    final child = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? CgColors.primary : const Color(0xFFF3EFEF),
        border: Border.all(
          color: filled ? const Color(0xFFF6C667) : const Color(0xFFD5CCCC),
          width: 1.4,
        ),
      ),
      child: Icon(
        Icons.pets,
        size: size * 0.56,
        color: filled ? Colors.white : const Color(0xFFBDB3B3),
      ),
    );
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
class StampCardDetailScreen extends StatefulWidget {
  const StampCardDetailScreen(
      {super.key, required this.api, required this.campaignId});

  final ApiClient api;
  final int campaignId;

  @override
  State<StampCardDetailScreen> createState() => _StampCardDetailScreenState();
}

class _StampCardDetailScreenState extends State<StampCardDetailScreen> {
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
    setState(() => _busy = true);
    try {
      final res = await widget.api.claimStampReward(widget.campaignId);
      if (!mounted) return;
      showCgToast(context, '${res['message'] ?? '換領成功'}');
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
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final target = (c['target_stamps'] as num?)?.toInt() ?? 5;
    final collected = (c['stamps_collected'] as num?)?.toInt() ?? 0;
    final daysLeft = (c['days_left'] as num?)?.toInt() ?? 0;
    final status = '${c['status'] ?? 'in_progress'}';
    final canClaim = status == 'completed' ||
        (collected >= target && status != 'claimed');

    final walletItemId = (c['reward_wallet_item_id'] as num?)?.toInt();
    final remaining = (target - collected).clamp(0, target);

    return Scaffold(
      backgroundColor: const Color(0xFFFDF7F5),
      appBar: AppBar(
        title: Text(t('印花卡詳情', 'Stamp Card Detail')),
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
          Card(
            margin: const EdgeInsets.all(16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFFF2D7A4)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      for (var i = 0; i < target; i++)
                        _StampCircle(filled: i < collected, size: 42),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    t('集齊 $target 個印花 · 換領 ${c['reward_title'] ?? ''}',
                        'Collect $target stamps for ${c['reward_title'] ?? ''}'),
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    status == 'claimed'
                        ? t('已換領優惠券，可隨時到卡包出示使用',
                            'Reward claimed and ready in Q Wallet')
                        : remaining == 0
                            ? t('已集齊全部印花！立即換領優惠券',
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
                          : Icons.qr_code_scanner),
                  label: Text(
                    status == 'claimed'
                        ? (walletItemId != null
                            ? t('前往卡包查看優惠券', 'View coupon in Q Wallet')
                            : t('已換領獎賞', 'Reward claimed'))
                        : canClaim
                            ? t('立即換領優惠券', 'Claim reward')
                            : t('掃描收據賺印花', 'Scan receipt for stamp'),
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
