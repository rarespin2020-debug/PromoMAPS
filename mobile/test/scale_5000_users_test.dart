import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_promotions/core/config.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/item_store_finder.dart';
import 'package:local_promotions/data/live_catalog_sync.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/data/repositories/promotion_repository.dart';
import 'package:local_promotions/features/promotions/store_screen.dart';
import 'package:local_promotions/features/settings/legal_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppConfig production defaults point to live Firebase CDN without placeholders',
      () {
    expect(AppConfig.publicWebBaseUrl, 'https://promomaps.web.app');
    expect(
      AppConfig.liveCatalogUrl,
      'https://promomaps.web.app/catalog/promotions.json',
    );
    expect(
      AppConfig.liveConfigUrl,
      'https://promomaps.web.app/catalog/config.json',
    );
    expect(AppConfig.androidStoreUrl, isNot(contains('com.example')));
    expect(AppConfig.iosStoreUrl, startsWith('https://'));
  });

  test('LiveCatalogSyncService coalesces bursts, enforces jittered cooldown, and respects 429 backoff',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    final supabase = SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-placeholder',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    var clock = DateTime.utc(2026, 11, 23, 8, 0);
    var httpCalls = 0;
    var returnRateLimit = false;

    final mockClient = MockClient((request) async {
      httpCalls++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      if (returnRateLimit) {
        return http.Response(
          'Too Many Requests',
          429,
          headers: {'retry-after': '180'},
        );
      }
      if (request.headers['If-None-Match'] == '"cdn-v1"') {
        return http.Response('', 304, headers: {'etag': '"cdn-v1"'});
      }
      return http.Response(
        jsonEncode({
          'schema_version': 2,
          'catalog_version': '20261123-scale',
          'generated_at': clock.toIso8601String(),
          'revoked_ids': const [],
          'promotions': [
            {
              'id': '30000000-0000-4000-8000-000000000901',
              'title': 'Lapte Zuzu 1L',
              'status': 'active',
              'promo_price': 6.49,
              'regular_price': 8.49,
              'currency': 'RON',
              'discount_pct': 23.56,
              'source_url': 'https://www.kaufland.ro/oferte.html',
              'store_name': 'Kaufland Satu Mare',
              'chain_name': 'Kaufland',
              'latitude': 47.785258,
              'longitude': 22.872799,
              'valid_from': '2026-11-22',
              'valid_to': '2026-11-28',
              'last_verified_at': clock.toIso8601String(),
            },
          ],
        }),
        200,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'etag': '"cdn-v1"',
        },
      );
    });

    final service = LiveCatalogSyncService(
      db,
      supabase,
      httpClient: mockClient,
      liveCatalogUri:
          Uri.parse('https://promomaps.web.app/catalog/promotions.json'),
      now: () => clock,
      minSyncInterval: const Duration(minutes: 10),
      maxJitter: const Duration(seconds: 90),
      hasRemoteBackend: false,
    );

    // 10 simultaneous sync calls coalesce into exactly 1 HTTP request.
    final burst = await Future.wait(List.generate(10, (_) => service.sync()));
    expect(httpCalls, 1);
    expect(burst.every((r) => r.activeCount == 1), isTrue);

    // Resuming 3 minutes later hits cooldown with 0 network calls.
    clock = clock.add(const Duration(minutes: 3));
    final duringCooldown = await service.sync();
    expect(httpCalls, 1);
    expect(duringCooldown.source, 'cooldown');
    expect(duringCooldown.notModified, isTrue);

    // After cooldown + max jitter (12 min), ETag 304 revalidation fires.
    clock = clock.add(const Duration(minutes: 12));
    final revalidated = await service.sync();
    expect(httpCalls, 2);
    expect(revalidated.notModified, isTrue);
    expect(revalidated.source, 'ota_feed');

    // Manual force refresh bypasses cooldown, receives 429, and trips circuit breaker.
    returnRateLimit = true;
    await service.sync(force: true);
    expect(httpCalls, 3);

    // Even after advancing past normal cooldown, backoff suppresses non-forced calls.
    clock = clock.add(const Duration(seconds: 60));
    final backedOff = await service.sync();
    expect(httpCalls, 3);
    expect(backedOff.source, 'backoff');
  });

  test('PromotionRepository sends persistent X-Device-Id on Edge calls and skips RPC in CDN mode',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    final capturedDeviceIds = <String>{};
    final mockHttp = MockClient((request) async {
      final devId = request.headers['X-Device-Id'];
      if (devId != null && devId.isNotEmpty) {
        capturedDeviceIds.add(devId);
      }
      return http.Response(jsonEncode(const []), 200);
    });

    final edgeRepo = PromotionRepository(
      SupabaseClient(
        'https://promomap-local.supabase.co',
        'anon-placeholder',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      ),
      db,
      httpClient: mockHttp,
      edgeSearchUri:
          Uri.parse('https://edge.example.supabase.co/functions/v1/promotions-near'),
      hasRemoteBackend: true,
    );

    await edgeRepo.searchNear(
      centerLatitude: 47.785258,
      centerLongitude: 22.872799,
      radiusMeters: 3000,
      filters: const {},
    );
    await edgeRepo.searchNear(
      centerLatitude: 47.805258,
      centerLongitude: 22.872799,
      radiusMeters: 3000,
      filters: const {},
    );
    expect(capturedDeviceIds.length, 1);
    expect(capturedDeviceIds.first.length, greaterThanOrEqualTo(32));

    // CDN-only mode (hasRemoteBackend: false, no edgeSearchUri) serves directly
    // from local Drift cache with zero remote RPC attempts.
    await db.cachePromotions([
      Promotion(
        id: 'cdn-1',
        title: 'Ulei Bunica 1L',
        promoPrice: 6.99,
        regularPrice: 8.99,
        currency: 'RON',
        channel: 'in_store',
        createdAt: DateTime.now().toUtc(),
        latitude: 47.785258,
        longitude: 22.872799,
      ).toCacheRow(),
    ]);
    final cdnRepo = PromotionRepository(
      SupabaseClient(
        'https://promomap-local.supabase.co',
        'anon-placeholder',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      ),
      db,
      hasRemoteBackend: false,
    );
    final res = await cdnRepo.searchNear(
      centerLatitude: 47.785258,
      centerLongitude: 22.872799,
      radiusMeters: 3000,
      filters: const {},
    );
    expect(res.fromCache, isTrue);
    expect(res.promotions.map((p) => p.id), ['cdn-1']);
  });

  test('remoteLaunchConfigProvider caches config for 15 minutes and supports manual force refresh',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    var fetchCount = 0;
    final mockClient = MockClient((request) async {
      fetchCount++;
      return http.Response(
        jsonEncode({
          'min_app_version': '1.0.0',
          'latest_app_version': fetchCount == 1 ? '1.0.0' : '1.1.0',
          'update_message': 'Update ready',
        }),
        200,
        headers: {'etag': '"cfg-$fetchCount"'},
      );
    });

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        supabaseProvider.overrideWithValue(
          SupabaseClient(
            'https://promomap-local.supabase.co',
            'anon-placeholder',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
        ),
        remoteConfigHttpClientProvider.overrideWithValue(mockClient),
      ],
    );
    addTearDown(container.dispose);

    final first = await container.read(remoteLaunchConfigProvider.future);
    expect(first.latestAppVersion, '1.0.0');
    expect(fetchCount, 1);

    // Invalidating within the 15-minute cooldown serves persisted cache with 0 network calls.
    container.invalidate(remoteLaunchConfigProvider);
    final second = await container.read(remoteLaunchConfigProvider.future);
    expect(second.latestAppVersion, '1.0.0');
    expect(fetchCount, 1);

    // Manual user check bumps remoteConfigForceRefreshProvider and fetches immediately.
    container.read(remoteConfigForceRefreshProvider.notifier).state++;
    container.invalidate(remoteLaunchConfigProvider);
    final third = await container.read(remoteLaunchConfigProvider.future);
    expect(third.latestAppVersion, '1.1.0');
    expect(fetchCount, 2);
  });

  test('ItemStoreFinder resolves everyday queries in Satu Mare locally with 0 Photon calls',
      () async {
    var osmCalls = 0;
    final mockClient = MockClient((_) async {
      osmCalls++;
      return http.Response('{}', 200);
    });

    final finder = ItemStoreFinder(
      httpClient: mockClient,
      enableLiveOsmFallback: true,
    );
    final bread = await finder.findNearestShopsForItem(
      query: 'paine',
      centerLatitude: 47.785258,
      centerLongitude: 22.872799,
    );
    expect(bread, isNotEmpty);
    expect(osmCalls, 0);
  });

  testWidgets('StoreScreen shows zero [APP-026] error in CDN mode and LegalScreen has zero raw bracket placeholders',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    final promo = Promotion(
      id: 'store-test-1',
      title: 'Lapte Zuzu',
      promoPrice: 6.49,
      regularPrice: 8.49,
      currency: 'RON',
      storeId: 'kaufland-sm-1',
      storeName: 'Kaufland Satu Mare',
      chainName: 'Kaufland',
      latitude: 47.785258,
      longitude: 22.872799,
      createdAt: DateTime.now().toUtc(),
    );
    await db.cachePromotions([promo.toCacheRow()]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          supabaseProvider.overrideWithValue(
            SupabaseClient(
              'https://promomap-local.supabase.co',
              'anon-placeholder',
              authOptions: const AuthClientOptions(autoRefreshToken: false),
            ),
          ),
        ],
        child: MaterialApp(home: StoreScreen(promotion: promo)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('[APP-026]'), findsNothing);
    expect(find.text('Kaufland Satu Mare'), findsWidgets);

    await tester.pumpWidget(const MaterialApp(home: LegalScreen()));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Operator & Consumer Redress (ANPC / SAL / EU)'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('[LEGAL ENTITY'), findsNothing);
    expect(find.textContaining('[CUI]'), findsNothing);
    expect(find.textContaining('ec.europa.eu/consumers/odr'), findsNothing);
    expect(find.textContaining('PromoMAPS România'), findsWidgets);
    expect(find.textContaining('dataprotection.ro'), findsWidgets);
  });

  test('AppDatabase chunks massive deletePromotionsByIds batches and indexes bounding-box queries',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    final nowIso = DateTime.utc(2026, 12, 17, 10, 0).toIso8601String();
    final smPromo = Promotion(
      id: '30000000-0000-4000-8000-000000000001',
      title: 'Lapte Satu Mare',
      promoPrice: 5.99,
      regularPrice: 7.99,
      currency: 'RON',
      chainName: 'Kaufland',
      storeName: 'Kaufland Satu Mare',
      latitude: 47.7852,
      longitude: 22.8727,
      createdAt: DateTime.parse(nowIso),
    );
    final bucPromo = Promotion(
      id: '30000000-0000-4000-8000-000000000002',
      title: 'Cafea Bucuresti',
      promoPrice: 19.99,
      regularPrice: 29.99,
      currency: 'RON',
      chainName: 'Lidl',
      storeName: 'Lidl Bucuresti',
      latitude: 44.4268,
      longitude: 26.1025,
      createdAt: DateTime.parse(nowIso),
    );
    await db.cachePromotions([smPromo.toCacheRow(), bucPromo.toCacheRow()]);

    // Bounding-box query around Satu Mare should ONLY return Satu Mare rows.
    final nearSm = await db.readCachedPromotionsInBounds(
      minLat: 47.5,
      maxLat: 48.0,
      minLng: 22.5,
      maxLng: 23.2,
    );
    expect(nearSm.length, 1);
    expect(nearSm.first['id'], smPromo.id);

    // Direct primary-key lookup should find Bucharest promo without full scan.
    final foundBuc = await db.readCachedPromotionById(bucPromo.id);
    expect(foundBuc?['title'], 'Cafea Bucuresti');

    // Deleting 35,000 IDs must succeed without hitting SQLite variable caps.
    final massiveBatch = List<String>.generate(
      35000,
      (i) => i == 0
          ? smPromo.id
          : 'deadbeef-0000-4000-8000-${i.toString().padLeft(12, '0')}',
    );
    final deleted = await db.deletePromotionsByIds(massiveBatch);
    expect(deleted, 1);
    final remainingIds = await db.readCachedPromotionIds();
    expect(remainingIds, [bucPromo.id]);
  });
}
