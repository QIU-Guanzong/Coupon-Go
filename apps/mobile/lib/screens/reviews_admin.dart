import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../api_client.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import 'merchant_reviews.dart' show buildHkPoliteReplyTemplates;

/// Line B screens: 3-dim review form + shop reviews (F6 v1) and the
/// admin v1 management pages (F4 v1: onboarding review + read-only
/// dashboard). Gap 9: helpful votes + server-side star distribution.
/// Gap 11: the review form picks photos and uploads them through
/// POST /uploads/review-images (see ApiClient.uploadReviewImages)
/// instead of asking for image URLs.

String _stars(int n) => '★' * n + '☆' * (5 - n);

List<String> _splitList(String raw) => raw
    .split(RegExp(r'[,，\n]'))
    .map((e) => e.trim())
    .where((e) => e.isNotEmpty)
    .toList();

PreferredSizeWidget _customerReviewAppBar(String title) => AppBar(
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
    );

/// Full-screen interactive photo lightbox for package, shop, and diner review photos.
Future<void> showReviewPhotoLightbox(
  BuildContext context,
  List<String> images, {
  int initialIndex = 0,
  String? apiBaseUrl,
  String? caption,
}) async {
  if (images.isEmpty) return;
  final start = initialIndex.clamp(0, images.length - 1);
  await showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.90),
    builder: (_) => _PhotoLightbox(
        images: images,
        initialIndex: start,
        apiBaseUrl: apiBaseUrl,
        caption: caption),
  );
}

class _PhotoLightbox extends StatefulWidget {
  const _PhotoLightbox(
      {required this.images,
      required this.initialIndex,
      this.apiBaseUrl,
      this.caption});
  final List<String> images;
  final int initialIndex;
  final String? apiBaseUrl, caption;
  @override
  State<_PhotoLightbox> createState() => _PhotoLightboxState();
}

class _PhotoLightboxState extends State<_PhotoLightbox> {
  late int current = widget.initialIndex;
  late final pageCtrl = PageController(initialPage: widget.initialIndex);

  @override
  void dispose() {
    pageCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final images = widget.images;
    final caption = widget.caption;
    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            PageView.builder(
              key: const ValueKey('review-photo-pager'),
              controller: pageCtrl,
              itemCount: images.length,
              onPageChanged: (idx) => setState(() => current = idx),
              itemBuilder: (_, idx) => InteractiveViewer(
                minScale: 1.0,
                maxScale: 3.5,
                child: Center(
                  child: CatalogPhoto(
                    url: images[idx],
                    apiBaseUrl: widget.apiBaseUrl,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 10,
              left: 14,
              right: 14,
              child: Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${current + 1} / ${images.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.16),
                      foregroundColor: Colors.white,
                    ),
                    tooltip: context.tr('關閉', 'Close'),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (caption != null && caption.trim().isNotEmpty)
              Positioned(
                left: 16,
                right: 16,
                bottom: 18,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    caption.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      height: 1.4,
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

/// Reusable Dianping/OpenRice-style diner review card for detail screens
/// (CouponDetailScreen, ShopDetailScreen, PackageDetailScreen).
class DianpingReviewPreviewCard extends StatelessWidget {
  const DianpingReviewPreviewCard({
    super.key,
    required this.review,
    this.apiBaseUrl,
    this.onTapCard,
  });

  final Review review;
  final String? apiBaseUrl;
  final VoidCallback? onTapCard;

  @override
  Widget build(BuildContext context) {
    final name = review.userName.trim().isEmpty
        ? context.tr('顧客', 'Customer')
        : review.userName.trim();
    final initial = name.characters.first.toUpperCase();
    final dateText = review.createdAt != null
        ? reviewLocalDate(review.createdAt!)
        : (review.redeemedOn ?? '');
    final hasSubScores =
        review.taste > 0 || review.ambience > 0 || review.service > 0;
    final filledStars = review.overall.round().clamp(0, 5);
    final couponLabel = review.couponName?.trim() ?? '';

    return InkWell(
      onTap: onTapCard,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFFCFAFA),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFF0E5E2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFFFFE5E0), Color(0xFFFFF3E0)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    initial,
                    style: const TextStyle(
                      color: CgColors.primary,
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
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
                              '$name · ${review.overall.toStringAsFixed(1)} / 5',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          if (dateText.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Text(
                              dateText,
                              style: const TextStyle(
                                color: CgColors.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Wrap(
                        spacing: 6,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: List.generate(
                              5,
                              (i) => Icon(
                                i < filledStars
                                    ? Icons.star_rounded
                                    : Icons.star_border_rounded,
                                size: 13.5,
                                color: CgColors.amber,
                              ),
                            ),
                          ),
                          if (hasSubScores)
                            Text(
                              context.tr(
                                '口味 ${review.taste} · 環境 ${review.ambience} · 服務 ${review.service}',
                                'Taste ${review.taste} · Ambience ${review.ambience} · Service ${review.service}',
                              ),
                              style: const TextStyle(
                                color: CgColors.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (review.helpfulCount > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0xFFEDE2DF)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.thumb_up_alt_outlined,
                            size: 11.5, color: CgColors.textSecondary),
                        const SizedBox(width: 3),
                        Text(
                          '${review.helpfulCount}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: CgColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            if (review.verifiedUse) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const VerifiedUseBadge(),
                  if (couponLabel.isNotEmpty)
                    Text(
                      couponLabel,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: CgColors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                ],
              ),
            ],
            if (review.tags.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 5,
                runSpacing: 4,
                children: [
                  for (final tag in review.tags.take(4))
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF3F0),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '#$tag',
                        style: const TextStyle(
                          color: CgColors.primary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (review.content.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                review.content,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.48,
                  color: CgColors.textPrimary,
                ),
              ),
            ],
            if (review.images.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var idx = 0;
                      idx < review.images.take(3).length;
                      idx++)
                    GestureDetector(
                      onTap: () => showReviewPhotoLightbox(
                        context,
                        review.images,
                        initialIndex: idx,
                        apiBaseUrl: apiBaseUrl,
                        caption: review.content,
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: SizedBox(
                          width: 72,
                          height: 72,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CatalogPhoto(
                                url: review.images[idx],
                                apiBaseUrl: apiBaseUrl,
                              ),
                              if (idx == 2 && review.images.length > 3)
                                ColoredBox(
                                  color: Colors.black.withValues(alpha: 0.52),
                                  child: Center(
                                    child: Text(
                                      '+${review.images.length - 3}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (review.replyText.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF6F1EF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(Icons.storefront_rounded,
                          size: 14, color: CgColors.primary),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${context.tr('掌櫃回覆：', 'Merchant: ')}${review.replyText.trim()}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: CgColors.textSecondary,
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
    );
  }
}

/// Reusable Dianping 3-dimension & 5-star distribution summary strip
/// for CouponDetailScreen, ShopDetailScreen, and PackageDetailScreen.
class DianpingRatingSummaryStrip extends StatelessWidget {
  const DianpingRatingSummaryStrip({
    super.key,
    required this.overall,
    required this.reviewCount,
    this.taste,
    this.ambience,
    this.service,
    this.distribution = const {},
    this.popularTags = const [],
    this.onTapAll,
  });

  final double overall;
  final int reviewCount;
  final double? taste;
  final double? ambience;
  final double? service;
  final Map<int, int> distribution;
  final List<({String tag, int count})> popularTags;
  final VoidCallback? onTapAll;

  @override
  Widget build(BuildContext context) {
    final distTotal = distribution.values.fold<int>(0, (a, b) => a + b);
    final filledStars = overall.round().clamp(0, 5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: onTapAll,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFFFF8F5), Color(0xFFFFFDF9)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFF2DFDA)),
            ),
            child: Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          overall.toStringAsFixed(1),
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w900,
                            color: CgColors.primary,
                            height: 1.0,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          context.tr('分', '/ 5'),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: CgColors.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(
                        5,
                        (i) => Icon(
                          i < filledStars
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          size: 14,
                          color: CgColors.amber,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      context.tr('$reviewCount 條真實評價', '$reviewCount reviews'),
                      style: const TextStyle(
                        fontSize: 11,
                        color: CgColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 14),
                Container(
                  width: 1,
                  height: 56,
                  color: const Color(0xFFEDE0DC),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: distTotal > 0
                      ? Column(
                          children: [
                            for (final star in const [5, 4, 3])
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 28,
                                      child: Text(
                                        '$star★',
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          color: CgColors.textSecondary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: ClipRRect(
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        child: LinearProgressIndicator(
                                          minHeight: 5.5,
                                          value: (distribution[star] ?? 0) /
                                              distTotal,
                                          backgroundColor:
                                              const Color(0xFFF1E6E3),
                                          valueColor:
                                              const AlwaysStoppedAnimation<
                                                  Color>(CgColors.amber),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        )
                      : Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            if (taste != null)
                              _subChip(context.tr('口味', 'Taste'), taste!),
                            if (ambience != null)
                              _subChip(context.tr('環境', 'Ambience'), ambience!),
                            if (service != null)
                              _subChip(context.tr('服務', 'Service'), service!),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
        if (taste != null || ambience != null || service != null) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (taste != null) _subChip(context.tr('口味', 'Taste'), taste!),
              if (ambience != null)
                _subChip(context.tr('環境', 'Ambience'), ambience!),
              if (service != null)
                _subChip(context.tr('服務', 'Service'), service!),
            ],
          ),
        ],
        if (popularTags.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final item in popularTags.take(6))
                InkWell(
                  onTap: onTapAll,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF3F0),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0xFFF3D5CF)),
                    ),
                    child: Text(
                      item.count > 0
                          ? '${item.tag} (${item.count})'
                          : item.tag,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: CgColors.primary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _subChip(String label, double val) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFFAF6F5),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFEDE2DF)),
        ),
        child: Text(
          '$label ${val.toStringAsFixed(1)}',
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: CgColors.textPrimary,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      );
}

/// Review form: opened from a used (status 2) wallet item. Three 1-5
/// dimensions, text, tags, photos.
class ReviewFormScreen extends StatefulWidget {
  const ReviewFormScreen(
      {super.key, required this.api, required this.item, this.redemptionId});

  final ApiClient api;
  final WalletItem item;
  final int? redemptionId;

  @override
  State<ReviewFormScreen> createState() => _ReviewFormScreenState();
}

class _ReviewFormScreenState extends State<ReviewFormScreen> {
  int _taste = 5;
  int _ambience = 5;
  int _service = 5;
  bool _claimPoints = true;
  final _content = TextEditingController();
  final _tags = TextEditingController();
  final List<Uint8List> _pickedBytes = [];
  final List<String> _pickedNames = [];
  bool _submitting = false;

  @override
  void dispose() {
    _content.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _pickImages() async {
    if (publicTrial) return;
    const maxImages = 6;
    if (_pickedBytes.length >= maxImages) {
      showCgToast(context, context.tr('圖片最多 6 張', 'Add up to 6 photos.'));
      return;
    }
    try {
      final files = await ImagePicker().pickMultiImage();
      if (files.isEmpty) return;
      final take = files.take(maxImages - _pickedBytes.length).toList();
      final bytes = <Uint8List>[];
      final names = <String>[];
      for (final f in take) {
        bytes.add(await f.readAsBytes());
        names.add(f.name);
      }
      if (!mounted) return;
      setState(() {
        _pickedBytes.addAll(bytes);
        _pickedNames.addAll(names);
      });
    } catch (_) {
      if (mounted) {
        showCgToast(
            context,
            context.tr(
                '未能打開相簿，請重試', 'Could not open your photos. Try again.'));
      }
    }
  }

  Widget _dimRow(String label, int value, void Function(int) onPick) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        ...List.generate(5, (i) {
          final n = i + 1;
          return IconButton(
            tooltip: context.tr('$label $n 星', '$label $n stars'),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 40),
            iconSize: 20,
            icon: Icon(n <= value ? Icons.star : Icons.star_border,
                color: CgColors.amber),
            onPressed: () => setState(() => onPick(n)),
          );
        }),
        const SizedBox(width: 4),
        Text('$value 分',
            style: const TextStyle(
                color: CgColors.textSecondary, fontWeight: FontWeight.w600)),
      ],
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (_content.text.trim().length > 500) {
      showCgToast(
          context, context.tr('文字最多 500 字', 'Enter up to 500 characters.'));
      return;
    }
    final api = widget.api;
    final revision = api.sessionRevision;
    bool current() =>
        mounted && identical(api, widget.api) && api.sessionRevision == revision;
    setState(() => _submitting = true);
    try {
      var images = <String>[];
      if (!publicTrial && _pickedBytes.isNotEmpty) {
        final uploaded = await widget.api.uploadReviewImages(_pickedBytes);
        images = uploaded.map((e) => '$e').toList();
      }
      if (!current()) return;
      final data = await api.submitReview(
        walletItemId: widget.item.id,
        redemptionId: widget.redemptionId,
        taste: _taste,
        ambience: _ambience,
        service: _service,
        content: _content.text.trim(),
        images: images,
        tags: _splitList(_tags.text),
        claimPoints: _claimPoints,
      );
      if (!mounted || !current()) return;
      final review = data['review'];
      if (review is Map && review['shop_id'] is int && review['id'] is int) {
        api.reviewSubmitted.value =
            (shopId: review['shop_id'], reviewId: review['id']);
      }
      final points = widget.api.appConfig.value.pointsReview;
      final awarded = review is Map && review['points_given'] == true;
      final pointsLine = awarded && points != null && points > 0
          ? context.tr('已獲得 $points 積分', 'You earned $points points')
          : context.tr('評價已提交。', 'Your review was submitted.');
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(c.tr('評價成功', 'Review submitted')),
          content: Text(pointsLine),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(c.tr('確定', 'OK'))),
          ],
        ),
      );
      if (!mounted || !current()) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted && current()) showCgToast(context, e.message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: _customerReviewAppBar(context.tr('寫評價', 'Write a review')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              ClipPath(
                key: const ValueKey('review-form-ticket'),
                clipper: const CgTicketClipper(
                  borderRadius: 18,
                  notchRadius: 8,
                  verticalSplitFraction: 0.34,
                ),
                child: CustomPaint(
                  foregroundPainter: const CgTicketBorderPainter(
                    borderColor: Color(0xFFE7DDD2),
                    perforationColor: Color(0xFFD5B7AC),
                    borderRadius: 18,
                    notchRadius: 8,
                    verticalSplitFraction: 0.34,
                  ),
                  child: Material(
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            context.tr('VERIFIED DINE-IN · 核銷體驗評分',
                                'VERIFIED DINE-IN REVIEW'),
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                              color: CgColors.brassGold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(widget.item.couponName,
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Text(widget.item.shopName,
                              style: const TextStyle(
                                  color: CgColors.textSecondary)),
                          const SizedBox(height: 18),
                          _dimRow(context.tr('口味', 'Taste'), _taste,
                              (v) => _taste = v),
                          _dimRow(context.tr('環境', 'Atmosphere'), _ambience,
                              (v) => _ambience = v),
                          _dimRow(context.tr('服務', 'Service'), _service,
                              (v) => _service = v),
                        ],
                      ),
                    ),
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
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _content,
                        maxLines: 3,
                        maxLength: 500,
                        decoration: InputDecoration(
                            hintText: context.tr('寫幾句到店體驗（選填）',
                                'Share a few words about your visit (optional)'),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                            )),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _tags,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                            hintText: context.tr('推薦菜 / 標籤（用逗號分隔）',
                                'Recommended dishes / tags (comma-separated)'),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                            )),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 36,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final tag in [
                              context.tr('出餐快', 'Fast service'),
                              context.tr('份量足', 'Generous portions'),
                              context.tr('環境乾淨', 'Clean ambience'),
                              context.tr('性價比高', 'Great value'),
                              context.tr('服務貼心', 'Friendly staff'),
                              context.tr('會再回購', 'Would return'),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: FilterChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(tag,
                                      style: const TextStyle(fontSize: 12)),
                                  selected:
                                      _splitList(_tags.text).contains(tag),
                                  onSelected: (selected) {
                                    final current = _splitList(_tags.text);
                                    if (selected) {
                                      if (!current.contains(tag)) {
                                        current.add(tag);
                                      }
                                    } else {
                                      current.remove(tag);
                                    }
                                    _tags.text = current.join('，');
                                    setState(() {});
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (!publicTrial) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(64, 44),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: _submitting ? null : _pickImages,
                          icon: const Icon(Icons.photo_library, size: 18),
                          label: Text(_pickedBytes.isEmpty
                              ? context.tr('加入照片（選填，最多 6 張）',
                                  'Add photos (optional, up to 6)')
                              : context.tr('已選 ${_pickedBytes.length} 張（最多 6 張）',
                                  '${_pickedBytes.length} of 6 selected')),
                        ),
                      ],
                      if (!publicTrial && _pickedBytes.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: List.generate(_pickedBytes.length, (i) {
                            return Stack(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.memory(_pickedBytes[i],
                                      width: 72, height: 72, fit: BoxFit.cover),
                                ),
                                Positioned(
                                  right: 0,
                                  top: 0,
                                  child: GestureDetector(
                                    onTap: () => setState(() {
                                      _pickedBytes.removeAt(i);
                                      _pickedNames.removeAt(i);
                                    }),
                                    child: Container(
                                      decoration: const BoxDecoration(
                                          color: Colors.black54,
                                          shape: BoxShape.circle),
                                      child: const Icon(Icons.close,
                                          size: 18, color: Colors.white),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }),
                        ),
                      ],
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title:
                            Text(context.tr('領取評價積分', 'Earn review points')),
                        subtitle: Text(context.tr('核銷撤銷後，這筆評價積分也會扣回。',
                            'These points are removed if the redemption is reversed.')),
                        value: _claimPoints,
                        onChanged: (v) =>
                            setState(() => _claimPoints = v ?? true),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    elevation: 0,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: _submitting ? null : _submit,
                  child: Text(
                    _submitting
                        ? context.tr('提交中…', 'Submitting…')
                        : context.tr('提交評價', 'Submit review'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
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

/// Shop reviews: Dianping-style aggregate scorecard (big score + 5-star bars
/// + 3-dim sub-scores + popular sentiment tags) + visible review list.
class ShopReviewsScreen extends StatefulWidget {
  const ShopReviewsScreen({super.key, required this.api, required this.shop});

  final ApiClient api;
  final Shop shop;

  @override
  State<ShopReviewsScreen> createState() => _ShopReviewsScreenState();
}

class _ShopReviewsScreenState extends State<ShopReviewsScreen> {
  ShopRating? _rating;
  List<Review> _reviews = [];
  int _total = 0;
  bool _hasImagesOnly = false;
  bool _loading = false;
  String? _error;
  String _sort = 'latest'; // latest | helpful
  String? _selectedTag;
  int? _selectedStar;
  final Map<int, int> _helpfulCountOverrides = {};
  final Map<int, bool> _helpedOverrides = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  int _helpfulCount(Review rev) =>
      _helpfulCountOverrides[rev.id] ?? rev.helpfulCount;

  bool _helpedByMe(Review rev) =>
      _helpedOverrides[rev.id] ?? rev.helpedByMe;

  Future<void> _vote(Review rev) async {
    if (!widget.api.isLoggedIn) {
      showCgToast(context, context.tr('請先登入再投票', 'Sign in to vote.'));
      return;
    }
    final helpful = !_helpedByMe(rev);
    try {
      final res = await widget.api.toggleHelpfulReview(rev.id, helpful);
      if (!mounted) return;
      setState(() {
        _helpfulCountOverrides[rev.id] =
            res['helpful_count'] as int? ?? _helpfulCount(rev);
        _helpedOverrides[rev.id] = res['helped_by_me'] as bool? ?? helpful;
      });
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final pair = await Future.wait([
        widget.api.shopRating(widget.shop.id),
        widget.api.shopReviews(
          widget.shop.id,
          hasImages: _hasImagesOnly,
          sort: _sort,
        ),
      ]);
      final rating = pair[0];
      final list = pair[1];
      if (!mounted) return;
      setState(() {
        _rating = ShopRating.fromJson(rating);
        _reviews = (list['reviews'] as List)
            .map((e) => Review.fromJson(e))
            .where(
                (review) => review.status.isEmpty || review.status == 'visible')
            .toList();
        _total = list['total'] as int? ?? _reviews.length;
        _loading = false;
      });
    } on ApiException catch (_) {
      if (mounted) {
        setState(() {
          _error = '網絡不穩定，請重試';
          _loading = false;
        });
      }
    }
  }

  Map<int, int> get _distribution {
    final d = _rating?.ratingDistribution;
    if (d == null || d.isEmpty) return {5: 0, 4: 0, 3: 0, 2: 0, 1: 0};
    return {for (var s = 1; s <= 5; s++) s: d[s] ?? 0};
  }

  List<({String tag, int count})> get _availableTags {
    final serverTags = _rating?.popularTags ?? const [];
    if (serverTags.isNotEmpty) return serverTags;
    final counts = <String, int>{};
    for (final rev in _reviews) {
      for (final raw in rev.tags.toSet()) {
        final t = raw.trim();
        if (t.isNotEmpty) counts[t] = (counts[t] ?? 0) + 1;
      }
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in entries.take(8)) (tag: e.key, count: e.value)];
  }

  List<Review> get _filteredReviews {
    var list = _reviews;
    if (_selectedStar case final star?) {
      list = list.where((r) => r.overall.round() == star).toList();
    }
    final tag = _selectedTag;
    if (tag != null && tag.isNotEmpty) {
      list = list.where((r) => r.tags.contains(tag)).toList();
    }
    return list;
  }

  Widget _distributionBar(int star, int count, int total) {
    final frac = total == 0 ? 0.0 : count / total;
    final selected = _selectedStar == star;
    return InkWell(
      key: ValueKey('review-star-filter-$star'),
      borderRadius: BorderRadius.circular(8),
      onTap: count == 0 && !selected
          ? null
          : () => setState(() => _selectedStar = selected ? null : star),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFFFF1F1) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            SizedBox(
                width: 34,
                child: Text(context.tr('$star 星', '$star ★'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                      color:
                          selected ? CgColors.primary : CgColors.textSecondary,
                    ))),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: frac,
                  backgroundColor: const Color(0xFFF0E8E6),
                  color: selected ? CgColors.primary : CgColors.amber,
                  minHeight: 7,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
                width: 26,
                child: Text('$count',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight:
                            selected ? FontWeight.w800 : FontWeight.w500,
                        color: selected
                            ? CgColors.primary
                            : CgColors.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()]))),
          ],
        ),
      ),
    );
  }

  Widget _replyBox(Review review) {
    final theme = Theme.of(context);
    final repliedAt = review.repliedAt;
    return Container(
      key: ValueKey('customer-reply-${review.id}'),
      width: double.infinity,
      margin: const EdgeInsets.only(top: CgTheme.space8),
      padding: const EdgeInsets.all(CgTheme.space12),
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
              const Icon(Icons.storefront_rounded,
                  size: 15, color: CgColors.primary),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  [
                    review.replyEdited
                        ? context.tr('商戶回覆（已編輯）', 'Merchant reply (edited)')
                        : context.tr('商戶回覆', 'Merchant reply'),
                    if (repliedAt != null) reviewLocalDate(repliedAt),
                  ].join(' · '),
                  style: theme.textTheme.labelLarge
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: CgTheme.space4),
          Text(
            review.replyText,
            style: const TextStyle(height: 1.45),
          ),
        ],
      ),
    );
  }

  Widget? _verifiedUse(Review review) {
    if (!review.verifiedUse) return null;
    final coupon = review.couponName?.trim();
    final redeemedOn = review.redeemedOn;
    final receipt = [
      if (coupon != null && coupon.isNotEmpty) coupon,
      if (redeemedOn != null) redeemedOn,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const VerifiedUseBadge(),
          if (receipt.isNotEmpty)
            Text(receipt, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _rating;
    final dist = _distribution;
    final distTotal = dist.values.fold<int>(0, (a, b) => a + b);
    final tags = _availableTags;
    final displayed = _filteredReviews;
    final photoEntries = <({String url, String caption})>[];
    for (final rev in _reviews) {
      for (final img in rev.images) {
        if (img.trim().isEmpty) continue;
        final who = rev.userName.trim().isEmpty
            ? context.tr('食客', 'Diner')
            : rev.userName.trim();
        photoEntries.add((
          url: img,
          caption: '$who · ${rev.overall.toStringAsFixed(1)}★',
        ));
        if (photoEntries.length >= 12) break;
      }
      if (photoEntries.length >= 12) break;
    }

    return Scaffold(
      backgroundColor: CgColors.pageBg,
      appBar: _customerReviewAppBar(context.tr(
          '${widget.shop.name} · 評價', '${widget.shop.name} · Reviews')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: Column(
            children: [
              Card(
                elevation: 0,
                color: Colors.white,
                margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: Color(0xFFEDE2DF)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: _loading && r == null
                      ? const SkeletonBox(height: 64)
                      : r == null || r.reviewCount == 0
                          ? Text(context.tr('暫無計入星級的評價。',
                              'No reviews count toward the rating yet.'))
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 10),
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          colors: [
                                            Color(0xFFFFF5F2),
                                            Color(0xFFFFFBF5)
                                          ],
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                        ),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                            color: const Color(0xFFF3DAD4)),
                                      ),
                                      child: Column(
                                        children: [
                                          Text(
                                            r.overall?.toStringAsFixed(1) ??
                                                '-',
                                            style: const TextStyle(
                                              fontSize: 32,
                                              fontWeight: FontWeight.w900,
                                              color: CgColors.primary,
                                              height: 1.0,
                                              fontFeatures: [
                                                FontFeature.tabularFigures()
                                              ],
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: List.generate(
                                              5,
                                              (i) => Icon(
                                                i <
                                                        (r.overall ?? 0)
                                                            .round()
                                                            .clamp(0, 5)
                                                    ? Icons.star_rounded
                                                    : Icons.star_border_rounded,
                                                size: 14,
                                                color: CgColors.amber,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            context.tr(
                                              '${r.overall?.toStringAsFixed(1) ?? '-'} 分 · ${r.reviewCount} 條計入星級的評價',
                                              '${r.overall?.toStringAsFixed(1) ?? '-'} / 5 · ${r.reviewCount} rated reviews',
                                            ),
                                            style: const TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            context.tr(
                                              '口味 ${r.taste?.toStringAsFixed(1) ?? '-'}　環境 ${r.ambience?.toStringAsFixed(1) ?? '-'}　服務 ${r.service?.toStringAsFixed(1) ?? '-'}',
                                              'Taste ${r.taste?.toStringAsFixed(1) ?? '-'} · Ambience ${r.ambience?.toStringAsFixed(1) ?? '-'} · Service ${r.service?.toStringAsFixed(1) ?? '-'}',
                                            ),
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color: CgColors.textSecondary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          ...[5, 4, 3, 2, 1].map((s) =>
                                              _distributionBar(
                                                  s, dist[s] ?? 0, distTotal)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                    context.tr('只有已核銷的用戶可以寫評價。',
                                        'Only customers who redeemed an offer can write a review.'),
                                    style: const TextStyle(
                                        color: CgColors.textSecondary,
                                        fontSize: 12)),
                              ],
                            ),
                ),
              ),
              if (photoEntries.isNotEmpty)
                Container(
                  key: const ValueKey('shop-reviews-photo-wall'),
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFEDE2DF)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.photo_library_outlined,
                              size: 15, color: CgColors.brassGold),
                          const SizedBox(width: 6),
                          Text(
                            context.tr(
                              '食客實拍相冊 (${photoEntries.length})',
                              'Diner photo gallery (${photoEntries.length})',
                            ),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: CgColors.editorialInk,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 76,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: photoEntries.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 8),
                          itemBuilder: (_, idx) {
                            final item = photoEntries[idx];
                            return GestureDetector(
                              onTap: () => showReviewPhotoLightbox(
                                context,
                                [for (final p in photoEntries) p.url],
                                initialIndex: idx,
                                apiBaseUrl: widget.api.baseUrl,
                                caption: item.caption,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: SizedBox(
                                  width: 76,
                                  height: 76,
                                  child: CatalogPhoto(
                                    url: item.url,
                                    apiBaseUrl: widget.api.baseUrl,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: CgTheme.space8,
                      runSpacing: CgTheme.space4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          context.tr('評價列表（共 $_total 條）', 'Reviews ($_total)'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        ChoiceChip(
                          label: Text(context.tr('最新', 'Latest')),
                          selected: _sort == 'latest',
                          onSelected: (_) {
                            setState(() => _sort = 'latest');
                            _load();
                          },
                        ),
                        ChoiceChip(
                          label: Text(context.tr('最有用', 'Most helpful')),
                          selected: _sort == 'helpful',
                          onSelected: (_) {
                            setState(() => _sort = 'helpful');
                            _load();
                          },
                        ),
                        FilterChip(
                          label: Text(context.tr('只看有圖', 'With photos')),
                          selected: _hasImagesOnly,
                          onSelected: (v) {
                            setState(() => _hasImagesOnly = v);
                            _load();
                          },
                        ),
                        if (_selectedStar != null)
                          InputChip(
                            key: const ValueKey('review-active-star-chip'),
                            label: Text(context.tr('只看 $_selectedStar 星',
                                '$_selectedStar★ only')),
                            selected: true,
                            selectedColor: const Color(0xFFFFEAE8),
                            onDeleted: () =>
                                setState(() => _selectedStar = null),
                            onPressed: () =>
                                setState(() => _selectedStar = null),
                          ),
                      ],
                    ),
                    if (tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 32,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final item in tags)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: () => setState(() {
                                    _selectedTag = _selectedTag == item.tag
                                        ? null
                                        : item.tag;
                                  }),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: _selectedTag == item.tag
                                          ? CgColors.primary
                                          : const Color(0xFFFFF3F0),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: _selectedTag == item.tag
                                            ? CgColors.primary
                                            : const Color(0xFFF2D4CE),
                                      ),
                                    ),
                                    child: Text(
                                      item.count > 0
                                          ? '#${item.tag} (${item.count})'
                                          : '#${item.tag}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: _selectedTag == item.tag
                                            ? Colors.white
                                            : CgColors.primary,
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
              const SizedBox(height: 4),
              Expanded(
                child: _loading
                    ? ListView(
                        padding: const EdgeInsets.all(12),
                        children: const [
                          SkeletonBox(height: 96),
                          SizedBox(height: 8),
                          SkeletonBox(height: 96),
                        ],
                      )
                    : _error != null
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(context.tr('網絡不穩定，請重試',
                                    'Could not load reviews. Try again.')),
                                const SizedBox(height: 12),
                                ElevatedButton(
                                    onPressed: _load,
                                    child:
                                        Text(context.tr('重試', 'Try again'))),
                              ],
                            ),
                          )
                        : displayed.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text((_selectedTag != null ||
                                            _selectedStar != null)
                                        ? context.tr('暫無符合條件的評價。',
                                            'No reviews match this filter.')
                                        : context.tr(
                                            '暫時沒有評價。', 'No reviews yet.')),
                                    const SizedBox(height: 12),
                                    ElevatedButton(
                                        onPressed: () {
                                          if (_selectedTag != null ||
                                              _selectedStar != null) {
                                            setState(() {
                                              _selectedTag = null;
                                              _selectedStar = null;
                                            });
                                          } else {
                                            _load();
                                          }
                                        },
                                        child: Text((_selectedTag != null ||
                                                _selectedStar != null)
                                            ? context.tr(
                                                '清除篩選條件', 'Clear filters')
                                            : context.tr('重新載入', 'Reload'))),
                                  ],
                                ),
                              )
                            : RefreshIndicator(
                                onRefresh: _load,
                                child: ListView.builder(
                                  padding: const EdgeInsets.only(bottom: 20),
                                  itemCount: displayed.length,
                                  itemBuilder: (_, i) {
                                    final rev = displayed[i];
                                    final verifiedUse = _verifiedUse(rev);
                                    final uName = rev.userName.isEmpty
                                        ? context.tr('用戶', 'Customer')
                                        : rev.userName;
                                    final dateStr = rev.createdAt != null
                                        ? reviewLocalDate(rev.createdAt!)
                                        : '';
                                    return RepaintBoundary(
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            12, 8, 12, 0),
                                        child: CgHoverSurface(
                                          borderRadius:
                                              BorderRadius.circular(18),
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
                                              padding: const EdgeInsets.all(14),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Container(
                                                  width: 36,
                                                  height: 36,
                                                  decoration:
                                                      const BoxDecoration(
                                                    gradient: LinearGradient(
                                                      colors: [
                                                        Color(0xFFFFE5E0),
                                                        Color(0xFFFFF3E0)
                                                      ],
                                                    ),
                                                    shape: BoxShape.circle,
                                                  ),
                                                  alignment: Alignment.center,
                                                  child: Text(
                                                    uName.characters.first
                                                        .toUpperCase(),
                                                    style: const TextStyle(
                                                      color: CgColors.primary,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      fontSize: 14,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        '$uName · ${rev.overall.toStringAsFixed(1)}/5',
                                                        style: const TextStyle(
                                                            fontWeight:
                                                                FontWeight
                                                                    .w800),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        context.tr(
                                                          '口味 ${_stars(rev.taste)}　環境 ${_stars(rev.ambience)}　服務 ${_stars(rev.service)}',
                                                          'Taste ${_stars(rev.taste)} · Ambience ${_stars(rev.ambience)} · Service ${_stars(rev.service)}',
                                                        ),
                                                        style: const TextStyle(
                                                          fontSize: 12,
                                                          color: CgColors
                                                              .textSecondary,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                if (dateStr.isNotEmpty)
                                                  Text(
                                                    dateStr,
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      color: CgColors
                                                          .textSecondary,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            if (verifiedUse != null)
                                              verifiedUse,
                                            if (rev.tags.isNotEmpty)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 8),
                                                child: Wrap(
                                                  spacing: 6,
                                                  runSpacing: 4,
                                                  children: [
                                                    for (final tag in rev.tags)
                                                      Container(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                                horizontal: 8,
                                                                vertical: 3),
                                                        decoration:
                                                            BoxDecoration(
                                                          color: const Color(
                                                              0xFFFFF3F0),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(6),
                                                        ),
                                                        child: Text(
                                                          '#$tag',
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 11.5,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color: CgColors
                                                                .primary,
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            if (rev.content.isNotEmpty)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 8),
                                                child: Text(
                                                  rev.content,
                                                  style: const TextStyle(
                                                    height: 1.5,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                              ),
                                            if (rev.images.isNotEmpty)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 10),
                                                child: Wrap(
                                                  spacing: 8,
                                                  runSpacing: 8,
                                                  children: List.generate(
                                                    rev.images.length,
                                                    (idx) => GestureDetector(
                                                      onTap: () =>
                                                          showReviewPhotoLightbox(
                                                        context,
                                                        rev.images,
                                                        initialIndex: idx,
                                                        apiBaseUrl:
                                                            widget.api.baseUrl,
                                                        caption: rev.content,
                                                      ),
                                                      child: ClipRRect(
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(10),
                                                        child: SizedBox(
                                                          width: 82,
                                                          height: 82,
                                                          child: CatalogPhoto(
                                                            url:
                                                                rev.images[idx],
                                                            apiBaseUrl: widget
                                                                .api.baseUrl,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            Row(
                                              children: [
                                                if (!rev.countsTowardRating &&
                                                    rev.status != 'disputed')
                                                  Expanded(
                                                    child: Text(
                                                      context.tr('此評價未計入星級',
                                                          'This review does not count toward the rating'),
                                                      style: const TextStyle(
                                                        color: CgColors
                                                            .textSecondary,
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                  )
                                                else
                                                  const Spacer(),
                                                TextButton.icon(
                                                  onPressed: () => _vote(rev),
                                                  icon: Icon(
                                                      _helpedByMe(rev)
                                                          ? Icons.thumb_up
                                                          : Icons
                                                              .thumb_up_outlined,
                                                      size: 17),
                                                  label: Text(_helpedByMe(rev)
                                                      ? context.tr(
                                                          '已投有用 (${_helpfulCount(rev)})',
                                                          'Marked helpful (${_helpfulCount(rev)})')
                                                      : context.tr(
                                                          '有用 (${_helpfulCount(rev)})',
                                                          'Helpful (${_helpfulCount(rev)})')),
                                                ),
                                              ],
                                            ),
                                              if (rev.replyText.isNotEmpty)
                                                _replyBox(rev),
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
            ],
          ),
        ),
      ),
    );
  }
}

/// Merchant reply to bad reviews (UI_SPEC §7): reviews of 2 stars or
/// less without a reply, for the shop's own merchant / admin.
class MerchantReviewReplyScreen extends StatefulWidget {
  const MerchantReviewReplyScreen({
    super.key,
    required this.api,
    required this.shopId,
    this.shopName,
    this.expectedSessionRevision,
  });

  final ApiClient api;
  final int shopId;
  final String? shopName;
  final int? expectedSessionRevision;

  @override
  State<MerchantReviewReplyScreen> createState() =>
      _MerchantReviewReplyScreenState();
}

class _MerchantReviewReplyScreenState extends State<MerchantReviewReplyScreen> {
  List<Review> _reviews = [];
  bool _loading = false;
  bool _loadFailed = false;
  late final int _sessionRevision;

  bool get _current =>
      mounted && widget.api.sessionRevision == _sessionRevision;

  @override
  void initState() {
    super.initState();
    _sessionRevision =
        widget.expectedSessionRevision ?? widget.api.sessionRevision;
    _load();
  }

  Future<void> _load() async {
    if (!_current) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final list = await widget.api.shopReviews(widget.shopId);
      if (!_current) return;
      final all =
          (list['reviews'] as List).map((e) => Review.fromJson(e)).toList();
      setState(() {
        _reviews =
            all.where((r) => r.overall <= 2 && r.replyText.isEmpty).toList();
        _loading = false;
      });
    } on ApiException catch (_) {
      if (_current) {
        setState(() {
          _loadFailed = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _reply(Review rev) async {
    if (!_current) return;
    final ctrl = TextEditingController();
    var smartCursor = 0;
    String? text;
    try {
      text = await showDialog<String>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogCtx, setDialogState) => ListenableBuilder(
            listenable: widget.api,
            builder: (c, _) {
              if (!_current) {
                return AlertDialog(
                  content: Text(c.tr(
                    '帳戶已切換，請返回重試。',
                    'The account changed. Go back and try again.',
                  )),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: Text(c.tr('關閉', 'Close')),
                    ),
                  ],
                );
              }
              final templates = buildHkPoliteReplyTemplates(
                rev,
                shopName: widget.shopName,
                english: LanguageScope.of(c).english,
              );
              void applyBody(String body) {
                ctrl.value = TextEditingValue(
                  text: body,
                  selection: TextSelection.collapsed(offset: body.length),
                );
                setDialogState(() {});
              }

              return AlertDialog(
                title: Text(c.tr('回覆差評', 'Reply to review')),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        key: const ValueKey('bad-review-reply-templates'),
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFCF5),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFEBD7A7)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  c.tr('零算力港味禮貌回評', 'Zero-compute HK reply'),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: CgColors.vendorLink,
                                  ),
                                ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: templates.isEmpty
                                      ? null
                                      : () {
                                          final pick = templates[
                                              smartCursor % templates.length];
                                          smartCursor++;
                                          applyBody(pick.body);
                                        },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFF1D6),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      c.tr('一鍵生成', '1-tap draft'),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF7A4E00),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final tpl in templates)
                                  InkWell(
                                    borderRadius: BorderRadius.circular(14),
                                    onTap: () => applyBody(tpl.body),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 9, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                            color: const Color(0xFFE7CE92)),
                                      ),
                                      child: Text(
                                        tpl.label,
                                        style: const TextStyle(
                                          fontSize: 11.5,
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
                      ),
                      TextField(
                        controller: ctrl,
                        maxLines: 4,
                        maxLength: 500,
                        decoration: InputDecoration(
                          hintText: c.tr('寫下商戶回覆…', 'Write a reply…'),
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text(c.tr('取消', 'Cancel')),
                  ),
                  TextButton(
                    onPressed: () =>
                        Navigator.pop(dialogContext, ctrl.text.trim()),
                    child: Text(c.tr('發送回覆', 'Send reply')),
                  ),
                ],
              );
            },
          ),
        ),
      );
    } finally {
      ctrl.dispose();
    }
    if (!_current || text == null || text.isEmpty) return;
    try {
      await widget.api.replyReview(rev.id, text);
      if (!mounted || !_current) return;
      showCgToast(context, context.tr('回覆已發送', 'Reply sent'));
      await _load();
    } on ApiException catch (e) {
      if (mounted && _current) showCgToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.api,
      builder: _build,
    );
  }

  Widget _build(BuildContext context, Widget? child) {
    final title = context.tr('差評回覆', 'Review replies');
    final shopName = _current ? widget.shopName : null;
    return Scaffold(
      backgroundColor: CgColors.vendorPage,
      appBar: AppBar(
          title: Text(shopName == null ? title : '$shopName · $title',
              style: const TextStyle(fontWeight: FontWeight.w800))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: CgTheme.listMaxWidth),
          child: !_current
              ? Center(
                  child: Text(context.tr(
                  '帳戶已切換，請返回重試。',
                  'The account changed. Go back and try again.',
                )))
              : _loading
                  ? ListView(
                      padding: const EdgeInsets.all(12),
                      children: const [
                        SkeletonBox(height: 96),
                        SizedBox(height: 8),
                        SkeletonBox(height: 96),
                      ],
                    )
                  : _loadFailed
                      ? Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(context.tr('未能載入評價，請重試。',
                                  'Could not load reviews. Try again.')),
                              const SizedBox(height: 12),
                              ElevatedButton(
                                  onPressed: _load,
                                  child: Text(context.tr('重試', 'Try again'))),
                            ],
                          ),
                        )
                      : _reviews.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(context.tr('沒有待回覆的差評。',
                                      'No reviews awaiting a reply.')),
                                  const SizedBox(height: 12),
                                  ElevatedButton(
                                      onPressed: _load,
                                      child:
                                          Text(context.tr('重新載入', 'Reload'))),
                                ],
                              ),
                            )
                          : RefreshIndicator(
                              onRefresh: _load,
                              child: ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 8, 12, 20),
                                itemCount: _reviews.length,
                                itemBuilder: (_, i) {
                                  final rev = _reviews[i];
                                  return Card(
                                    elevation: 0,
                                    color: Colors.white,
                                    margin: const EdgeInsets.only(bottom: 10),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(18),
                                      side: const BorderSide(
                                          color: CgColors.vendorBorder),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                              '${rev.userName.isEmpty ? context.tr('用戶', 'Customer') : rev.userName} · ${rev.overall.toStringAsFixed(1)}/5',
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.w800)),
                                          if (rev.content.isNotEmpty)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                  top: 6),
                                              child: Text(rev.content),
                                            ),
                                          const SizedBox(height: 10),
                                          if (!publicTrial)
                                            Align(
                                              alignment: Alignment.centerRight,
                                              child: ElevatedButton(
                                                style: ElevatedButton.styleFrom(
                                                  minimumSize:
                                                      const Size(88, 42),
                                                  shape: const StadiumBorder(),
                                                ),
                                                onPressed: () => _reply(rev),
                                                child: Text(context.tr(
                                                    '回覆', 'Reply')),
                                              ),
                                            ),
                                        ],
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
}

/// Merchant onboarding application form (admin v1).
class MerchantApplicationFormScreen extends StatefulWidget {
  const MerchantApplicationFormScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<MerchantApplicationFormScreen> createState() =>
      _MerchantApplicationFormScreenState();
}

class _MerchantApplicationFormScreenState
    extends State<MerchantApplicationFormScreen> {
  final _shopName = TextEditingController();
  final _contact = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _license = TextEditingController();
  final _idCard = TextEditingController();
  final _industry = TextEditingController();
  final _photos = TextEditingController();

  @override
  void dispose() {
    for (final c in [
      _shopName,
      _contact,
      _phone,
      _address,
      _license,
      _idCard,
      _industry,
      _photos
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_shopName.text.trim().isEmpty) {
      showCgToast(context, '請填寫商店名稱');
      return;
    }
    try {
      await widget.api.submitMerchantApplication({
        'shop_name': _shopName.text.trim(),
        'contact_name': _contact.text.trim(),
        'phone': _phone.text.trim(),
        'address': _address.text.trim(),
        'business_license': _license.text.trim(),
        'id_card': _idCard.text.trim(),
        'shop_photos': _splitList(_photos.text),
        'industry_license': _industry.text.trim(),
      });
      if (!mounted) return;
      showCgToast(context, '入駐申請已提交，請等待審核');
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget spacedField(TextEditingController c, String label) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: c,
            decoration: InputDecoration(labelText: label),
          ),
        );
    return Scaffold(
      backgroundColor: CgColors.vendorPage,
      appBar: AppBar(
          title: Text(context.tr('商戶入駐申請', 'Merchant application'),
              style: const TextStyle(fontWeight: FontWeight.w800))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: CgTheme.formMaxWidth),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                elevation: 0,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: CgColors.vendorBorder),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      spacedField(_shopName, '商店名稱 *'),
                      spacedField(_contact, '聯絡人'),
                      spacedField(_phone, '電話'),
                      spacedField(_address, '地址'),
                      spacedField(_license, '營業執照'),
                      spacedField(_idCard, '法人身份證'),
                      spacedField(_industry, '行業許可證（如食品經營許可證）'),
                      spacedField(_photos, '門店照片連結（用逗號分隔，v1 預留欄位）'),
                      const SizedBox(height: 4),
                      const Text('提交後由管理員審核；被拒絕可修改後重新提交。',
                          style: TextStyle(color: CgColors.textSecondary)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      shape: const StadiumBorder(),
                    ),
                    onPressed: _submit,
                    child: const Text('提交申請')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Admin v1 home (admin role only).
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 5, vsync: this);
  Map<String, dynamic>? _dashboard;
  List<MerchantApplication> _applications = [];
  List<dynamic> _shops = [];
  List<dynamic> _coupons = [];
  List<dynamic> _redemptions = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await Future.wait([
        widget.api.adminDashboard(),
        widget.api.adminApplications(),
        widget.api.adminShops(),
        widget.api.adminCoupons(),
        widget.api.adminRedemptions(),
      ]);
      final d = res[0];
      final a = res[1];
      final s = res[2];
      final c = res[3];
      final r = res[4];
      if (!mounted) return;
      setState(() {
        _dashboard = d;
        _applications = (a['applications'] as List)
            .map((e) => MerchantApplication.fromJson(e))
            .toList();
        _shops = s['shops'] as List;
        _coupons = c['coupons'] as List;
        _redemptions = r['redemptions'] as List;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _reviewApplication(MerchantApplication app, bool approve) async {
    final api = widget.api;
    final session = api.sessionRevision;
    bool current() => mounted && identical(api, widget.api) && session == api.sessionRevision;
    String reason = '';
    var draft = '';
    if (!approve) {
      reason = await showDialog<String>(
            context: context,
            builder: (c) {
              return AlertDialog(
                title: Text(c.tr('拒絕原因', 'Reason for rejection')),
                content: TextField(
                    onChanged: (value) => draft = value,
                    decoration:
                        const InputDecoration(hintText: '請填寫拒絕原因（必填）')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, ''),
                      child: const Text('取消')),
                  TextButton(
                      onPressed: () => Navigator.pop(c, draft.trim()),
                      child: const Text('確認拒絕')),
                ],
              );
            },
          ) ??
          '';
      if (!current() || reason.isEmpty) return;
    }
    try {
      await api
          .reviewMerchantApplication(app.id, approve, rejectReason: reason);
      if (!mounted || !current()) return;
      showCgToast(context, approve ? '入駐申請已通過' : '入駐申請已拒絕');
      await _load();
    } on ApiException catch (e) {
      if (mounted) showCgToast(context, e.message);
    }
  }

  Widget _statCard(String label, String value) {
    return Card(
      elevation: 0,
      color: Colors.white,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFEDE2DF)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()])),
            const SizedBox(height: 2),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: CgColors.textSecondary, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }

  Widget _overviewTab() {
    final d = _dashboard;
    if (d == null) return const Center(child: Text('載入中…'));
    final scale =
        (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 1.35);
    final tileExtent = (92 * scale).ceilToDouble();
    return RefreshIndicator(
      onRefresh: _load,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              GridView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: tileExtent,
                ),
                children: [
                  _statCard('用戶', '${d['total_users'] ?? 0}'),
                  _statCard('商戶', '${d['total_shops'] ?? 0}'),
                  _statCard('優惠券', '${d['total_coupons'] ?? 0}'),
                  _statCard('核銷', '${d['total_redemptions'] ?? 0}'),
                  _statCard('評價', '${d['total_reviews'] ?? 0}'),
                  _statCard('待審核入駐', '${d['pending_applications'] ?? 0}'),
                  _statCard('待審核券', '${d['pending_coupons'] ?? 0}'),
                  _statCard('計入星級評價', '${d['rated_reviews'] ?? 0}'),
                ],
              ),
              const SizedBox(height: 12),
              const Text('看板為隻讀；結算、內容管理、角色分權在後台 v2（F 線）。',
                  style: TextStyle(color: CgColors.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _applicationsTab() {
    if (_applications.isEmpty) return const Center(child: Text('暫無入駐申請。'));
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
          itemCount: _applications.length,
          itemBuilder: (_, i) {
            final a = _applications[i];
            return Card(
              elevation: 0,
              color: Colors.white,
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0xFFEDE2DF)),
              ),
              child: ListTile(
                title: Text(a.shopName,
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(
                    '${a.applicantEmail} · ${a.contactName} ${a.phone}\n狀態：${a.status}${a.rejectReason.isNotEmpty ? '（${a.rejectReason}）' : ''}'),
                isThreeLine: true,
                trailing: a.status == 'pending'
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                              onPressed: () => _reviewApplication(a, true),
                              child: const Text('通過')),
                          TextButton(
                              onPressed: () => _reviewApplication(a, false),
                              child: const Text('拒絕',
                                  style: TextStyle(color: Colors.red))),
                        ],
                      )
                    : null,
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _simpleListTab(List<dynamic> items, String Function(dynamic) title,
      String Function(dynamic) subtitle, String emptyText) {
    if (items.isEmpty) return Center(child: Text(emptyText));
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
          itemCount: items.length,
          itemBuilder: (_, i) {
            final e = items[i] as Map<String, dynamic>;
            return Card(
              elevation: 0,
              color: Colors.white,
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0xFFEDE2DF)),
              ),
              child: ListTile(
                title: Text(title(e),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(subtitle(e)),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        backgroundColor: CgColors.pageBg,
        appBar: _customerReviewAppBar(context.tr('管理後台', 'Admin console')),
        body: Center(child: Text(_error!)),
      );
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
        title: Text(context.tr('管理後台', 'Admin console'),
            style: const TextStyle(fontWeight: FontWeight.w800)),
        bottom: TabBar(
          controller: _tab,
          isScrollable: true,
          indicatorColor: const Color(0xFFFFE082),
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          labelStyle: const TextStyle(fontWeight: FontWeight.w800),
          tabs: const [
            Tab(text: '概覽'),
            Tab(text: '入駐審核'),
            Tab(text: '商戶'),
            Tab(text: '券'),
            Tab(text: '核銷'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tab,
        children: [
          _overviewTab(),
          _applicationsTab(),
          _simpleListTab(
              _shops,
              (e) => '${e['shop_name']}',
              (e) => '券 ${e['coupon_count']} · 核銷 ${e['redemption_count']}',
              '暫無商戶。'),
          _simpleListTab(_coupons, (e) => '${e['coupon_name']}',
              (e) => '${e['shop_name']} · ${e['status']}', '暫無優惠券。'),
          _simpleListTab(
              _redemptions,
              (e) => '${e['coupon_name']}',
              (e) => '${e['shop_name']} · ${e['scanned_at'] ?? ''}',
              '暫無核銷記錄。'),
        ],
      ),
    );
  }
}
