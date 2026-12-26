import 'dart:convert';

class Promotion {
  /// Only explicitly authorized first-party or licensed affiliate image hosts
  /// are rendered. Unlicensed third-party retailer catalog/ad photos are
  /// omitted so the UI shows PromoMAPS's native category visuals instead.
  static const Set<String> _authorizedImageHosts = <String>{
    'promomaps.web.app',
  };

  static String? _sanitizeAuthorizedImageUrl(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'https') return null;
    return _authorizedImageHosts.contains(uri.host.toLowerCase())
        ? uri.toString()
        : null;
  }
  const Promotion({
    required this.id,
    required this.title,
    required this.createdAt,
    this.description,
    this.product,
    this.discount,
    this.validFrom,
    this.validTo,
    this.terms,
    this.latitude,
    this.longitude,
    this.sourceUrl,
    this.brand,
    this.category,
    this.imageUrl,
    this.promoPrice,
    this.regularPrice,
    this.currency,
    this.discountPercent,
    this.sourceType,
    this.lastVerifiedAt,
    this.chainId,
    this.chainName,
    this.storeId,
    this.storeName,
    this.storeAddress,
    this.openingHours,
    this.channel,
    this.scope,
    this.checkStoreAvailability = false,
    this.distanceMeters,
    this.score,
    this.affiliateUrl,
    this.affiliateNetwork,
    this.isFeatured = false,
    this.isHidden = false,
  });

  final String id;
  final String title;
  final String? description;
  final String? product;
  final String? discount;
  final DateTime createdAt;
  final DateTime? validFrom;
  final DateTime? validTo;
  final String? terms;
  final double? latitude;
  final double? longitude;
  final String? sourceUrl;
  final String? brand;
  final String? category;
  final String? imageUrl;
  final double? promoPrice;
  final double? regularPrice;
  final String? currency;
  final double? discountPercent;
  final String? sourceType;
  final DateTime? lastVerifiedAt;
  final String? chainId;
  final String? chainName;
  final String? storeId;
  final String? storeName;
  final String? storeAddress;
  final Map<String, dynamic>? openingHours;
  final String? channel;
  final String? scope;
  final bool checkStoreAvailability;
  final double? distanceMeters;
  final double? score;
  final String? affiliateUrl;
  final String? affiliateNetwork;
  final bool isFeatured;
  final bool isHidden;

  String? get effectiveOfferUrl =>
      (affiliateUrl != null && affiliateUrl!.trim().isNotEmpty)
          ? affiliateUrl!.trim()
          : sourceUrl;

  bool get hasAffiliateLink =>
      affiliateUrl != null && affiliateUrl!.trim().isNotEmpty;

  factory Promotion.fromJson(Map<String, dynamic> json) {
    final lastVerified = _parseDate(json['last_verified_at']);
    final createdRaw = json['created_at'] as String?;
    return Promotion(
      id: json['id'] as String,
      title: json['title'] as String,
      description: json['description'] as String?,
      product: (json['product'] ?? json['product_name']) as String?,
      discount: json['discount'] as String?,
      createdAt: createdRaw != null
          ? DateTime.parse(createdRaw)
          : (lastVerified ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)),
      validFrom: json['valid_from'] == null
          ? null
          : DateTime.parse(json['valid_from'] as String),
      validTo: json['valid_to'] == null
          ? null
          : DateTime.parse(json['valid_to'] as String),
      terms: json['terms'] as String?,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      sourceUrl: json['source_url'] as String?,
      brand: json['brand'] as String?,
      category: json['category'] as String?,
      imageUrl: _sanitizeAuthorizedImageUrl(json['image_url'] as String?),
      promoPrice: (json['promo_price'] as num?)?.toDouble(),
      regularPrice: (json['regular_price'] as num?)?.toDouble(),
      currency: json['currency'] as String?,
      discountPercent: (json['discount_pct'] as num?)?.toDouble(),
      sourceType: json['source_type'] as String?,
      lastVerifiedAt: lastVerified,
      chainId: json['chain_id'] as String?,
      chainName: json['chain_name'] as String?,
      storeId: json['store_id'] as String?,
      storeName: json['store_name'] as String?,
      storeAddress: json['store_address'] as String?,
      openingHours: (json['opening_hours'] as Map?)?.cast<String, dynamic>(),
      channel: json['channel'] as String?,
      scope: json['scope'] as String?,
      checkStoreAvailability:
          (json['check_store_availability'] as bool?) ??
              (json['scope'] == 'chain_wide'),
      distanceMeters: (json['distance_m'] as num?)?.toDouble(),
      score: (json['score'] as num?)?.toDouble(),
      affiliateUrl: json['affiliate_url'] as String?,
      affiliateNetwork: json['affiliate_network'] as String?,
      isFeatured: (json['is_featured'] as bool?) ?? false,
      isHidden: (json['is_hidden'] as bool?) ?? false,
    );
  }

  Map<String, Object?> toCacheRow() => {
        'id': id,
        'title': title,
        'description': description,
        'product': product,
        'discount': discount,
        'created_at': createdAt.toIso8601String(),
        'valid_from': validFrom?.toIso8601String(),
        'valid_to': validTo?.toIso8601String(),
        'terms': terms,
        'latitude': latitude,
        'longitude': longitude,
        'source_url': sourceUrl,
        'details_json': jsonEncode({
          'brand': brand,
          'category': category,
          'image_url': imageUrl,
          'promo_price': promoPrice,
          'regular_price': regularPrice,
          'currency': currency,
          'discount_pct': discountPercent,
          'source_type': sourceType,
          'last_verified_at': lastVerifiedAt?.toIso8601String(),
          'chain_id': chainId,
          'chain_name': chainName,
          'store_id': storeId,
          'store_name': storeName,
          'store_address': storeAddress,
          'opening_hours': openingHours,
          'channel': channel,
          'scope': scope,
          'check_store_availability': checkStoreAvailability,
          'distance_m': distanceMeters,
          'score': score,
          'affiliate_url': affiliateUrl,
          'affiliate_network': affiliateNetwork,
          'is_featured': isFeatured,
          'is_hidden': isHidden,
        }),
      };

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'product': product,
        'discount': discount,
        'created_at': createdAt.toIso8601String(),
        'valid_from': validFrom?.toIso8601String(),
        'valid_to': validTo?.toIso8601String(),
        'terms': terms,
        'latitude': latitude,
        'longitude': longitude,
        'source_url': sourceUrl,
        'brand': brand,
        'category': category,
        'image_url': imageUrl,
        'promo_price': promoPrice,
        'regular_price': regularPrice,
        'currency': currency,
        'discount_pct': discountPercent,
        'source_type': sourceType,
        'last_verified_at': lastVerifiedAt?.toIso8601String(),
        'chain_id': chainId,
        'chain_name': chainName,
        'store_id': storeId,
        'store_name': storeName,
        'store_address': storeAddress,
        'opening_hours': openingHours,
        'channel': channel,
        'scope': scope,
        'check_store_availability': checkStoreAvailability,
        'distance_m': distanceMeters,
        'score': score,
        'affiliate_url': affiliateUrl,
        'affiliate_network': affiliateNetwork,
        'is_featured': isFeatured,
        'is_hidden': isHidden,
      };

  factory Promotion.fromCache(Map<String, Object?> row) {
    final details = row['details_json'] == null
        ? <String, dynamic>{}
        : jsonDecode(row['details_json']! as String) as Map<String, dynamic>;
    final scope = details['scope'] as String?;
    return Promotion(
      id: row['id']! as String,
      title: row['title']! as String,
      description: row['description'] as String?,
      product: row['product'] as String?,
      discount: row['discount'] as String?,
      createdAt: DateTime.parse(row['created_at']! as String),
      validFrom: row['valid_from'] == null
          ? null
          : DateTime.parse(row['valid_from']! as String),
      validTo: row['valid_to'] == null
          ? null
          : DateTime.parse(row['valid_to']! as String),
      terms: row['terms'] as String?,
      latitude: (row['latitude'] as num?)?.toDouble(),
      longitude: (row['longitude'] as num?)?.toDouble(),
      sourceUrl: row['source_url'] as String?,
      brand: details['brand'] as String?,
      category: details['category'] as String?,
      imageUrl: details['image_url'] as String?,
      promoPrice: (details['promo_price'] as num?)?.toDouble(),
      regularPrice: (details['regular_price'] as num?)?.toDouble(),
      currency: details['currency'] as String?,
      discountPercent: (details['discount_pct'] as num?)?.toDouble(),
      sourceType: details['source_type'] as String?,
      lastVerifiedAt: _parseDate(details['last_verified_at']),
      chainId: details['chain_id'] as String?,
      chainName: details['chain_name'] as String?,
      storeId: details['store_id'] as String?,
      storeName: details['store_name'] as String?,
      storeAddress: details['store_address'] as String?,
      openingHours: (details['opening_hours'] as Map?)?.cast<String, dynamic>(),
      channel: details['channel'] as String?,
      scope: scope,
      checkStoreAvailability:
          (details['check_store_availability'] as bool?) ??
              (scope == 'chain_wide'),
      distanceMeters: (details['distance_m'] as num?)?.toDouble(),
      score: (details['score'] as num?)?.toDouble(),
      affiliateUrl: details['affiliate_url'] as String?,
      affiliateNetwork: details['affiliate_network'] as String?,
      isFeatured: (details['is_featured'] as bool?) ?? false,
      isHidden: (details['is_hidden'] as bool?) ?? false,
    );
  }
}

DateTime? _parseDate(Object? value) =>
    value == null ? null : DateTime.parse(value as String);
