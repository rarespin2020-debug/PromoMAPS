import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_promotions/app.dart';
import 'package:local_promotions/core/launch_config.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/live_catalog_sync.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/data/repositories/promotion_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('LiveCatalogSyncService applies status changes, removals, additions, and 304 ETag without an app update',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    final supabase = SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-placeholder',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final now = DateTime.utc(2026, 11, 23, 8, 0);

    // Initial cached state: sale-a (19.99) and sale-b (active)
    await db.cachePromotions([
      Promotion(
        id: '30000000-0000-4000-8000-000000000001',
        title: 'Cafea Boabe 1kg',
        promoPrice: 19.99,
        regularPrice: 29.99,
        currency: 'RON',
        sourceUrl: 'https://www.kaufland.ro/oferte.html',
        storeName: 'Kaufland Satu Mare',
        chainName: 'Kaufland',
        latitude: 47.785258,
        longitude: 22.872799,
        createdAt: now,
        validFrom: DateTime.utc(2026, 11, 22),
        validTo: DateTime.utc(2026, 11, 28),
        lastVerifiedAt: now,
      ).toCacheRow(),
      Promotion(
        id: '30000000-0000-4000-8000-000000000002',
        title: 'Pâine Promo',
        promoPrice: 3.99,
        regularPrice: 5.99,
        currency: 'RON',
        sourceUrl: 'https://www.lidl.ro',
        storeName: 'Lidl Satu Mare',
        chainName: 'Lidl',
        latitude: 47.784892,
        longitude: 22.866692,
        createdAt: now,
        validFrom: DateTime.utc(2026, 11, 22),
        validTo: DateTime.utc(2026, 11, 28),
        lastVerifiedAt: now,
      ).toCacheRow(),
    ]);

    var callCount = 0;
    String? receivedIfNoneMatch;
    final mockClient = MockClient((request) async {
      callCount++;
      receivedIfNoneMatch = request.headers['If-None-Match'];
      if (receivedIfNoneMatch == '"v2-etag"') {
        return http.Response('', 304);
      }
      return http.Response(
        jsonEncode({
          'schema_version': 2,
          'catalog_version': '20261123-v2',
          'generated_at': now.toIso8601String(),
          'revoked_ids': const [],
          'promotions': [
            {
              // Price changed on sale-a
              'id': '30000000-0000-4000-8000-000000000001',
              'title': 'Cafea Boabe 1kg',
              'status': 'active',
              'promo_price': 14.99,
              'regular_price': 29.99,
              'currency': 'RON',
              'discount_pct': 50.02,
              'source_url': 'https://www.kaufland.ro/oferte.html',
              'store_name': 'Kaufland Satu Mare',
              'chain_name': 'Kaufland',
              'latitude': 47.785258,
              'longitude': 22.872799,
              'valid_from': '2026-11-22',
              'valid_to': '2026-11-28',
              'last_verified_at': now.toIso8601String(),
            },
            {
              // sale-b status changed to paused -> must be removed!
              'id': '30000000-0000-4000-8000-000000000002',
              'title': 'Pâine Promo',
              'status': 'paused',
              'promo_price': 3.99,
              'regular_price': 5.99,
              'currency': 'RON',
              'source_url': 'https://www.lidl.ro',
              'store_name': 'Lidl Satu Mare',
              'chain_name': 'Lidl',
              'latitude': 47.784892,
              'longitude': 22.866692,
              'valid_from': '2026-11-22',
              'valid_to': '2026-11-28',
              'last_verified_at': now.toIso8601String(),
            },
            {
              // Brand new active sale-c added over the air
              'id': '30000000-0000-4000-8000-000000000003',
              'title': 'Banane Calitatea I 1kg',
              'status': 'active',
              'promo_price': 4.99,
              'regular_price': 7.49,
              'currency': 'RON',
              'discount_pct': 33.38,
              'source_url': 'https://www.lidl.ro',
              'store_name': 'Lidl Satu Mare',
              'chain_name': 'Lidl',
              'latitude': 47.784892,
              'longitude': 22.866692,
              'valid_from': '2026-11-23',
              'valid_to': '2026-11-29',
              'last_verified_at': now.toIso8601String(),
            },
          ],
        }),
        200,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'etag': '"v2-etag"',
        },
      );
    });

    final syncService = LiveCatalogSyncService(
      db,
      supabase,
      httpClient: mockClient,
      liveCatalogUri: Uri.parse('https://promomap.ro/catalog/promotions.json'),
      now: () => now,
    );

    final first = await syncService.sync();
    expect(first.updated, isTrue);
    expect(first.activeCount, 2);
    expect(first.removedCount, 1);
    expect(first.catalogVersion, '20261123-v2');

    final cached = (await db.readCachedPromotions())
        .map(Promotion.fromCache)
        .toList();
    expect(
      cached.map((p) => p.id).toSet(),
      {
        '30000000-0000-4000-8000-000000000001',
        '30000000-0000-4000-8000-000000000003',
      },
    );
    final updatedCoffee = cached.firstWhere(
      (p) => p.id == '30000000-0000-4000-8000-000000000001',
    );
    expect(updatedCoffee.promoPrice, 14.99);

    // Second sync sends If-None-Match ETag and gets fast 304 Not Modified
    final second = await syncService.sync();
    expect(callCount, 2);
    expect(receivedIfNoneMatch, '"v2-etag"');
    expect(second.notModified, isTrue);
    expect(second.updated, isFalse);
  });

  test('LaunchConfig detects recommended vs mandatory app updates accurately', () {
    expect(LaunchConfig.isUpdateAvailable('1.0.0', '1.1.0'), isTrue);
    expect(LaunchConfig.isUpdateAvailable('1.0.0', '1.0.1'), isTrue);
    expect(LaunchConfig.isUpdateAvailable('1.1.0', '1.1.0'), isFalse);
    expect(LaunchConfig.isUpdateAvailable('1.2.0', '1.1.0'), isFalse);
    expect(LaunchConfig.isVersionSupported('1.0.0', '2.0.0'), isFalse);
    expect(LaunchConfig.isVersionSupported('1.0.0', '1.0.0'), isTrue);
  });

  testWidgets('App shows dismissible update notification banner when latest_app_version is newer',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    final supabase = SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-placeholder',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final mockConfigClient = MockClient((_) async => http.Response(
          jsonEncode({
            'min_app_version': '1.0.0',
            'latest_app_version': '1.2.0',
            'update_message': 'Faster map & new Satu Mare offers.',
            'android_update_url': 'https://promomap.ro/#download',
          }),
          200,
        ));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          supabaseProvider.overrideWithValue(supabase),
          remoteConfigHttpClientProvider.overrideWithValue(mockConfigClient),
        ],
        child: const PromotionsApp(initialLocation: '/about'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('app-update-banner')), findsOneWidget);
    expect(find.textContaining('Update v1.2.0'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);

    await tester.tap(find.text('Later'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('app-update-banner')), findsNothing);
  });

  testWidgets('App shows mandatory update screen with button when min_app_version exceeds installed version',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    final supabase = SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-placeholder',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final mockConfigClient = MockClient((_) async => http.Response(
          jsonEncode({
            'min_app_version': '2.0.0',
            'latest_app_version': '2.0.0',
            'update_message': 'Security and map upgrade required.',
            'android_update_url': 'https://promomap.ro/#download',
          }),
          200,
        ));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          supabaseProvider.overrideWithValue(supabase),
          remoteConfigHttpClientProvider.overrideWithValue(mockConfigClient),
        ],
        child: const PromotionsApp(initialLocation: '/about'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('mandatory-update-screen')), findsOneWidget);
    expect(find.text('Update PromoMAPS to continue'), findsOneWidget);
    expect(find.text('Update PromoMAPS now'), findsOneWidget);
  });

  test('PromotionRepository enforces remote disabledChainIds kill switch immediately', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    final supabase = SupabaseClient(
      'https://promomap-local.supabase.co',
      'anon-placeholder',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final now = DateTime.utc(2026, 12, 14);
    await db.cachePromotions([
      Promotion(
        id: 'kill-1',
        title: 'Kaufland Milk',
        product: 'Milk',
        promoPrice: 5.0,
        regularPrice: 8.0,
        currency: 'RON',
        category: 'groceries',
        chainId: 'chain-kaufland',
        chainName: 'Kaufland',
        storeId: 'store-k',
        storeName: 'Kaufland Satu Mare',
        latitude: 47.7852,
        longitude: 22.8727,
        createdAt: now,
        validFrom: DateTime.utc(2026, 12, 12),
        validTo: DateTime.utc(2026, 12, 20),
        lastVerifiedAt: now,
        sourceUrl: 'https://www.kaufland.ro/',
      ).toCacheRow(),
      Promotion(
        id: 'keep-2',
        title: 'Lidl Bread',
        product: 'Bread',
        promoPrice: 4.0,
        regularPrice: 6.0,
        currency: 'RON',
        category: 'groceries',
        chainId: 'chain-lidl',
        chainName: 'Lidl',
        storeId: 'store-l',
        storeName: 'Lidl Satu Mare',
        latitude: 47.7852,
        longitude: 22.8727,
        createdAt: now,
        validFrom: DateTime.utc(2026, 12, 12),
        validTo: DateTime.utc(2026, 12, 20),
        lastVerifiedAt: now,
        sourceUrl: 'https://www.lidl.ro/',
      ).toCacheRow(),
    ]);

    final repo = PromotionRepository(
      supabase,
      db,
      now: () => now,
      hasRemoteBackend: false,
      disabledChainIds: const {'chain-kaufland'},
    );
    final killed = await repo.findPromotionById('kill-1');
    final kept = await repo.findPromotionById('keep-2');
    final chains = await repo.chains();
    expect(killed, isNull);
    expect(kept?.id, 'keep-2');
    expect(chains.map((c) => c['id']), equals(['chain-lidl']));
  });
}
