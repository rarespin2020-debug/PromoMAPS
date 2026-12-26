import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/config.dart';
import '../item_store_finder.dart';
import '../live_catalog_sync.dart';
import '../local/app_database.dart';
import '../models/promotion.dart';
import '../town_promotions_catalog.dart';
import '../../features/promotions/promotion_category.dart';

class PromotionSearchResult {
  const PromotionSearchResult({
    required this.promotions,
    required this.coverage,
    required this.radiusUsedMeters,
    required this.widened,
    required this.totalInRange,
    this.nextCursor,
    this.fromCache = false,
  });

  final List<Promotion> promotions;
  final bool coverage;
  final int radiusUsedMeters;
  final bool widened;
  final int totalInRange;
  final String? nextCursor;
  final bool fromCache;
}

class BestPriceResult {
  const BestPriceResult({
    required this.id,
    required this.chainName,
    required this.storeName,
    required this.promoPrice,
    required this.currency,
    required this.distanceMeters,
    this.validTo,
    this.sourceUrl,
  });

  final String id;
  final String chainName;
  final String storeName;
  final double promoPrice;
  final String currency;
  final double distanceMeters;
  final DateTime? validTo;
  final String? sourceUrl;

  factory BestPriceResult.fromJson(Map<String, dynamic> json) =>
      BestPriceResult(
        id: json['id'] as String,
        chainName: (json['chain_name'] as String?) ?? 'Retailer',
        storeName: (json['store_name'] as String?) ?? 'Store',
        promoPrice: (json['promo_price'] as num).toDouble(),
        currency: (json['currency'] as String?) ?? 'RON',
        distanceMeters: (json['distance_m'] as num?)?.toDouble() ?? 0,
        validTo: json['valid_to'] == null
            ? null
            : DateTime.tryParse(json['valid_to'] as String),
        sourceUrl: json['source_url'] as String?,
      );
}

class PromotionCluster {
  const PromotionCluster({
    required this.clusterKey,
    required this.latitude,
    required this.longitude,
    required this.promotionCount,
    required this.storeCount,
    this.sampleStoreId,
    this.sampleStoreName,
    this.category,
  });

  final String clusterKey;
  final double latitude;
  final double longitude;
  final int promotionCount;
  final int storeCount;
  final String? sampleStoreId;
  final String? sampleStoreName;
  final String? category;

  factory PromotionCluster.fromJson(Map<String, dynamic> json) =>
      PromotionCluster(
        clusterKey: json['cluster_key'] as String,
        latitude: (json['latitude'] as num).toDouble(),
        longitude: (json['longitude'] as num).toDouble(),
        promotionCount: (json['promotion_count'] as num).toInt(),
        storeCount: (json['store_count'] as num).toInt(),
        sampleStoreId: json['sample_store_id'] as String?,
        sampleStoreName: json['sample_store_name'] as String?,
        category: json['category'] as String?,
      );
}

class _CachedCellEntry {
  _CachedCellEntry(this.result, this.storedAt, {this.etag});
  final PromotionSearchResult result;
  final DateTime storedAt;
  final String? etag;
}

class PromotionRepository {
  PromotionRepository(
    this._client,
    this._database, {
    Duration cellCacheTtl = const Duration(minutes: 10),
    DateTime Function()? now,
    http.Client? httpClient,
    Uri? edgeSearchUri,
    LiveCatalogSyncService? liveCatalogSync,
    bool? hasRemoteBackend,
    Set<String> disabledChainIds = const <String>{},
  })  : _cellCacheTtl = cellCacheTtl,
        _now = now ?? DateTime.now,
        _httpClient = httpClient ?? _sharedHttpClient,
        _hasRemoteBackend = hasRemoteBackend ?? AppConfig.hasRemoteBackend,
        _edgeSearchUri = edgeSearchUri ??
            ((hasRemoteBackend ?? AppConfig.hasRemoteBackend)
                ? Uri.tryParse('${AppConfig.supabaseUrl}/functions/v1/promotions-near')
                : null),
        _liveCatalogSync = liveCatalogSync,
        _disabledChainIds = disabledChainIds
            .map((e) => e.trim().toLowerCase())
            .where((e) => e.isNotEmpty)
            .toSet();

  static final http.Client _sharedHttpClient = http.Client();
  static const int _maxCellCacheEntries = 400;
  static const int _maxFilterCacheSignatures = 120;
  static const String _deviceIdPrefKey = 'anon_device_id';

  final SupabaseClient _client;
  final AppDatabase _database;
  final Duration _cellCacheTtl;
  final DateTime Function() _now;
  final http.Client _httpClient;
  final bool _hasRemoteBackend;
  final Uri? _edgeSearchUri;
  final LiveCatalogSyncService? _liveCatalogSync;
  final Set<String> _disabledChainIds;

  bool _isChainDisabled(Promotion promotion) {
    if (_disabledChainIds.isEmpty) return false;
    final id = promotion.chainId?.trim().toLowerCase();
    final name = promotion.chainName?.trim().toLowerCase();
    return (id != null && _disabledChainIds.contains(id)) ||
        (name != null && _disabledChainIds.contains(name));
  }
  final LinkedHashMap<String, _CachedCellEntry> _cellCache = LinkedHashMap();
  final LinkedHashMap<String, Map<String, _CachedCellEntry>> _viewportCellCache =
      LinkedHashMap();
  final Map<String, Future<PromotionSearchResult>> _inflightSearches = {};
  String? _cachedDeviceId;

  Future<String> _deviceRateLimitId() async {
    final existing = _cachedDeviceId;
    if (existing != null && existing.isNotEmpty) return existing;
    final stored = await _database.readPreference(_deviceIdPrefKey);
    if (stored != null && stored.length >= 8) {
      _cachedDeviceId = stored;
      return stored;
    }
    final generated = const Uuid().v4();
    await _database.writePreference(_deviceIdPrefKey, generated);
    _cachedDeviceId = generated;
    return generated;
  }

  void _storeBoundedCell(
    String cacheKey,
    _CachedCellEntry entry,
    String filterSig,
    String centerCell,
    Set<String> viewportCells,
  ) {
    _cellCache.remove(cacheKey);
    _cellCache[cacheKey] = entry;
    while (_cellCache.length > _maxCellCacheEntries) {
      _cellCache.remove(_cellCache.keys.first);
    }
    final existingMap = _viewportCellCache.remove(filterSig) ?? {};
    existingMap[centerCell] = entry;
    for (final cell in viewportCells) {
      existingMap[cell] = entry;
    }
    _viewportCellCache[filterSig] = existingMap;
    while (_viewportCellCache.length > _maxFilterCacheSignatures) {
      _viewportCellCache.remove(_viewportCellCache.keys.first);
    }
  }

  static const List<int> radiusLadderMeters = [
    1000,
    3000,
    10000,
    25000,
    50000,
  ];

  /// Snaps a coordinate to a ~500 m privacy grid so exact device GPS is never sent.
  static ({double latitude, double longitude}) snapToPrivacyGrid(
    double latitude,
    double longitude,
  ) {
    const latStep = 0.0045;
    final cosLat = math.max(0.1, math.cos(latitude * math.pi / 180.0));
    final lngStep = math.max(0.001, latStep / cosLat);
    final snappedLat = (latitude / latStep).roundToDouble() * latStep;
    final snappedLng = (longitude / lngStep).roundToDouble() * lngStep;
    return (
      latitude: double.parse(snappedLat.toStringAsFixed(5)),
      longitude: double.parse(snappedLng.toStringAsFixed(5)),
    );
  }

  /// Geohash precision-6 cell key for viewport/area caching.
  static String geohashCell(double latitude, double longitude, {int precision = 6}) {
    const base32 = '0123456789bcdefghjkmnpqrstuvwxyz';
    var minLat = -90.0, maxLat = 90.0;
    var minLng = -180.0, maxLng = 180.0;
    var isEven = true;
    var bit = 0;
    var ch = 0;
    final buffer = StringBuffer();

    while (buffer.length < precision) {
      if (isEven) {
        final mid = (minLng + maxLng) / 2;
        if (longitude >= mid) {
          ch |= 1 << (4 - bit);
          minLng = mid;
        } else {
          maxLng = mid;
        }
      } else {
        final mid = (minLat + maxLat) / 2;
        if (latitude >= mid) {
          ch |= 1 << (4 - bit);
          minLat = mid;
        } else {
          maxLat = mid;
        }
      }
      isEven = !isEven;
      if (bit < 4) {
        bit++;
      } else {
        buffer.write(base32[ch]);
        bit = 0;
        ch = 0;
      }
    }
    return buffer.toString();
  }

  /// Returns the set of geohash cells covering a viewport bounding box.
  static Set<String> geohashCellsForViewport({
    required double minLatitude,
    required double minLongitude,
    required double maxLatitude,
    required double maxLongitude,
    int precision = 5,
  }) {
    final step = precision >= 6 ? 0.01 : 0.04;
    final latSpan = (maxLatitude - minLatitude).abs();
    final lngSpan = (maxLongitude - minLongitude).abs();
    final latSteps = math.min(6, math.max(1, (latSpan / step).ceil()));
    final lngSteps = math.min(6, math.max(1, (lngSpan / step).ceil()));
    final cells = <String>{};
    for (var i = 0; i <= latSteps; i++) {
      final lat =
          (minLatitude + (latSpan * i / latSteps)).clamp(-89.999, 89.999);
      for (var j = 0; j <= lngSteps; j++) {
        final lng =
            (minLongitude + (lngSpan * j / lngSteps)).clamp(-179.999, 179.999);
        cells.add(geohashCell(lat, lng, precision: precision));
      }
    }
    return cells;
  }

  static String _filterSignature({
    required int radiusMeters,
    required Map<String, Object?> filters,
    String? cursor,
    bool widenWhenEmpty = true,
  }) {
    final normalizedFilters = <String, Object?>{
      'q': (filters['query'] as String? ?? '').trim().toLowerCase(),
      'cat': ((filters['categories'] as List<Object?>? ?? const [])
              .whereType<String>()
              .toList()
            ..sort()),
      'chain': filters['chain_id'] ?? '',
      'end48': filters['ending_within_48h'] == true,
      'disc': (filters['min_discount_pct'] as num?)?.toDouble() ?? 0.0,
      'r': radiusMeters,
      'cur': cursor ?? '',
      'widen': widenWhenEmpty,
    };
    return jsonEncode(normalizedFilters);
  }

  static String cellCacheKey({
    required double latitude,
    required double longitude,
    required int radiusMeters,
    required Map<String, Object?> filters,
    String? cursor,
    bool widenWhenEmpty = true,
    bool? hasCatalogData,
  }) {
    final cell = geohashCell(
      latitude,
      longitude,
      precision: radiusMeters <= 5000 ? 7 : 5,
    );
    final signature = _filterSignature(
      radiusMeters: radiusMeters,
      filters: filters,
      cursor: cursor,
      widenWhenEmpty: widenWhenEmpty,
    );
    return '$cell:$signature';
  }

  Future<PromotionSearchResult> searchNear({
    required double centerLatitude,
    required double centerLongitude,
    required int radiusMeters,
    required Map<String, Object?> filters,
    double? minLongitude,
    double? minLatitude,
    double? maxLongitude,
    double? maxLatitude,
    String? cursor,
    bool widenWhenEmpty = true,
    ValueChanged<PromotionSearchResult>? onStalePreview,
  }) async {
    final snapped = snapToPrivacyGrid(centerLatitude, centerLongitude);
    final cachePrecision = radiusMeters <= 5000 ? 7 : 5;
    final centerCell = geohashCell(
      centerLatitude,
      centerLongitude,
      precision: cachePrecision,
    );
    final filterSig = _filterSignature(
      radiusMeters: radiusMeters,
      filters: filters,
      cursor: cursor,
      widenWhenEmpty: widenWhenEmpty,
    );
    final cacheKey = '$centerCell:$filterSig';
    final viewportCells = (radiusMeters > 5000 &&
            minLatitude != null &&
            minLongitude != null &&
            maxLatitude != null &&
            maxLongitude != null)
        ? geohashCellsForViewport(
            minLatitude: minLatitude,
            minLongitude: minLongitude,
            maxLatitude: maxLatitude,
            maxLongitude: maxLongitude,
            precision: cachePrecision,
          )
        : <String>{centerCell};
    final now = _now();
    final filterCellMap = _viewportCellCache[filterSig];
    final allViewportCellsFresh = filterCellMap != null &&
        viewportCells.every((cell) {
          final entry = filterCellMap[cell];
          return entry != null && now.difference(entry.storedAt) <= _cellCacheTtl;
        });
    final existing = _cellCache[cacheKey] ??
        (radiusMeters > 5000 && allViewportCellsFresh
            ? filterCellMap[centerCell]
            : null);
    if (existing != null &&
        now.difference(existing.storedAt) <= _cellCacheTtl &&
        (minLatitude == null || radiusMeters <= 5000 || allViewportCellsFresh)) {
      return PromotionSearchResult(
        promotions: existing.result.promotions,
        coverage: existing.result.coverage,
        radiusUsedMeters: existing.result.radiusUsedMeters,
        widened: existing.result.widened,
        totalInRange: existing.result.totalInRange,
        nextCursor: existing.result.nextCursor,
        fromCache: true,
      );
    }

    // Stale-while-revalidate: emit local Drift cache immediately if available.
    if (onStalePreview != null) {
      try {
        final cachedRows = await _readBoundedLocalPromotions(
          centerLatitude: centerLatitude,
          centerLongitude: centerLongitude,
          radiusMeters: radiusMeters,
          widenWhenEmpty: widenWhenEmpty,
          minLatitude: minLatitude,
          maxLatitude: maxLatitude,
          minLongitude: minLongitude,
          maxLongitude: maxLongitude,
        );
        if (cachedRows.isNotEmpty) {
          final preview = _filterCachedWithLadder(
            cachedRows.map(Promotion.fromCache).toList(growable: false),
            centerLatitude: centerLatitude,
            centerLongitude: centerLongitude,
            requestedRadiusMeters: radiusMeters,
            minLongitude: minLongitude,
            minLatitude: minLatitude,
            maxLongitude: maxLongitude,
            maxLatitude: maxLatitude,
            filters: filters,
            widenWhenEmpty: widenWhenEmpty,
            hasCatalogData: true,
          );
          if (preview.promotions.isNotEmpty) {
            onStalePreview(preview);
          }
        }
      } on Exception {
        // Ignore stale preview read errors; primary fetch follows.
      }
    }

    final inflight = _inflightSearches[cacheKey];
    if (inflight != null) {
      return inflight;
    }

    final request = _executeSearchNear(
      cacheKey: cacheKey,
      filterSig: filterSig,
      centerCell: centerCell,
      viewportCells: viewportCells,
      existing: existing,
      snapped: snapped,
      centerLatitude: centerLatitude,
      centerLongitude: centerLongitude,
      radiusMeters: radiusMeters,
      minLongitude: minLongitude,
      minLatitude: minLatitude,
      maxLongitude: maxLongitude,
      maxLatitude: maxLatitude,
      filters: filters,
      cursor: cursor,
      widenWhenEmpty: widenWhenEmpty,
    );
    _inflightSearches[cacheKey] = request;
    try {
      return await request;
    } finally {
      _inflightSearches.remove(cacheKey);
    }
  }

  Future<PromotionSearchResult> _executeSearchNear({
    required String cacheKey,
    required String filterSig,
    required String centerCell,
    required Set<String> viewportCells,
    required _CachedCellEntry? existing,
    required ({double latitude, double longitude}) snapped,
    required double centerLatitude,
    required double centerLongitude,
    required int radiusMeters,
    required double? minLongitude,
    required double? minLatitude,
    required double? maxLongitude,
    required double? maxLatitude,
    required Map<String, Object?> filters,
    required String? cursor,
    required bool widenWhenEmpty,
  }) async {
    // In CDN/OTA mode (no hosted Supabase RPC backend configured), serve
    // directly from the locally synced Drift SQLite catalog with spatial
    // bounding-box indexing and store in the bounded in-memory cell cache.
    if (!_hasRemoteBackend && _edgeSearchUri == null) {
      final cached = await _readBoundedLocalPromotions(
        centerLatitude: centerLatitude,
        centerLongitude: centerLongitude,
        radiusMeters: radiusMeters,
        widenWhenEmpty: widenWhenEmpty,
        minLatitude: minLatitude,
        maxLatitude: maxLatitude,
        minLongitude: minLongitude,
        maxLongitude: maxLongitude,
      );
      final hasCatalogData =
          cached.isNotEmpty || await _database.hasAnyCachedPromotions();
      final result = _filterCachedWithLadder(
        cached.map(Promotion.fromCache).toList(growable: false),
        centerLatitude: centerLatitude,
        centerLongitude: centerLongitude,
        requestedRadiusMeters: radiusMeters,
        minLongitude: minLongitude,
        minLatitude: minLatitude,
        maxLongitude: maxLongitude,
        maxLatitude: maxLatitude,
        filters: filters,
        widenWhenEmpty: widenWhenEmpty,
        hasCatalogData: hasCatalogData,
      );
      if (!result.coverage) {
        await notifyDemandArea(
          latitude: snapped.latitude,
          longitude: snapped.longitude,
        );
      }
      _storeBoundedCell(
        cacheKey,
        _CachedCellEntry(result, _now()),
        filterSig,
        centerCell,
        viewportCells,
      );
      return result;
    }

    try {
      final rpcFilters = <String, Object?>{
        'query': (filters['query'] as String? ?? '').trim(),
        'categories': (filters['categories'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList(),
        'chain_id': filters['chain_id'] ?? '',
        'ending_within_48h': filters['ending_within_48h'] == true,
        'min_discount_pct': filters['min_discount_pct'] ?? 0,
        if (minLongitude != null) 'min_lng': minLongitude,
        if (minLatitude != null) 'min_lat': minLatitude,
        if (maxLongitude != null) 'max_lng': maxLongitude,
        if (maxLatitude != null) 'max_lat': maxLatitude,
      };

      List<dynamic>? rows;
      String? responseEtag;
      final edgeUri = _edgeSearchUri;
      if (edgeUri != null) {
        try {
          final deviceId = await _deviceRateLimitId();
          final queryUri = edgeUri.replace(
            queryParameters: {
              'lat': '${snapped.latitude}',
              'lng': '${snapped.longitude}',
              'radius_m': '$radiusMeters',
              'filters': jsonEncode(rpcFilters),
              'precision': radiusMeters <= 5000 ? '6' : '5',
              if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
            },
          );
          final response = await _httpClient.get(
            queryUri,
            headers: {
              'apikey': AppConfig.supabaseAnonKey,
              'Accept': 'application/json',
              'X-Device-Id': deviceId,
              if (existing?.etag != null) 'If-None-Match': existing!.etag!,
            },
          ).timeout(const Duration(seconds: 4));

          if (response.statusCode == 304 && existing != null) {
            final refreshed = _CachedCellEntry(
              existing.result,
              _now(),
              etag: response.headers['etag'] ?? existing.etag,
            );
            _storeBoundedCell(
              cacheKey,
              refreshed,
              filterSig,
              centerCell,
              viewportCells,
            );
            return existing.result;
          }
          if (response.statusCode == 200) {
            final decoded = jsonDecode(response.body);
            if (decoded is List<dynamic>) {
              rows = decoded;
              responseEtag = response.headers['etag'];
            }
          }
        } on Exception {
          // Edge CDN endpoint unreachable or timed out; fall through to direct RPC.
        }
      }

      rows ??= await _client.rpc(
        'promotions_near',
        params: {
          'p_center_lat': snapped.latitude,
          'p_center_lng': snapped.longitude,
          'p_radius_m': radiusMeters.toDouble(),
          'p_filters': rpcFilters,
          'p_cursor': cursor,
        },
      ) as List<dynamic>;

      if (rows.isNotEmpty) {
        final first = Map<String, dynamic>.from(rows.first as Map);
        final coverage = (first['coverage'] as bool?) ?? true;
        final radiusUsed =
            (first['radius_used_m'] as num?)?.round() ?? radiusMeters;
        final widened =
            (first['widened'] as bool?) ?? (radiusUsed > radiusMeters);
        final totalInRange = (first['total_in_range'] as num?)?.toInt() ?? 0;
        final promotions = rows
            .map((row) => Map<String, dynamic>.from(row as Map))
            .where((row) => row['id'] != null)
            .map(Promotion.fromJson)
            .where(
              (promo) => !PromotionActualiser.isExampleOrNonExistentStore(promo),
            )
            .where((promo) {
              if (widenWhenEmpty) return true;
              final lat = promo.latitude;
              final lng = promo.longitude;
              if (lat == null || lng == null) return true;
              return _distanceMeters(lat, lng, centerLatitude, centerLongitude) <=
                  radiusMeters + 50;
            })
            .toList(growable: false);
        final lastRow = Map<String, dynamic>.from(rows.last as Map);
        final nextCursor = lastRow['next_cursor'] as String?;

        if (promotions.isNotEmpty) {
          await _cache(promotions);
        }
        final result = PromotionSearchResult(
          promotions: promotions,
          coverage: coverage,
          radiusUsedMeters: widenWhenEmpty ? radiusUsed : radiusMeters,
          widened: widenWhenEmpty && widened,
          totalInRange: widenWhenEmpty ? totalInRange : promotions.length,
          nextCursor: nextCursor,
          fromCache: false,
        );
        final entry = _CachedCellEntry(result, _now(), etag: responseEtag);
        _storeBoundedCell(
          cacheKey,
          entry,
          filterSig,
          centerCell,
          viewportCells,
        );
        return result;
      }

      final emptyResult = PromotionSearchResult(
        promotions: const [],
        coverage: true,
        radiusUsedMeters: radiusMeters,
        widened: false,
        totalInRange: 0,
      );
      final entry = _CachedCellEntry(emptyResult, _now(), etag: responseEtag);
      _storeBoundedCell(
        cacheKey,
        entry,
        filterSig,
        centerCell,
        viewportCells,
      );
      return emptyResult;
    } on Exception catch (error) {
      debugPrint('APP-003: promotions_near fallback (${error.runtimeType})');
      final cached = await _database.readCachedPromotions();
      final hasCatalogData =
          cached.isNotEmpty || await _database.hasAnyCachedPromotions();
      final result = _filterCachedWithLadder(
        cached.map(Promotion.fromCache).toList(growable: false),
        centerLatitude: centerLatitude,
        centerLongitude: centerLongitude,
        requestedRadiusMeters: radiusMeters,
        minLongitude: minLongitude,
        minLatitude: minLatitude,
        maxLongitude: maxLongitude,
        maxLatitude: maxLatitude,
        filters: filters,
        widenWhenEmpty: widenWhenEmpty,
        hasCatalogData: hasCatalogData,
      );
      if (!result.coverage) {
        await notifyDemandArea(
          latitude: snapped.latitude,
          longitude: snapped.longitude,
        );
      }
      return result;
    }
  }

  /// Returns locally cached active promotions matching non-distance filters so
  /// range controls can preview exact deal/store counts smoothly while sliding.
  Future<List<Promotion>> cachedMatchingForRangePreview(
    Map<String, Object?> filters,
  ) async {
    final cached = await _database.readCachedPromotions();
    final filterCopy = Map<String, Object?>.from(filters)..remove('radius_meters');
    return cached
        .map(Promotion.fromCache)
        .where(
          (promotion) => _matchesCachedFilters(
            promotion,
            minLongitude: -180.0,
            minLatitude: -90.0,
            maxLongitude: 180.0,
            maxLatitude: 90.0,
            filters: filterCopy,
          ),
        )
        .toList(growable: false);
  }

  Future<BestPriceResult?> bestPriceNear({
    required String product,
    required double latitude,
    required double longitude,
    required int radiusMeters,
  }) async {
    final trimmed = product.trim();
    if (trimmed.isEmpty) return null;
    final snapped = snapToPrivacyGrid(latitude, longitude);
    if (_hasRemoteBackend) {
      try {
        final rows = await _client.rpc(
          'best_price_near',
          params: {
            'p_product': trimmed,
            'p_center_lat': snapped.latitude,
            'p_center_lng': snapped.longitude,
            'p_radius_m': radiusMeters.toDouble(),
          },
        ) as List<dynamic>;
        if (rows.isEmpty) return null;
        return BestPriceResult.fromJson(
          Map<String, dynamic>.from(rows.first as Map),
        );
      } on Exception {
        // Fall through to local cache.
      }
    }
    final cached = await _database.readCachedPromotions();
    final matches = cached
        .map(Promotion.fromCache)
        .where((p) =>
            PromotionActualiser.verifyPromotion(p, now: _now()).isValid &&
            p.promoPrice != null &&
            p.latitude != null &&
            p.longitude != null &&
            (p.channel == null ||
                p.channel == 'in_store' ||
                p.channel == 'both') &&
            '${p.title} ${p.product ?? ''}'
                .toLowerCase()
                .contains(trimmed.toLowerCase()))
        .toList();
    if (matches.isEmpty) return null;
    matches.sort((a, b) => a.promoPrice!.compareTo(b.promoPrice!));
    final best = matches.first;
    return BestPriceResult(
      id: best.id,
      chainName: best.chainName ?? 'Retailer',
      storeName: best.storeName ?? best.chainName ?? 'Store',
      promoPrice: best.promoPrice!,
      currency: best.currency ?? 'RON',
      distanceMeters: _distanceMeters(
        best.latitude!,
        best.longitude!,
        snapped.latitude,
        snapped.longitude,
      ),
      validTo: best.validTo,
      sourceUrl: best.sourceUrl,
    );
  }

  Future<void> notifyDemandArea({
    required double latitude,
    required double longitude,
  }) async {
    final snapped = snapToPrivacyGrid(latitude, longitude);
    if (_hasRemoteBackend) {
      try {
        await _client.rpc(
          'notify_demand_area',
          params: {
            'p_lat': snapped.latitude,
            'p_lng': snapped.longitude,
          },
        );
        return;
      } on Exception {
        // Fall through to local preference marker.
      }
    }
    await _database.writePreference(
      'demand_area_notified',
      '${snapped.latitude},${snapped.longitude}',
    );
  }

  Future<List<PromotionCluster>> clustersInViewport({
    required double minLongitude,
    required double minLatitude,
    required double maxLongitude,
    required double maxLatitude,
    required double zoom,
  }) async {
    if (!_hasRemoteBackend) return const [];
    try {
      final rows = await _client.rpc(
        'promotion_clusters_in_bbox',
        params: {
          'min_lng': minLongitude,
          'min_lat': minLatitude,
          'max_lng': maxLongitude,
          'max_lat': maxLatitude,
          'p_zoom': zoom,
        },
      ) as List<dynamic>;
      return rows
          .map((row) => PromotionCluster.fromJson(
              Map<String, dynamic>.from(row as Map)))
          .toList(growable: false);
    } on Exception {
      return const [];
    }
  }

  Future<List<Promotion>> inViewport({
    required double minLongitude,
    required double minLatitude,
    required double maxLongitude,
    required double maxLatitude,
    required Map<String, Object?> filters,
  }) async {
    if (_hasRemoteBackend) {
      try {
        final queryFilters = Map<String, Object?>.from(filters)
          ..remove('radius_meters')
          ..remove('center_lat')
          ..remove('center_lng');
        final rows = await _client.rpc(
          'promotions_in_bbox',
          params: {
            'min_lng': minLongitude,
            'min_lat': minLatitude,
            'max_lng': maxLongitude,
            'max_lat': maxLatitude,
            'filters': queryFilters,
          },
        );
        final promotions = (rows as List<dynamic>)
            .map((row) =>
                Promotion.fromJson(Map<String, dynamic>.from(row as Map)))
            .toList(growable: false);
        await _cache(promotions);
        return promotions
            .where((promotion) => _matchesCachedFilters(
                  promotion,
                  minLongitude: minLongitude,
                  minLatitude: minLatitude,
                  maxLongitude: maxLongitude,
                  maxLatitude: maxLatitude,
                  filters: filters,
                ))
            .toList(growable: false);
      } on Exception catch (error) {
        debugPrint('APP-003: viewport query failed (${error.runtimeType})');
      }
    }
    final cached = await _database.readCachedPromotionsInBounds(
      minLat: minLatitude,
      maxLat: maxLatitude,
      minLng: minLongitude,
      maxLng: maxLongitude,
    );
    return cached
        .map(Promotion.fromCache)
        .where((promotion) => _matchesCachedFilters(
              promotion,
              minLongitude: minLongitude,
              minLatitude: minLatitude,
              maxLongitude: maxLongitude,
              maxLatitude: maxLatitude,
              filters: filters,
            ))
        .toList(growable: false);
  }

  /// Queries SQLite using the `(latitude, longitude)` index for the maximum
  /// possible ladder radius around `(centerLatitude, centerLongitude)` so map
  /// pans hydrate only nearby rows instead of decoding all nationwide deals.
  Future<List<Map<String, Object?>>> _readBoundedLocalPromotions({
    required double centerLatitude,
    required double centerLongitude,
    required int radiusMeters,
    required bool widenWhenEmpty,
    double? minLatitude,
    double? maxLatitude,
    double? minLongitude,
    double? maxLongitude,
  }) async {
    final maxRadiusMeters = widenWhenEmpty
        ? math.max(radiusMeters, radiusLadderMeters.last)
        : radiusMeters;
    // Slight safety margin (~3%) to avoid floating-point edge clipping.
    final latDelta = (maxRadiusMeters / 111000.0) * 1.03;
    final cosLat = math.max(0.15, math.cos(centerLatitude * math.pi / 180.0));
    final lngDelta = latDelta / cosLat;

    var qMinLat = centerLatitude - latDelta;
    var qMaxLat = centerLatitude + latDelta;
    var qMinLng = centerLongitude - lngDelta;
    var qMaxLng = centerLongitude + lngDelta;
    if (minLatitude != null && minLatitude < qMinLat) qMinLat = minLatitude;
    if (maxLatitude != null && maxLatitude > qMaxLat) qMaxLat = maxLatitude;
    if (minLongitude != null && minLongitude < qMinLng) qMinLng = minLongitude;
    if (maxLongitude != null && maxLongitude > qMaxLng) qMaxLng = maxLongitude;

    return _database.readCachedPromotionsInBounds(
      minLat: qMinLat,
      maxLat: qMaxLat,
      minLng: qMinLng,
      maxLng: qMaxLng,
    );
  }

  Future<List<Map<String, dynamic>>> chains() async {
    if (_hasRemoteBackend) {
      try {
        final rows = await _client
            .from('chains')
            .select('id, name')
            .eq('enabled', true)
            .order('name');
        return rows
            .map((row) => Map<String, dynamic>.from(row))
            .toList(growable: false);
      } on Exception {
        // Fall through to cached chains.
      }
    }
    final cached = await _database.readCachedPromotions();
    final byId = <String, String>{};
    for (final row in cached) {
      final promo = Promotion.fromCache(row);
      if (_isChainDisabled(promo)) continue;
      if (promo.chainId != null && promo.chainName != null) {
        byId[promo.chainId!] = promo.chainName!;
      }
    }
    final list = byId.entries
        .map((e) => <String, dynamic>{'id': e.key, 'name': e.value})
        .toList();
    list.sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
    return list;
  }

  Future<List<Promotion>> nearby({
    required double latitude,
    required double longitude,
    required int radiusMeters,
  }) async {
    final result = await searchNear(
      centerLatitude: latitude,
      centerLongitude: longitude,
      radiusMeters: radiusMeters,
      filters: const {},
    );
    return result.promotions;
  }

  PromotionSearchResult _filterCachedWithLadder(
    List<Promotion> allCached, {
    required double centerLatitude,
    required double centerLongitude,
    required int requestedRadiusMeters,
    required Map<String, Object?> filters,
    double? minLongitude,
    double? minLatitude,
    double? maxLongitude,
    double? maxLatitude,
    bool widenWhenEmpty = true,
    bool? hasCatalogData,
  }) {
    final maxRadius = radiusLadderMeters.last;

    var radiusUsed = requestedRadiusMeters;
    var widened = false;
    List<Promotion> matched = const [];

    final steps = [
      requestedRadiusMeters,
      if (widenWhenEmpty)
        ...radiusLadderMeters.where((step) => step > requestedRadiusMeters),
    ];
    for (final step in steps) {
      // Ensure range filtering is never clipped by a narrow zoomed-in map
      // viewport when evaluating stores within `step` meters of center.
      final latMargin = (step / 111320.0) * 1.05;
      final cosLat = math.max(0.1, math.cos(centerLatitude * math.pi / 180.0));
      final lngMargin = latMargin / cosLat;
      final boxMinLat = math.min(
        minLatitude ?? centerLatitude - latMargin,
        (centerLatitude - latMargin).clamp(-90.0, 90.0),
      );
      final boxMaxLat = math.max(
        maxLatitude ?? centerLatitude + latMargin,
        (centerLatitude + latMargin).clamp(-90.0, 90.0),
      );
      final boxMinLon = math.min(
        minLongitude ?? centerLongitude - lngMargin,
        (centerLongitude - lngMargin).clamp(-180.0, 180.0),
      );
      final boxMaxLon = math.max(
        maxLongitude ?? centerLongitude + lngMargin,
        (centerLongitude + lngMargin).clamp(-180.0, 180.0),
      );

      final stepFilters = <String, Object?>{
        ...filters,
        'radius_meters': step,
        'center_lat': centerLatitude,
        'center_lng': centerLongitude,
      };
      final stepMatched = allCached
          .where((promotion) => _matchesCachedFilters(
                promotion,
                minLongitude: step > requestedRadiusMeters ? -180.0 : boxMinLon,
                minLatitude: step > requestedRadiusMeters ? -90.0 : boxMinLat,
                maxLongitude: step > requestedRadiusMeters ? 180.0 : boxMaxLon,
                maxLatitude: step > requestedRadiusMeters ? 90.0 : boxMaxLat,
                filters: stepFilters,
              ))
          .toList(growable: false);
      if (step == requestedRadiusMeters || stepMatched.isNotEmpty) {
        matched = stepMatched;
        radiusUsed = step;
        if (step > requestedRadiusMeters) {
          widened = true;
        }
      }
      if (matched.isNotEmpty || !widenWhenEmpty || step >= maxRadius) {
        break;
      }
    }

    final anyWithinMax = matched.isNotEmpty ||
        allCached.any((promotion) {
          final lat = promotion.latitude;
          final lng = promotion.longitude;
          if (lat == null || lng == null) return false;
          return _distanceMeters(lat, lng, centerLatitude, centerLongitude) <=
              maxRadius;
        });

    final catalogPopulated = hasCatalogData ?? allCached.isNotEmpty;
    return PromotionSearchResult(
      promotions: matched,
      coverage: !catalogPopulated ? true : anyWithinMax,
      radiusUsedMeters: matched.isEmpty ? requestedRadiusMeters : radiusUsed,
      widened: matched.isNotEmpty && widened,
      totalInRange: matched.length,
      fromCache: true,
    );
  }

  Future<void> _cache(List<Promotion> promotions) async {
    try {
      final validRows = promotions
          .where(
            (p) => PromotionActualiser.verifyPromotion(p, now: _now()).isValid,
          )
          .map((promotion) => promotion.toCacheRow())
          .toList();
      if (validRows.isNotEmpty) {
        await _database.cachePromotions(validRows);
      }
    } on Exception catch (error) {
      debugPrint(
        'APP-008: fresh promotions could not be cached (${error.runtimeType})',
      );
    }
  }

  /// Purges expired, >7-day-old, and fake promotions from local storage, syncs
  /// live Over-The-Air sale status updates (so sale status changes never
  /// require an app binary update), and seeds the bundled catalog if offline.
  Future<AutoActualisationReport> autoActualise({
    int maxAgeDays = 7,
    bool seedTownCatalog = true,
    bool syncRemoteFeed = true,
    bool forceRemoteSync = false,
  }) async {
    final current = _now().toUtc();
    final existingRows = await _database.readCachedPromotions();
    final idsToPurge = <String>[];
    var expiredCount = 0;
    var staleCount = 0;
    var fakeCount = 0;

    for (final row in existingRows) {
      final promo = Promotion.fromCache(row);
      final check = PromotionActualiser.verifyPromotion(
        promo,
        now: current,
        maxAgeDays: maxAgeDays,
        requirePrices: promo.promoPrice != null || promo.regularPrice != null,
      );
      if (!check.isValid) {
        idsToPurge.add(promo.id);
        if (check.reasons.contains('expired_past_valid_to')) {
          expiredCount++;
        } else if (check.reasons.contains('older_than_7_days') ||
            check.reasons.contains('verification_older_than_7_days')) {
          staleCount++;
        } else {
          fakeCount++;
        }
      }
    }

    if (idsToPurge.isNotEmpty) {
      await _database.deletePromotionsByIds(idsToPurge);
    }

    var syncedFromLiveSource = false;
    if (syncRemoteFeed) {
      final syncService = _liveCatalogSync ??
          LiveCatalogSyncService(
            _database,
            _client,
            httpClient: _httpClient,
            now: _now,
            minSyncInterval: const Duration(minutes: 10),
            maxJitter: const Duration(seconds: 90),
            hasRemoteBackend: _hasRemoteBackend,
          );
      final liveResult = await syncService.sync(
        force: forceRemoteSync,
        maxAgeDays: maxAgeDays,
      );
      if (liveResult.updated || liveResult.notModified) {
        syncedFromLiveSource = true;
        expiredCount += liveResult.removedCount;
      }
    }

    if (seedTownCatalog && !syncedFromLiveSource) {
      final townPromotions =
          await PromotionActualiser.loadVerifiedTownPromotions(
        now: current,
        maxAgeDays: maxAgeDays,
      );
      if (townPromotions.isNotEmpty) {
        await _database.cachePromotions(
          townPromotions.map((p) => p.toCacheRow()).toList(),
        );
      }
    }

    _cellCache.clear();
    _viewportCellCache.clear();

    final remainingRows = await _database.readCachedPromotions();
    final report = AutoActualisationReport(
      actualisedAt: current,
      maxAgeDays: maxAgeDays,
      checkedCount: existingRows.length,
      activeVerifiedCount: remainingRows.length,
      expiredPurgedCount: expiredCount,
      staleOver7dPurgedCount: staleCount,
      fakeRejectedCount: fakeCount,
    );
    await _database.writePreference(
      'last_auto_actualisation_report',
      jsonEncode(report.toJson()),
    );
    return report;
  }

  Future<AutoActualisationReport?> lastAutoActualisationReport() async {
    final raw =
        await _database.readPreference('last_auto_actualisation_report');
    if (raw == null || raw.isEmpty) return null;
    try {
      return AutoActualisationReport.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } on Object {
      return null;
    }
  }

  bool _matchesCachedFilters(
    Promotion promotion, {
    required double minLongitude,
    required double minLatitude,
    required double maxLongitude,
    required double maxLatitude,
    required Map<String, Object?> filters,
  }) {
    if (!PromotionActualiser.verifyPromotion(
      promotion,
      now: _now(),
      maxAgeDays: 7,
      requirePrices: false,
    ).isValid) {
      return false;
    }
    final latitude = promotion.latitude;
    final longitude = promotion.longitude;
    if (latitude == null ||
        longitude == null ||
        latitude < minLatitude ||
        latitude > maxLatitude ||
        longitude < minLongitude ||
        longitude > maxLongitude) {
      return false;
    }
    if (promotion.isHidden || _isChainDisabled(promotion)) {
      return false;
    }
    if (promotion.channel == 'online') {
      return false;
    }
    final query = (filters['query'] as String? ?? '').trim();
    if (query.isNotEmpty &&
        !matchesSearchQuery(
          [
            promotion.title,
            promotion.product ?? '',
            promotion.brand ?? '',
            promotion.description ?? '',
            promotion.storeName ?? '',
            promotion.chainName ?? '',
          ].join(' '),
          query,
        )) {
      return false;
    }
    final categories = (filters['categories'] as List<Object?>? ?? const [])
        .whereType<String>()
        .toSet();
    if (categories.isNotEmpty &&
        !categories.contains(PromotionCategory.forPromotion(promotion).value)) {
      return false;
    }
    final chainId = filters['chain_id'] as String?;
    if (chainId != null && chainId.isNotEmpty && chainId != promotion.chainId) {
      return false;
    }
    if (filters['ending_within_48h'] == true) {
      final end = promotion.validTo;
      final today = DateTime.now();
      if (end == null ||
          end.isBefore(today) ||
          end.isAfter(today.add(const Duration(days: 2)))) {
        return false;
      }
    }
    if ((promotion.discountPercent ?? 0) <
        (filters['min_discount_pct'] as num? ?? 0)) {
      return false;
    }
    final radius = filters['radius_meters'] as num?;
    if (radius != null) {
      final centerLat = filters['center_lat'] as num?;
      final centerLng = filters['center_lng'] as num?;
      final centerLatitude =
          centerLat?.toDouble() ?? (minLatitude + maxLatitude) / 2;
      final centerLongitude =
          centerLng?.toDouble() ?? (minLongitude + maxLongitude) / 2;
      if (_distanceMeters(
            latitude,
            longitude,
            centerLatitude,
            centerLongitude,
          ) >
          radius) {
        return false;
      }
    }
    return true;
  }

  double _distanceMeters(
    double latitude,
    double longitude,
    double centerLat,
    double centerLng,
  ) {
    const radius = 6371000.0;
    final lat1 = latitude * math.pi / 180;
    final lat2 = centerLat * math.pi / 180;
    final dLat = (centerLat - latitude) * math.pi / 180;
    final dLng = (centerLng - longitude) * math.pi / 180;
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLng / 2), 2);
    return radius * 2 * math.asin(math.sqrt(a));
  }

  /// Resolves a single active promotion by UUID across local cache, bundled
  /// catalog, and Supabase so Universal/App Link opens hydrate reliably.
  Future<Promotion?> findPromotionById(String id) async {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return null;
    try {
      final row = await _database.readCachedPromotionById(trimmed);
      if (row != null) {
        final promo = Promotion.fromCache(row);
        return _isChainDisabled(promo) ? null : promo;
      }
    } on Exception {
      // Fall through to bundled catalog and remote lookup.
    }
    final town = await PromotionActualiser.loadVerifiedTownPromotions(now: _now());
    for (final promo in town) {
      if (promo.id == trimmed) {
        return _isChainDisabled(promo) ? null : promo;
      }
    }
    if (_hasRemoteBackend) {
      try {
        final row = await _client
            .from('active_promotions')
            .select()
            .eq('id', trimmed)
            .maybeSingle();
        if (row != null) {
          final promo = Promotion.fromJson(Map<String, dynamic>.from(row));
          return _isChainDisabled(promo) ? null : promo;
        }
      } on Exception {
        // Offline or unconfigured environment cleanly returns null.
      }
    }
    return null;
  }

  /// Loads all active promotions belonging to a specific [storeId], regardless
  /// of the user's current map viewport or default launch city, so store deep
  /// links across all 42 Romanian cities always hydrate cleanly.
  Future<List<Promotion>> promotionsForStore(String storeId) async {
    final trimmed = storeId.trim();
    if (trimmed.isEmpty) return const [];
    if (_hasRemoteBackend) {
      try {
        final rows = await _client
            .from('active_promotions')
            .select()
            .eq('store_id', trimmed);
        final remote = (rows as List<dynamic>)
            .map((row) =>
                Promotion.fromJson(Map<String, dynamic>.from(row as Map)))
            .where((p) =>
                !p.isHidden &&
                !_isChainDisabled(p) &&
                PromotionActualiser.verifyPromotion(
                  p,
                  now: _now(),
                  maxAgeDays: 7,
                  requirePrices: false,
                ).isValid)
            .toList(growable: false);
        if (remote.isNotEmpty) {
          await _cache(remote);
          return remote;
        }
      } on Exception {
        // Fall through to local cache.
      }
    }
    final cached = await _database.readCachedPromotions();
    return cached
        .map(Promotion.fromCache)
        .where((p) =>
            p.storeId == trimmed &&
            !p.isHidden &&
            !_isChainDisabled(p) &&
            p.channel != 'online' &&
            PromotionActualiser.verifyPromotion(
              p,
              now: _now(),
              maxAgeDays: 7,
              requirePrices: false,
            ).isValid)
        .toList(growable: false);
  }
}
