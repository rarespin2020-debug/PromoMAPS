import '../../data/models/promotion.dart';

class UnitPriceInfo {
  const UnitPriceInfo({
    required this.unitPrice,
    required this.unitName,
    required this.currency,
    required this.quantityInBaseUnit,
  });

  final double unitPrice;
  final String unitName;
  final String currency;
  final double quantityInBaseUnit;

  String get formatted => '$currency ${unitPrice.toStringAsFixed(2)}/$unitName';
}

final RegExp _weightPattern = RegExp(
  r'(\d+(?:[.,]\d+)?)\s*(kg|gr|g)\b',
  caseSensitive: false,
);
final RegExp _volumePattern = RegExp(
  r'(\d+(?:[.,]\d+)?)\s*(ml|l)\b',
  caseSensitive: false,
);
final RegExp _countPattern = RegExp(
  r'(\d+)\s*(buc|pcs|tablets|tabs|ouă|oua|eggs)\b',
  caseSensitive: false,
);

/// Extracts normalized unit pricing (RON/kg, RON/L, RON/buc) from promotion text
/// so shoppers can compare different pack sizes without falling for shrinkflation.
UnitPriceInfo? parseUnitPrice(Promotion promotion) {
  final promoPrice = promotion.promoPrice;
  if (promoPrice == null || promoPrice <= 0) return null;
  final currency = promotion.currency ?? 'RON';
  final text = '${promotion.title} ${promotion.product ?? ''}';

  final weightMatch = _weightPattern.firstMatch(text);
  if (weightMatch != null) {
    final rawQty = double.tryParse(weightMatch.group(1)!.replaceAll(',', '.'));
    final unit = weightMatch.group(2)!.toLowerCase();
    if (rawQty != null && rawQty > 0) {
      final kg = unit == 'kg' ? rawQty : rawQty / 1000.0;
      if (kg > 0) {
        return UnitPriceInfo(
          unitPrice: promoPrice / kg,
          unitName: 'kg',
          currency: currency,
          quantityInBaseUnit: kg,
        );
      }
    }
  }

  final volumeMatch = _volumePattern.firstMatch(text);
  if (volumeMatch != null) {
    final rawQty = double.tryParse(volumeMatch.group(1)!.replaceAll(',', '.'));
    final unit = volumeMatch.group(2)!.toLowerCase();
    if (rawQty != null && rawQty > 0) {
      final liters = unit == 'l' ? rawQty : rawQty / 1000.0;
      if (liters > 0) {
        return UnitPriceInfo(
          unitPrice: promoPrice / liters,
          unitName: 'L',
          currency: currency,
          quantityInBaseUnit: liters,
        );
      }
    }
  }

  final countMatch = _countPattern.firstMatch(text);
  if (countMatch != null) {
    final rawCount = int.tryParse(countMatch.group(1)!);
    if (rawCount != null && rawCount > 1) {
      return UnitPriceInfo(
        unitPrice: promoPrice / rawCount,
        unitName: 'buc',
        currency: currency,
        quantityInBaseUnit: rawCount.toDouble(),
      );
    }
  }

  return null;
}
