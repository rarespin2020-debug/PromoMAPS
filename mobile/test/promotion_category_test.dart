import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/features/promotions/promotion_category.dart';
import 'package:local_promotions/features/promotions/promotion_card.dart';

void main() {
  Promotion promotion(String title) => Promotion(
        id: title,
        title: title,
        createdAt: DateTime.utc(2026),
      );

  test('classifies promotion categories from title and product', () {
    expect(PromotionCategory.forPromotion(promotion('Coffee deal')),
        PromotionCategory.groceries);
    expect(PromotionCategory.forPromotion(promotion('Laundry detergent')),
        PromotionCategory.homeAndDiy);
    expect(PromotionCategory.forPromotion(promotion('Skin care shampoo')),
        PromotionCategory.other);
    expect(PromotionCategory.forPromotion(promotion('Phone offer')),
        PromotionCategory.electronics);
  });

  testWidgets('promotion card exposes an accessible, tappable offer',
      (tester) async {
    var tapped = false;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PromotionCard(
            promotion: Promotion(
              id: 'coffee',
              title: 'Coffee offer',
              product: 'Ground coffee',
              discount: '20% off',
              createdAt: DateTime.utc(2026),
            ),
            onTap: () => tapped = true,
          ),
        ),
      ),
    );
    expect(
      find.bySemanticsLabel(
        'Groceries promotion: Coffee offer, 20% off\n'
        '20% off\nCoffee offer',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byType(PromotionCard));
    expect(tapped, isTrue);
    expect(tester.getSize(find.byType(PromotionCard)).height, greaterThan(48));
    semantics.dispose();
  });
}
