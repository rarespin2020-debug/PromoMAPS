import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/data/local/app_database.dart';
import 'package:local_promotions/data/models/promotion.dart';
import 'package:local_promotions/data/repositories/saved_promotions_repository.dart';

void main() {
  late AppDatabase database;

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    await database.initialize();
  });

  tearDown(() async {
    await database.close();
  });

  test('cached promotions retain validity, terms, and source URL', () async {
    final promotion = Promotion(
      id: 'offer-1',
      title: 'Coffee offer',
      createdAt: DateTime.utc(2026),
      validFrom: DateTime.utc(2026, 1, 1),
      validTo: DateTime.utc(2026, 1, 31),
      terms: 'One per customer',
      sourceUrl: 'https://store.example/flyer',
      brand: 'Example',
      category: 'groceries',
      imageUrl: 'https://store.example/coffee.jpg',
      promoPrice: 3.5,
      regularPrice: 5,
      currency: 'GBP',
      discountPercent: 30,
      sourceType: 'flyer',
      lastVerifiedAt: DateTime.utc(2026, 1, 10),
      chainId: 'chain-1',
      chainName: 'Example Market',
      storeId: 'store-1',
      storeName: 'Example Market North',
      storeAddress: '1 Market Street',
      openingHours: const {'monday': '09:00-17:00'},
    );

    await database.cachePromotions([promotion.toCacheRow()]);
    final cached = Promotion.fromCache(
      (await database.readCachedPromotions()).single,
    );

    expect(cached.validFrom, promotion.validFrom);
    expect(cached.validTo, promotion.validTo);
    expect(cached.terms, promotion.terms);
    expect(cached.sourceUrl, promotion.sourceUrl);
    expect(cached.brand, promotion.brand);
    expect(cached.category, promotion.category);
    expect(cached.imageUrl, promotion.imageUrl);
    expect(cached.promoPrice, promotion.promoPrice);
    expect(cached.regularPrice, promotion.regularPrice);
    expect(cached.currency, promotion.currency);
    expect(cached.discountPercent, promotion.discountPercent);
    expect(cached.sourceType, promotion.sourceType);
    expect(cached.lastVerifiedAt, promotion.lastVerifiedAt);
    expect(cached.chainId, promotion.chainId);
    expect(cached.chainName, promotion.chainName);
    expect(cached.storeId, promotion.storeId);
    expect(cached.storeName, promotion.storeName);
    expect(cached.storeAddress, promotion.storeAddress);
    expect(cached.openingHours, promotion.openingHours);
  });

  test('saved promotions persist and can be removed', () async {
    final repository = SavedPromotionsRepository(database);
    final promotion = Promotion(
      id: 'saved-1',
      title: 'Tea offer',
      createdAt: DateTime.utc(2026),
      terms: 'While stocks last',
      sourceUrl: 'https://store.example/flyer',
    );

    await repository.save(promotion);
    expect(await repository.contains(promotion.id), isTrue);
    expect((await repository.all()).single.toJson(), promotion.toJson());

    await repository.remove(promotion.id);
    expect(await repository.contains(promotion.id), isFalse);
    expect(await repository.all(), isEmpty);
  });
}
