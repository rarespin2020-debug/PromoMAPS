import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/launch_config.dart';

void main() {
  test('launch configuration loads area and configurable chains', () {
    final config = LaunchConfig.parse('''
      {
        "launch_area": {
          "city": "London",
          "country": "United Kingdom",
          "latitude": 51.5072,
          "longitude": -0.1276
        },
        "max_search_radius_km": 50,
        "chains": ["Independent", "Demo Market"]
      }
    ''');

    expect(config.city, 'London');
    expect(config.country, 'United Kingdom');
    expect(config.latitude, 51.5072);
    expect(config.longitude, -0.1276);
    expect(config.maxSearchRadiusKm, 50);
    expect(config.chains, ['Independent', 'Demo Market']);
  });

  test('invalid max_search_radius_km is rejected', () {
    expect(
      () => LaunchConfig.parse('''
        {
          "launch_area": {
            "city": "London",
            "country": "United Kingdom",
            "latitude": 51.5072,
            "longitude": -0.1276
          },
          "max_search_radius_km": 0,
          "chains": []
        }
      '''),
      throwsFormatException,
    );
  });

  test('invalid launch coordinates are rejected', () {
    expect(
      () => LaunchConfig.parse('''
        {
          "launch_area": {
            "city": "London",
            "country": "United Kingdom",
            "latitude": 95,
            "longitude": -0.1276
          },
          "chains": []
        }
      '''),
      throwsFormatException,
    );
  });

  test('min_app_version, feature_flags, and semver forced-update check', () {
    final config = LaunchConfig.parse('''
      {
        "launch_area": {
          "city": "Satu Mare",
          "country": "Romania",
          "latitude": 47.785258,
          "longitude": 22.872799
        },
        "max_search_radius_km": 50,
        "min_app_version": "1.2.0",
        "feature_flags": {
          "smart_basket": true,
          "merchant_portal": false
        },
        "chains": ["Lidl", "Kaufland"]
      }
    ''');

    expect(config.minAppVersion, '1.2.0');
    expect(config.flagEnabled('smart_basket'), isTrue);
    expect(config.flagEnabled('merchant_portal'), isFalse);
    expect(LaunchConfig.isVersionSupported('1.2.0', config.minAppVersion), isTrue);
    expect(LaunchConfig.isVersionSupported('1.3.1', config.minAppVersion), isTrue);
    expect(LaunchConfig.isVersionSupported('1.1.9', config.minAppVersion), isFalse);
  });
}
