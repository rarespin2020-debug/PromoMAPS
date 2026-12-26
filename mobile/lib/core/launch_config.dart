import 'dart:convert';

import 'package:flutter/services.dart';

import 'security.dart';

class MaintenanceBanner {
  const MaintenanceBanner({
    this.enabled = false,
    this.level = 'info',
    this.message = '',
    this.actionUrl = '',
  });

  final bool enabled;
  final String level;
  final String message;
  final String actionUrl;

  factory MaintenanceBanner.fromJson(Object? raw) {
    if (raw is! Map) return const MaintenanceBanner();
    final rawAction =
        raw['action_url'] is String ? (raw['action_url'] as String).trim() : '';
    final safeAction = SafeUrl.parseExternalHttpsUri(rawAction)?.toString() ?? '';
    return MaintenanceBanner(
      enabled: raw['enabled'] == true,
      level: raw['level'] is String ? (raw['level'] as String).trim() : 'info',
      message: raw['message'] is String ? (raw['message'] as String).trim() : '',
      actionUrl: safeAction,
    );
  }
}

class LaunchConfig {
  const LaunchConfig({
    required this.city,
    required this.country,
    required this.latitude,
    required this.longitude,
    required this.chains,
    this.maxSearchRadiusKm = 50,
    this.minAppVersion = '1.0.0',
    this.latestAppVersion = '1.0.0',
    this.updateMessage = '',
    this.androidUpdateUrl = '',
    this.iosUpdateUrl = '',
    this.featureFlags = const <String, bool>{},
    this.maintenanceBanner = const MaintenanceBanner(),
    this.disabledChainIds = const <String>{},
  });

  final String city;
  final String country;
  final double latitude;
  final double longitude;
  final List<String> chains;
  final int maxSearchRadiusKm;
  final String minAppVersion;
  final String latestAppVersion;
  final String updateMessage;
  final String androidUpdateUrl;
  final String iosUpdateUrl;
  final Map<String, bool> featureFlags;
  final MaintenanceBanner maintenanceBanner;
  final Set<String> disabledChainIds;

  LaunchConfig mergeRemoteConfig(Map<String, dynamic> remote) {
    final remoteVersion = remote['min_app_version'];
    final remoteLatest = remote['latest_app_version'];
    final remoteUpdateMsg = remote['update_message'];
    final remoteAndroidUrl = remote['android_update_url'];
    final remoteIosUrl = remote['ios_update_url'];
    final remoteFlags = remote['feature_flags'];
    final mergedFlags = Map<String, bool>.from(featureFlags);
    if (remoteFlags is Map) {
      for (final entry in remoteFlags.entries) {
        if (entry.key is String && entry.value is bool) {
          mergedFlags[entry.key as String] = entry.value as bool;
        }
      }
    }
    final rawDisabled = remote['disabled_chain_ids'];
    final disabledIds = Set<String>.from(disabledChainIds);
    if (rawDisabled is List) {
      for (final id in rawDisabled) {
        if (id is String && id.trim().isNotEmpty) {
          disabledIds.add(id.trim());
        }
      }
    }
    final rawMaxRadius = remote['max_search_radius_m'];
    var radiusKm = maxSearchRadiusKm;
    if (rawMaxRadius is num && rawMaxRadius >= 1000 && rawMaxRadius <= 200000) {
      radiusKm = (rawMaxRadius / 1000).round();
    }
    final resolvedMin =
        remoteVersion is String && remoteVersion.trim().isNotEmpty
            ? remoteVersion.trim()
            : minAppVersion;
    final resolvedLatest =
        remoteLatest is String && remoteLatest.trim().isNotEmpty
            ? remoteLatest.trim()
            : latestAppVersion;
    return LaunchConfig(
      city: city,
      country: country,
      latitude: latitude,
      longitude: longitude,
      chains: chains,
      maxSearchRadiusKm: radiusKm,
      minAppVersion: resolvedMin,
      latestAppVersion: isVersionSupported(resolvedLatest, resolvedMin)
          ? resolvedLatest
          : resolvedMin,
      updateMessage:
          remoteUpdateMsg is String ? remoteUpdateMsg.trim() : updateMessage,
      androidUpdateUrl: remoteAndroidUrl is String
          ? (SafeUrl.parseTrustedUpdateUri(remoteAndroidUrl)?.toString() ??
              androidUpdateUrl)
          : androidUpdateUrl,
      iosUpdateUrl: remoteIosUrl is String
          ? (SafeUrl.parseTrustedUpdateUri(remoteIosUrl)?.toString() ??
              iosUpdateUrl)
          : iosUpdateUrl,
      featureFlags: Map.unmodifiable(mergedFlags),
      maintenanceBanner: MaintenanceBanner.fromJson(remote['maintenance_banner']),
      disabledChainIds: Set.unmodifiable(disabledIds),
    );
  }

  /// Returns true when [latestVersion] is strictly newer than [currentVersion].
  static bool isUpdateAvailable(String currentVersion, String latestVersion) {
    final current = _parseSemver(currentVersion);
    final latest = _parseSemver(latestVersion);
    if (current == null || latest == null) return false;
    for (var i = 0; i < 3; i++) {
      if (current[i] != latest[i]) {
        return latest[i] > current[i];
      }
    }
    return false;
  }

  String effectiveUpdateUrl({
    required bool isIOS,
    required String fallbackAndroidUrl,
    required String fallbackIosUrl,
  }) {
    if (isIOS) {
      return SafeUrl.parseTrustedUpdateUri(iosUpdateUrl)?.toString() ??
          fallbackIosUrl;
    }
    return SafeUrl.parseTrustedUpdateUri(androidUpdateUrl)?.toString() ??
        fallbackAndroidUrl;
  }

  static const defaultConfig = LaunchConfig(
    city: 'London',
    country: 'United Kingdom',
    latitude: 51.5072,
    longitude: -0.1276,
    chains: ['Independent'],
    maxSearchRadiusKm: 50,
    minAppVersion: '1.0.0',
    featureFlags: <String, bool>{
      'smart_basket': true,
      'merchant_portal': true,
      'watchlist_alerts': true,
    },
  );

  bool flagEnabled(String key, {bool defaultValue = true}) =>
      featureFlags[key] ?? defaultValue;

  static bool isVersionSupported(String currentVersion, String minimumVersion) {
    final current = _parseSemver(currentVersion);
    final minimum = _parseSemver(minimumVersion);
    if (current == null || minimum == null) return true;
    for (var i = 0; i < 3; i++) {
      if (current[i] != minimum[i]) {
        return current[i] > minimum[i];
      }
    }
    return true;
  }

  static List<int>? _parseSemver(String raw) {
    final core = raw.trim().split('+').first.split('-').first;
    final parts = core.split('.');
    if (parts.length < 2 || parts.length > 3) return null;
    final numbers = <int>[];
    for (final part in parts) {
      final parsed = int.tryParse(part);
      if (parsed == null || parsed < 0) return null;
      numbers.add(parsed);
    }
    while (numbers.length < 3) {
      numbers.add(0);
    }
    return numbers;
  }

  static Future<LaunchConfig> load() async {
    final source = await rootBundle.loadString('assets/promo_map_config.json');
    return parse(source);
  }

  static LaunchConfig parse(String source) {
    final json = jsonDecode(source);
    if (json is! Map<String, dynamic> ||
        json['launch_area'] is! Map<String, dynamic> ||
        json['chains'] is! List<dynamic>) {
      throw const FormatException('Invalid app configuration shape.');
    }

    final area = json['launch_area'] as Map<String, dynamic>;
    final city = area['city'];
    final country = area['country'];
    final latitude = area['latitude'];
    final longitude = area['longitude'];
    final rawChains = json['chains'] as List<dynamic>;
    final rawMaxRadius = json['max_search_radius_km'];

    if (city is! String ||
        city.trim().isEmpty ||
        country is! String ||
        country.trim().isEmpty ||
        latitude is! num ||
        longitude is! num ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180 ||
        rawChains.any((chain) => chain is! String || chain.trim().isEmpty)) {
      throw const FormatException('Invalid app configuration values.');
    }
    var maxSearchRadiusKm = 50;
    if (rawMaxRadius != null) {
      if (rawMaxRadius is! num ||
          !rawMaxRadius.isFinite ||
          rawMaxRadius.toInt() < 1 ||
          rawMaxRadius.toInt() > 200) {
        throw const FormatException('Invalid max search radius.');
      }
      maxSearchRadiusKm = rawMaxRadius.toInt();
    }
    final chains = rawChains.cast<String>();
    final rawMinVersion = json['min_app_version'];
    final minAppVersion =
        rawMinVersion is String && rawMinVersion.trim().isNotEmpty
            ? rawMinVersion.trim()
            : '1.0.0';
    final rawFlags = json['feature_flags'];
    final parsedFlags = <String, bool>{};
    if (rawFlags is Map) {
      for (final entry in rawFlags.entries) {
        if (entry.key is String && entry.value is bool) {
          parsedFlags[entry.key as String] = entry.value as bool;
        }
      }
    }

    return LaunchConfig(
      city: city.trim(),
      country: country.trim(),
      latitude: latitude.toDouble(),
      longitude: longitude.toDouble(),
      chains: List.unmodifiable(chains.map((chain) => chain.trim())),
      maxSearchRadiusKm: maxSearchRadiusKm,
      minAppVersion: minAppVersion,
      featureFlags: Map.unmodifiable(parsedFlags),
    );
  }
}
