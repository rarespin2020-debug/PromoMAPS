import 'package:flutter_test/flutter_test.dart';
import 'package:local_promotions/core/navigation_uri.dart';

void main() {
  test('directions use the store coordinates in a maps route', () {
    final uri = googleMapsDirectionsUri(51.501, -0.141);

    expect(uri.scheme, 'https');
    expect(uri.host, 'www.google.com');
    expect(uri.path, '/maps/dir/');
    expect(uri.queryParameters['api'], '1');
    expect(uri.queryParameters['destination'], '51.501,-0.141');
  });

  test('geo fallback includes the address and exact coordinates', () {
    final uri = geoNavigationUri(
      51.501,
      -0.141,
      address: '42 High Street, London',
    );

    expect(uri.scheme, 'geo');
    expect(uri.path, '51.501,-0.141');
    expect(
      uri.queryParameters['q'],
      '51.501,-0.141 (42 High Street, London)',
    );
  });

  test('Waze directions use the store coordinates and address', () {
    final uri = wazeDirectionsUri(
      51.501,
      -0.141,
      address: '42 High Street, London',
    );

    expect(uri.host, 'waze.com');
    expect(uri.path, '/ul');
    expect(uri.queryParameters['ll'], '51.501,-0.141');
    expect(uri.queryParameters['navigate'], 'yes');
    expect(uri.queryParameters['q'], '42 High Street, London');
  });

  test('Apple Maps directions accept an address or coordinate fallback', () {
    final withAddress = appleMapsDirectionsUri(
      51.501,
      -0.141,
      address: '42 High Street, London',
    );
    final withoutAddress = appleMapsDirectionsUri(51.501, -0.141);

    expect(withAddress.host, 'maps.apple.com');
    expect(withAddress.queryParameters['daddr'], '42 High Street, London');
    expect(withAddress.queryParameters['dirflg'], 'd');
    expect(withoutAddress.queryParameters['daddr'], '51.501,-0.141');
  });
}
