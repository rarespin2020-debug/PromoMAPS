import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/providers.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/features/basket/smart_basket_panel.dart';
import 'package:local_promotions/features/promotions/unit_price.dart';

void main() {
  test('parseUnitPrice detects shrinkflation across pack weights and volumes',
      () {
    final lurpak200g = Promotion(
      id: 'lurpak',
      title: 'Unt Lurpak Sărat 200g',
      promoPrice: 9.99,
      regularPrice: 14.99,
      currency: 'RON',
      createdAt: DateTime.utc(2026),
    );
    final pilos250g = Promotion(
      id: 'pilos',
      title: 'Unt de masă Pilos 82% grăsime 250g',
      promoPrice: 10.99,
      regularPrice: 15.99,
      currency: 'RON',
      createdAt: DateTime.utc(2026),
    );
    final milk1500ml = Promotion(
      id: 'milk',
      title: 'Lapte proaspăt Pilos 3.5% 1.5L',
      promoPrice: 7.99,
      regularPrice: 10.99,
      currency: 'RON',
      createdAt: DateTime.utc(2026),
    );

    final lurpakUnit = parseUnitPrice(lurpak200g)!;
    final pilosUnit = parseUnitPrice(pilos250g)!;
    final milkUnit = parseUnitPrice(milk1500ml)!;

    expect(lurpakUnit.unitName, 'kg');
    expect(lurpakUnit.unitPrice, closeTo(49.95, 0.01));
    expect(pilosUnit.unitPrice, closeTo(43.96, 0.01));
    expect(pilosUnit.unitPrice, lessThan(lurpakUnit.unitPrice));
    expect(milkUnit.unitName, 'L');
    expect(milkUnit.unitPrice, closeTo(5.33, 0.01));
  });

  test('matchesGroceryItem matches Romanian and English grocery synonyms', () {
    final promoMilk = Promotion(
      id: 'milk-1',
      title: 'Lapte proaspăt Pilos 3.5% 1.5L',
      createdAt: DateTime.utc(2026),
    );
    final promoButter = Promotion(
      id: 'butter-1',
      title: 'Unt de masă Pilos 250g',
      createdAt: DateTime.utc(2026),
    );

    expect(matchesGroceryItem(promoMilk, 'Milk'), isTrue);
    expect(matchesGroceryItem(promoMilk, 'Lapte / Milk'), isTrue);
    expect(matchesGroceryItem(promoButter, 'Butter'), isTrue);
    expect(matchesGroceryItem(promoButter, 'Coffee'), isFalse);
  });

  test('BasketOptimizer compares Best 1-Stop Store vs Best 2-Store Combo', () {
    final items = [
      const GroceryListItem(id: '1', label: 'Unt / Butter'),
      const GroceryListItem(id: '2', label: 'Cafea / Coffee'),
      const GroceryListItem(id: '3', label: 'Lapte / Milk'),
    ];
    final promotions = [
      Promotion(
        id: 'lidl-unt',
        title: 'Unt Pilos 250g',
        promoPrice: 10.99,
        regularPrice: 15.99,
        currency: 'RON',
        chainName: 'Lidl',
        createdAt: DateTime.utc(2026),
      ),
      Promotion(
        id: 'lidl-lapte',
        title: 'Lapte Pilos 1.5L',
        promoPrice: 7.99,
        regularPrice: 10.99,
        currency: 'RON',
        chainName: 'Lidl',
        createdAt: DateTime.utc(2026),
      ),
      Promotion(
        id: 'kaufland-unt',
        title: 'Unt Lurpak 200g',
        promoPrice: 9.99,
        regularPrice: 14.99,
        currency: 'RON',
        chainName: 'Kaufland',
        createdAt: DateTime.utc(2026),
      ),
      Promotion(
        id: 'kaufland-cafea',
        title: 'Cafea Jacobs 500g',
        promoPrice: 24.99,
        regularPrice: 36.99,
        currency: 'RON',
        chainName: 'Kaufland',
        createdAt: DateTime.utc(2026),
      ),
    ];

    final comparison = BasketOptimizer.compare(items, promotions);
    expect(comparison.bestOneStop, isNotNull);
    expect(comparison.bestOneStop!.matchedCount, 2);
    expect(comparison.bestTwoStore, isNotNull);
    expect(comparison.bestTwoStore!.matchedCount, 3);
    expect(comparison.bestTwoStore!.extraItemsCovered, 1);
    expect(comparison.bestTwoStore!.totalSaved, closeTo(20.00, 0.01));
    expect(comparison.bestByItemId['1']!.storeName, 'Lidl');
  });

  testWidgets('SmartBasketPanel persists custom items and resets trip keeping staples',
      (tester) async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    await database.initialize();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          home: Scaffold(
            body: SmartBasketPanel(
              promotions: [
                Promotion(
                  id: 'p1',
                  title: 'Unt Pilos 250g',
                  promoPrice: 10.99,
                  regularPrice: 15.99,
                  currency: 'RON',
                  chainName: 'Lidl',
                  createdAt: DateTime.utc(2026),
                ),
              ],
              onPromotionTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Smart Grocery Basket'), findsOneWidget);
    expect(find.text('Best 1-Stop Store: Lidl'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Ulei / Oil');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text('Your grocery list (6)'), findsOneWidget);
    expect(find.text('Ulei / Oil'), findsOneWidget);

    await tester.tap(find.byTooltip('Weekly staple (kept on reset)').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset trip'));
    await tester.pumpAndSettle();

    expect(find.text('Your grocery list (5)'), findsOneWidget);
    expect(find.text('Ulei / Oil'), findsNothing);
  });

  testWidgets('Browse all expands 30+ staples and matches Romanian promos',
      (tester) async {
    expect(quickStapleSuggestions.length, greaterThanOrEqualTo(25));

    final detergentPromo = Promotion(
      id: 'd1',
      title: 'Persil Discs Detergent capsule 42 buc',
      promoPrice: 44.99,
      regularPrice: 64.99,
      currency: 'RON',
      chainName: 'Lidl',
      createdAt: DateTime.utc(2026),
    );
    expect(
      matchesGroceryItem(detergentPromo, 'Detergent rufe / Laundry'),
      isTrue,
    );
    expect(
      matchesGroceryItem(
        Promotion(
          id: 'p1',
          title: 'Spată de porc fără os 1 kg',
          promoPrice: 17.99,
          regularPrice: 24.99,
          currency: 'RON',
          chainName: 'Kaufland',
          createdAt: DateTime.utc(2026),
        ),
        'Carne de porc / Pork',
      ),
      isTrue,
    );

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.initialize();
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(
            body: SmartBasketPanel(
              promotions: [detergentPromo],
              onPromotionTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Browse all'));
    await tester.pumpAndSettle();
    expect(find.text('Hide catalog'), findsOneWidget);

    await tester.ensureVisible(find.text('Detergent rufe / Laundry'));
    await tester.tap(find.text('Detergent rufe / Laundry'));
    await tester.pumpAndSettle();

    expect(find.text('Your grocery list (6)'), findsOneWidget);
  });
}
