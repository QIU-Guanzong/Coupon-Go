import 'package:flutter/material.dart';

import '../api_client.dart';
import '../app_config.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../models.dart';
import '../theme.dart';

/// The same catalogue item retains its cover across browsing and checkout.
class CatalogPhoto extends StatelessWidget {
  const CatalogPhoto({super.key, required this.url, this.height = double.infinity, this.apiBaseUrl});
  final String url;
  final double height;
  final String? apiBaseUrl;

  @override
  Widget build(BuildContext context) {
    final empty = SizedBox(width: double.infinity, height: height,
      child: const ColoredBox(color: CgColors.pageBg, child: Center(
        child: Icon(Icons.image_outlined, color: CgColors.textSecondary))));
    if (url.startsWith('assets/images/')) {
      return Image.asset(url, width: double.infinity, height: height, fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => empty);
    }
    final local = url.startsWith('/uploads/') ||
        (publicTrial && ApiClient.isTrialCouponImagePath(url));
    if (url.startsWith('http://') || url.startsWith('https://') || local) {
      final imageUrl = local
          ? '${(apiBaseUrl ?? ApiClient.configuredBase).replaceFirst(RegExp(r'/$'), '')}$url'
          : url;
      return Image.network(imageUrl, width: double.infinity, height: height, fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => empty);
    }
    return empty;
  }
}

/// Keeps the target fixed while the heart settles into its new state.
class FavoriteGlyph extends StatelessWidget {
  const FavoriteGlyph({super.key, required this.saved, this.size, this.color});
  final bool saved;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(saved ? Icons.favorite : Icons.favorite_border,
        size: size, color: color);
    if (MediaQuery.disableAnimationsOf(context)) return icon;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: saved ? 1.0 : 0.0, end: saved ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      builder: (_, t, child) =>
          Transform.scale(scale: 1 + 0.48 * t * (1 - t), child: child),
      child: icon,
    );
  }
}

class EligibleCashbackBadge extends StatelessWidget {
  const EligibleCashbackBadge({super.key});

  @override
  Widget build(BuildContext context) => _OfferBadge(
    label: context.tr('合資格回贈', 'Cashback eligible'),
    icon: Icons.savings_outlined,
  );
}

class VerifiedUseBadge extends StatelessWidget {
  const VerifiedUseBadge({super.key});

  @override
  Widget build(BuildContext context) => _OfferBadge(
    label: context.tr('已到店使用', 'Verified in-store use'),
    icon: Icons.verified_outlined,
  );
}

class _OfferBadge extends StatelessWidget {
  const _OfferBadge({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: colors.onSecondaryContainer),
          const SizedBox(width: 4),
          Flexible(child: Text(label, style: TextStyle(
            color: colors.onSecondaryContainer, fontSize: 12, fontWeight: FontWeight.w600,
          ))),
        ]),
      ),
    );
  }
}

class DineInCashbackTerms extends StatelessWidget {
  const DineInCashbackTerms({super.key, required this.api, this.payAtStore = false});

  final ApiClient api;
  final bool payAtStore;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppConfig>(
    valueListenable: api.appConfig,
    builder: (context, rules, _) {
      final days = rules.cashbackUnlockDays;
      final terms = [
        payAtStore
            ? context.tr('回贈按用券後的到店優惠價計算。',
                'Cashback is based on the in-store price after applying this coupon.')
            : context.tr('回贈按折扣後實付金額計算，使用優惠券後入帳為待解鎖。',
                'Cashback is based on the amount paid after discounts and is pending after redemption.'),
        if (days != null)
          context.tr('用券後 $days 天內在同一商戶再次消費並用券，即可解鎖這筆回贈。',
              'Redeem another offer after shopping at the same merchant within $days days to unlock this cashback.')
        else
          context.tr('請在解鎖期限內到同一商戶再次消費並用券。期限可在回贈錢包查看。',
              'Redeem another offer after shopping at the same merchant by the deadline in your cashback wallet.'),
      ];
      return Text(terms.join(' '), style: Theme.of(context).textTheme.bodySmall);
    },
  );
}

/// Two-column coupon card (home grid / lists). Photo on top, name, price row
/// (discount large, original struck through), orange CTA, heart top-right.
class OfferCardSummary extends StatelessWidget {
  const OfferCardSummary({
    super.key,
    required this.title,
    required this.price,
    this.originalPrice,
    this.location = '',
    this.condition = '',
    this.cashbackEligible = false,
  });

  final String title, price, location, condition;
  final double? originalPrice;
  final bool cashbackEligible;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
          if (price.isNotEmpty && price != title) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(price, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: CgColors.primary, fontSize: 16,
                        fontWeight: FontWeight.bold,
                        fontFeatures: [FontFeature.tabularFigures()])),
                if (originalPrice case final original?)
                  Text(formatHkd(original),
                      style: const TextStyle(color: CgColors.textSecondary,
                          fontSize: 12, decoration: TextDecoration.lineThrough)),
                if (cashbackEnabled && cashbackEligible)
                  const EligibleCashbackBadge(),
              ],
            ),
          ],
          if (location.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(location, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: CgColors.textSecondary, fontSize: 12)),
          ],
          if (condition.isNotEmpty) ...[
            const SizedBox(height: 6),
            DecoratedBox(
              decoration: BoxDecoration(
                color: CgColors.statusAttentionBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(condition, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: CgColors.textPrimary, fontSize: 12)),
              ),
            ),
          ],
        ],
      );
}

class CouponCard extends StatelessWidget {
  const CouponCard({super.key, required this.coupon, this.onTap, this.onFavorite,
    this.isFavorite, this.compact = false, this.branchName});

  final Coupon coupon;
  final VoidCallback? onTap;
  final VoidCallback? onFavorite;
  final bool? isFavorite;
  final bool compact;
  final String? branchName;

  @override
  Widget build(BuildContext context) {
    final favorite = isFavorite ?? coupon.isFavorite;
    final branch = branchName ??
        (coupon.branches.length == 1 ? coupon.branches.single.name : '');
    final location = [
      if (branch.isNotEmpty) branch else ...[
        if (coupon.shopName.isNotEmpty) coupon.shopName,
        if (coupon.areaName.isNotEmpty) coupon.areaName,
      ],
      if (coupon.distanceKm != null) formatDistance(coupon.distanceKm),
    ].join(' · ');
    final condition = coupon.minSpend > 0
        ? context.tr('滿 ${formatHkd(coupon.minSpend)} 可用',
            'Min. spend ${formatHkd(coupon.minSpend)}')
        : coupon.timeSlots.firstOrNull ??
            (branch.isNotEmpty
                ? context.tr('此分店可用', 'Valid at this branch')
                : coupon.branchRestricted
                    ? context.tr('指定分店適用', 'Selected branches')
                    : coupon.branchScopeKnown
                        ? context.tr('全線分店適用', 'All branches')
                        : '');
    final summary = OfferCardSummary(
      title: coupon.name,
      price: coupon.isPaid
          ? switch (coupon.salePrice) {
              final price? when price > 0 => formatHkd(price),
              _ => context.tr('價格暫不可用', 'Price unavailable'),
            }
          : context.tr(coupon.amountText, coupon.amountTextEnglish),
      originalPrice: coupon.comparableOriginalPrice,
      cashbackEligible: coupon.cashbackEligible,
      location: location,
      condition: condition,
    );
    return Card(
      elevation: 0.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFEDE4E2)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: compact
            ? Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox.square(
                        dimension: 88,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CatalogPhoto(url: coupon.image),
                            if (coupon.remaining > 0 && coupon.remaining <= 5)
                              Positioned(
                                left: 4,
                                bottom: 4,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.68),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    context.tr('剩 ${coupon.remaining} 張',
                                        '${coupon.remaining} left'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: summary),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 13, vertical: 7),
                      decoration: BoxDecoration(
                        color: CgColors.primary,
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          BoxShadow(
                            color: CgColors.primary.withValues(alpha: 0.22),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Text(
                        coupon.isPaid
                            ? context.tr('購買', 'Buy')
                            : context.tr('領取', 'Collect'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: CatalogPhoto(url: coupon.image),
                      ),
                      if (onFavorite != null)
                        Positioned(
                          right: 6,
                          top: 6,
                          child: IconButton(
                            onPressed: onFavorite,
                            tooltip: favorite
                                ? context.tr('取消收藏', 'Remove from favorites')
                                : context.tr('加入收藏', 'Add to favorites'),
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.white,
                              minimumSize: const Size(44, 44),
                            ),
                            icon: FavoriteGlyph(saved: favorite,
                                size: 18, color: CgColors.primary),
                          ),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                    child: summary,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF1F1),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              coupon.isPaid
                                  ? context.tr('購買', 'Buy')
                                  : context.tr('領取', 'Collect'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: CgColors.primary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(Icons.chevron_right,
                              size: 14, color: CgColors.primary),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.onViewAll});

  final String title;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          if (onViewAll != null)
            GestureDetector(
              onTap: onViewAll,
              child: Row(
                children: [
                  Text(context.tr('查看全部', 'See all'),
                      style: const TextStyle(color: CgColors.primary)),
                  const Icon(Icons.chevron_right, size: 18, color: CgColors.primary),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Skeleton placeholder with a gloss sweep (shimmer-like, no extra dep).
class SkeletonBox extends StatefulWidget {
  const SkeletonBox({super.key, required this.height, this.width});

  final double height;
  final double? width;

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: LinearGradient(
              colors: const [
                Color(0xFFE8E8E8),
                Color(0xFFF5F5F5),
                Color(0xFFE8E8E8),
              ],
              stops: [
                (_c.value - 0.3).clamp(0.0, 1.0),
                _c.value,
                (_c.value + 0.3).clamp(0.0, 1.0),
              ],
            ),
          ),
        );
      },
    );
  }
}

void showCgToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
  );
}
