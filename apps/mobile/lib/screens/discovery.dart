import 'package:flutter/material.dart';
import '../api_client.dart';
import '../language.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/widgets.dart';
import '../widgets/favorite_control.dart';
import '../widgets/shop_discovery_card.dart';
import 'packages.dart' show PackageDetailScreen;

/// Keeps one request alive across rebuilds. A changed filter supplies a new key.
class RequestView<T> extends StatefulWidget {
  const RequestView({super.key, required this.load, required this.content});
  final Future<T> Function() load;
  final Widget Function(T) content;
  @override
  State<RequestView<T>> createState() => _RequestViewState<T>();
}

class _RequestViewState<T> extends State<RequestView<T>> {
  late Future<T> request = widget.load();
  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: request,
        builder: (c, result) {
          if (result.connectionState != ConnectionState.done) {
            return const Padding(
                padding: EdgeInsets.all(16), child: SkeletonBox(height: 88));
          }
          if (result.hasError) {
            return Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(c.tr('未能載入資料', 'Could not load data')),
              TextButton(
                  onPressed: () => setState(() {
                        request = widget.load();
                      }),
                  child: Text(c.tr('重試', 'Retry'))),
            ]));
          }
          return widget.content(result.requireData);
        },
      );
}

class DiscoveryScreen extends StatefulWidget {
  const DiscoveryScreen(
      {super.key,
      required this.api,
      required this.onOpenSearch,
      required this.onOpenCoupon,
      this.onOpenLimited});
  final ApiClient api;
  final VoidCallback onOpenSearch;
  final VoidCallback? onOpenLimited;
  final ValueChanged<Coupon> onOpenCoupon;
  @override
  State<DiscoveryScreen> createState() => _DiscoveryScreenState();
}

class _DiscoveryScreenState extends State<DiscoveryScreen> {
  String? area, draftArea;
  int? category, draftCategory;
  bool? regionPanel;

  void open(bool region) => setState(() {
        draftArea = area;
        draftCategory = category;
        regionPanel = regionPanel == region ? null : region;
      });

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    return Scaffold(
      appBar: AppBar(
          title: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(backgroundColor: Colors.white),
              onPressed: widget.onOpenSearch,
              icon: const Icon(Icons.search),
              label: Text(t('搜尋商戶或優惠', 'Search stores and offers')))),
      body: Column(children: [
        Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: Color(0xFFEDE4E2))),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Wrap(
                alignment: WrapAlignment.spaceEvenly,
                spacing: 8,
                runSpacing: 6,
                children: [
                  _filterPill(
                    label: t('地區', 'Region'),
                    active: regionPanel == true || area != null,
                    hasDropdown: true,
                    onTap: () => open(true),
                  ),
                  _filterPill(
                    label: t('分類', 'Category'),
                    active: regionPanel == false || category != null,
                    hasDropdown: true,
                    onTap: () => open(false),
                  ),
                  _filterPill(
                    label: t('附近', 'Nearby'),
                    active: false,
                    icon: Icons.near_me_outlined,
                    onTap: () => Navigator.pushNamed(context, '/nearby'),
                  ),
                  if (widget.onOpenLimited case final openLimited?)
                    _filterPill(
                      label: t('限時', 'Limited time'),
                      active: false,
                      icon: Icons.access_time,
                      onTap: openLimited,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (regionPanel == null && (area != null || category != null))
          Container(
            width: double.infinity,
            color: const Color(0xFFFDF7F5),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (area != null)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: const Color(0xFFFFF1F1),
                              label: Text(area!,
                                  style: const TextStyle(
                                      color: CgColors.primary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600)),
                              onDeleted: () => setState(() => area = null),
                            ),
                          if (category != null)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: const Color(0xFFFFF1F1),
                              label: Text(t('已選分類', 'Category active'),
                                  style: const TextStyle(
                                      color: CgColors.primary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600)),
                              onDeleted: () => setState(() => category = null),
                            ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        area = null;
                        category = null;
                      }),
                      child: Text(t('重設', 'Reset')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (regionPanel != null) ...[
          Expanded(
              child: regionPanel!
                  ? ListView(children: [
                      for (final entry in <String?, String>{
                        null: t('不限', 'No Limit'),
                        '香港': t('香港', 'Hong Kong'),
                        '九龍': t('九龍', 'Kowloon'),
                        '新界': t('新界', 'New Territories')
                      }.entries)
                        ListTile(
                            title: Text(entry.value),
                            selected: draftArea == entry.key,
                            trailing: draftArea == entry.key
                                ? const Icon(Icons.check)
                                : null,
                            onTap: () => setState(() => draftArea = entry.key)),
                    ])
                  : RequestView(
                      load: () => widget.api.get('/new-filter-details'),
                      content: (data) => ListView(children: [
                            for (final row in [
                              {'id': null, 'name': t('不限', 'No Limit')},
                              ...data['categories'] as List
                            ])
                              ListTile(
                                  title: Text(row['name']),
                                  selected: row['id'] == draftCategory,
                                  trailing: row['id'] == draftCategory
                                      ? const Icon(Icons.check)
                                      : null,
                                  onTap: () => setState(
                                      () => draftCategory = row['id'])),
                          ]))),
          SafeArea(
              child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                TextButton(
                    onPressed: () => setState(() => regionPanel = null),
                    child: Text(t('取消', 'Cancel'))),
                FilledButton(
                    onPressed: () => setState(() {
                          area = draftArea;
                          category = draftCategory;
                          regionPanel = null;
                        }),
                    child: Text(t('確定', 'Confirm'))),
              ])),
        ] else
          Expanded(
              child: Center(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: CouponResults(
                          key: ValueKey((area, category)),
                          api: widget.api,
                          load: () => widget.api
                              .classification(categoryId: category, area: area),
                          onOpenCoupon: widget.onOpenCoupon)))),
      ]),
    );
  }

  Widget _filterPill({
    required String label,
    required bool active,
    bool hasDropdown = false,
    IconData? icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFFFF1F1) : const Color(0xFFF7F5F4),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: active ? CgColors.primary : const Color(0xFFE6DDD9),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon,
                  size: 15,
                  color: active ? CgColors.primary : CgColors.textSecondary),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                color: active ? CgColors.primary : CgColors.textPrimary,
              ),
            ),
            if (hasDropdown) ...[
              const SizedBox(width: 2),
              Icon(Icons.keyboard_arrow_down,
                  size: 16,
                  color: active ? CgColors.primary : CgColors.textSecondary),
            ],
          ],
        ),
      ),
    );
  }
}

class CouponResults extends StatelessWidget {
  const CouponResults(
      {super.key, required this.api, required this.load, required this.onOpenCoupon});
  final ApiClient api;
  final Future<List<dynamic>> Function() load;
  final ValueChanged<Coupon> onOpenCoupon;
  @override
  Widget build(BuildContext context) => RequestView(
      load: load,
      content: (rows) {
        if (rows.isEmpty) {
          return Center(
              child: Text(context.tr('找不到優惠券！', 'Coupon Not Found!')));
        }
        Widget card(int index) {
          final coupon = Coupon.fromJson(rows[index]);
          return FavoriteControl(
            key: ValueKey(coupon.id),
            api: api,
            id: coupon.id,
            initial: coupon.isFavorite,
            builder: (favorite, onFavorite) => CouponCard(
              coupon: coupon,
              isFavorite: favorite,
              onFavorite: onFavorite,
              onTap: () => onOpenCoupon(coupon),
            ),
          );
        }
        // Each row grows to fit its contents, including long translated copy
        // and larger system text. Rows are built lazily as the user scrolls.
        return LayoutBuilder(builder: (context, constraints) {
          final columns = ((constraints.maxWidth - 16) / 230).floor().clamp(2, 5);
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: (rows.length + columns - 1) ~/ columns,
            itemBuilder: (context, row) {
              final first = row * columns;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (var i = 0; i < columns; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(child: first + i < rows.length ? card(first + i) : const SizedBox()),
                    ],
                  ]),
                ),
              );
            },
          );
        });
      });
}

class BranchResults extends StatelessWidget {
  const BranchResults(
      {super.key,
      required this.api,
      required this.shopId,
      this.openShop,
      required this.onOpenCoupon,
      required this.keyword});
  final ApiClient api;
  final int shopId;
  final VoidCallback? openShop;
  final ValueChanged<Coupon> onOpenCoupon;
  final String keyword;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('分店', 'Branches'))),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: RequestView(
                load: () => api
                    .get('/get-nearest-branchs', query: {'shop_id': '$shopId'}),
                content: (data) => ListView(
                      padding: const EdgeInsets.all(14),
                      children: [
                        ListTile(
                          title: Text(keyword,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        if ((data['branches'] as List).isEmpty)
                          Center(
                              child: Text(
                                  context.tr('找不到分店', 'No branches found'))),
                        for (final row in data['branches'])
                          Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: const BorderSide(color: CgColors.cardBorder),
                            ),
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              child: OfferBranchTile(
                                api: api,
                                branch: OfferBranch.fromJson(row),
                                openShop: openShop,
                                onOpenCoupon: onOpenCoupon,
                              ),
                            ),
                          ),
                      ],
                    )),
          ),
        ),
      );
}

class OfferBranchTile extends StatelessWidget {
  const OfferBranchTile({
    super.key,
    required this.api,
    required this.branch,
    this.onOpenCoupon,
    this.openShop,
    this.launchMap,
  });

  final ApiClient api;
  final OfferBranch branch;
  final ValueChanged<Coupon>? onOpenCoupon;
  final VoidCallback? openShop;
  final ValueChanged<Uri>? launchMap;

  @override
  Widget build(BuildContext context) {
    final openCoupon = onOpenCoupon;
    final map = branch.mapUri;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.store_outlined),
      title: Text(branch.name),
      subtitle: branch.address.isEmpty ? null : Text(branch.address),
      onTap: branch.id <= 0 || openCoupon == null
          ? null
          : () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => BranchOffersScreen(
                  api: api,
                  branch: branch,
                  openShop: openShop,
                  onOpenCoupon: openCoupon,
                ),
              )),
      trailing: map == null
          ? (openCoupon != null && branch.id > 0 ? const Icon(Icons.chevron_right) : null)
          : IconButton(
              tooltip: context.tr('分店地圖：${branch.name}', 'Map: ${branch.name}'),
              icon: const Icon(Icons.directions_outlined),
              onPressed: () {
                if (launchMap case final launch?) {
                  launch(map);
                } else {
                  openShopMap(context, map);
                }
              },
            ),
    );
  }
}

class BranchOffersScreen extends StatelessWidget {
  const BranchOffersScreen({
    super.key,
    required this.api,
    required this.branch,
    this.openShop,
    required this.onOpenCoupon,
  });

  final ApiClient api;
  final OfferBranch branch;
  final VoidCallback? openShop;
  final ValueChanged<Coupon> onOpenCoupon;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(branch.name)),
        body: RequestView(
          load: () =>
              api.get('/branch-details', query: {'branch_id': '${branch.id}'}),
          content: (details) {
            final location = OfferBranch.fromJson(details);
            final address = location.address.isEmpty ? branch.address : location.address;
            final phone = details['phone'] as String? ?? '';
            final map = location.mapUri ?? branch.mapUri;
            final coupons = (details['coupons'] as List? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(Coupon.fromJson).toList();
            final packages = (details['packages'] as List? ?? const [])
                .whereType<Map<String, dynamic>>()
                .map(Package.fromJson).toList();
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  children: [
                    if (address.isNotEmpty || phone.isNotEmpty)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: CgColors.cardBorder),
                        ),
                        child: ListTile(
                          title: Text(address.isEmpty ? phone : address),
                          subtitle: address.isNotEmpty && phone.isNotEmpty
                              ? Text(phone)
                              : null,
                          trailing: map != null
                              ? IconButton(
                                  tooltip: context.tr('地圖導航', 'Directions'),
                                  icon: const Icon(Icons.directions_outlined,
                                      color: CgColors.primary),
                                  onPressed: () => openShopMap(context, map),
                                )
                              : null,
                        ),
                      ),
                    if (openShop != null)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: CgColors.cardBorder),
                        ),
                        child: ListTile(
                          leading: const Icon(Icons.storefront,
                              color: CgColors.primary),
                          title: Text(
                              context.tr('商戶詳情及優惠', 'Merchant details and offers'),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: openShop,
                        ),
                      ),
                    if (coupons.isEmpty && packages.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        child: Text(context.tr('此分店暫時沒有可用優惠。',
                            'This branch has no available offers right now.')),
                      ),
                    if (coupons.isNotEmpty)
                      SectionHeader(
                          title:
                              context.tr('此分店優惠券', 'Coupons at this branch')),
                    for (final coupon in coupons)
                      CouponCard(
                        coupon: coupon,
                        compact: true,
                        branchName: branch.name,
                        onTap: () => onOpenCoupon(coupon),
                      ),
                    if (packages.isNotEmpty)
                      SectionHeader(
                          title:
                              context.tr('此分店套餐', 'Packages at this branch')),
                    for (final package in packages)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: CgColors.cardBorder),
                        ),
                        child: InkWell(
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                  builder: (_) => PackageDetailScreen(
                                      api: api, packageId: package.id))),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: SizedBox(
                                    width: 64,
                                    height: 58,
                                    child: CatalogPhoto(url: package.image),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(package.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14.5)),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${formatHkd(package.packagePrice)}'
                                        '${package.personCount > 0 ? ' · 人均 HK\$${(package.packagePrice / package.personCount).round()}/位' : ''}',
                                        style: const TextStyle(
                                          color: CgColors.primary,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_right,
                                    color: CgColors.textSecondary),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );
}
