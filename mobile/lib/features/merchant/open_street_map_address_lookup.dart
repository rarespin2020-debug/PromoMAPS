import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class StoreAddressCandidate {
  const StoreAddressCandidate({
    required this.address,
    required this.latitude,
    required this.longitude,
  });

  final String address;
  final double latitude;
  final double longitude;

  static StoreAddressCandidate? fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return null;

    final address = value['display_name'];
    final latitude = double.tryParse('${value['lat']}');
    final longitude = double.tryParse('${value['lon']}');
    if (address is! String ||
        address.trim().isEmpty ||
        latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      return null;
    }

    return StoreAddressCandidate(
      address: address.trim(),
      latitude: latitude,
      longitude: longitude,
    );
  }
}

class OpenStreetMapAddressLookup {
  OpenStreetMapAddressLookup({http.Client? client})
      : _client = client ?? http.Client(),
        _ownsClient = client == null;

  static DateTime? _lastRequestAt;
  static DateTime? _backoffUntil;
  static Future<void> _requestQueue = Future<void>.value();
  static final Map<String, List<StoreAddressCandidate>> _cache = {};

  final http.Client _client;
  final bool _ownsClient;

  Future<List<StoreAddressCandidate>> search(String query) async {
    final normalizedQuery = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalizedQuery.length < 5 || normalizedQuery.length > 200) {
      throw const FormatException('Enter a full street address to search.');
    }
    final cacheKey = normalizedQuery.toLowerCase();
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    final backoff = _backoffUntil;
    if (backoff != null && DateTime.now().isBefore(backoff)) {
      throw const AddressLookupException(
        'Address search is cooling down briefly. Try again in a moment.',
      );
    }

    await _waitForRateLimit();
    final uri = Uri.https(
      'nominatim.openstreetmap.org',
      '/search',
      {
        'q': normalizedQuery,
        'format': 'jsonv2',
        'addressdetails': '1',
        'limit': '5',
      },
    );
    final response = await _client.get(
      uri,
      headers: const {
        'Accept': 'application/json',
        'User-Agent':
            'PromoMAPS/1.0 (+https://promomaps.web.app/support.html)',
      },
    ).timeout(const Duration(seconds: 10));

    if (response.statusCode == 429 || response.statusCode >= 500) {
      _backoffUntil = DateTime.now().add(const Duration(minutes: 2));
      throw const AddressLookupException(
        'Address search is temporarily busy. Please try again shortly.',
      );
    }
    if (response.statusCode != 200) {
      throw const AddressLookupException(
        'Address search is temporarily unavailable.',
      );
    }
    if (response.bodyBytes.length > 512 * 1024) {
      throw const FormatException('Address search response was too large.');
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! List<dynamic>) {
      throw const FormatException('Address search returned invalid results.');
    }
    final results = decoded
        .map(StoreAddressCandidate.fromJson)
        .whereType<StoreAddressCandidate>()
        .toList(growable: false);
    if (_cache.length >= 100) _cache.remove(_cache.keys.first);
    _cache[cacheKey] = List.unmodifiable(results);
    return _cache[cacheKey]!;
  }

  Future<void> _waitForRateLimit() {
    final completer = Completer<void>();
    final previous = _requestQueue;
    _requestQueue = completer.future;
    return previous.then((_) async {
      final lastRequest = _lastRequestAt;
      if (lastRequest != null) {
        final wait =
            const Duration(seconds: 1) - DateTime.now().difference(lastRequest);
        if (wait > Duration.zero) await Future<void>.delayed(wait);
      }
      _lastRequestAt = DateTime.now();
      completer.complete();
    }, onError: (Object error, StackTrace stackTrace) {
      completer.completeError(error, stackTrace);
      Error.throwWithStackTrace(error, stackTrace);
    });
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

class AddressLookupException implements Exception {
  const AddressLookupException(this.message);

  final String message;

  @override
  String toString() => message;
}
