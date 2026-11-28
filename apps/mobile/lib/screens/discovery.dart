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
        Wrap(alignment: WrapAlignment.spaceEvenly, children: [
          TextButton(
              onPressed: () => open(true), child: Text(t('地區', 'Region'))),
          TextButton(
              onPressed: () => open(false), child: Text(t('分類', 'Category'))),
          TextButton(
              onPressed: () => Navigator.pushNamed(context, '/nearby'),
              child: Text(t('附近', 'Nearby'))),
          if (widget.onOpenLimited case final openLimited?)
            TextButton(
                onPressed: openLimited,
                child: Text(t('限時', 'Limited time'))),
        ]),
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
              child: CouponResults(
                  key: ValueKey((area, category)),
                  api: widget.api,
                  load: () => widget.api
                      .classification(categoryId: category, area: area),
                  onOpenCoupon: widget.onOpenCoupon)),
      ]),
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
        body: RequestView(
            load: () =>
                api.get('/get-nearest-branchs', query: {'shop_id': '$shopId'}),
            content: (data) => ListView(children: [
                  ListTile(title: Text(keyword)),
                  if ((data['branches'] as List).isEmpty)
                    Center(
                        child: Text(context.tr('找不到分店', 'No branches found'))),
                  for (final row in data['branches'])
                    OfferBranchTile(
                      api: api,
                      branch: OfferBranch.fromJson(row),
                      openShop: openShop,
                      onOpenCoupon: onOpenCoupon,
                    ),
                ])),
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
            return ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                if (address.isNotEmpty || phone.isNotEmpty)
                  ListTile(
                    title: Text(address.isEmpty ? phone : address),
                    subtitle: address.isNotEmpty && phone.isNotEmpty
                        ? Text(phone) : null,
                    trailing: map != null
                        ? IconButton(
                            tooltip: context.tr('地圖導航', 'Directions'),
                            icon: const Icon(Icons.directions_outlined),
                            onPressed: () => openShopMap(context, map),
                          ) : null,
                  ),
                if (openShop != null)
                  ListTile(
                    leading: const Icon(Icons.storefront),
                    title: Text(context.tr('商戶詳情及優惠', 'Merchant details and offers')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: openShop,
                  ),
                if (coupons.isEmpty && packages.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Text(context.tr('此分店暫時沒有可用優惠。',
                        'This branch has no available offers right now.')),
                  ),
                if (coupons.isNotEmpty)
                  SectionHeader(title: context.tr('此分店優惠券', 'Coupons at this branch')),
                for (final coupon in coupons)
                  CouponCard(
                    coupon: coupon,
                    compact: true,
                    branchName: branch.name,
                    onTap: () => onOpenCoupon(coupon),
                  ),
                if (packages.isNotEmpty)
                  SectionHeader(title: context.tr('此分店套餐', 'Packages at this branch')),
                for (final package in packages)
                  ListTile(
                    title: Text(package.name),
                    subtitle: Text(formatHkd(package.packagePrice)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => PackageDetailScreen(api: api, packageId: package.id),
                    )),
                  ),
              ],
            );
          },
        ),
      );
}
