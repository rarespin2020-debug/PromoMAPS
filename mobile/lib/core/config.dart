import 'dart:io';

import 'package:flutter/foundation.dart';

abstract final class AppConfig {
  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://promomap-local.supabase.co',
  );

  static bool get hasRemoteBackend =>
      supabaseUrl.isNotEmpty &&
      supabaseUrl != 'https://promomap-local.supabase.co';
  static const supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue:
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImlzcyI6InN1cGFiYXNlIn0.promomap-local-anon-key',
  );
  static const mapStyleUrl = String.fromEnvironment('MAP_STYLE_URL');

  /// Clean, minimal Apple-Maps-inspired light street style (OpenFreeMap Positron).
  static const cleanLightMapStyleUrl =
      'https://tiles.openfreemap.org/styles/positron';

  /// Clean, minimal Apple-Maps-inspired dark street style (OpenFreeMap Dark).
  static const cleanDarkMapStyleUrl =
      'https://tiles.openfreemap.org/styles/dark';

  static const satelliteMapStyle = '''
{
  "version": 8,
  "sources": {
    "world-imagery": {
      "type": "raster",
      "tiles": [
        "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"
      ],
      "tileSize": 256,
      "attribution": "Source: Esri, Vantor, Earthstar Geographics, and the GIS User Community"
    }
  },
  "layers": [
    {
      "id": "world-imagery",
      "type": "raster",
      "source": "world-imagery"
    }
  ]
}
''';

  static String get mapStyleString =>
      mapStyleUrl.isEmpty ? cleanLightMapStyleUrl : mapStyleUrl;

  static String mapStyleForBrightness(Brightness brightness) {
    if (mapStyleUrl.isNotEmpty) return mapStyleUrl;
    return brightness == Brightness.dark
        ? cleanDarkMapStyleUrl
        : cleanLightMapStyleUrl;
  }

  static const allowInsecureHttpForLocalTesting = bool.fromEnvironment(
    'ALLOW_INSECURE_HTTP_FOR_LOCAL_TESTING',
  );
  static const appVersion =
      String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');
  static const publicWebBaseUrl = String.fromEnvironment(
    'WEB_BASE_URL',
    defaultValue: 'https://promomaps.web.app',
  );
  static const liveCatalogUrl = String.fromEnvironment(
    'LIVE_CATALOG_URL',
    defaultValue:
        'https://promomaps.web.app/catalog/promotions.json',
  );
  static const liveConfigUrl = String.fromEnvironment(
    'LIVE_CONFIG_URL',
    defaultValue: 'https://promomaps.web.app/catalog/config.json',
  );
  static const androidStoreUrl = String.fromEnvironment(
    'ANDROID_STORE_URL',
    defaultValue: 'https://promomaps.web.app/update.html',
  );
  static const iosStoreUrl = String.fromEnvironment(
    'IOS_STORE_URL',
    defaultValue: 'https://promomaps.web.app/update.html',
  );
  static const supportEmail = String.fromEnvironment(
    'SUPPORT_EMAIL',
    defaultValue: 'support@promomap.ro',
  );
  static const primaryAdminEmail = String.fromEnvironment(
    'PRIMARY_ADMIN_EMAIL',
    defaultValue: '',
  );
  static const firebaseWebApiKey = String.fromEnvironment(
    'FIREBASE_WEB_API_KEY',
    defaultValue: '',
  );

  static bool get hasFirebaseAuth => firebaseWebApiKey.trim().isNotEmpty;
  static String? get validationError {
    if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) {
      return 'Set SUPABASE_URL and SUPABASE_ANON_KEY using --dart-define.';
    }
    if (!_isHttpUrl(
      supabaseUrl,
      allowLoopbackHttp: true,
      allowPrivateNetworkHttp: allowInsecureHttpForLocalTesting,
    )) {
      return 'SUPABASE_URL must be an absolute HTTPS URL or loopback HTTP URL.';
    }
    if (mapStyleUrl.isNotEmpty &&
        !_isHttpUrl(
          mapStyleUrl,
          allowLoopbackHttp: true,
          allowPrivateNetworkHttp: allowInsecureHttpForLocalTesting,
        )) {
      return 'MAP_STYLE_URL must be an absolute HTTPS style URL.';
    }
    return null;
  }

  static bool _isHttpUrl(
    String value, {
    required bool allowLoopbackHttp,
    required bool allowPrivateNetworkHttp,
  }) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority) return false;
    if (uri.scheme == 'https') return true;
    if (uri.scheme != 'http') return false;
    if (allowLoopbackHttp &&
        const {'localhost', '127.0.0.1', '::1'}.contains(uri.host)) {
      return true;
    }
    return allowPrivateNetworkHttp &&
        kDebugMode &&
        _isPrivateIpv4Address(uri.host);
  }

  static bool _isPrivateIpv4Address(String host) {
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final octets = address.rawAddress;
    return octets[0] == 10 ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 192 && octets[1] == 168);
  }
}
