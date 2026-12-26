import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/app_theme.dart';
import 'package:local_promotions/core/design_components.dart';
import 'package:local_promotions/core/design_tokens.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/data/repositories/promotion_repository.dart';
import 'package:local_promotions/features/design_system/widget_catalog_screen.dart';
import 'package:local_promotions/features/promotions/promotion_card.dart';
import 'package:local_promotions/features/promotions/promotion_category.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('DesignTokens meet WCAG AA contrast in both light and dark themes', () {
    // Light theme body text >= 4.5:1
    expect(
      DesignTokens.contrastRatio(
        DesignTokens.inkLight,
        DesignTokens.neutral50,
      ),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      DesignTokens.contrastRatio(
        DesignTokens.mutedInkLight,
        DesignTokens.neutral50,
      ),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      DesignTokens.contrastRatio(
        DesignTokens.accent600,
        DesignTokens.neutral50,
      ),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      DesignTokens.contrastRatio(
        DesignTokens.deal600,
        DesignTokens.deal50,
      ),
      greaterThanOrEqualTo(4.5),
    );

    // Dark theme body text >= 4.5:1
    expect(
      DesignTokens.contrastRatio(
        DesignTokens.inkDark,
        DesignTokens.neutral900,
      ),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      DesignTokens.contrastRatio(
        DesignTokens.mutedInkDark,
        DesignTokens.neutral900,
      ),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      DesignTokens.contrastRatio(
        DesignTokens.accent300,
        DesignTokens.neutral900,
      ),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      DesignTokens.contrastRatio(
        DesignTokens.deal300,
        DesignTokens.deal900,
      ),
      greaterThanOrEqualTo(4.5),
    );
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'Components render cleanly in ${brightness.name} theme at ${(scale * 100).round()}% text scale with >= 48dp tap targets',
        (tester) async {
          final theme =
              brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light();
          final now = DateTime.now().toUtc();
          final promo = Promotion(
            id: 'sm-butter',
            title: 'Unt Pilos 82% grăsime 250g',
            product: 'Unt 82% 250g',
            brand: 'Pilos',
            promoPrice: 10.99,
            regularPrice: 15.99,
            currency: 'RON',
            discountPercent: 31.27,
            discount: '-31%',
            category: 'groceries',
            sourceType: 'flyer',
            sourceUrl: 'https://www.lidl.ro/cataloage',
            createdAt: now.subtract(const Duration(hours: 2)),
            lastVerifiedAt: now.subtract(const Duration(hours: 2)),
            validFrom: now.subtract(const Duration(days: 1)),
            validTo: now.add(const Duration(hours: 6, minutes: 30)),
            latitude: 47.784892,
            longitude: 22.866692,
            chainName: 'Lidl',
            storeName: 'Lidl — Satu Mare (B-dul Lalelei 2)',
            checkStoreAvailability: true,
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(420, 900),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const PromoBrandWordmark(showTagline: true),
                        const SizedBox(height: 12),
                        PromoCategoryChip(
                          label: 'Groceries',
                          icon: PromotionCategory.groceries.icon,
                          selected: true,
                          onSelected: (_) {},
                        ),
                        const SizedBox(height: 12),
                        PromoStorePinWidget(
                          storeName: 'Lidl Satu Mare',
                          category: PromotionCategory.groceries,
                          activePromotionCount: 16,
                          distanceMeters: 400,
                          hasDealEndingSoon: true,
                          selected: true,
                          onTap: () {},
                        ),
                        const SizedBox(height: 12),
                        PromoClusterPinWidget(
                          promotionCount: 36,
                          storeCount: 13,
                          onTap: () {},
                        ),
                        const SizedBox(height: 12),
                        PromotionCard(
                          promotion: promo,
                          onTap: () {},
                        ),
                        const SizedBox(height: 12),
                        PromoStoreCompactCard(
                          storeName: 'Lidl — Satu Mare',
                          chainName: 'Lidl',
                          distanceMeters: 400,
                          deals: [promo],
                          onExpandStore: () {},
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('PromoMAPS'), findsOneWidget);
          expect(find.text('Ends in 6 h'), findsOneWidget);
          expect(find.text('RON 15.99'), findsWidgets);

          final chipSize = tester.getSize(find.byType(PromoCategoryChip));
          expect(chipSize.height, greaterThanOrEqualTo(DesignTokens.minTapTarget));

          final pinSize = tester.getSize(find.byType(PromoStorePinWidget));
          expect(pinSize.height, greaterThanOrEqualTo(DesignTokens.minTapTarget));
          expect(pinSize.width, greaterThanOrEqualTo(DesignTokens.minTapTarget));

          final clusterSize = tester.getSize(find.byType(PromoClusterPinWidget));
          expect(
            clusterSize.height,
            greaterThanOrEqualTo(DesignTokens.minTapTarget),
          );
        },
      );
    }
  }

  testWidgets('WidgetCatalogScreen renders all sections and toggles theme/scale',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        home: const WidgetCatalogScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Design system catalog'), findsOneWidget);
    expect(find.text('1. Auto-Actualisation & Trust Badge'), findsOneWidget);
    expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);

    await tester.tap(find.byIcon(Icons.dark_mode_outlined));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.light_mode_outlined), findsOneWidget);
  });

  test(
      'PromotionRepository.autoActualise purges expired, >7d old, and fake deals while loading verified town promotions',
      () async {
    final now = DateTime.utc(2026, 11, 18, 9, 0);
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    await database.initialize();

    // Seed 1 expired, 1 stale (>7 days old), and 1 fake sale (promo >= regular).
    await database.cachePromotions([
      Promotion(
        id: 'expired-deal',
        title: 'Expired Milk',
        product: 'Milk 1L',
        promoPrice: 5.00,
        regularPrice: 7.00,
        currency: 'RON',
        sourceUrl: 'https://www.lidl.ro/cataloage',
        createdAt: now.subtract(const Duration(days: 3)),
        validFrom: now.subtract(const Duration(days: 5)),
        validTo: now.subtract(const Duration(days: 1)),
        latitude: 47.78,
        longitude: 22.86,
      ).toCacheRow(),
      Promotion(
        id: 'stale-10d-deal',
        title: '10-Day Old Butter',
        product: 'Butter 250g',
        promoPrice: 10.00,
        regularPrice: 14.00,
        currency: 'RON',
        sourceUrl: 'https://www.lidl.ro/cataloage',
        createdAt: now.subtract(const Duration(days: 10)),
        lastVerifiedAt: now.subtract(const Duration(days: 10)),
        validFrom: now.subtract(const Duration(days: 10)),
        validTo: now.add(const Duration(days: 2)),
        latitude: 47.78,
        longitude: 22.86,
      ).toCacheRow(),
      Promotion(
        id: 'fake-deal',
        title: 'Fake Discount Coffee',
        product: 'Coffee 500g',
        promoPrice: 30.00,
        regularPrice: 25.00, // Fake: promo > regular
        currency: 'RON',
        sourceUrl: 'https://www.kaufland.ro/oferte.html',
        createdAt: now,
        lastVerifiedAt: now,
        validFrom: now.subtract(const Duration(days: 1)),
        validTo: now.add(const Duration(days: 3)),
        latitude: 47.78,
        longitude: 22.86,
      ).toCacheRow(),
      Promotion(
        id: '10000000-0000-4000-8000-000000000101',
        title: 'Example Store Offer',
        product: 'Coffee 250g',
        promoPrice: 3.25,
        regularPrice: 5.00,
        currency: 'GBP',
        sourceUrl: 'https://example.org/offers',
        storeName: 'Example Market Oxford St',
        createdAt: now,
        lastVerifiedAt: now,
        validFrom: now.subtract(const Duration(days: 1)),
        validTo: now.add(const Duration(days: 3)),
        latitude: 51.5094,
        longitude: -0.1243,
      ).toCacheRow(),
    ]);

    final repository = PromotionRepository(
      SupabaseClient('http://127.0.0.1:1', 'test-key'),
      database,
      now: () => now,
    );

    final report = await repository.autoActualise(maxAgeDays: 7);
    expect(report.expiredPurgedCount, 1);
    expect(report.staleOver7dPurgedCount, 1);
    expect(report.fakeRejectedCount, 2);
    expect(report.activeVerifiedCount, greaterThanOrEqualTo(60));

    final satuMareResult = await repository.searchNear(
      centerLatitude: 47.785258,
      centerLongitude: 22.872799,
      radiusMeters: 10000,
      filters: const {},
    );
    expect(satuMareResult.promotions.length, greaterThanOrEqualTo(30));
    expect(
      satuMareResult.promotions.any(
        (p) =>
            p.id == 'expired-deal' ||
            p.id == 'stale-10d-deal' ||
            p.id == 'fake-deal' ||
            p.id == '10000000-0000-4000-8000-000000000101',
      ),
      isFalse,
    );

    await database.close();
  });
}
