import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api_client.dart';
import '../app_config.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../models.dart';
import '../theme.dart';

/// Recreate account-bound page state when credentials or the API change.
class ApiSessionView extends StatelessWidget {
  const ApiSessionView({super.key, required this.api, required this.child});
  final ApiClient api;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: api,
        builder: (_, child) => KeyedSubtree(
            key: ValueKey((api, api.sessionRevision)), child: child!),
        child: child,
      );
}

/// The same catalogue item retains its cover across browsing and checkout.
class CatalogPhoto extends StatelessWidget {
  const CatalogPhoto({
    super.key,
    required this.url,
    this.height = double.infinity,
    this.apiBaseUrl,
    this.showOutline = true,
    this.borderRadius,
  });
  final String url;
  final double height;
  final String? apiBaseUrl;
  final bool showOutline;
  final BorderRadius? borderRadius;

  Widget _wrapOutline(Widget child) {
    if (!showOutline) return child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: borderRadius,
                border: Border.all(
                  color: Colors.black.withValues(alpha: 0.08),
                  width: 1,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final empty = SizedBox(
      width: double.infinity,
      height: height,
      child: const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFFF8F2F0), Color(0xFFF1E7E4)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Center(
          child: Icon(Icons.image_outlined, color: CgColors.textSecondary),
        ),
      ),
    );
    final isTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.5);
    int? targetDecodeWidth(double maxWidth) {
      if (isTest) return null;
      final logical = maxWidth.isFinite && maxWidth > 0
          ? maxWidth
          : MediaQuery.sizeOf(context).width.clamp(240.0, 880.0);
      return (logical * dpr).round().clamp(240, 1080);
    }

    if (url.startsWith('assets/images/')) {
      return LayoutBuilder(
        builder: (context, constraints) => _wrapOutline(
          Image.asset(
            url,
            width: double.infinity,
            height: height,
            fit: BoxFit.cover,
            cacheWidth: targetDecodeWidth(constraints.maxWidth),
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) => empty,
          ),
        ),
      );
    }
    final local = url.startsWith('/uploads/') ||
        (publicTrial && ApiClient.isTrialCouponImagePath(url));
    if (url.startsWith('http://') || url.startsWith('https://') || local) {
      final imageUrl = local
          ? '${(apiBaseUrl ?? ApiClient.configuredBase).replaceFirst(RegExp(r'/$'), '')}$url'
          : url;
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      return LayoutBuilder(
        builder: (context, constraints) => _wrapOutline(
          Image.network(
            imageUrl,
            width: double.infinity,
            height: height,
            fit: BoxFit.cover,
            cacheWidth: targetDecodeWidth(constraints.maxWidth),
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || reduceMotion) {
                return frame != null ? child : empty;
              }
              return Stack(
                fit: StackFit.passthrough,
                children: [
                  if (frame == null) empty,
                  AnimatedOpacity(
                    opacity: frame == null ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: child,
                  ),
                ],
              );
            },
            errorBuilder: (_, __, ___) => empty,
          ),
        ),
      );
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
    final icon = Icon(
      saved ? Icons.favorite : Icons.favorite_border,
      key: ValueKey<bool>(saved),
      size: size,
      color: color,
    );
    if (MediaQuery.disableAnimationsOf(context)) return icon;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.72, end: 1.0).animate(anim),
          child: child,
        ),
      ),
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
    backgroundColor: const Color(0xFFE7F6EE),
    foregroundColor: const Color(0xFF116435),
    borderColor: const Color(0xFFB3E2C7),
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
  const _OfferBadge({
    required this.label,
    required this.icon,
    this.backgroundColor,
    this.foregroundColor,
    this.borderColor,
  });

  final String label;
  final IconData icon;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fg = foregroundColor ?? colors.onSecondaryContainer;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: backgroundColor ?? colors.secondaryContainer,
        borderRadius: BorderRadius.circular(6),
        border: borderColor == null ? null : Border.all(color: borderColor!, width: 0.8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 4),
          Flexible(child: Text(label, style: TextStyle(
            color: fg, fontSize: 12, fontWeight: FontWeight.w600,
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
/// (discount large, original struck through), crimson CTA capsule, heart top-right.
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
              style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  height: 1.25,
                  color: CgColors.textPrimary)),
          if (price.isNotEmpty && price != title) ...[
            const SizedBox(height: 5),
            Wrap(
              spacing: 6,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(price, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: CgColors.primary, fontSize: 16.5,
                        fontWeight: FontWeight.w800,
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
                color: const Color(0xFFFFF4F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFF6DCDA), width: 0.8),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(condition, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Color(0xFF7A282D),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ],
      );
}

class CouponCard extends StatelessWidget {
  const CouponCard({
    super.key,
    required this.coupon,
    this.onTap,
    this.onFavorite,
    this.isFavorite,
    this.compact = false,
    this.branchName,
    this.heroTag,
  });

  final Coupon coupon;
  final VoidCallback? onTap;
  final VoidCallback? onFavorite;
  final bool? isFavorite;
  final bool compact;
  final String? branchName;
  final String? heroTag;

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
      condition: [if (coupon.decision.priceLabel(context.tr) case final price?) price,
        if (condition.isNotEmpty) condition].join(' · '),
    );
    final lowStockBadge = (coupon.remaining > 0 && coupon.remaining <= 5)
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(
              context.tr('剩 ${coupon.remaining} 張', '${coupon.remaining} left'),
              style: const TextStyle(
                color: Color(0xFFFFE082),
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          )
        : null;
    final openNowBadge =
        (coupon.timeSlots.isNotEmpty && isCouponAvailableNowHk(coupon))
            ? Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
                decoration: BoxDecoration(
                  color: const Color(0xE6126A3A),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: Color(0xFF86EFAC),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      context.tr('現在可用', 'Open now'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              )
            : null;

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.all(4),
      child: CgHoverSurface(
        borderRadius: BorderRadius.circular(16),
        child: Card(
          margin: EdgeInsets.zero,
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: CgColors.warmBorder),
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
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox.square(
                            dimension: 90,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                heroTag == null
                                    ? CatalogPhoto(url: coupon.image)
                                    : Hero(
                                        tag: heroTag!,
                                        child: CatalogPhoto(url: coupon.image),
                                      ),
                                if (openNowBadge != null)
                                  Positioned(
                                    left: 5,
                                    top: 5,
                                    child: openNowBadge,
                                  ),
                                if (lowStockBadge != null)
                                  Positioned(
                                    left: 5,
                                    bottom: 5,
                                    child: lowStockBadge,
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: summary),
                        const SizedBox(width: 8),
                        const SizedBox(
                          height: 76,
                          width: 12,
                          child: CustomPaint(
                            painter: _TicketVerticalStubPainter(
                              lineColor: CgColors.warmBorder,
                              notchColor: CgColors.pageBg,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 13, vertical: 8),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [
                                CgColors.primary,
                                CgColors.primaryDark,
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: CgColors.brassGold.withValues(alpha: 0.45),
                              width: 0.9,
                            ),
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
                              fontWeight: FontWeight.w800,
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
                            child: heroTag == null
                                ? CatalogPhoto(url: coupon.image)
                                : Hero(
                                    tag: heroTag!,
                                    child: CatalogPhoto(url: coupon.image),
                                  ),
                          ),
                          Positioned.fill(
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black.withValues(alpha: 0.18),
                                    ],
                                    stops: const [0.65, 1.0],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (openNowBadge != null)
                            Positioned(
                              left: 8,
                              top: 7,
                              child: openNowBadge,
                            ),
                          if (lowStockBadge != null)
                            Positioned(
                              left: 8,
                              bottom: 7,
                              child: lowStockBadge,
                            ),
                          if (coupon.comparableOriginalPrice != null &&
                              coupon.discountPrice != null &&
                              coupon.comparableOriginalPrice! >
                                  coupon.discountPrice!)
                            Positioned(
                              right: 8,
                              bottom: 7,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2.5),
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    colors: [
                                      Color(0xFFFFE59E),
                                      Color(0xFFF3BA38)
                                    ],
                                  ),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  context.tr(
                                    '省 ${formatHkd(coupon.comparableOriginalPrice! - coupon.discountPrice!)}',
                                    'Save ${formatHkd(coupon.comparableOriginalPrice! - coupon.discountPrice!)}',
                                  ),
                                  style: const TextStyle(
                                    color: Color(0xFF4F2B00),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ),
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
                                  backgroundColor:
                                      Colors.white.withValues(alpha: 0.92),
                                  minimumSize: const Size(38, 38),
                                  padding: EdgeInsets.zero,
                                ),
                                icon: FavoriteGlyph(
                                    saved: favorite,
                                    size: 18,
                                    color: CgColors.primary),
                              ),
                            ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(11, 9, 11, 0),
                        child: summary,
                      ),
                      if (coupon.total > 0 &&
                          coupon.remaining > 0 &&
                          coupon.remaining < coupon.total)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(11, 8, 11, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(999),
                                      child: LinearProgressIndicator(
                                        value: ((coupon.total -
                                                    coupon.remaining) /
                                                coupon.total)
                                            .clamp(0.02, 0.99),
                                        minHeight: 4,
                                        backgroundColor:
                                            const Color(0xFFF3E7E4),
                                        valueColor:
                                            const AlwaysStoppedAnimation<Color>(
                                                Color(0xFFD9352E)),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    context.tr(
                                      '已搶 ${(((coupon.total - coupon.remaining) / coupon.total) * 100).round().clamp(1, 99)}%',
                                      '${(((coupon.total - coupon.remaining) / coupon.total) * 100).round().clamp(1, 99)}% claimed',
                                    ),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: CgColors.primary,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(11, 9, 11, 11),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 5),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFD9352E), Color(0xFFB81D24)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [
                              BoxShadow(
                                color: CgColors.primary.withValues(alpha: 0.18),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ],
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
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(Icons.chevron_right,
                                  size: 14, color: Colors.white),
                            ],
                          ),
                        ),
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

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.onViewAll,
    this.badgeText,
  });

  final String title;
  final VoidCallback? onViewAll;
  final String? badgeText;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 18,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFFD63228), Color(0xFFB31B1B)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2),
                  ),
                ),
                if (badgeText != null && badgeText!.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFECEA),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0xFFF3C6C0)),
                    ),
                    child: Text(
                      badgeText!,
                      style: const TextStyle(
                        color: CgColors.primary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (onViewAll != null)
            InkWell(
              onTap: onViewAll,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(context.tr('查看全部', 'See all'),
                        style: const TextStyle(
                            color: CgColors.primary,
                            fontSize: 13,
                            fontWeight: FontWeight.w700)),
                    const Icon(Icons.chevron_right,
                        size: 17, color: CgColors.primary),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Desktop pointer-hover lift (`better-ui` hover-only gating + `better-motion` 150ms easeOut).
class CgHoverSurface extends StatefulWidget {
  const CgHoverSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
  });

  final Widget child;
  final BorderRadius borderRadius;

  @override
  State<CgHoverSurface> createState() => _CgHoverSurfaceState();
}

class _CgHoverSurfaceState extends State<CgHoverSurface> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(
          0,
          (_hovered && !reduceMotion) ? -2.0 : 0.0,
          0,
        ),
        decoration: BoxDecoration(
          borderRadius: widget.borderRadius,
          boxShadow: _hovered
              ? [
                  BoxShadow(
                    color: const Color(0xFFB31B1B).withValues(alpha: 0.10),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : const [],
        ),
        child: widget.child,
      ),
    );
  }
}

/// Compact crimson-gold orbiting loader around the brand mascot (`RepaintBoundary` isolated).
class CgBrandLoader extends StatefulWidget {
  const CgBrandLoader({super.key, this.size = 44, this.label});

  final double size;
  final String? label;

  @override
  State<CgBrandLoader> createState() => _CgBrandLoaderState();
}

class _CgBrandLoaderState extends State<CgBrandLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final ring = SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (reduceMotion)
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: CgColors.primary.withValues(alpha: 0.35),
                  width: 2.5,
                ),
              ),
            )
          else
            RotationTransition(
              turns: _c,
              child: Container(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: SweepGradient(
                    colors: [
                      Color(0x00CE2E39),
                      Color(0xFFCE2E39),
                      Color(0xFFF2B749),
                      Color(0x00CE2E39),
                    ],
                  ),
                ),
              ),
            ),
          Container(
            width: widget.size - 6,
            height: widget.size - 6,
            padding: EdgeInsets.all(widget.size * 0.14),
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: Image.asset(
              'assets/images/img_logo_cropped.png',
              cacheWidth: 120,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Icon(
                Icons.pets_rounded,
                color: CgColors.primary,
                size: 18,
              ),
            ),
          ),
        ],
      ),
    );
    return RepaintBoundary(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ring,
          if (widget.label != null && widget.label!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              widget.label!,
              style: const TextStyle(
                color: CgColors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Tactile press wrapper using `better-motion` exact press scale (0.96 over 150ms).
class CgPressable extends StatefulWidget {
  const CgPressable({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<CgPressable> createState() => _CgPressableState();
}

class _CgPressableState extends State<CgPressable> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final disabled = widget.onTap == null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: disabled ? null : (_) => setState(() => _pressed = true),
      onTapUp: disabled ? null : (_) => setState(() => _pressed = false),
      onTapCancel: disabled ? null : () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: (!disabled && _pressed && !reduceMotion) ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Skeleton placeholder with a warm editorial gloss sweep.
class SkeletonBox extends StatefulWidget {
  const SkeletonBox({
    super.key,
    required this.height,
    this.width,
    this.radius = 12,
  });

  final double height;
  final double? width;
  final double radius;

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;

  AnimationController get _controller => _c ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1350),
      )..repeat();

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return RepaintBoundary(
        child: Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: const Color(0xFFEFE9E6),
            borderRadius: BorderRadius.circular(widget.radius),
          ),
        ),
      );
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, __) {
          return Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              gradient: LinearGradient(
                colors: const [
                  Color(0xFFEFE9E6),
                  Color(0xFFFAF7F5),
                  Color(0xFFEFE9E6),
                ],
                stops: [
                  (_controller.value - 0.28).clamp(0.0, 1.0),
                  _controller.value,
                  (_controller.value + 0.28).clamp(0.0, 1.0),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

void showCgToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
  );
}

/// Horizontal MTR station & live HK availability filter bar shared across Home and Discovery.
class MtrAvailableNowBar extends StatelessWidget {
  const MtrAvailableNowBar({
    super.key,
    required this.availableNowOnly,
    required this.onToggleAvailableNow,
    required this.selectedStation,
    required this.onSelectStation,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 0),
    this.fadeColor = CgColors.pageBg,
  });

  final bool availableNowOnly;
  final ValueChanged<bool> onToggleAvailableNow;
  final String? selectedStation;
  final ValueChanged<String?> onSelectStation;
  final EdgeInsetsGeometry padding;
  final Color fadeColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: SizedBox(
        height: 34,
        child: Stack(
          children: [
            ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 18),
              children: [
                _QuickFilterPill(
                  icon: Icons.schedule_rounded,
                  label: context.tr('現在可用', 'Available now'),
                  active: availableNowOnly,
                  activeBg: const Color(0xFFE5F4E9),
                  activeBorder: const Color(0xFFA9DBB9),
                  activeFg: const Color(0xFF176836),
                  onTap: () => onToggleAvailableNow(!availableNowOnly),
                ),
                const SizedBox(width: 8),
                for (final station in kHotMtrStations) ...[
                  _QuickFilterPill(
                    icon: Icons.directions_subway_rounded,
                    label: station,
                    active: selectedStation == station,
                    onTap: () => onSelectStation(
                        selectedStation == station ? null : station),
                  ),
                  const SizedBox(width: 7),
                ],
              ],
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 22,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        fadeColor.withValues(alpha: 0),
                        fadeColor,
                      ],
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

class _QuickFilterPill extends StatelessWidget {
  const _QuickFilterPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.activeBg = const Color(0xFFFFECEA),
    this.activeBorder = CgColors.primary,
    this.activeFg = CgColors.primary,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color activeBg;
  final Color activeBorder;
  final Color activeFg;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? activeBg : Colors.white,
      shape: StadiumBorder(
        side: BorderSide(color: active ? activeBorder : CgColors.warmBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: active ? activeFg : CgColors.textSecondary),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  color: active ? activeFg : CgColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 裁切真實半圓咬合缺口的實體票根外框，支援上下分體（[verticalSplitFraction]）或左右分體（[horizontalStubWidth]）。
class CgTicketClipper extends CustomClipper<Path> {
  const CgTicketClipper({
    this.borderRadius = 20,
    this.notchRadius = 10,
    this.verticalSplitFraction,
    this.horizontalStubWidth,
  });

  final double borderRadius;
  final double notchRadius;
  final double? verticalSplitFraction;
  final double? horizontalStubWidth;

  @override
  Path getClip(Size size) {
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(borderRadius),
      ));
    final holes = Path();
    if (verticalSplitFraction case final frac?) {
      final minY = borderRadius + notchRadius;
      final maxY = math.max<double>(minY, size.height - minY);
      final y = (size.height * frac).clamp(minY, maxY).toDouble();
      holes
        ..addOval(Rect.fromCircle(center: Offset(0, y), radius: notchRadius))
        ..addOval(
            Rect.fromCircle(center: Offset(size.width, y), radius: notchRadius));
    }
    if (horizontalStubWidth case final stubW?) {
      final minX = borderRadius + notchRadius;
      final maxX = math.max<double>(minX, size.width - minX);
      final x = (size.width - stubW).clamp(minX, maxX).toDouble();
      holes
        ..addOval(Rect.fromCircle(center: Offset(x, 0), radius: notchRadius))
        ..addOval(Rect.fromCircle(
            center: Offset(x, size.height), radius: notchRadius));
    }
    return Path.combine(PathOperation.difference, path, holes);
  }

  @override
  bool shouldReclip(CgTicketClipper oldClipper) =>
      oldClipper.borderRadius != borderRadius ||
      oldClipper.notchRadius != notchRadius ||
      oldClipper.verticalSplitFraction != verticalSplitFraction ||
      oldClipper.horizontalStubWidth != horizontalStubWidth;
}

/// 沿票根裁切邊界繪製暖砂/黃銅細框線與等距撕票齒孔線。
class CgTicketBorderPainter extends CustomPainter {
  const CgTicketBorderPainter({
    this.borderColor = CgColors.warmBorder,
    this.perforationColor = const Color(0xFFDDCFC4),
    this.borderRadius = 20,
    this.notchRadius = 10,
    this.verticalSplitFraction,
    this.horizontalStubWidth,
    this.strokeWidth = 1.1,
  });

  final Color borderColor;
  final Color perforationColor;
  final double borderRadius;
  final double notchRadius;
  final double? verticalSplitFraction;
  final double? horizontalStubWidth;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final clipPath = CgTicketClipper(
      borderRadius: borderRadius,
      notchRadius: notchRadius,
      verticalSplitFraction: verticalSplitFraction,
      horizontalStubWidth: horizontalStubWidth,
    ).getClip(size);
    canvas.drawPath(
      clipPath,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
    final perfPaint = Paint()
      ..color = perforationColor
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    if (verticalSplitFraction case final frac?) {
      final minY = borderRadius + notchRadius;
      final maxY = math.max<double>(minY, size.height - minY);
      final y = (size.height * frac).clamp(minY, maxY).toDouble();
      final startX = notchRadius + 6;
      final endX = size.width - notchRadius - 6;
      for (var x = startX; x < endX; x += 9) {
        canvas.drawLine(
            Offset(x, y), Offset(math.min<double>(x + 4, endX), y), perfPaint);
      }
    }
    if (horizontalStubWidth case final stubW?) {
      final minX = borderRadius + notchRadius;
      final maxX = math.max<double>(minX, size.width - minX);
      final x = (size.width - stubW).clamp(minX, maxX).toDouble();
      final startY = notchRadius + 5;
      final endY = size.height - notchRadius - 5;
      for (var y = startY; y < endY; y += 8) {
        canvas.drawLine(
            Offset(x, y), Offset(x, math.min<double>(y + 3.5, endY)), perfPaint);
      }
    }
  }

  @override
  bool shouldRepaint(CgTicketBorderPainter old) =>
      old.borderColor != borderColor ||
      old.perforationColor != perforationColor ||
      old.borderRadius != borderRadius ||
      old.notchRadius != notchRadius ||
      old.verticalSplitFraction != verticalSplitFraction ||
      old.horizontalStubWidth != horizontalStubWidth ||
      old.strokeWidth != strokeWidth;
}

class _TicketVerticalStubPainter extends CustomPainter {
  const _TicketVerticalStubPainter({
    required this.lineColor,
    required this.notchColor,
  });

  final Color lineColor;
  final Color notchColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final dashPaint = Paint()
      ..color = lineColor
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    for (var y = 10.0; y < size.height - 10; y += 7) {
      canvas.drawLine(Offset(cx, y), Offset(cx, math.min(y + 3, size.height - 10)), dashPaint);
    }
    final notchPaint = Paint()..color = notchColor;
    canvas.drawCircle(Offset(cx, -2), 5.5, notchPaint);
    canvas.drawCircle(Offset(cx, size.height + 2), 5.5, notchPaint);
  }

  @override
  bool shouldRepaint(_TicketVerticalStubPainter old) =>
      old.lineColor != lineColor || old.notchColor != notchColor;
}

/// Surface tone presets for [CgBrandWordmark] so brand typography maintains
/// WCAG AA+ contrast across crimson headers, merchant gold headers, and warm paper cards.
enum CgBrandTone { onCrimson, onMerchantGold, onSurface }

/// Vector perforated HK coupon-ticket + lucky-cat crown seal (0 KB texture decode,
/// razor-sharp at every DPR).
class CgBrandSeal extends StatelessWidget {
  const CgBrandSeal({super.key, this.size = 24, this.tone = CgBrandTone.onCrimson});

  final double size;
  final CgBrandTone tone;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(size),
        painter: _CgBrandSealPainter(tone: tone),
      ),
    );
  }
}

class _CgBrandSealPainter extends CustomPainter {
  const _CgBrandSealPainter({required this.tone});

  final CgBrandTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final gold = switch (tone) {
      CgBrandTone.onMerchantGold => const Color(0xFF9E1820),
      _ => const Color(0xFFF7D47A),
    };
    final ticketFill = switch (tone) {
      CgBrandTone.onSurface => const Color(0xFFC82832),
      _ => const Color(0xFFFFFDF8),
    };
    final glyphColor = switch (tone) {
      CgBrandTone.onSurface => const Color(0xFFFFF6DC),
      CgBrandTone.onMerchantGold => const Color(0xFF9E1820),
      CgBrandTone.onCrimson => const Color(0xFFC82832),
    };

    // Lucky-cat crown ears above ticket top edge
    final earPaint = Paint()
      ..color = gold
      ..style = PaintingStyle.fill;
    final leftEar = Path()
      ..moveTo(s * 0.22, s * 0.29)
      ..lineTo(s * 0.30, s * 0.13)
      ..lineTo(s * 0.42, s * 0.26)
      ..close();
    final rightEar = Path()
      ..moveTo(s * 0.78, s * 0.29)
      ..lineTo(s * 0.70, s * 0.13)
      ..lineTo(s * 0.58, s * 0.26)
      ..close();
    canvas.drawPath(leftEar, earPaint);
    canvas.drawPath(rightEar, earPaint);

    // Perforated ticket silhouette with punched side notches
    final left = s * 0.08;
    final right = s * 0.92;
    final top = s * 0.26;
    final bottom = s * 0.84;
    final midY = (top + bottom) / 2;
    final r = s * 0.09;
    final notchR = s * 0.075;

    final baseTicket = Path()
      ..addRRect(RRect.fromRectAndRadius(
        Rect.fromLTRB(left, top, right, bottom),
        Radius.circular(r),
      ));
    final notches = Path()
      ..addOval(Rect.fromCircle(center: Offset(left, midY), radius: notchR))
      ..addOval(Rect.fromCircle(center: Offset(right, midY), radius: notchR));
    final ticketPath = Path.combine(PathOperation.difference, baseTicket, notches);

    canvas.drawPath(ticketPath, Paint()..color = ticketFill);
    canvas.drawPath(
      ticketPath,
      Paint()
        ..color = gold
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.1, s * 0.048),
    );

    // Dashed perforation line on right stub
    final stubX = left + (right - left) * 0.72;
    final dashPaint = Paint()
      ..color = glyphColor.withValues(alpha: 0.45)
      ..strokeWidth = math.max(1.0, s * 0.042)
      ..strokeCap = StrokeCap.round;
    for (var y = top + s * 0.08; y < bottom - s * 0.08; y += s * 0.11) {
      canvas.drawLine(
        Offset(stubX, y),
        Offset(stubX, math.min(y + s * 0.05, bottom - s * 0.08)),
        dashPaint,
      );
    }

    // Bold "Q" ring + tail inside main ticket body
    final qCenter = Offset(left + (stubX - left) * 0.52, midY);
    final qRadius = s * 0.145;
    final qStroke = math.max(1.5, s * 0.075);
    canvas.drawCircle(
      qCenter,
      qRadius,
      Paint()
        ..color = glyphColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = qStroke,
    );
    canvas.drawLine(
      Offset(qCenter.dx + qRadius * 0.35, qCenter.dy + qRadius * 0.35),
      Offset(qCenter.dx + qRadius * 1.08, qCenter.dy + qRadius * 1.05),
      Paint()
        ..color = glyphColor
        ..strokeWidth = qStroke * 0.92
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_CgBrandSealPainter old) => old.tone != tone;
}

/// Crisp vector brand wordmark replacing the 7.06 MB pure-white `logo.png` bitmap
/// and guaranteeing readable contrast on crimson, merchant gold, and warm paper surfaces.
class CgBrandWordmark extends StatelessWidget {
  const CgBrandWordmark({
    super.key,
    this.tone = CgBrandTone.onCrimson,
    this.fontSize = 17,
    this.showTicketIcon = true,
    this.showHkBadge = true,
  });

  final CgBrandTone tone;
  final double fontSize;
  final bool showTicketIcon;
  final bool showHkBadge;

  @override
  Widget build(BuildContext context) {
    final couponColor = switch (tone) {
      CgBrandTone.onCrimson => Colors.white,
      CgBrandTone.onMerchantGold => CgColors.vendorInk,
      CgBrandTone.onSurface => const Color(0xFF1F1A17),
    };
    final goColor = switch (tone) {
      CgBrandTone.onCrimson => const Color(0xFFFFE082),
      CgBrandTone.onMerchantGold => const Color(0xFF9E1820),
      CgBrandTone.onSurface => CgColors.primary,
    };
    final badgeBg = switch (tone) {
      CgBrandTone.onCrimson => const Color(0xFFF7D47A).withValues(alpha: 0.22),
      CgBrandTone.onMerchantGold => CgColors.vendorInk.withValues(alpha: 0.11),
      CgBrandTone.onSurface => const Color(0xFFFFF3D1),
    };
    final badgeBorder = switch (tone) {
      CgBrandTone.onCrimson => const Color(0xFFF7D47A).withValues(alpha: 0.68),
      CgBrandTone.onMerchantGold => CgColors.vendorInk.withValues(alpha: 0.28),
      CgBrandTone.onSurface => const Color(0xFFE8C266),
    };
    final badgeFg = switch (tone) {
      CgBrandTone.onCrimson => const Color(0xFFFFF3C4),
      CgBrandTone.onMerchantGold => CgColors.vendorInk,
      CgBrandTone.onSurface => const Color(0xFF9E1820),
    };

    return Semantics(
      label: 'Coupon GO!',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showTicketIcon) ...[
            CgBrandSeal(size: fontSize * 1.28, tone: tone),
            SizedBox(width: fontSize * 0.34),
          ],
          Flexible(
            child: Text.rich(
              TextSpan(
                style: TextStyle(
                  inherit: false,
                  color: couponColor,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w900,
                  height: 1.05,
                ),
                children: [
                  TextSpan(
                    text: 'COUPON ',
                    style: TextStyle(
                      inherit: false,
                      color: couponColor,
                      fontSize: fontSize,
                      fontWeight: FontWeight.w900,
                      fontStyle: FontStyle.italic,
                      letterSpacing: 0.2,
                      height: 1.05,
                    ),
                  ),
                  TextSpan(
                    text: 'GO!',
                    style: TextStyle(
                      inherit: false,
                      color: goColor,
                      fontSize: fontSize * 1.03,
                      fontWeight: FontWeight.w900,
                      fontStyle: FontStyle.italic,
                      letterSpacing: 0.1,
                      height: 1.05,
                    ),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (showHkBadge) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.8),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: badgeBorder),
              ),
              child: Text(
                'HK',
                style: TextStyle(
                  inherit: false,
                  color: badgeFg,
                  fontSize: (fontSize * 0.56).clamp(9.5, 11.5),
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.45,
                  height: 1.05,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
