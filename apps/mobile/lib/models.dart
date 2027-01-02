import 'theme.dart' show formatHkd;

Map<String, String> _parseBusinessHours(Object? raw) {
  if (raw is Map) {
    final out = <String, String>{};
    for (final entry in raw.entries) {
      final k = '${entry.key}'.trim();
      final v = '${entry.value ?? ''}'.trim();
      if (k.isNotEmpty && v.isNotEmpty) out[k] = v;
    }
    return out;
  }
  if (raw is String && raw.trim().isNotEmpty) {
    return {'營業時間': raw.trim()};
  }
  return const {};
}

List<({String tag, int count})> _parsePopularTags(Object? raw) {
  if (raw is! List) return const [];
  final out = <({String tag, int count})>[];
  for (final item in raw) {
    if (item is Map) {
      final tag = '${item['tag'] ?? ''}'.trim();
      final count = (item['count'] as num?)?.toInt() ?? 0;
      if (tag.isNotEmpty) out.add((tag: tag, count: count));
    } else if (item is String && item.trim().isNotEmpty) {
      out.add((tag: item.trim(), count: 0));
    }
  }
  return out;
}

/// Data models matching the FastAPI /api/v3 responses.
enum MealFilter {
  today('today', '今日可用', 'Available today'),
  walkIn('walk-in', '免預約', 'Walk-in'),
  noService('no-service', '免加一', 'No service fee'),
  budget('budget', r'人均 HK$150 內', r'Up to HK$150/pp');

  const MealFilter(this.id, this.zh, this.en);
  final String id, zh, en;
}

class OfferDecision {
  const OfferDecision(this.today, this.walkIn, this.noService, this.perPerson,
      this.requiredExtra, this.feesConfirmed, this.optionalExtras,
      {this.availableNow, this.totalHkd, this.serviceCharge});

  factory OfferDecision.fromJson(Map json, {DateTime? at}) {
    final data = json['offer_decision'];
    final rules = json['usage_rules'] is Map ? json['usage_rules'] as Map : const {};
    if (data is Map) {
      return OfferDecision(data['today'] == true, data['walk_in'] == true,
          data['no_service'] == true, (data['per_person_hkd'] as num?)?.toDouble(),
          (data['required_extra'] as num?)?.toDouble() ?? 0, data['fees_confirmed'] == true,
          (data['optional_extras'] as List? ?? []).whereType<String>().toList(),
          availableNow: data['available_now'] as bool?,
          totalHkd: (data['total_hkd'] as num?)?.toDouble(),
          serviceCharge: (data['service_charge'] as num?)?.toDouble());
    }
    Iterable<String> terms(dynamic value) =>
        value is List ? value.whereType<String>() : value is String ? [value] : const [];
    final now = (at ?? DateTime.now()).toUtc();
    final hk = now.add(const Duration(hours: 8));
    final notes = [
      for (final field in ['includes', 'excludes', 'service_charge_note']) ...terms(rules[field]),
    ];
    final text = notes.join(' ');
    final included = terms(rules['includes']).any((n) =>
        const {'加一服務費', '服務費', '加一', '10%服務費'}.contains(n.trim()));
    final feeClauseRe = RegExp(
        r'加一|服務費|小費|附加費|單次明碼實價|無(?:隱藏|額外)?收費|service (?:fee|charge)|no (?:tips?|extra fees?)',
        caseSensitive: false);
    final waiveRe = RegExp(
        r'免(?:收)?(?:加一|服務費|小費|附加費)|已包(?:全數)?(?:加一|服務費)|單次明碼實價(?:收費)?|無(?:隱藏|額外)?(?:收費|附加費)|no service (?:fee|charge)|no (?:tips?|extra fees?)',
        caseSensitive: false);
    final chargeRe = RegExp(r'加一|10\s*%');
    final dayCondRe = RegExp(r'假期|(?:星期|週|周)[一二三四五六日天]|週末|周末|平日');
    final feeClauses = notes
        .expand((n) => n.split(RegExp('[；;。]')))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && feeClauseRe.hasMatch(s))
        .toList();
    final feeTerms = feeClauses.join(' ');
    final conditional = dayCondRe.hasMatch(feeTerms);
    final free = !conditional && (included || waiveRe.hasMatch(feeTerms));
    final price = (json['package_price'] as num? ?? (json['coupon_type'] == 'Price' ? json['discount_price'] as num? : null))?.toDouble();
    final listed = ((json['original_price'] ?? json['regular_price']) as num?)?.toDouble();
    var service = 0.0;
    var feesConfirmed = false;
    if (free) {
      feesConfirmed = true;
    } else if (!conditional && chargeRe.hasMatch(feeTerms)) {
      final basis = feeTerms.contains('原價') ? listed : price;
      if (basis != null) {
        service = (basis * 10).round() / 100;
        feesConfirmed = true;
      }
    } else if (conditional) {
      final subClauses = feeClauses
          .expand((c) => c.split(RegExp('[，,]')))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty && feeClauseRe.hasMatch(s))
          .toList();
      final waiveSubs = subClauses.where(waiveRe.hasMatch).toList();
      final chargeSubs = subClauses
          .where((s) => !waiveRe.hasMatch(s) && chargeRe.hasMatch(s))
          .toList();
      String? activeCharge;
      for (final s in chargeSubs) {
        if (_feeClauseMatchesHkDay(s, hk).matched) {
          activeCharge = s;
          break;
        }
      }
      if (activeCharge != null) {
        final basis = (activeCharge.contains('原價') || feeTerms.contains('原價')) ? listed : price;
        if (basis != null) {
          service = (basis * 10).round() / 100;
          feesConfirmed = true;
        }
      } else if (waiveSubs.any((s) => _feeClauseMatchesHkDay(s, hk).matched)) {
        feesConfirmed = true;
      } else if (chargeSubs.isNotEmpty &&
          waiveSubs.isEmpty &&
          chargeSubs.every((s) => _feeClauseMatchesHkDay(s, hk).hasDayCond)) {
        feesConfirmed = true;
      }
    }
    final people = (json['person_count'] as int?) ?? 1;
    final tea = RegExp(r'(?:茶芥|茶位)(?:費)?[（(\s]*(?:每位|每人)\s*(?:HK)?\$\s*(\d+(?:\.\d+)?)').firstMatch(text);
    final fee = service + (double.tryParse(tea?[1] ?? '') ?? 0) * people;
    final stock = (json['stock_left'] ?? json['remaining']) as num?;
    final slots = terms(json['time_slots'] ?? rules['time_slots']);
    final availability = _diningWindow(now, rules, slots,
        apiInstant(json['valid_from']), apiInstant(json['valid_to']),
        stock != null && stock > 0 && (json['status'] == null || json['status'] == 'active'));
    return OfferDecision(availability.today, rules['need_booking'] == false, free,
        price == null || people <= 0 ? null : (price + fee) / people, fee, feesConfirmed,
        notes.where((n) => RegExp('升級|特飲另加|打包盒|可選|加購').hasMatch(n)).toList(),
        availableNow: availability.now,
        totalHkd: price == null ? null : price + fee,
        serviceCharge: service);
  }

  final bool today, walkIn, noService, feesConfirmed;
  final bool? availableNow;
  final double? perPerson;
  final double? totalHkd;
  final double? serviceCharge;
  final double requiredExtra;
  final List<String> optionalExtras;

  String? priceLabel(String Function(String, String) tr) {
    final amount = perPerson;
    if (amount == null) return null;
    final price = formatHkd(amount);
    return feesConfirmed ? tr('人均 $price', '$price/pp')
        : tr('人均 $price 起 · 附加費待確認', 'From $price/pp · Fees to confirm');
  }

  bool matches(Set<MealFilter> filters) => filters.every((f) => switch (f) {
    MealFilter.today => today,
    MealFilter.walkIn => walkIn,
    MealFilter.noService => noService,
    MealFilter.budget => perPerson != null && perPerson! <= 150,
  });
}

Set<MealFilter> toggleMealFilter(Set<MealFilter> filters, MealFilter field) =>
    filters.contains(field) ? ({...filters}..remove(field)) : {...filters, field};

MealFilter? relaxation(Set<MealFilter> filters, Iterable<OfferDecision> offers) {
  for (final field in filters) {
    final remaining = {...filters}..remove(field);
    if (offers.any((offer) => offer.matches(remaining))) return field;
  }
  return null;
}

class Coupon {
  Coupon.fromJson(Map<String, dynamic> j)
      : packageId = j['package_id'] as int?,
        id = j['coupon_id'] as int? ?? j['id'] as int? ?? 0,
        shopId = j['shop_id'] as int? ?? 0,
        decision = OfferDecision.fromJson(j),
        shopName = j['shop_name'] as String? ?? '',
        areaName = j['area_name'] as String? ?? '',
        vendorName = j['vendor_name'] as String? ?? '',
        name = j['coupon_name'] as String? ?? j['name'] as String? ?? '',
        type = j['coupon_type'] as String? ?? 'Discount',
        cashAmount = (j['cash_amount'] as num?)?.toDouble(),
        percentage = (j['percentage'] as num?)?.toDouble(),
        gift = j['gift'] as String? ?? '',
        discountPrice = (j['discount_price'] as num?)?.toDouble(),
        salePrice = (j['sale_price'] as num?)?.toDouble(),
        isPaid = j['is_paid'] == true || ((j['sale_price'] as num?) ?? 0) > 0,
        cashbackEligible = j['cashback_eligible'] == true,
        regularPrice = (j['regular_price'] as num?)?.toDouble(),
        minSpend = (j['min_spend'] as num?)?.toDouble() ?? 0,
        image = j['image'] as String? ?? '',
        validFrom = apiInstant(j['valid_from']),
        validTo = apiInstant(j['valid_to']),
        remaining = j['remaining'] as int? ?? 0,
        total = j['total'] as int? ?? 0,
        usedCount = j['used_count'] as int?,
        downloads = j['downloads'] as int? ?? 0,
        perUserLimit = (j['per_user_limit'] as num?)?.toInt(),
        status = j['status'] as String? ?? '',
        terms = j['additional_terms'] as String? ?? '',
        refundPolicy = j['refund_policy'] as String?,
        usageRules = j['usage_rules'] is Map
            ? Map<String, dynamic>.from(j['usage_rules'] as Map)
            : const <String, dynamic>{},
        branches = (j['branches'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(OfferBranch.fromJson)
            .toList(),
        branchRestricted = (j['branch_ids'] as List?)?.isNotEmpty == true ||
            (j['branches'] as List?)?.isNotEmpty == true,
        branchScopeKnown = j['branch_ids'] is List || j['branches'] is List,
        timeSlots = (j['time_slots'] as List? ??
                j['available_hours'] as List? ??
                (j['usage_rules'] is Map
                    ? (j['usage_rules'] as Map)['time_slots'] as List?
                    : null) ??
                const [])
            .whereType<String>()
            .where((time) => time.trim().isNotEmpty)
            .toList(),
        isFavorite = j['is_coupon_favorite'] as bool? ?? false,
        distanceKm = (j['distance_km'] as num?)?.toDouble() ??
            (j['distance'] as num?)?.toDouble();

  final int id;
  final OfferDecision decision;
  final int? packageId;
  final int shopId;
  final String shopName;
  final String areaName;
  final String vendorName;
  final String name;
  final String type;
  final double? cashAmount;
  final double? percentage;
  final String gift;
  final double? discountPrice;
  final double? salePrice;
  final bool isPaid;
  final bool cashbackEligible;
  final double? regularPrice;
  final double minSpend;
  final String image;
  final DateTime? validFrom;
  final DateTime? validTo;
  final int remaining;
  final int total;
  final int? usedCount;
  final int downloads;
  final int? perUserLimit;
  final String status;
  final String terms;
  final String? refundPolicy;
  final Map<String, dynamic> usageRules;
  final List<OfferBranch> branches;
  final bool branchRestricted, branchScopeKnown;
  final List<String> timeSlots;
  final bool isFavorite;
  final double? distanceKm; // line A/C: /home or nearby may attach distance

  List<String> get highlights =>
      (usageRules['highlights'] as List? ?? const [])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList();

  String get serviceChargeNote =>
      '${usageRules['service_charge_note'] ?? ''}'.trim();

  bool? get needBooking => usageRules['need_booking'] as bool?;
  bool? get dineInOnly => usageRules['dine_in_only'] as bool?;
  bool? get stackable => usageRules['stackable'] as bool?;

  /// 320 米 / 1.2 公里；服务端未返回距离时为空。
  String get distanceText {
    if (distanceKm == null) return '';
    if (distanceKm! < 1) return '${(distanceKm! * 1000).round()} 米';
    return '${distanceKm!.toStringAsFixed(1)} 公里';
  }

  // A paid Price coupon can have a purchase price without a discounted
  // redemption price. Keep existing redemption-price displays when supplied.
  double? get _priceHeadlineAmount {
    if (type != 'Price') return null;
    if (discountPrice != null) return discountPrice;
    // A standalone voucher purchase price is not comparable with the
    // regular redemption price shown struck through beside this headline.
    if (regularPrice != null) return null;
    final paidAmount = salePrice;
    return paidAmount != null && paidAmount.isFinite && paidAmount > 0
        ? paidAmount
        : null;
  }

  String get amountText {
    if (type == 'Cash' && cashAmount != null) return '減 ${formatHkd(cashAmount!)}';
    if (type == 'Discount' && percentage != null) {
      // The API stores the percentage of the original price (85 means 85%).
      // It has two decimal places, so dividing by ten can require three.
      return '${_withoutTrailingZeros((percentage! / 10).toStringAsFixed(3))} 折';
    }
    if (type == 'Gift') return '送$gift';
    final price = _priceHeadlineAmount;
    return price == null ? name : formatHkd(price);
  }

  String get amountTextEnglish {
    if (type == 'Cash' && cashAmount != null) return '${formatHkd(cashAmount!)} off';
    if (type == 'Discount' && percentage != null) {
      return '${_withoutTrailingZeros(percentage!.toStringAsFixed(2))}% of regular price';
    }
    if (type == 'Gift') return 'Free $gift';
    final price = _priceHeadlineAmount;
    return price == null ? name : formatHkd(price);
  }

  int get daysLeft =>
      validTo == null ? 0 : validTo!.difference(DateTime.now()).inDays;

  double? get comparableOriginalPrice {
    final regular = regularPrice;
    final discounted = discountPrice;
    if (type != 'Price' || regular == null || !regular.isFinite ||
        discounted == null || !discounted.isFinite ||
        discounted <= 0 || discounted >= regular ||
        (isPaid && salePrice != discounted)) {
      return null;
    }
    return regular;
  }
}

class OfferBranch {
  OfferBranch.fromJson(Map<String, dynamic> json)
      : id = json['branch_id'] as int? ?? json['id'] as int? ?? 0,
        name = (json['branch_name'] as String? ?? json['name'] as String? ?? '').trim(),
        address = (json['address'] as String? ?? '').trim(),
        phone = (json['phone'] as String? ?? '').trim(),
        latitude = ((json['latitude'] ?? json['lat']) as num?)?.toDouble(),
        longitude = ((json['longitude'] ?? json['lng']) as num?)?.toDouble();

  final int id;
  final String name, address, phone;
  final double? latitude, longitude;

  Uri? get mapUri {
    final lat = latitude, lng = longitude;
    if (lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180) {
      return Uri.https('www.google.com', '/maps/dir/', {
        'api': '1',
        'destination': '$lat,$lng',
      });
    }
    if (address.isEmpty) return null;
    return Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': address,
    });
  }
}

String _withoutTrailingZeros(String value) =>
    value.contains('.') ? value.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '') : value;

class Shop {
  Shop.fromJson(Map<String, dynamic> j)
      : id = j['shop_id'] as int? ?? j['id'] as int? ?? 0,
        name = j['shop_name'] as String? ?? j['name'] as String? ?? '',
        nameEn = j['name_en'] as String? ?? '',
        categoryName = j['category_name'] as String? ?? '',
        categoryId = j['category_id'] as int?,
        areaName = j['area_name'] as String? ?? '',
        address = j['address'] as String? ?? '',
        phone = j['phone'] as String? ?? '',
        description = j['description'] as String? ?? '',
        image = j['image'] as String? ?? '',
        latitude = (j['latitude'] as num?)?.toDouble(),
        longitude = (j['longitude'] as num?)?.toDouble(),
        distanceKm = (j['distance_km'] as num?)?.toDouble(),
        nearbyBranch = j['branch'] is Map<String, dynamic>
            ? OfferBranch.fromJson(j['branch'] as Map<String, dynamic>)
            : null,
        branchCount = j['branch_count'] as int? ?? 0,
        isFavorite = j['is_shop_favorite'] as bool? ?? false,
        rating = (j['rating'] as num?)?.toDouble() ??
            (j['overall'] as num?)?.toDouble(),
        tasteRating = (j['taste_rating'] as num?)?.toDouble(),
        ambienceRating = (j['ambience_rating'] as num?)?.toDouble(),
        serviceRating = (j['service_rating'] as num?)?.toDouble(),
        reviewCount = j['review_count'] as int? ?? 0,
        businessHours = _parseBusinessHours(j['business_hours']),
        gallery = (j['gallery'] as List? ?? const [])
            .map((e) => '$e'.trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        announcement = (j['announcement'] as String? ?? '').trim(),
        hasCoupon = j['has_coupons'] as bool? ??
            j['has_coupon'] as bool? ??
            false,
        hasPackage = j['has_packages'] as bool? ??
            j['has_package'] as bool? ??
            false,
        createdAt = apiInstant(j['created_at']);

  final int id;
  final String name;
  final String nameEn;
  final String categoryName;
  final int? categoryId;
  final String areaName;
  final String address;
  final String phone;
  final String description;
  final String image;
  final double? latitude; // line A: map position (null = no coordinates)
  final double? longitude;
  final double? distanceKm; // line A: Haversine distance from /nearby-shops
  final OfferBranch? nearbyBranch;
  (int, int?) get nearbyKey => (id, nearbyBranch?.id);
  double? get nearbyLatitude => nearbyBranch?.latitude ?? latitude;
  double? get nearbyLongitude => nearbyBranch?.longitude ?? longitude;
  final int branchCount;
  final bool isFavorite;
  final double? rating; // UI_SPEC §6: overall stars, when the server sends it
  final double? tasteRating;
  final double? ambienceRating;
  final double? serviceRating;
  final int reviewCount;
  final Map<String, String> businessHours;
  final List<String> gallery;
  final String announcement;
  final bool hasCoupon; // UI_SPEC §6: "有券" badge, when the server sends it
  final bool hasPackage; // UI_SPEC §6: "有套餐" badge, when the server sends it
  final DateTime? createdAt; // UI_SPEC §6: "最新" sort, when sent
}

int? hongKongDaysLeft(DateTime? expiry, [DateTime? at]) {
  if (expiry == null) return null;
  final now = at ?? DateTime.now();
  if (!expiry.isAfter(now)) return -1;
  DateTime day(DateTime instant) {
    final hk = instant.toUtc().add(const Duration(hours: 8));
    return DateTime.utc(hk.year, hk.month, hk.day);
  }
  return day(expiry).difference(day(now)).inDays;
}

class WalletItem {
  WalletItem.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int? ?? 0,
        couponId = j['coupon_id'] as int? ?? 0,
        shopId = j['shop_id'] as int? ?? 0,
        couponName = j['coupon_name'] as String? ?? '',
        shopName = j['shop_name'] as String? ?? '',
        type = j['coupon_type'] as String? ?? '',
        status = j['status'] as int? ?? 1,
        code = j['code'] as String? ?? '',
        presentationState = j['presentation_state'] as String?,
        validFrom = apiInstant(j['valid_from']),
        qrExpiresAt = apiInstant(j['qr_expires_at']),
        validTo = apiInstant(j['valid_to']),
        reviewed = j['reviewed'] as bool? ?? false,
        source = j['source'] as String? ?? 'claim',
        giftEligible = j['gift_eligible'] == true,
        giftStatus = j['gift_status'] as String?,
        orderId = j['order_id'] as int?,
        quantity = j['quantity'] as int? ?? 1,
        orderQuantity = j['order_quantity'] as int? ?? j['quantity'] as int? ?? 1,
        orderPaidAmount = (j['order_paid_amount'] as num?)?.toDouble(),
        orderRefundable = j['order_refundable'] as bool?,
        orderWalletQuantityStatus = j['order_wallet_quantity_status'] as String?,
        refundStatus = j['refund_status'] as String? ?? 'none',
        isPackage = j['is_package'] as bool? ?? false,
        refundPolicy = j['refund_policy'] as String? ?? 'anytime';

  final int id;
  final int couponId;
  final int shopId;
  final String couponName;
  final String shopName;
  final String type;
  final int status; // 1 未使用 / 2 已使用 / 3 已失效
  final String code;
  final DateTime? qrExpiresAt, validFrom;
  final String? presentationState;
  bool get canPresent => status == 1 && !orderNeedsReview &&
      (presentationState == null || presentationState == 'ready') &&
      !const {'requested', 'refunded'}.contains(refundStatus) &&
      !(validFrom?.isAfter(DateTime.now()) ?? false) &&
      (hongKongDaysLeft(validTo) ?? 0) >= 0;

  static WalletItem? forPresentation(dynamic raw, int couponId) {
    if (raw is! Map<String, dynamic>) return null;
    final item = WalletItem.fromJson(raw);
    return item.id > 0 && item.couponId == couponId && item.canPresent ? item : null;
  }
  final DateTime? validTo;
  final bool reviewed;
  final String source; // claim | purchase | bargain | exchange | gift
  final bool giftEligible;
  final String? giftStatus;
  final int? orderId;
  final int quantity;
  final int orderQuantity;
  final double? orderPaidAmount;
  final bool? orderRefundable;
  final String? orderWalletQuantityStatus;
  bool get orderNeedsReview => orderWalletQuantityStatus == 'needs_review';
  final String refundStatus;
  final bool isPackage;
  final String refundPolicy;

  String get statusText =>
      refundStatus == 'refunded' ? '已退款' : refundStatus == 'requested' ? '退款處理中' :
      status == 2 ? '已使用' :
      refundStatus == 'rejected' ? (status == 1 ? '未使用 · 退款未成功' : '已失效 · 退款未成功') :
      status == 1 ? '未使用' : '已失效';

  /// Only the server can decide whether every voucher in the order is refundable.
  bool get canRefund =>
      status == 1 && (isPackage || source == 'purchase') && orderId != null && !orderNeedsReview && orderRefundable == true;
}

class AppNotification {
  AppNotification.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int? ?? 0,
        title = j['title'] as String? ?? '',
        body = j['body'] as String? ?? '',
        type = j['notification_type'] as String? ?? 'general',
        targetCouponId = j['target_coupon_id'] as int?,
        targetShopId = j['target_shop_id'] as int?,
        isRead = j['is_read'] as bool? ?? false;

  final int id;
  final String title;
  final String body;
  final String type;
  final int? targetCouponId;
  final int? targetShopId;
  final bool isRead;
}

/// Line B: a 3-dim review.
class Review {
  Review.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int? ?? 0,
        userName = j['user_name'] as String? ?? '',
        shopId = j['shop_id'] as int? ?? 0,
        taste = j['taste'] as int? ?? 0,
        ambience = j['ambience'] as int? ?? 0,
        service = j['service'] as int? ?? 0,
        overall = (j['overall'] as num?)?.toDouble() ?? 0,
        content = j['content'] as String? ?? '',
        images = (j['images'] as List?)?.map((e) => '$e').toList() ?? [],
        tags = (j['tags'] as List?)?.map((e) => '$e').toList() ?? [],
        pointsGiven = j['points_given'] as bool? ?? false,
        countsTowardRating = j['counts_toward_rating'] as bool? ?? true,
        status = j['status'] as String? ?? '',
        replyText = j['reply_text'] as String? ?? '',
        repliedAt = apiInstant(j['replied_at']),
        replyEdited = j['reply_edited'] == true,
        couponName = j['coupon_name'] as String?,
        redeemedOn = _reviewCalendarDate(j['redeemed_on']),
        verifiedUse = j['verified_use'] == true ||
            (!j.containsKey('verified_use') && _reviewCalendarDate(j['redeemed_on']) != null),
        createdAt = apiInstant(j['created_at']),
        helpfulCount = j['helpful_count'] as int? ?? 0,
        helpedByMe = j['helped_by_me'] as bool? ?? false;

  final int id;
  final String userName;
  final int shopId;
  final int taste;
  final int ambience;
  final int service;
  final double overall;
  final String content;
  final List<String> images;
  final List<String> tags;
  final bool pointsGiven;
  final bool countsTowardRating;
  final String status;
  final String replyText;
  final DateTime? repliedAt;
  final bool replyEdited;
  final String? couponName;
  final String? redeemedOn;
  final bool verifiedUse;
  final DateTime? createdAt;
  final int helpfulCount;
  final bool helpedByMe;
}

/// Legacy FastAPI timestamps without a zone represent UTC.
DateTime? apiInstant(Object? value) {
  if (value is! String || value.isEmpty) return null;
  final raw = value.trim();
  if (RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(raw)) return DateTime.tryParse('${raw}T00:00:00Z');
  final zoned = RegExp(r'(?:[zZ]|[+-]\d\d(?::?\d\d)?)$').hasMatch(raw);
  return DateTime.tryParse(zoned ? raw : '${raw}Z');
}

/// An HK calendar date, not an instant. Preserve it in every viewer timezone.
String? _reviewCalendarDate(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    return null;
  }
  final parsed = DateTime.tryParse('${value}T00:00:00Z');
  return parsed != null && parsed.toIso8601String().startsWith('${value}T')
      ? value
      : null;
}

String reviewLocalDate(DateTime value) {
  final local = value.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

/// Line B: aggregated shop rating; overall is null while no review
/// counts toward the rating.
class ShopRating {
  ShopRating.fromJson(Map<String, dynamic> j)
      : shopId = j['shop_id'] as int? ?? 0,
        overall = (j['overall'] as num?)?.toDouble(),
        taste = (j['taste'] as num?)?.toDouble(),
        ambience = (j['ambience'] as num?)?.toDouble(),
        service = (j['service'] as num?)?.toDouble(),
        reviewCount = j['review_count'] as int? ?? 0,
        ratingDistribution = ((j['rating_distribution'] as Map?)
                ?.map((k, v) => MapEntry(int.tryParse('$k') ?? 0,
                    (v as num?)?.toInt() ?? 0)) ??
            {}),
        popularTags = _parsePopularTags(j['popular_tags']);

  final int shopId;
  final double? overall;
  final double? taste;
  final double? ambience;
  final double? service;
  final int reviewCount;
  final Map<int, int> ratingDistribution;
  final List<({String tag, int count})> popularTags;
}

/// Line B: a merchant onboarding application (admin v1).
class MerchantApplication {
  factory MerchantApplication.fromJson(Map<String, dynamic> j) {
    final pre = j['ai_precheck'] is Map
        ? Map<String, dynamic>.from(j['ai_precheck'] as Map)
        : null;
    return MerchantApplication._(
      id: j['id'] as int? ?? 0,
      applicantEmail: j['applicant_email'] as String? ?? '',
      shopName: j['shop_name'] as String? ?? '',
      contactName: j['contact_name'] as String? ?? '',
      phone: j['phone'] as String? ?? '',
      address: j['address'] as String? ?? '',
      status: j['status'] as String? ?? '',
      rejectReason: j['reject_reason'] as String? ?? '',
      photos: (j['shop_photos'] as List?)?.map((e) => '$e').toList() ?? [],
      businessLicense: j['business_license'] as String? ?? '',
      industryLicense: j['industry_license'] as String? ?? '',
      createdAt: apiInstant(j['created_at']),
      contractSigned: j['contract_signed'] == true,
      connectPayoutsEnabled: j['connect_payouts_enabled'] == true,
      hasAiPrecheck: pre != null,
      readinessScore: (pre?['readiness_score'] as num?)?.toInt() ?? 0,
      readyToApprove: pre?['ready_to_approve'] == true,
      brFormatValid: pre?['br_format_valid'] == true,
      hkPhoneValid: pre?['hk_phone_valid'] == true,
      detectedDistrict: pre?['detected_district'] as String? ?? '',
      docsUploadedCount: (pre?['docs_uploaded_count'] as num?)?.toInt() ?? 0,
      precheckBlockers:
          (pre?['blockers'] as List?)?.map((e) => '$e').toList() ?? const [],
    );
  }

  const MerchantApplication._({
    required this.id,
    required this.applicantEmail,
    required this.shopName,
    required this.contactName,
    required this.phone,
    required this.address,
    required this.status,
    required this.rejectReason,
    required this.photos,
    required this.businessLicense,
    required this.industryLicense,
    required this.createdAt,
    required this.contractSigned,
    required this.connectPayoutsEnabled,
    required this.hasAiPrecheck,
    required this.readinessScore,
    required this.readyToApprove,
    required this.brFormatValid,
    required this.hkPhoneValid,
    required this.detectedDistrict,
    required this.docsUploadedCount,
    required this.precheckBlockers,
  });

  final int id;
  final String applicantEmail;
  final String shopName;
  final String contactName;
  final String phone;
  final String address;
  final String status;
  final String rejectReason;
  final List<String> photos;
  final String businessLicense;
  final String industryLicense;
  final DateTime? createdAt;
  final bool contractSigned;
  final bool connectPayoutsEnabled;
  final bool hasAiPrecheck;
  final int readinessScore;
  final bool readyToApprove;
  final bool brFormatValid;
  final bool hkPhoneValid;
  final String detectedDistrict;
  final int docsUploadedCount;
  final List<String> precheckBlockers;
}

/// Line D — one cashback earning (see /api/v3/cashback).
class CashbackTransaction {
  CashbackTransaction.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int? ?? 0,
        merchantId = j['merchant_id'] as int? ?? 0,
        shopName = j['shop_name'] as String? ?? '',
        channel = j['channel'] as String? ?? 'dinein',
        amount = (j['amount'] as num?)?.toDouble() ?? 0,
        rate = (j['rate'] as num?)?.toDouble() ?? 0,
        status = j['status'] as String? ?? 'pending',
        statusText = j['status_text'] as String? ?? '',
        expectedConfirmAt =
            apiInstant(j['expected_confirm_at']),
        expiresAt = apiInstant(j['expires_at']),
        confirmedAt = apiInstant(j['confirmed_at']),
        remainingAmount = (j['remaining_amount'] as num?)?.toDouble() ?? 0,
        voidReason = j['void_reason'] as String?,
        createdAt = apiInstant(j['created_at']);

  final int id;
  final int merchantId;
  final String shopName;
  final String channel; // dinein | online
  final double amount;
  final double rate;
  final String status; // tracked | pending | confirmed | withdrawable | void | withdrawn
  final String statusText;
  final DateTime? expectedConfirmAt;
  final DateTime? expiresAt;
  final DateTime? confirmedAt;
  final double remainingAmount;
  final String? voidReason;
  final DateTime? createdAt;

  String get channelText => channel == 'dinein' ? '線下餐飲' : '線上 / 通用';
}

/// Line D — one withdrawal request (see /api/v3/cashback/withdrawals).
class CashbackWithdrawal {
  CashbackWithdrawal.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int? ?? 0,
        amount = (j['amount'] as num?)?.toDouble() ?? 0,
        method = j['method'] as String? ?? 'fps',
        methodText = j['method_text'] as String? ?? '',
        accountName = j['account_name'] as String? ?? '',
        holdReleased = j['hold_released'] == true,
        events = List<Map<String, dynamic>>.from(j['events'] ?? []),
        allocations = List<Map<String, dynamic>>.from(j['allocations'] ?? []),
        status = j['status'] as String? ?? 'pending',
        failureReason = j['failure_reason'] as String?,
        createdAt = apiInstant(j['created_at']);

  final List<Map<String, dynamic>> allocations;
  final bool holdReleased;
  final List<Map<String, dynamic>> events;
  final int id;
  final double amount;
  final String method; // fps | bank
  final String methodText;
  final String accountName;
  final String status; // pending | paid | failed
  final String? failureReason;
  final DateTime? createdAt;

  String get statusText =>
      switch (status) {
        'paid' => '已付款', 'approved' => '已審核 · 待付款',
        'failed' => '提現失敗', _ => '待審核',
      };
}

/// Bargain 2C (line E): campaign / session / help / refund.
class BargainCampaign {
  BargainCampaign.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int? ?? 0,
        packageId = j['package_id'] as int?,
        shopId = j['shop_id'] as int? ?? 0,
        shopName = j['shop_name'] as String? ?? '',
        name = j['name'] as String? ?? '',
        items = j['items'] as String? ?? '',
        personCount = j['person_count'] as int? ?? 2,
        originalPrice = (j['original_price'] as num?)?.toDouble() ?? 0,
        floorPrice = (j['floor_price'] as num?)?.toDouble() ?? 0,
        stockTotal = j['stock_total'] as int? ?? 0,
        stockLeft = j['stock_left'] as int? ?? 0,
        helperLimit = j['helper_limit'] as int? ?? 5,
        durationMinutes = j['duration_minutes'] as int? ?? 1440,
        lockStock = j['lock_stock'] as bool? ?? true,
        status = j['status'] as String? ?? 'active',
        expiresAt = apiInstant(j['expires_at']),
        image = j['image'] as String? ??
            j['image_url'] as String? ??
            ((j['images'] as List?)?.firstOrNull?.toString() ?? ''),
        helperCount = j['helper_count'] as int? ??
            j['active_helpers'] as int? ??
            j['participants'] as int? ??
            0,
        secondsLeft = j['seconds_left'] as int? ?? 0;

  final int id;
  final int? packageId;
  final int shopId;
  final String shopName;
  final String name;
  final String items;
  final int personCount;
  final double originalPrice;
  final double floorPrice;
  final int stockTotal;
  final int stockLeft;
  final int helperLimit;
  final int durationMinutes;
  final bool lockStock;
  final String status;
  final DateTime? expiresAt;
  final String image;
  final int helperCount;
  final int secondsLeft;

  bool get isSoldOut => stockLeft <= 0 || status == 'sold_out';

  Duration? get timeLeft {
    if (secondsLeft > 0) return Duration(seconds: secondsLeft);
    if (expiresAt != null) {
      final d = expiresAt!.difference(DateTime.now());
      if (!d.isNegative) return d;
    }
    return null;
  }
}

class BargainHelp {
  BargainHelp.fromJson(Map<String, dynamic> j)
      : helperUserId = j['helper_user_id'] as int? ?? 0,
        helperName = j['helper_name'] as String? ?? '好友',
        cutAmount = (j['cut_amount'] as num?)?.toDouble() ?? 0,
        isNewUser = j['is_new_user'] as bool? ?? false,
        avatar = j['avatar'] as String? ?? j['avatar_url'] as String? ?? '',
        createdAt = apiInstant(j['created_at']);

  final int helperUserId;
  final String helperName;
  final double cutAmount;
  final bool isNewUser;
  final String avatar;
  final DateTime? createdAt;

  String get initial {
    final name = helperName.trim();
    if (name.isEmpty || name == '好友') return '匿';
    return name.substring(0, 1);
  }
}

class BargainRefund {
  BargainRefund.fromJson(Map<String, dynamic> j)
      : amount = (j['amount'] as num?)?.toDouble() ?? 0,
        reason = j['reason'] as String? ?? '',
        status = j['status'] as String? ?? '',
        note = j['note'] as String? ?? '';

  final double amount;
  final String reason;
  final String status;
  final String note;

  String get statusText => switch (status) {
        'succeeded' => '退款已完成',
        'pending' => '退款處理中',
        'failed' => '退款未成功',
        _ => '退款狀態待確認',
      };

  String get reasonText {
    switch (reason) {
      case 'bargain_failed':
        return '未成團，全額退款';
      case 'expired':
        return '成團後未下單，全額退款';
      case 'price_cut':
        return '砍價差價退款';
      default:
        return '退款';
    }
  }
}

class BargainSession {
  BargainSession.fromJson(Map<String, dynamic> j)
      : id = j['session_id'] as int? ?? j['id'] as int? ?? 0,
        campaignId = j['campaign_id'] as int? ?? 0,
        campaign = j['campaign'] is Map<String, dynamic>
            ? BargainCampaign.fromJson(j['campaign'] as Map<String, dynamic>)
            : null,
        userId = j['user_id'] as int? ?? 0,
        currentPrice = (j['current_price'] as num?)?.toDouble() ?? 0,
        targetPrice = (j['target_price'] as num?)?.toDouble() ?? 0,
        floorPrice = (j['floor_price'] as num?)?.toDouble() ?? 0,
        originalPrice = (j['original_price'] as num?)?.toDouble() ?? 0,
        paidAmount = (j['paid_amount'] as num?)?.toDouble() ?? 0,
        status = j['status'] as String? ?? 'active',
        helperCount = j['helper_count'] as int? ?? 0,
        helperLimit = j['helper_limit'] as int? ?? 5,
        stockLocked = j['stock_locked'] as bool? ?? false,
        walletItemId = j['wallet_item_id'] as int?,
        expiresAt = apiInstant(j['expires_at']),
        secondsLeft = j['seconds_left'] as int? ?? 0,
        canPurchase = j['can_purchase'] as bool? ?? false,
        shareLink = j['share_link'] as String? ?? '',
        helps = ((j['helps'] as List?) ?? [])
            .map((e) => BargainHelp.fromJson(e as Map<String, dynamic>))
            .toList(),
        refunds = ((j['refunds'] as List?) ?? [])
            .map((e) => BargainRefund.fromJson(e as Map<String, dynamic>))
            .toList(),
        cutAmountTotal = (j['cut_amount_total'] as num?)?.toDouble() ??
            (j['total_cut'] as num?)?.toDouble(),
        remainingAmount = (j['remaining_amount'] as num?)?.toDouble() ??
            (j['remaining_to_floor'] as num?)?.toDouble(),
        alreadyHelped = j['already_helped'] as bool? ??
            j['helped_by_me'] as bool? ??
            false,
        isOwner = j['is_owner'] as bool? ?? j['is_mine'] as bool?,
        initiatorName = j['initiator_name'] as String? ??
            j['owner_name'] as String? ??
            '',
        initiatorAvatar = j['initiator_avatar'] as String? ?? '';

  final int id;
  final int campaignId;
  final BargainCampaign? campaign;
  final int userId;
  final double currentPrice;
  final double targetPrice;
  final double floorPrice;
  final double originalPrice;
  final double paidAmount;
  final String status;
  final int helperCount;
  final int helperLimit;
  final bool stockLocked;
  final int? walletItemId;
  final DateTime? expiresAt;
  final int secondsLeft;
  final bool canPurchase;
  final String shareLink;
  final List<BargainHelp> helps;
  final List<BargainRefund> refunds;
  final double? cutAmountTotal;
  final double? remainingAmount;
  final bool alreadyHelped;
  final bool? isOwner;
  final String initiatorName;
  final String initiatorAvatar;

  double get cutTotal => cutAmountTotal ??
      (originalPrice - currentPrice).clamp(0.0, 1 << 30).toDouble();

  double get remainingToFloor => remainingAmount ??
      (currentPrice - floorPrice).clamp(0.0, 1 << 30).toDouble();

  double get refundTotal =>
      refunds.fold(0.0, (sum, r) => sum + r.amount);

  String get statusText {
    switch (status) {
      case 'success':
        return '已成團';
      case 'failed':
        return '未成團';
      case 'expired':
        return '已過期';
      default:
        return '砍價進行中';
    }
  }

  double get cutProgress {
    final span = originalPrice - floorPrice;
    if (span <= 0) return 1;
    return ((originalPrice - currentPrice) / span).clamp(0.0, 1.0);
  }

  String get countdownText {
    final h = secondsLeft ~/ 3600;
    final m = (secondsLeft % 3600) ~/ 60;
    final s = secondsLeft % 60;
    return '剩餘 ${h.toString().padLeft(2, '0')}:'
        '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

/// Paid set-meal product (line C: 套餐 2A). Buying one generates a
/// package voucher (kind='package') into Q Wallet.
class Package {
  Package.fromJson(Map<String, dynamic> j, {DateTime? at})
      : id = j['package_id'] as int? ?? j['id'] as int? ?? 0,
        shopId = j['shop_id'] as int? ?? 0,
        decision = OfferDecision.fromJson(j, at: at),
        shopName = j['shop_name'] as String? ?? '',
        shopAddress = j['shop_address'] as String? ?? '',
        shopPhone = j['shop_phone'] as String? ?? '',
        shopArea = j['shop_area'] as String? ?? '',
        shopCategory = j['shop_category'] as String? ?? '',
        shopImage = j['shop_image'] as String? ?? '',
        shopBusinessHours = _parseBusinessHours(j['shop_business_hours']),
        shopAnnouncement = (j['shop_announcement'] as String? ?? '').trim(),
        shopGallery = (j['shop_gallery'] as List? ?? const [])
            .map((e) => '$e'.trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        name = j['name'] as String? ?? '',
        items = (j['items'] as List? ?? [])
            .map((e) => e is Map
                ? '${e['name'] ?? ''} x${e['qty'] ?? 1}'
                : '$e')
            .toList(),
        itemLines = (j['items'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        personCount = j['person_count'] as int? ?? 2,
        originalPrice = (j['original_price'] as num?)?.toDouble() ?? 0,
        packagePrice = (j['package_price'] as num?)?.toDouble() ?? 0,
        cashbackEligible = j['cashback_eligible'] == true,
        saveAmount = (j['save_amount'] as num?)?.toDouble() ?? 0,
        savePercent = (j['save_percent'] as num?)?.toDouble() ?? 0,
        validFrom = apiInstant(j['valid_from']),
        validTo = apiInstant(j['valid_to']),
        usageRules = j['usage_rules'] is Map
            ? Map<String, dynamic>.from(j['usage_rules'] as Map)
            : <String, dynamic>{},
        stockLeft = j['stock_left'] as int? ?? 0,
        soldCount = j['sold_count'] as int? ?? 0,
        refundPolicy = j['refund_policy'] as String? ?? 'anytime',
        refundPolicyText = j['refund_policy_text'] as String? ?? '',
        status = j['status'] as String? ?? '',
        image = j['image'] as String? ?? j['image_url'] as String? ??
            (j['images'] as List?)?.firstOrNull?.toString() ?? '',
        images = ((j['images'] as List?) ??
                (j['photos'] as List?) ??
                (j['image_urls'] as List?) ??
                [])
            .map((e) => '$e')
            .where((e) => e.isNotEmpty)
            .toList(),
        branches = ((j['branches'] as List?) ?? (j['stores'] as List?) ?? [])
            .whereType<Map<String, dynamic>>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        rating = j['rating'] is Map<String, dynamic>
            ? ShopRating.fromJson(j['rating'] as Map<String, dynamic>)
            : null,
        reviews = ((j['reviews'] as List?) ?? (j['latest_reviews'] as List?) ?? [])
            .whereType<Map<String, dynamic>>()
            .map((e) => Review.fromJson(e))
            .toList(),
        perUserLimit = (j['per_user_limit'] as int?) ??
            (j['limit_per_user'] as int?) ??
            (j['usage_rules'] is Map
                ? (j['usage_rules'] as Map)['per_user_limit'] as int?
                : null),
        limitRemaining = (j['limit_remaining'] as int?) ??
            (j['purchase_limit_remaining'] as int?) ??
            (j['remaining_limit'] as int?),
        stackable = (j['usage_rules'] is Map
                ? (j['usage_rules'] as Map)['stackable'] as bool?
                : null) ??
            j['stackable'] as bool? ??
            j['can_stack'] as bool?,
        timeSlots = ((j['available_hours'] as List?) ??
                (j['time_slots'] as List?) ??
                (j['usage_rules'] is Map
                    ? (j['usage_rules'] as Map)['time_slots'] as List?
                    : null) ??
                [])
            .map((e) => '$e')
            .toList();

  final int id;
  final int shopId;
  final OfferDecision decision;
  double get payablePerPerson => decision.perPerson ?? packagePrice / (personCount > 0 ? personCount : 1);
  final String shopName;
  final String shopAddress;
  final String shopPhone;
  final String shopArea;
  final String shopCategory;
  final String shopImage;
  final Map<String, String> shopBusinessHours;
  final String shopAnnouncement;
  final List<String> shopGallery;
  final String name;
  final List<String> items;
  final List<Map<String, dynamic>> itemLines;
  final int personCount;
  final double originalPrice;
  final double packagePrice;
  final bool cashbackEligible;
  final double saveAmount;
  final double savePercent;
  final DateTime? validFrom;
  final DateTime? validTo;
  final Map<String, dynamic> usageRules;
  final int stockLeft;
  final int soldCount;
  final String refundPolicy;
  final String refundPolicyText;
  final String status;
  final String image;
  final List<String> images;
  final List<Map<String, dynamic>> branches;
  final ShopRating? rating;
  final List<Review> reviews;
  final int? perUserLimit;
  final int? limitRemaining;
  final bool? stackable;
  final List<String> timeSlots;

  String get bookingNotice => '${usageRules['booking_notice'] ?? ''}'.trim();
  String get diningDuration => '${usageRules['dining_duration'] ?? ''}'.trim();
  String get perTableLimit => '${usageRules['per_table_limit'] ?? ''}'.trim();

  List<String> get carouselImages {
    final all = [...images];
    if (image.isNotEmpty && !all.contains(image)) all.insert(0, image);
    return all.take(6).toList();
  }

  bool get isOffShelf =>
      status == 'off_shelf' ||
      status == 'inactive' ||
      status == 'delisted' ||
      status == 'removed';

  bool get isNonRefundable =>
      refundPolicy == 'non_refundable' ||
      refundPolicy == 'no_refund' ||
      refundPolicy == 'none';

  String get refundRuleText {
    if (isNonRefundable) return '該套餐售出後不可退';
    if (refundPolicyText.trim().isNotEmpty) return refundPolicyText.trim();
    return '未使用隨時可退，過期自動退款';
  }

  int get maxQuantity {
    var max = stockLeft;
    final limit = limitRemaining ?? perUserLimit;
    if (limit != null && limit > 0 && limit < max) max = limit;
    return max;
  }

  bool get needBooking => usageRules['need_booking'] == true;
  List<String> get includes =>
      (usageRules['includes'] as List? ?? []).map((e) => '$e').toList();
  List<String> get excludes =>
      (usageRules['excludes'] as List? ?? []).map((e) => '$e').toList();
  int get daysLeft =>
      validTo == null ? 0 : validTo!.difference(DateTime.now()).inDays;
}

/// A paid package order (line C).
class PackageOrder {
  PackageOrder.fromJson(Map<String, dynamic> j)
      : id = j['order_id'] as int? ?? j['id'] as int? ?? 0,
        packageId = j['package_id'] as int?,
        packageName = j['package_name'] as String? ?? '',
        shopName = j['shop_name'] as String? ?? '',
        amount = (j['amount'] as num?)?.toDouble() ?? 0,
        paidAmount = (j['paid_amount'] as num?)?.toDouble() ?? 0,
        paymentMethod = j['payment_method'] as String? ?? '',
        paymentStatus = j['payment_status'] as String? ?? '',
        refundStatus = j['refund_status'] as String? ?? 'none',
        settlementStatus = j['settlement_status'] as String? ?? '',
        walletItemId = j['wallet_item_id'] as int?,
        walletNeedsReview = j['order_wallet_quantity_status'] == 'needs_review' ||
            j['wallet_quantity_status'] == 'needs_review',
        createdAt = apiInstant(j['created_at']),
        paymentCount = (j['payments'] as List? ?? []).length,
        paidAt = apiInstant(j['paid_at']) ??
            apiInstant(j['payment_time']),
        payments = (j['payments'] as List?)
                ?.map((e) => Map<String, dynamic>.from(e as Map))
                .toList() ??
            [],
        userId = j['user_id'] as int?,
        commissionAmount =
            (j['commission_amount'] as num?)?.toDouble() ?? 0,
        netAmount = (j['net_amount'] as num?)?.toDouble() ?? 0,
        orderNo = j['order_no'] as String? ??
            j['order_number'] as String? ??
            j['order_code'] as String? ??
            '',
        adminRefundable = j['admin_refundable'] == true,
        demoPayment = j['demo_payment'] as bool? ?? false,
        quantity = j['quantity'] as int? ?? 1,
        refundAmount = (j['refund_amount'] as num?)?.toDouble() ?? 0,
        refundable = j['refundable'] as bool? ?? j['can_refund'] as bool?,
        voucherRedeemed =
            j['voucher_redeemed'] as bool? ?? j['redeemed'] as bool? ?? false,
        voucherStatus = j['voucher_status'] as String? ?? '',
        walletStatus = j['wallet_status'] as int?,
        latestRefundReason = j['latest_refund_reason'] as String? ?? '',
        giftStatus = j['gift_status'] as String? ?? 'none',
        giftedCount = (j['gifted_count'] as num?)?.toInt() ?? 0,
        giftableWalletItemId = j['giftable_wallet_item_id'] as int?;

  final int id;
  final int? packageId;
  final String packageName;
  final String shopName;
  final double amount;
  final double paidAmount;
  final String paymentMethod;
  final String paymentStatus;
  final String refundStatus;
  final String settlementStatus;
  final int? walletItemId;
  final bool walletNeedsReview;
  final DateTime? createdAt;
  final int paymentCount;
  final DateTime? paidAt;
  final List<Map<String, dynamic>> payments;
  final int? userId;
  final double commissionAmount;
  final double netAmount;
  final String orderNo;
  final bool adminRefundable;
  final bool demoPayment;
  final int quantity;
  final double refundAmount;
  final bool? refundable;
  final bool voucherRedeemed;
  final String voucherStatus;
  final int? walletStatus;
  final String latestRefundReason;
  final String giftStatus;
  final int giftedCount;
  final int? giftableWalletItemId;

  String get orderNoText => orderNo.isNotEmpty ? orderNo : '#$id';

  bool get hasRefundActivity => const {'requested', 'refunded', 'rejected'}
      .contains(refundStatus);

  String get refundStatusText => switch (refundStatus) {
        'refunded' => '已退款',
        'requested' => '退款處理中',
        'rejected' => '退款未成功',
        _ => '未退款',
      };

  String get refundStatusEnglishText => switch (refundStatus) {
        'refunded' => 'Refunded',
        'requested' => 'Refund processing',
        'rejected' => 'Refund unsuccessful',
        _ => 'Not refunded',
      };

  String get voucherStatusText {
    if (giftStatus == 'sent') {
      return voucherRedeemed ? '已轉贈（好友已核銷）' : '已轉贈好友';
    }
    if (giftStatus == 'partial') return '已轉贈 $giftedCount 份';
    if (giftStatus == 'pending') return '轉贈待好友領取';
    return switch (walletStatus) {
      1 => '未使用',
      2 => '已使用',
      3 => '已失效',
      _ => '',
    };
  }

  String get voucherStatusEnglishText {
    if (giftStatus == 'sent') {
      return voucherRedeemed ? 'Gifted (redeemed)' : 'Gifted to a friend';
    }
    if (giftStatus == 'partial') return 'Gifted ($giftedCount)';
    if (giftStatus == 'pending') return 'Gift pending';
    return switch (walletStatus) {
      1 => 'Unused',
      2 => 'Used',
      3 => 'Expired',
      _ => '',
    };
  }

  String get paymentStatusText => switch (paymentStatus) {
        'paid' => demoPayment ? '已確認' : '已支付',
        'failed' => '支付失敗',
        'timeout' => '支付逾時',
        'cancelled' => '已取消',
        _ => demoPayment ? '待確認' : '待支付',
      };

  String get paymentStatusEnglishText => switch (paymentStatus) {
        'paid' => demoPayment ? 'Confirmed' : 'Paid',
        'failed' => 'Payment failed',
        'timeout' => 'Payment expired',
        'cancelled' => 'Cancelled',
        _ => demoPayment ? 'Awaiting confirmation' : 'Awaiting payment',
      };

  String get paymentMethodText => paymentMethod == 'card' ? '信用卡' : 'FPS 轉數快';

  bool get canPay => paymentStatus == 'pending';
  bool get canRetry =>
      paymentStatus == 'failed' || paymentStatus == 'timeout';
  bool get canCancel => paymentStatus == 'pending';

  bool get isFullyGifted => giftStatus == 'sent';

  bool get canManageGift =>
      (giftableWalletItemId ?? 0) > 0 &&
      paymentStatus == 'paid' &&
      refundStatus == 'none';

  bool get canRefund {
    return refundable == true &&
        !voucherRedeemed &&
        walletStatus != 3 &&
        giftStatus != 'sent' &&
        giftStatus != 'partial';
  }
}

/// 日期精确到日：2026-11-16。
String formatDateYmd(DateTime? d) {
  if (d == null) return '';
  final l = d.toLocal();
  return '${l.year}-${l.month.toString().padLeft(2, '0')}-'
      '${l.day.toString().padLeft(2, '0')}';
}

/// 日期时间：2026-11-16 16:36。
String formatDateTime(DateTime? d) {
  if (d == null) return '';
  final l = d.toLocal();
  return '${formatDateYmd(l)} '
      '${l.hour.toString().padLeft(2, '0')}:'
      '${l.minute.toString().padLeft(2, '0')}';
}

const kHotMtrStations = <String>[
  '銅鑼灣',
  '中環',
  '灣仔',
  '尖沙咀',
  '旺角',
  '觀塘',
  '沙田',
  '西環',
  '荃灣',
  '元朗',
  '將軍澳',
  '深水埗',
  '屯門',
  '大圍',
];

// For older API responses without offer_decision. Hong Kong 1823 general
// holidays, in addition to Sundays: https://www.1823.gov.hk/common/ical/en.json
const _hkHolidays = <int, Set<int>>{
    2025: {101, 129, 130, 131, 404, 418, 419, 421, 501, 505, 531, 701, 1001, 1007, 1029, 1225, 1226},
    2026: {101, 217, 218, 219, 403, 404, 406, 407, 501, 525, 619, 701, 926, 1001, 1019, 1225, 1226},
    2027: {101, 206, 208, 209, 326, 327, 329, 405, 501, 513, 609, 701, 916, 1001, 1008, 1225, 1227},
    2028: {101, 126, 127, 128, 404, 414, 415, 417, 501, 502, 529, 701, 1002, 1004, 1026, 1225, 1226},
};

({bool today, bool now}) _diningWindow(DateTime now, Map rules, Iterable<String> slots,
    DateTime? validFrom, DateTime? validTo, bool available) {
  final hk = now.toUtc().add(const Duration(hours: 8));
  final midnight = DateTime.utc(hk.year, hk.month, hk.day).subtract(const Duration(hours: 8));
  final tomorrow = midnight.add(const Duration(days: 1));
  final start = validFrom != null && validFrom.isAfter(now) ? validFrom : now;
  final end = validTo != null && validTo.isBefore(tomorrow) ? validTo : tomorrow;
  if (!available || !start.isBefore(end)) return (today: false, now: false);
  final rawExcludes = rules['excludes'];
  final nonFeeExcludes = (rawExcludes is List
          ? rawExcludes.whereType<String>()
          : rawExcludes is String
              ? [rawExcludes]
              : const <String>[])
      .where((e) => !RegExp(
              r'加一|服務費|小費|附加費|service (?:fee|charge)',
              caseSensitive: false)
          .hasMatch(e))
      .join(' ');
  bool allowed(int weekday, String slot) {
    if (rules['holiday'] == false ||
        RegExp(r'(?:公眾)?假期(?:除外|不適用)').hasMatch(slot) ||
        RegExp(r'(?:公眾)?假期(?:除外|不適用)').hasMatch(nonFeeExcludes)) {
      final dates = _hkHolidays[hk.year];
      if (hk.weekday == DateTime.sunday || (dates != null && dates.contains(hk.month * 100 + hk.day))) {
        return false;
      }
    }
    if (rules['weekday_only'] == true && weekday > 5) return false;
    if (slot.contains('週末') || slot.contains('周末')) return weekday >= 6;
    return _matchesWeekdayExpr(slot, weekday) ?? true;
  }
  if (slots.isEmpty) {
    final today = allowed(hk.weekday, '');
    return (today: today, now: today && !start.isAfter(now));
  }
  final range = RegExp(r'([01]?\d|2[0-3]):([0-5]\d)\s*[-–—~至]\s*([01]?\d|2[0-3]):([0-5]\d)');
  var today = false;
  for (final origin in [midnight.subtract(const Duration(days: 1)), midnight]) {
    for (final slot in slots) {
      if (!allowed(origin.add(const Duration(hours: 8)).weekday, slot)) continue;
      for (final match in range.allMatches(slot)) {
        DateTime clock(int n) => origin.add(Duration(hours: int.parse(match[n]!), minutes: int.parse(match[n+1]!)));
        final left = clock(1);
        var right = clock(3);
        if (!right.isAfter(left)) right = right.add(const Duration(days: 1));
        if (start.isBefore(right) && left.isBefore(end)) {
          today = true;
          if (!start.isAfter(now) && !now.isBefore(left)) return (today: true, now: true);
        }
      }
    }
  }
  return (today: today, now: false);
}

bool? _matchesWeekdayExpr(String text, int weekday) {
  final match = RegExp(r'(?:星期|週|周)([一二三四五六日天])((?:\s*[至到–—~、及和與,-]?\s*(?:星期|週|周)?[一二三四五六日天])*)').firstMatch(text);
  if (match == null) return null;
  int index(String day) => '一二三四五六日'.indexOf(day.replaceAll('天', '日')) + 1;
  var previous = index(match[1]!);
  if (weekday == previous) return true;
  for (final part in RegExp(r'([至到–—~、及和與,-]?)\s*(?:星期|週|周)?([一二三四五六日天])').allMatches(match[2]!)) {
    final current = index(part[2]!);
    if (weekday == current ||
        (const {'至', '到', '–', '—', '~', '-'}.contains(part[1]) &&
            (weekday - previous) % 7 <= (current - previous) % 7)) {
      return true;
    }
    previous = current;
  }
  return false;
}

bool _isHkPublicHoliday(DateTime hk) {
  final dates = _hkHolidays[hk.year];
  return hk.weekday == DateTime.sunday ||
      (dates != null && dates.contains(hk.month * 100 + hk.day));
}

({bool hasDayCond, bool matched}) _feeClauseMatchesHkDay(String clause, DateTime hk) {
  if (!RegExp(r'假期|(?:星期|週|周)[一二三四五六日天]|週末|周末|平日').hasMatch(clause)) {
    return (hasDayCond: false, matched: true);
  }
  var matched = false;
  if (_matchesWeekdayExpr(clause, hk.weekday) == true) matched = true;
  if ((clause.contains('週末') || clause.contains('周末')) && hk.weekday >= 6) {
    matched = true;
  }
  if (clause.contains('假期') && _isHkPublicHoliday(hk)) matched = true;
  if (clause.contains('平日') && hk.weekday <= 5 && !_isHkPublicHoliday(hk)) {
    matched = true;
  }
  return (hasDayCond: true, matched: matched);
}

bool isCouponAvailableNowHk(Coupon coupon, [DateTime? nowUtc]) {
  if (nowUtc == null && coupon.decision.availableNow != null) return coupon.decision.availableNow!;
  return _diningWindow((nowUtc ?? DateTime.now()).toUtc(), coupon.usageRules, coupon.timeSlots,
      coupon.validFrom, coupon.validTo, coupon.remaining > 0).now;
}

/// True if the coupon mentions the given HK MTR district/station in its shop,
/// area, title, or branch metadata.
bool matchesMtrStation(Coupon coupon, String station) {
  final target = station.trim();
  if (target.isEmpty) return true;
  if (coupon.shopName.contains(target) ||
      coupon.areaName.contains(target) ||
      coupon.name.contains(target)) {
    return true;
  }
  for (final b in coupon.branches) {
    if (b.name.contains(target) || b.address.contains(target)) return true;
  }
  return false;
}
