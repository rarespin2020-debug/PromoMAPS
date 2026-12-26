import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:local_promotions/app.dart';
import 'package:local_promotions/core/launch_config.dart';
import 'package:local_promotions/core/location_service.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/features/map/map_adapter.dart';
import 'package:local_promotions/features/promotions/promotion_detail_screen.dart';
import 'package:local_promotions/features/promotions/store_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets(
      'map promotion shows compact map preview keeping map visible and opens details on demand',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final supabase = SupabaseClient(
      'http://127.0.0.1:1',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(database.close);
    await database.initialize();
    await database.cachePromotions([
      Promotion(
        id: 'coffee-offer',
        title: 'Coffee offer',
        product: 'Ground coffee',
        promoPrice: 19.99,
        regularPrice: 29.99,
        currency: 'RON',
        sourceUrl: 'https://www.lidl.ro/cataloage',
        storeId: 'store-1',
        storeName: 'Lidl Satu Mare',
        createdAt: DateTime.now().toUtc(),
        latitude: 51.5072,
        longitude: -0.1276,
      ).toCacheRow(),
      Promotion(
        id: 'butter-offer',
        title: 'Butter offer',
        product: 'Butter 250g',
        promoPrice: 9.99,
        regularPrice: 14.99,
        currency: 'RON',
        sourceUrl: 'https://www.lidl.ro/cataloage',
        storeId: 'store-1',
        storeName: 'Lidl Satu Mare',
        createdAt: DateTime.now().toUtc(),
        latitude: 51.5072,
        longitude: -0.1276,
      ).toCacheRow(),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          supabaseProvider.overrideWithValue(supabase),
          mapAdapterProvider.overrideWithValue(_TestPromotionMapAdapter()),
        ],
        child: const MediaQuery(
          data: MediaQueryData(size: Size(412, 915)),
          child: PromotionsApp(initialLocation: '/'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    // Idle map shows ONLY the Liquid Glass search bar at the top (no clutter rows)
    expect(find.byKey(const ValueKey('map-top-search-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('map-search-overlay-tray')), findsNothing);
    expect(find.text('Worth a look'), findsOneWidget);
    expect(find.text('My area'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'Explore',
      ),
      findsOneWidget,
    );

    // Tapping the top search bar reveals Cities & Categories cleanly without overlapping bottom tabs
    await tester.tap(find.byKey(const ValueKey('map-top-search-bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-search-overlay-tray')), findsOneWidget);
    expect(find.text('CITIES'), findsOneWidget);
    expect(find.text('CATEGORIES'), findsOneWidget);
    await tester.tap(find.byTooltip('Close search menu').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-search-overlay-tray')), findsNothing);

    final mapPin = find.byKey(const ValueKey('test-map-promotion-pin'));
    expect(mapPin, findsOneWidget);
    await tester.tap(mapPin);
    await tester.pumpAndSettle();

    // Tapping a dot shows the compact preview card while keeping the map & dot visible above.
    final previewCard = find.byKey(const ValueKey('map-pin-preview-card'));
    expect(previewCard, findsOneWidget);
    expect(find.byType(PromotionDetailScreen), findsNothing);
    expect(find.text('lidl.ro · flyer'), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);

    final previewRect = tester.getRect(previewCard);
    final dockRect = tester.getRect(find.text('Explore'));
    expect(previewRect.height, lessThanOrEqualTo(310));
    expect(previewRect.top, greaterThan(260));
    expect(previewRect.bottom, lessThanOrEqualTo(dockRect.top));

    // Step through clustered offers on the same dot.
    await tester.tap(find.byTooltip('Next offer at store'));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);

    // Open full details from the compact map preview card.
    await tester.tap(find.text('Full details'));
    await tester.pumpAndSettle();

    expect(find.byType(PromotionDetailScreen), findsOneWidget);
    expect(find.text('Promotion details'), findsOneWidget);
  });

  testWidgets(
      'top map header clears status bar and bottom tabs never intersect sheet or panels',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final supabase = SupabaseClient(
      'http://127.0.0.1:1',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(database.close);
    await database.initialize();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          supabaseProvider.overrideWithValue(supabase),
          mapAdapterProvider.overrideWithValue(_TestPromotionMapAdapter()),
        ],
        child: const MediaQuery(
          data: MediaQueryData(
            size: Size(412, 915),
            padding: EdgeInsets.only(top: 48, bottom: 24),
          ),
          child: PromotionsApp(initialLocation: '/'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    final headerRect =
        tester.getRect(find.byKey(const ValueKey('map-top-search-bar')));
    expect(headerRect.top, greaterThanOrEqualTo(48.0));

    final myAreaRect = tester.getRect(find.text('My area'));
    final dockExploreRect = tester.getRect(find.text('Explore'));
    expect(myAreaRect.bottom, lessThanOrEqualTo(dockExploreRect.top));

    final sheetTitleRect = tester.getRect(find.text('Worth a look'));
    expect(sheetTitleRect.top, greaterThanOrEqualTo(myAreaRect.bottom));
    expect(sheetTitleRect.bottom, lessThanOrEqualTo(dockExploreRect.top));

    // Switch to Basket tab and verify panel stops strictly above the tabs bar.
    await tester.tap(find.text('Basket'));
    await tester.pumpAndSettle();

    final basketHeaderRect = tester.getRect(find.text('Smart Grocery Basket'));
    expect(basketHeaderRect.top, greaterThanOrEqualTo(48.0));

    final basketListRect = tester.getRect(find.byType(ListView).last);
    expect(basketListRect.bottom, lessThanOrEqualTo(dockExploreRect.top));
  });

  testWidgets('range meter filters strictly by distance and updates map radius',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final supabase = SupabaseClient(
      'https://example.supabase.co',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(database.close);
    await database.initialize();

    await database.cachePromotions([
      Promotion(
        id: 'deal-500m',
        title: 'Near 400m Promo',
        product: 'Unt 200g',
        storeName: 'Store A',
        createdAt: DateTime.now().toUtc(),
        latitude: 47.785258,
        longitude: 22.876,
      ).toCacheRow(),
      Promotion(
        id: 'deal-2km',
        title: 'Medium 2.1km Promo',
        product: 'Cafea 500g',
        storeName: 'Store B',
        createdAt: DateTime.now().toUtc(),
        latitude: 47.804,
        longitude: 22.872799,
      ).toCacheRow(),
    ]);

    final mapAdapter = _TestPromotionMapAdapter();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          supabaseProvider.overrideWithValue(supabase),
          mapAdapterProvider.overrideWithValue(mapAdapter),
          launchConfigProvider.overrideWithValue(
            const LaunchConfig(
              city: 'Satu Mare',
              country: 'Romania',
              latitude: 47.785258,
              longitude: 22.872799,
              chains: ['Kaufland', 'Lidl'],
              maxSearchRadiusKm: 50,
            ),
          ),
        ],
        child: const MediaQuery(
          data: MediaQueryData(size: Size(412, 915)),
          child: PromotionsApp(initialLocation: '/'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    // Drag up the collapsed deals drawer so deal cards are visible
    await tester.drag(find.text('Worth a look'), const Offset(0, -320));
    await tester.pumpAndSettle();

    expect(find.text('Near 400m Promo'), findsOneWidget);
    expect(find.text('2 deals'), findsOneWidget);
    expect(find.text('3 km around your map'), findsOneWidget);
    expect(mapAdapter.lastBuiltRadiusMeters, 3000);

    // Tap the top search bar to reveal the range meter pill inside the Liquid Glass tray.
    await tester.tap(find.byKey(const ValueKey('map-top-search-bar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-range-meter-button')));
    await tester.pumpAndSettle();

    expect(find.text('Search range'), findsOneWidget);
    expect(find.text('2 deals across 2 stores within 3 km'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '1 km'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(mapAdapter.lastMovedRadiusMeters, 1000);
    expect(mapAdapter.lastBuiltRadiusMeters, 1000);
    expect(find.text('1 deal'), findsOneWidget);
    expect(find.text('1 km around your map'), findsOneWidget);
    await tester.drag(find.text('Worth a look'), const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(find.text('Near 400m Promo'), findsOneWidget);

    // Widen back to 3 km via range slider + Apply button -> both deals return.
    await tester.tap(find.byKey(const ValueKey('map-top-search-bar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('map-range-meter-button')));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ChoiceChip, '3 km'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(mapAdapter.lastMovedRadiusMeters, 3000);
    expect(find.text('2 deals'), findsOneWidget);
  });

  testWidgets('defaults to My area and auto-updates map and deals as user moves',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final supabase = SupabaseClient(
      'https://example.supabase.co',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(database.close);
    await database.initialize();

    await database.cachePromotions([
      Promotion(
        id: 'sm-deal',
        title: 'Satu Mare Promo',
        product: 'Unt 200g',
        storeName: 'Store SM',
        createdAt: DateTime.now().toUtc(),
        latitude: 47.785258,
        longitude: 22.873,
      ).toCacheRow(),
      Promotion(
        id: 'bm-deal',
        title: 'Baia Mare Promo',
        product: 'Cafea 500g',
        storeName: 'Store BM',
        createdAt: DateTime.now().toUtc(),
        latitude: 47.650509,
        longitude: 23.557,
      ).toCacheRow(),
    ]);

    final locationController = StreamController<MapCoordinate>.broadcast();
    addTearDown(locationController.close);
    final fakeLocation = _FakeDeviceLocationService(
      initial: const MapCoordinate(47.785258, 22.872799),
      stream: locationController.stream,
    );
    final mapAdapter = _TestPromotionMapAdapter();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          supabaseProvider.overrideWithValue(supabase),
          mapAdapterProvider.overrideWithValue(mapAdapter),
          deviceLocationServiceProvider.overrideWithValue(fakeLocation),
        ],
        child: const MediaQuery(
          data: MediaQueryData(size: Size(412, 915)),
          child: PromotionsApp(initialLocation: '/'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(find.textContaining('My area'), findsAtLeastNWidgets(1));
    await tester.drag(find.text('Worth a look'), const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(find.text('Satu Mare Promo'), findsOneWidget);
    expect(find.text('Baia Mare Promo'), findsNothing);
    expect(mapAdapter.lastMovedCoordinate?.latitude, closeTo(47.785258, 0.001));

    // User moves ~52 km to Baia Mare -> map & deals auto-update without taps.
    locationController.add(const MapCoordinate(47.650509, 23.556877));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(mapAdapter.lastMovedCoordinate?.latitude, closeTo(47.650509, 0.001));
    expect(mapAdapter.lastBuiltUserLocation?.latitude, closeTo(47.650509, 0.001));
    expect(find.text('Baia Mare Promo'), findsOneWidget);
    expect(find.text('Satu Mare Promo'), findsNothing);
  });

  testWidgets(
      'search suggestions and map toggle, saved watching tab, filter live count, and RO language switch work',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final supabase = SupabaseClient(
      'http://127.0.0.1:1',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(database.close);
    await database.initialize();
    await database.writePreference('onboarding_complete', 'true');
    await database.cachePromotions([
      Promotion(
        id: 'cafea-1',
        title: 'Cafea Boabe 1kg',
        product: 'Cafea Boabe 1kg',
        category: 'groceries',
        chainName: 'Lidl',
        storeId: 'store-lidl',
        storeName: 'Lidl Satu Mare',
        promoPrice: 29.99,
        regularPrice: 44.99,
        discountPercent: 33,
        currency: 'RON',
        createdAt: DateTime.now().toUtc(),
        latitude: 47.7853,
        longitude: 22.8728,
      ).toCacheRow(),
    ]);

    final fakeLocation = _FakeDeviceLocationService(
      initial: const MapCoordinate(47.785258, 22.872799),
      stream: const Stream<MapCoordinate>.empty(),
    );
    final mapAdapter = _TestPromotionMapAdapter();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          supabaseProvider.overrideWithValue(supabase),
          mapAdapterProvider.overrideWithValue(mapAdapter),
          deviceLocationServiceProvider.overrideWithValue(fakeLocation),
        ],
        child: const MediaQuery(
          data: MediaQueryData(size: Size(412, 915)),
          child: PromotionsApp(initialLocation: '/'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    // Open search tray, then filter sheet and verify live match count button.
    await tester.tap(find.byKey(const ValueKey('map-top-search-bar')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Show 1 deal'), findsOneWidget);
    await tester.tap(find.text('Show 1 deal'));
    await tester.pumpAndSettle();

    // Switch to Search tab: check suggestion chips and List/Map toggle.
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(find.text('Cafea'), findsOneWidget);
    expect(find.text('Unt'), findsOneWidget);
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ClipRRect),
        matching: find.byKey(const ValueKey('test-map-promotion-pin')),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();

    // Switch to Saved tab: verify Saved & Watching tabs + daily cap note.
    await tester.tap(find.text('Saved').last);
    await tester.pumpAndSettle();
    expect(find.text('Watching'), findsOneWidget);
    await tester.tap(find.text('Watching'));
    await tester.pumpAndSettle();
    expect(find.textContaining('at most 1 alert per day'), findsOneWidget);

    // Switch to Settings tab and toggle Language EN -> RO.
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Română').last);
    await tester.pumpAndSettle();

    expect(find.text('Hartă'), findsOneWidget);
    expect(find.text('Setări'), findsOneWidget);
  });

  testWidgets('StoreScreen displays chain initial, open status, and category chips',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final supabase = SupabaseClient(
      'http://127.0.0.1:1',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(database.close);
    await database.initialize();

    final basePromo = Promotion(
      id: 'lidl-unt',
      title: 'Unt 82%',
      product: 'Unt 82%',
      category: 'groceries',
      chainId: 'chain-lidl',
      chainName: 'Lidl',
      storeId: 'store-lidl-1',
      storeName: 'Lidl Dorobanților',
      openingHours: const {'mon-sat': '07:00-22:00'},
      promoPrice: 9.99,
      currency: 'RON',
      createdAt: DateTime.now().toUtc(),
      latitude: 47.7853,
      longitude: 22.8728,
    );
    await database.cachePromotions([
      basePromo.toCacheRow(),
      Promotion(
        id: 'lidl-toaster',
        title: 'Toaster 900W',
        product: 'Toaster 900W',
        category: 'electronics',
        chainId: 'chain-lidl',
        chainName: 'Lidl',
        storeId: 'store-lidl-1',
        storeName: 'Lidl Dorobanților',
        promoPrice: 99.99,
        currency: 'RON',
        createdAt: DateTime.now().toUtc(),
        latitude: 47.7853,
        longitude: 22.8728,
      ).toCacheRow(),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          supabaseProvider.overrideWithValue(supabase),
        ],
        child: MediaQuery(
          data: const MediaQueryData(size: Size(412, 915)),
          child: MaterialApp(
            home: StoreScreen(promotion: basePromo),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('L'), findsOneWidget);
    expect(find.text('Open now'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('Unt 82%'), findsAtLeastNWidgets(1));
    expect(find.text('Toaster 900W'), findsAtLeastNWidgets(1));

    await tester.tap(find.text('Electronics'));
    await tester.pumpAndSettle();
    expect(find.text('Toaster 900W'), findsAtLeastNWidgets(1));
    expect(find.text('Unt 82%'), findsNothing);
  });
}

class _FakeDeviceLocationService implements DeviceLocationService {
  _FakeDeviceLocationService({required this.initial, required this.stream});

  final MapCoordinate initial;
  final Stream<MapCoordinate> stream;

  @override
  Future<bool> isServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<MapCoordinate?> getCurrentLocation() async => initial;

  @override
  Stream<MapCoordinate> watchLocation({int distanceFilterMeters = 50}) =>
      stream;
}

class _TestPromotionMapAdapter implements PromotionMapAdapter {
  int? lastMovedRadiusMeters;
  int? lastBuiltRadiusMeters;
  MapCoordinate? lastMovedCoordinate;
  MapCoordinate? lastBuiltRangeCenter;
  MapCoordinate? lastBuiltUserLocation;

  @override
  Future<void> moveTo(MapCoordinate coordinate, {int? radiusMeters}) async {
    lastMovedCoordinate = coordinate;
    lastMovedRadiusMeters = radiusMeters;
  }

  @override
  Widget build({
    required MapCoordinate initialCenter,
    required List<Promotion> promotions,
    required String? selectedPromotionId,
    required MapCoordinate? userLocation,
    MapCoordinate? rangeCenter,
    int? radiusMeters,
    required ValueChanged<MapViewport> onViewportChanged,
    required ValueChanged<Promotion> onPromotionTap,
  }) {
    lastBuiltRadiusMeters = radiusMeters;
    lastBuiltRangeCenter = rangeCenter;
    lastBuiltUserLocation = userLocation;
    if (promotions.isEmpty) return const ColoredBox(color: Colors.transparent);
    return Align(
      alignment: Alignment.center,
      child: ElevatedButton(
        key: const ValueKey('test-map-promotion-pin'),
        onPressed: () => onPromotionTap(promotions.first),
        child: const Text('Open map promotion'),
      ),
    );
  }
}
