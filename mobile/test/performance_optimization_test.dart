import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/app_theme.dart';
import 'package:local_promotions/core/design_components.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/features/map/map_adapter.dart';
import 'package:local_promotions/features/map/map_screen.dart';
import 'package:local_promotions/features/promotions/promotion_card.dart';
import 'package:local_promotions/features/promotions/promotion_category.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _CountingMapAdapter implements PromotionMapAdapter {
  int buildCount = 0;

  @override
  Future<void> moveTo(MapCoordinate coordinate, {int? radiusMeters}) async {}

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
    buildCount++;
    return const SizedBox.expand(child: ColoredBox(color: Color(0xFFE9F2F8)));
  }
}

void main() {
  test('MapCoordinate implements value equality to avoid redundant map refreshes',
      () {
    const a = MapCoordinate(47.785258, 22.872799);
    const b = MapCoordinate(47.785258, 22.872799);
    const c = MapCoordinate(47.790000, 22.872799);
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a, isNot(equals(c)));
  });

  testWidgets(
      'Dragging MapScreen bottom sheet does not rebuild MapScreen or MapLibre adapter',
      (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    final client = SupabaseClient(
      'http://127.0.0.1:1',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final adapter = _CountingMapAdapter();

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          supabaseProvider.overrideWithValue(client),
          appDatabaseProvider.overrideWithValue(db),
          mapAdapterProvider.overrideWithValue(adapter),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const MapScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    final buildsBeforeDrag = adapter.buildCount;
    expect(buildsBeforeDrag, greaterThan(0));

    // Drag the bottom sheet up and down multiple times — ValueNotifier isolation
    // must keep MapScreen & MapLibre adapter at 0 extra rebuilds during the drag.
    final sheetHandle = find.text('Worth a look');
    expect(sheetHandle, findsOneWidget);
    await tester.drag(sheetHandle, const Offset(0, -140));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.dragFrom(const Offset(195, 500), const Offset(0, 120));
    await tester.pump(const Duration(milliseconds: 100));

    expect(adapter.buildCount, equals(buildsBeforeDrag));
    // Verify RepaintBoundary layers isolate the map, header, and sheet.
    expect(find.byType(RepaintBoundary), findsAtLeastNWidgets(4));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
    await db.close();
  });

  testWidgets(
      'PromoStorePinWidget avoids GPU saveLayer Opacity widget and PromotionCard uses RepaintBoundary + low-RAM cacheWidth',
      (tester) async {
    final promo = Promotion(
      id: 'perf-1',
      title: 'Persil Discs 42 buc',
      product: 'Persil Discs',
      promoPrice: 39.99,
      regularPrice: 84.99,
      currency: 'RON',
      discountPercent: 52.95,
      imageUrl: 'https://kaufland.media.schwarz/is/image/schwarz/20928229_P',
      createdAt: DateTime.utc(2026, 11, 23),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Column(
            children: [
              const PromoStorePinWidget(
                storeName: 'Kaufland Satu Mare',
                activePromotionCount: 6,
                category: PromotionCategory.groceries,
                dimmed: true,
              ),
              PromotionCard(
                promotion: promo,
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    // No Opacity widget (avoids GPU saveLayer allocation on low-end devices).
    expect(find.byType(Opacity), findsNothing);
    // PromotionCard is isolated in a RepaintBoundary.
    expect(
      find.descendant(
        of: find.byType(PromotionCard),
        matching: find.byType(RepaintBoundary),
      ),
      findsOneWidget,
    );
    final img = tester.widget<Image>(find.byType(Image));
    expect(img.filterQuality, FilterQuality.low);
    expect(img.image, isA<ResizeImage>());
    expect((img.image as ResizeImage).width, lessThanOrEqualTo(120));
  });
}
