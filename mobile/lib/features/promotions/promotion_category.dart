import 'package:flutter/material.dart';

import '../../data/models/promotion.dart';

enum PromotionCategory {
  groceries('Groceries', 'groceries', Icons.local_grocery_store_outlined,
      Color(0xFF176B58), Color(0xFF63DDB6)),
  pharmacy('Pharmacy', 'pharmacy', Icons.local_pharmacy_outlined,
      Color(0xFF395A8C), Color(0xFF8CB9FF)),
  electronics('Electronics', 'electronics', Icons.devices_outlined,
      Color(0xFF70458C), Color(0xFFD0A6F4)),
  homeAndDiy('Home and DIY', 'home_diy', Icons.home_repair_service_outlined,
      Color(0xFF8A4B18), Color(0xFFF6B27E)),
  clothing('Clothing', 'clothing', Icons.checkroom_outlined, Color(0xFF77504C),
      Color(0xFFE2A9A2)),
  other('Other', 'other', Icons.local_offer_outlined, Color(0xFF655D34),
      Color(0xFFE5D47A));

  const PromotionCategory(
      this.label, this.value, this.icon, this.color, this.darkColor);

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final Color darkColor;

  Color colorFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkColor : color;

  static final RegExp _groceriesPattern = RegExp(
    r'\b(coffee|tea|milk|bread|food|fruit|vegetable|meat|cheese|snack|drink|grocery)\b',
  );
  static final RegExp _pharmacyPattern =
      RegExp(r'\b(pharmacy|medicine|vitamin|health|prescription)\b');
  static final RegExp _electronicsPattern =
      RegExp(r'\b(phone|laptop|computer|electronics|tablet|television)\b');
  static final RegExp _homeDiyPattern = RegExp(
    r'\b(clean|detergent|paper|laundry|kitchen|home|household|soap|diy|tool|paint|furniture)\b',
  );
  static final RegExp _clothingPattern =
      RegExp(r'\b(clothing|shirt|shoe|fashion|dress|jacket)\b');

  static PromotionCategory forPromotion(Promotion promotion) {
    final explicit = promotion.category;
    if (explicit != null) {
      for (final category in values) {
        if (category.value == explicit) return category;
      }
    }
    final text = '${promotion.title} ${promotion.product ?? ''}'.toLowerCase();
    if (_groceriesPattern.hasMatch(text)) {
      return PromotionCategory.groceries;
    }
    if (_pharmacyPattern.hasMatch(text)) {
      return PromotionCategory.pharmacy;
    }
    if (_electronicsPattern.hasMatch(text)) {
      return PromotionCategory.electronics;
    }
    if (_homeDiyPattern.hasMatch(text)) {
      return PromotionCategory.homeAndDiy;
    }
    if (_clothingPattern.hasMatch(text)) {
      return PromotionCategory.clothing;
    }
    return PromotionCategory.other;
  }
}
