import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:local_promotions/app.dart';
import 'package:local_promotions/core/launch_config.dart';
import 'package:local_promotions/core/location_service.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/item_store_finder.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/features/map/map_adapter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('matchesSearchQuery handles Romanian diacritics and bilingual synonyms',
      () {
    expect(matchesSearchQuery('Lămâi netratate 500g', 'lamai'), isTrue);
    expect(matchesSearchQuery('Spată de porc fără os 1 kg', 'spata'), isTrue);
    expect(matchesSearchQuery('Zuzu Lapte 1L', 'milk'), isTrue);
    expect(matchesSearchQuery('Jacobs Cafea boabe 1 kg', 'coffee'), isTrue);
    expect(matchesSearchQuery('Perlenbacher Bere blondă', 'beer'), isTrue);
    expect(matchesSearchQuery('Persil Discs 42 buc', 'paracetamol'), isFalse);
  });

  test('finds nearest verified shop for non-sale items across all categories',
      () async {
    final finder = ItemStoreFinder(enableLiveOsmFallback: false);
    // Satu Mare city center (Str. Careiului / Micro 14)
    const lat = 47.785258;
    const lng = 22.872799;

    final pharmacy = await finder.findNearestShopsForItem(
      query: 'paracetamol',
      centerLatitude: lat,
      centerLongitude: lng,
    );
    expect(pharmacy, isNotEmpty);
    expect(pharmacy.first.isNearest, isTrue);
    expect(pharmacy.first.store.shopType, 'pharmacy');
    expect(pharmacy.first.distanceMeters, lessThan(2000));
    for (var i = 1; i < pharmacy.length; i++) {
      expect(
        pharmacy[i].distanceMeters,
        greaterThanOrEqualTo(pharmacy[i - 1].distanceMeters),
      );
    }

    final electronics = await finder.findNearestShopsForItem(
      query: 'cablu usb-c',
      centerLatitude: lat,
      centerLongitude: lng,
    );
    expect(electronics, isNotEmpty);
    expect(electronics.first.store.shopType, 'electronics');
    expect(electronics.first.store.chainName, 'Altex');

    final diy = await finder.findNearestShopsForItem(
      query: 'bormasina',
      centerLatitude: lat,
      centerLongitude: lng,
    );
    expect(diy, isNotEmpty);
    expect(diy.first.store.shopType, 'doityourself');
    expect(diy.first.store.chainName, 'Dedeman');

    final grocery = await finder.findNearestShopsForItem(
      query: 'nutella',
      centerLatitude: lat,
      centerLongitude: lng,
    );
    expect(grocery, isNotEmpty);
    expect(grocery.first.store.shopType, 'supermarket');
    expect(grocery.first.distanceMeters, lessThan(1500));

    final pet = await finder.findNearestShopsForItem(
      query: 'hrana pisici',
      centerLatitude: lat,
      centerLongitude: lng,
    );
    expect(pet, isNotEmpty);
    expect(pet.first.store.shopType, 'pet');
    expect(pet.first.store.chainName, 'Animax');

    // Arbitrary specific item not explicitly listed in catalog still resolves.
    final custom = await finder.findNearestShopsForItem(
      query: 'sirop de tuse pentru copii',
      centerLatitude: lat,
      centerLongitude: lng,
    );
    expect(custom, isNotEmpty);
    expect(custom.first.store.shopType, 'pharmacy');
  });

  test('falls back to live OSM Photon with privacy-snapped coordinates outside bundled cities',
      () async {
    Uri? capturedUri;
    final mockClient = MockClient((request) async {
      capturedUri = request.url;
      return http.Response(
        jsonEncode({
          'type': 'FeatureCollection',
          'features': [
            {
              'type': 'Feature',
              'properties': {
                'osm_type': 'N',
                'osm_id': 999001,
                'osm_key': 'amenity',
                'osm_value': 'pharmacy',
                'name': 'Farmacia Tei',
                'street': 'Bulevardul Lacul Tei',
                'housenumber': '69',
                'city': 'București',
              },
              'geometry': {
                'type': 'Point',
                'coordinates': [26.1155, 44.4581],
              },
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final finder = ItemStoreFinder(
      httpClient: mockClient,
      enableLiveOsmFallback: true,
    );
    // Exact coordinates in Bucharest should be snapped (~500m grid) before HTTP call.
    final matches = await finder.findNearestShopsForItem(
      query: 'ibuprofen',
      centerLatitude: 44.4581234,
      centerLongitude: 26.1155678,
    );

    expect(capturedUri, isNotNull);
    expect(capturedUri!.host, 'photon.komoot.io');
    expect(capturedUri!.queryParameters['lat'], isNot('44.4581234'));
    expect(capturedUri!.queryParameters['lon'], isNot('26.1155678'));
    expect(matches, isNotEmpty);
    expect(matches.first.store.name, 'Farmacia Tei');
    expect(matches.first.store.address, contains('Bulevardul Lacul Tei 69'));
    expect(matches.first.isNearest, isTrue);
  });

  testWidgets(
      'searching a non-sale item shows nearest shop and Show on map pins and previews it',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    final supabase = SupabaseClient(
      'http://127.0.0.1:1',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(database.close);
    await database.initialize();

    final mapAdapter = _RecordingMapAdapter();
    final fakeLocation = _FixedLocationService(
      const MapCoordinate(47.785258, 22.872799),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          supabaseProvider.overrideWithValue(supabase),
          launchConfigProvider.overrideWithValue(
            const LaunchConfig(
              city: 'Satu Mare',
              country: 'Romania',
              latitude: 47.785258,
              longitude: 22.872799,
              maxSearchRadiusKm: 50,
              chains: ['Lidl', 'Kaufland', 'Auchan'],
            ),
          ),
          mapAdapterProvider.overrideWithValue(mapAdapter),
          deviceLocationServiceProvider.overrideWithValue(fakeLocation),
          itemStoreFinderProvider.overrideWithValue(
            ItemStoreFinder(enableLiveOsmFallback: false),
          ),
        ],
        child: const MediaQuery(
          data: MediaQueryData(size: Size(412, 915)),
          child: PromotionsApp(initialLocation: '/'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    // Go to Search tab and search for an item that is NOT on sale.
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'paracetamol');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('No active sale for "paracetamol" right now.'),
      findsOneWidget,
    );
    expect(find.text('Nearest shop'), findsOneWidget);
    expect(find.text('Not on sale · Regular stock'), findsWidgets);

    // Tap "Show on map" on the nearest pharmacy card.
    await tester.tap(find.text('Show on map').first);
    await tester.pumpAndSettle();

    // Map moves to the nearest shop and displays the compact map preview card.
    expect(mapAdapter.lastMovedTo, isNotNull);
    expect(
      find.byKey(const ValueKey('map-pin-preview-card')),
      findsOneWidget,
    );
    expect(find.text('Not on sale · Regular stock'), findsOneWidget);
    expect(find.text('Navigate'), findsOneWidget);
  });
}

class _FixedLocationService implements DeviceLocationService {
  _FixedLocationService(this.coordinate);
  final MapCoordinate coordinate;

  @override
  Future<bool> isServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<MapCoordinate?> getCurrentLocation() async => coordinate;

  @override
  Stream<MapCoordinate> watchLocation({int distanceFilterMeters = 50}) =>
      const Stream.empty();
}

class _RecordingMapAdapter implements PromotionMapAdapter {
  MapCoordinate? lastMovedTo;
  List<Promotion> latestPromotions = const [];

  @override
  Future<void> moveTo(MapCoordinate coordinate, {int? radiusMeters}) async {
    lastMovedTo = coordinate;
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
    latestPromotions = promotions;
    return ColoredBox(
      color: const Color(0xFFE7F2EE),
      child: Center(
        child: promotions.isEmpty
            ? const SizedBox.shrink()
            : ElevatedButton(
                key: const ValueKey('test-map-promotion-pin'),
                onPressed: () => onPromotionTap(promotions.first),
                child: Text(promotions.first.title),
              ),
      ),
    );
  }
}
