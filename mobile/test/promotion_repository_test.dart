import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/data/repositories/promotion_repository.dart';
import 'package:local_promotions/features/promotions/promotion_card.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('offline radius filtering uses the viewport center without GPS fields',
      () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    await database.initialize();
    await database.cachePromotions([
      Promotion(
        id: 'near',
        title: 'Nearby promotion',
        createdAt: DateTime.utc(2026),
        latitude: 0.005,
        longitude: 0,
      ).toCacheRow(),
      Promotion(
        id: 'far',
        title: 'Distant promotion',
        createdAt: DateTime.utc(2026),
        latitude: 0.02,
        longitude: 0,
      ).toCacheRow(),
    ]);

    final repository = PromotionRepository(
      SupabaseClient('http://127.0.0.1:1', 'test-key'),
      database,
    );
    final promotions = await repository.inViewport(
      minLongitude: -0.1,
      minLatitude: -0.1,
      maxLongitude: 0.1,
      maxLatitude: 0.1,
      filters: const {'radius_meters': 1000},
    );

    expect(promotions.map((promotion) => promotion.id), ['near']);
    await database.close();
  });

  test('snapToPrivacyGrid rounds coordinates to ~500m cells and searchNear widens radius',
      () async {
    final snapped = PromotionRepository.snapToPrivacyGrid(51.507219, -0.127586);
    expect(snapped.latitude, isNot(equals(51.507219)));
    expect((snapped.latitude - 51.507219).abs(), lessThan(0.005));

    final database = AppDatabase.forTesting(NativeDatabase.memory());
    await database.initialize();
    await database.cachePromotions([
      Promotion(
        id: 'offer-5km',
        title: '5km Coffee Deal',
        product: 'Arabica Coffee',
        promoPrice: 2.49,
        currency: 'GBP',
        channel: 'in_store',
        scope: 'chain_wide',
        checkStoreAvailability: true,
        createdAt: DateTime.utc(2026),
        latitude: 51.545, // ~4.2 km north of 51.5072
        longitude: -0.1276,
      ).toCacheRow(),
    ]);

    final repository = PromotionRepository(
      SupabaseClient('http://127.0.0.1:1', 'test-key'),
      database,
    );
    final result = await repository.searchNear(
      centerLatitude: 51.5072,
      centerLongitude: -0.1276,
      radiusMeters: 3000,
      filters: const {},
    );

    expect(result.coverage, isTrue);
    expect(result.widened, isTrue);
    expect(result.radiusUsedMeters, greaterThanOrEqualTo(10000));
    expect(result.promotions.map((p) => p.id), ['offer-5km']);
    expect(result.promotions.first.checkStoreAvailability, isTrue);

    final best = await repository.bestPriceNear(
      product: 'Arabica',
      latitude: 51.5072,
      longitude: -0.1276,
      radiusMeters: 10000,
    );
    expect(best, isNotNull);
    expect(best!.promoPrice, 2.49);

    final uncovered = await repository.searchNear(
      centerLatitude: 10.0,
      centerLongitude: 10.0,
      radiusMeters: 3000,
      filters: const {},
    );
    expect(uncovered.coverage, isFalse);
    expect(await database.readPreference('demand_area_notified'), isNotNull);

    await database.close();
  });

  test('geohashCellsForViewport and cdnThumbnailUrl handle viewport cells and WebP sizing',
      () {
    final cells = PromotionRepository.geohashCellsForViewport(
      minLatitude: 51.49,
      minLongitude: -0.15,
      maxLatitude: 51.53,
      maxLongitude: -0.08,
    );
    expect(cells, isNotEmpty);

    expect(
      PromotionCard.cdnThumbnailUrl(
        'https://cdn.example/img.png',
        width: 160,
        height: 160,
      ),
      'https://cdn.example/img.png?format=webp&width=160&height=160',
    );
    // Retailer CDN URLs keep their exact query/format tokens intact.
    expect(
      PromotionCard.cdnThumbnailUrl(
        'https://www.lidl.ro/assets/gcpd42d2ae934834adb99b1bd1065fdc8d2.png',
        width: 160,
        height: 160,
      ),
      'https://www.lidl.ro/assets/gcpd42d2ae934834adb99b1bd1065fdc8d2.png',
    );
  });

  test('searchNear coalesces concurrent callers and supports Edge ETag 304',
      () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    await database.initialize();
    var networkCalls = 0;
    final mockHttp = MockClient((request) async {
      networkCalls += 1;
      await Future<void>.delayed(const Duration(milliseconds: 25));
      if (request.headers['If-None-Match'] == '"etag-1"') {
        return http.Response('', 304, headers: {'etag': '"etag-1"'});
      }
      return http.Response(
        jsonEncode([
          {
            'id': 'edge-1',
            'title': 'Unt Pilos',
            'product_name': 'Unt 82%',
            'promo_price': 10.99,
            'regular_price': 15.99,
            'currency': 'RON',
            'discount_pct': 31.27,
            'latitude': 47.7849,
            'longitude': 22.8667,
            'source_type': 'flyer',
            'source_url': 'https://www.lidl.ro/cataloage',
            'image_url': 'https://promomaps.web.app/assets/sample-butter.png',
            'coverage': true,
            'radius_used_m': 3000,
            'widened': false,
            'total_in_range': 1,
          }
        ]),
        200,
        headers: {'etag': '"etag-1"'},
      );
    });

    final nowClock = DateTime.utc(2026, 11, 19, 12, 0);
    var current = nowClock;
    final repository = PromotionRepository(
      SupabaseClient('http://127.0.0.1:1', 'test-key'),
      database,
      cellCacheTtl: const Duration(minutes: 5),
      now: () => current,
      httpClient: mockHttp,
      edgeSearchUri: Uri.parse('https://example.supabase.co/functions/v1/promotions-near'),
    );

    // Fire 5 simultaneous identical searches -> only 1 HTTP call via single-flight coalescing.
    final concurrent = await Future.wait(
      List.generate(
        5,
        (_) => repository.searchNear(
          centerLatitude: 47.7852,
          centerLongitude: 22.8728,
          radiusMeters: 3000,
          filters: const {},
        ),
      ),
    );
    expect(networkCalls, 1);
    expect(concurrent.every((r) => r.promotions.length == 1), isTrue);
    expect(
      concurrent.first.promotions.first.imageUrl,
      'https://promomaps.web.app/assets/sample-butter.png',
    );
    // Unlicensed third-party retailer photo hosts are intentionally sanitized to null.
    expect(
      Promotion.fromJson({
        'id': 'third-party-img',
        'title': 'Unt Pilos',
        'created_at': '2026-11-19T12:00:00Z',
        'image_url':
            'https://www.lidl.ro/assets/gcpd42d2ae934834adb99b1bd1065fdc8d2.png',
      }).imageUrl,
      isNull,
    );

    // Expire client TTL -> next request sends If-None-Match and handles 304 cleanly.
    current = nowClock.add(const Duration(minutes: 6));
    final revalidated = await repository.searchNear(
      centerLatitude: 47.7852,
      centerLongitude: 22.8728,
      radiusMeters: 3000,
      filters: const {},
    );
    expect(networkCalls, 2);
    expect(revalidated.promotions.first.id, 'edge-1');

    await database.close();
  });

  test('searchNear stops widening when any deal matches and ignores narrow viewport clip',
      () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    await database.initialize();
    await database.cachePromotions([
      Promotion(
        id: 'inside-800m',
        title: 'Close Deal',
        channel: 'in_store',
        createdAt: DateTime.now().toUtc(),
        latitude: 47.7924, // ~795 m north of 47.785258
        longitude: 22.872799,
      ).toCacheRow(),
      Promotion(
        id: 'inside-2200m',
        title: 'Town Deal',
        channel: 'in_store',
        createdAt: DateTime.now().toUtc(),
        latitude: 47.805, // ~2.2 km north
        longitude: 22.872799,
      ).toCacheRow(),
    ]);

    final repository = PromotionRepository(
      SupabaseClient('http://127.0.0.1:1', 'test-key'),
      database,
    );

    // Even with only 1 deal (< 20) in 1 km, searchNear must stay at 1 km.
    final oneKm = await repository.searchNear(
      centerLatitude: 47.785258,
      centerLongitude: 22.872799,
      radiusMeters: 1000,
      filters: const {},
    );
    expect(oneKm.widened, isFalse);
    expect(oneKm.radiusUsedMeters, 1000);
    expect(oneKm.promotions.map((p) => p.id), ['inside-800m']);

    // Even when camera viewport is zoomed in (<1.5 km), 3 km range still includes 2.2 km deal.
    final threeKm = await repository.searchNear(
      centerLatitude: 47.785258,
      centerLongitude: 22.872799,
      radiusMeters: 3000,
      minLatitude: 47.780,
      maxLatitude: 47.790,
      minLongitude: 22.868,
      maxLongitude: 22.878,
      filters: const {},
    );
    expect(threeKm.promotions.map((p) => p.id).toSet(),
        {'inside-800m', 'inside-2200m'});

    // With widenWhenEmpty: false and 500m range, returns empty strictly without widening.
    final strictEmpty = await repository.searchNear(
      centerLatitude: 47.785258,
      centerLongitude: 22.872799,
      radiusMeters: 500,
      widenWhenEmpty: false,
      filters: const {},
    );
    expect(strictEmpty.promotions, isEmpty);
    expect(strictEmpty.widened, isFalse);
    expect(strictEmpty.radiusUsedMeters, 500);

    await database.close();
  });

  test('no sales appear near Mădăras and bogus Mădăras rows are purged',
      () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    await database.initialize();
    final now = DateTime.now().toUtc();
    await database.cachePromotions([
      // Real Satu Mare deal (~10.2 km north of Mădăras)
      Promotion(
        id: 'sm-real',
        title: 'Kaufland Satu Mare deal',
        createdAt: now,
        validTo: now.add(const Duration(days: 3)),
        latitude: 47.774595,
        longitude: 22.882496,
        storeName: 'Kaufland — Satu Mare Sud (B-dul Lucian Blaga)',
      ).toCacheRow(),
      // Bogus deal inside Mădăras
      Promotion(
        id: 'madaras-bogus',
        title: 'Non-existent Mădăras offer',
        createdAt: now,
        validTo: now.add(const Duration(days: 3)),
        latitude: 47.6850,
        longitude: 22.8522,
        storeName: 'Magazin Mădăras',
        storeAddress: 'Str. Principală, Mădăras',
      ).toCacheRow(),
    ]);

    final repository = PromotionRepository(
      SupabaseClient(
        'http://127.0.0.1:1',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      ),
      database,
      now: () => now,
    );

    // Default strict 3 km search centered on Mădăras must return 0 deals.
    final nearMadaras = await repository.searchNear(
      centerLatitude: 47.6850,
      centerLongitude: 22.8522,
      radiusMeters: 3000,
      widenWhenEmpty: false,
      filters: const {},
    );
    expect(nearMadaras.promotions, isEmpty);
    expect(nearMadaras.widened, isFalse);

    // Even if widened to 25 km, the bogus Mădăras deal is still rejected while
    // genuine Satu Mare deals remain valid.
    final widened = await repository.searchNear(
      centerLatitude: 47.6850,
      centerLongitude: 22.8522,
      radiusMeters: 25000,
      widenWhenEmpty: false,
      filters: const {},
    );
    expect(widened.promotions.map((p) => p.id), ['sm-real']);

    await database.close();
  });
}
