import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:url_launcher/url_launcher.dart';

import '../language.dart';
import '../models.dart';
import '../theme.dart';
import 'widgets.dart';

Uri? shopMapsUri(Shop shop) {
  final lat = shop.latitude, lng = shop.longitude;
  if (lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180) {
    return Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '$lat,$lng',
    });
  }
  final address = shop.address.trim();
  if (address.isEmpty) return null;
  return Uri.https('www.google.com', '/maps/search/', {
    'api': '1',
    'query': address,
  });
}

Future<void> openShopMap(BuildContext context, Uri uri) async {
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } catch (_) {
    // The user can still open the shop details and copy its address.
  }
  if (context.mounted) {
    showCgToast(context, context.tr('未能開啟地圖', 'Could not open the map'));
  }
}

class ShopDiscoveryCard extends StatelessWidget {
  const ShopDiscoveryCard({
    super.key,
    required this.shop,
    required this.apiBaseUrl,
    required this.onOpen,
    this.onOpenBranches,
    this.nearby = false,
    this.selected = false,
  });

  final Shop shop;
  final String apiBaseUrl;
  final VoidCallback onOpen;
  final VoidCallback? onOpenBranches;
  final bool nearby;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final branch = shop.nearbyBranch;
    final name = branch?.name ?? shop.name;
    final address = branch?.address ?? shop.address;
    final map = branch == null ? shopMapsUri(shop) : branch.mapUri;
    final km = shop.distanceKm;
    final walkMins = (km != null && km > 0 && km <= 2.5)
        ? (km / 0.075).round().clamp(1, 35)
        : null;
    final distance = km == null
        ? null
        : t(
            formatDistance(km),
            km < 1
                ? '${(km * 1000).round()} m'
                : '${km.toStringAsFixed(1)} km',
          );
    final ratingText = shop.rating == null
        ? null
        : '★ ${shop.rating!.toStringAsFixed(1)}'
            '${shop.reviewCount > 0 ? ' (${t('${shop.reviewCount} 則評價', '${shop.reviewCount} reviews')})' : ''}';
    final metaParts = [
      if (shop.categoryName.isNotEmpty) shop.categoryName,
      if (distance != null)
        if (!nearby)
          distance
        else if (branch == null)
          t('商戶直線距離 $distance', 'Merchant straight-line distance $distance')
        else
          t('分店直線距離 $distance', 'Branch straight-line distance $distance'),
    ];

    return RepaintBoundary(
      child: CgHoverSurface(
        borderRadius: BorderRadius.circular(16),
        child: Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: selected ? const Color(0xFFFFF6F5) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? CgColors.primary : const Color(0xFFEDE2DF),
          width: selected ? 1.5 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 11, 8, 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF0E6E3)),
                ),
                clipBehavior: Clip.antiAlias,
                child: CatalogPhoto(
                    url: shop.image, height: 64, apiBaseUrl: apiBaseUrl),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                              color: CgColors.textPrimary,
                            ),
                          ),
                        ),
                        if (ratingText != null) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            flex: 0,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF8E1),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                    color: const Color(0xFFF7DFA0), width: 0.8),
                              ),
                              child: Text(
                                ratingText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF8A5300),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (branch != null && name != shop.name) ...[
                      const SizedBox(height: 2),
                      Text(
                        shop.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: CgColors.textSecondary,
                        ),
                      ),
                    ],
                    if (metaParts.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        metaParts.join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: CgColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    if (address.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 2),
                            child: Icon(Icons.location_on_outlined,
                                size: 13, color: CgColors.textSecondary),
                          ),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              address,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: CgColors.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            key: ValueKey('copy-shop-address-${shop.id}'),
                            borderRadius: BorderRadius.circular(6),
                            onTap: () async {
                              try {
                                await Clipboard.setData(
                                    ClipboardData(text: address));
                                if (context.mounted) {
                                  showCgToast(
                                    context,
                                    t('已複製地址', 'Address copied'),
                                  );
                                }
                              } catch (_) {}
                            },
                            child: Tooltip(
                              message: t('複製地址', 'Copy address'),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 2),
                                child: Icon(
                                  Icons.copy_rounded,
                                  size: 13,
                                  color: CgColors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (shop.hasCoupon ||
                        shop.hasPackage ||
                        walkMins != null ||
                        onOpenBranches != null) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (walkMins != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEDF7F0),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.directions_walk_rounded,
                                      size: 12, color: Color(0xFF176836)),
                                  const SizedBox(width: 2),
                                  Text(
                                    t('步行約 $walkMins 分鐘',
                                        '~$walkMins min walk'),
                                    style: const TextStyle(
                                      color: Color(0xFF176836),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (shop.hasCoupon)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF1F1),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                t('有優惠券', 'Coupons'),
                                style: const TextStyle(
                                  color: CgColors.primary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          if (shop.hasPackage)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF5E6),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                t('有套餐', 'Packages'),
                                style: const TextStyle(
                                  color: Color(0xFF995400),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          if (onOpenBranches != null)
                            TextButton(
                              onPressed: onOpenBranches,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                t('分店優惠', 'Branch offers'),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              if (map == null)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.chevron_right,
                      color: CgColors.textSecondary, size: 20),
                )
              else
                IconButton(
                  tooltip: shop.nearbyLatitude != null &&
                          shop.nearbyLongitude != null
                      ? t('導航至$name', 'Directions to $name')
                      : t('在地圖查看$name', 'Show $name on map'),
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFFFF3F1),
                    foregroundColor: CgColors.primary,
                    minimumSize: const Size(38, 38),
                  ),
                  icon: const Icon(Icons.directions_outlined, size: 19),
                  onPressed: () => openShopMap(context, map),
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
