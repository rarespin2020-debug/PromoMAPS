import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:local_promotions/features/merchant/open_street_map_address_lookup.dart';

void main() {
  test('address lookup requests a small, user-triggered result set', () async {
    Uri? requestedUri;
    Map<String, String>? requestHeaders;
    var requestCount = 0;
    final client = MockClient((request) async {
      requestCount++;
      requestedUri = request.url;
      requestHeaders = request.headers;
      return http.Response(
        jsonEncode([
          {
            'display_name': '10 Downing Street, London, SW1A 2AA, UK',
            'lat': '51.5034',
            'lon': '-0.1276',
          },
        ]),
        200,
      );
    });
    final lookup = OpenStreetMapAddressLookup(client: client);

    final results = await lookup.search('10 Downing Street, London');
    final cachedResults = await lookup.search(' 10   Downing Street, London ');

    expect(requestedUri!.host, 'nominatim.openstreetmap.org');
    expect(requestedUri!.path, '/search');
    expect(requestedUri!.queryParameters['format'], 'jsonv2');
    expect(requestedUri!.queryParameters['limit'], '5');
    expect(requestHeaders!['User-Agent'], startsWith('PromoMAPS/'));
    expect(results, hasLength(1));
    expect(results.single.address, '10 Downing Street, London, SW1A 2AA, UK');
    expect(results.single.latitude, 51.5034);
    expect(results.single.longitude, -0.1276);
    expect(cachedResults, results);
    expect(requestCount, 1);
  });

  test('address lookup ignores malformed and out-of-range candidates', () {
    expect(
      StoreAddressCandidate.fromJson({
        'display_name': 'Invalid location',
        'lat': '91',
        'lon': '0',
      }),
      isNull,
    );
    expect(
      StoreAddressCandidate.fromJson({
        'display_name': '',
        'lat': '51.5',
        'lon': '-0.1',
      }),
      isNull,
    );
  });
}
