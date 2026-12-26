import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/data/models/promotion.dart';

void main() {
  test('promotion JSON and Drift cache round-trip preserves public fields', () {
    final source = Promotion.fromJson({
      'id': 'promotion-1',
      'title': 'Coffee offer',
      'description': 'A local deal',
      'product': 'Coffee',
      'discount': '20%',
      'created_at': '2026-11-11T12:00:00Z',
      'valid_from': '2026-11-01',
      'valid_to': '2026-12-01',
      'terms': 'While stocks last',
      'latitude': 51.5,
      'longitude': -0.12,
      'source_url': 'https://store.example/flyer',
      'channel': 'in_store',
      'scope': 'chain_wide',
      'check_store_availability': true,
      'distance_m': 420.0,
      'score': 0.85,
    });

    final cached = Promotion.fromCache(source.toCacheRow());

    expect(cached.id, source.id);
    expect(cached.title, source.title);
    expect(cached.product, source.product);
    expect(cached.discount, source.discount);
    expect(cached.latitude, source.latitude);
    expect(cached.longitude, source.longitude);
    expect(cached.validFrom, source.validFrom);
    expect(cached.validTo, source.validTo);
    expect(cached.terms, source.terms);
    expect(cached.sourceUrl, source.sourceUrl);
    expect(cached.channel, 'in_store');
    expect(cached.scope, 'chain_wide');
    expect(cached.checkStoreAvailability, isTrue);
    expect(cached.distanceMeters, 420.0);
    expect(cached.score, 0.85);
  });
}
