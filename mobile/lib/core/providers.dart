import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/item_store_finder.dart';
import '../data/live_catalog_sync.dart';
import '../data/local/app_database.dart';
import '../data/repositories/admin_repository.dart';
import '../data/repositories/analytics_repository.dart';
import '../data/models/promotion.dart';
import '../data/repositories/promotion_repository.dart';
import '../data/repositories/push_registration_repository.dart';
import '../data/repositories/saved_promotions_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/watchlist_repository.dart';
import '../features/map/map_adapter.dart';
import 'auth_session.dart';
import 'config.dart';
import 'launch_config.dart';
import 'location_service.dart';

final supabaseProvider = Provider<SupabaseClient>(
  (_) => Supabase.instance.client,
);

final launchConfigProvider = Provider<LaunchConfig>(
  (_) => LaunchConfig.defaultConfig,
);

final remoteConfigHttpClientProvider = Provider<http.Client>(
  (_) => http.Client(),
);

/// Incremented when the user explicitly requests a manual app-update check so
/// [remoteLaunchConfigProvider] bypasses the 15-minute CDN cooldown.
final remoteConfigForceRefreshProvider = StateProvider<int>((_) => 0);

const _remoteConfigCacheKey = 'remote_config_cached_json_v1';
const _remoteConfigEtagKey = 'remote_config_etag_v1';
const _remoteConfigLastFetchKey = 'remote_config_last_fetch_at_v1';
const _remoteConfigCooldown = Duration(minutes: 15);

/// Fetches dynamic remote config (`min_app_version`, `latest_app_version`,
/// update links, feature flags, kill-switched chains, maintenance banner) from
/// Supabase (when configured) and/or the hosted static `config.json` feed.
/// Uses persistent ETag (`304 Not Modified`), cached JSON fallback, and a
/// 15-minute cooldown so 5,000+ active users never storm the CDN on app resume.
final remoteLaunchConfigProvider = FutureProvider<LaunchConfig>((ref) async {
  var config = ref.watch(launchConfigProvider);
  final forceCount = ref.watch(remoteConfigForceRefreshProvider);
  final force = forceCount > 0;
  final db = ref.watch(appDatabaseProvider);
  final now = DateTime.now().toUtc();

  // Hydrate persisted remote config snapshot first for instant offline/cooldown reads.
  final cachedJson = await db.readPreference(_remoteConfigCacheKey);
  if (cachedJson != null && cachedJson.isNotEmpty) {
    try {
      final decoded = jsonDecode(cachedJson);
      if (decoded is Map<String, dynamic>) {
        config = config.mergeRemoteConfig(decoded);
      }
    } on Object {
      // Ignore corrupt local snapshot; refresh below.
    }
  }

  if (!force) {
    final lastFetchRaw = await db.readPreference(_remoteConfigLastFetchKey);
    final lastFetch =
        lastFetchRaw == null ? null : DateTime.tryParse(lastFetchRaw);
    if (lastFetch != null &&
        now.difference(lastFetch.toUtc()) < _remoteConfigCooldown) {
      return config;
    }
  }

  if (AppConfig.hasRemoteBackend) {
    try {
      final result = await ref.watch(supabaseProvider).rpc('get_remote_config');
      if (result is Map) {
        final normalized = Map<String, dynamic>.from(result);
        await db.writePreference(_remoteConfigCacheKey, jsonEncode(normalized));
        await db.writePreference(
          _remoteConfigLastFetchKey,
          now.toIso8601String(),
        );
        return config.mergeRemoteConfig(normalized);
      }
    } on Exception {
      // Fall through to hosted static config.json.
    }
  }
  final uri = Uri.tryParse(AppConfig.liveConfigUrl);
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
    try {
      final etag = force ? null : await db.readPreference(_remoteConfigEtagKey);
      final response = await ref
          .watch(remoteConfigHttpClientProvider)
          .get(
            uri,
            headers: {
              'Accept': 'application/json',
              if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
            },
          )
          .timeout(const Duration(seconds: 4));
      if (response.statusCode == 304) {
        await db.writePreference(
          _remoteConfigLastFetchKey,
          now.toIso8601String(),
        );
        return config;
      }
      if (response.statusCode == 200 && response.bodyBytes.length <= 64 * 1024) {
        final rawBody = utf8.decode(response.bodyBytes);
        final decoded = jsonDecode(rawBody);
        if (decoded is Map<String, dynamic>) {
          config = config.mergeRemoteConfig(decoded);
          await db.writePreference(_remoteConfigCacheKey, rawBody);
          await db.writePreference(
            _remoteConfigLastFetchKey,
            now.toIso8601String(),
          );
          final responseEtag = response.headers['etag'];
          if (responseEtag != null && responseEtag.isNotEmpty) {
            await db.writePreference(_remoteConfigEtagKey, responseEtag);
          }
        }
      }
    } on Object {
      // Offline/startup fallback keeps bundled/cached LaunchConfig safely active.
    }
  }
  return config;
});

final dismissedUpdateVersionProvider = FutureProvider<String?>(
  (ref) =>
      ref.watch(appDatabaseProvider).readPreference('dismissed_update_version'),
);

final liveCatalogSyncProvider = Provider<LiveCatalogSyncService>(
  (ref) => LiveCatalogSyncService(
    ref.watch(appDatabaseProvider),
    ref.watch(supabaseProvider),
    minSyncInterval: const Duration(minutes: 10),
    maxJitter: const Duration(seconds: 90),
  ),
);

final authStateProvider = StreamProvider<AuthState>(
  (ref) => ref.watch(supabaseProvider).auth.onAuthStateChange,
);

final authRevisionProvider = StateProvider<int>((_) => 0);

final authSessionServiceProvider = Provider<AuthSessionService>(
  (ref) => AuthSessionService(
    ref.watch(supabaseProvider),
    ref.watch(appDatabaseProvider),
  ),
);

final appUserProvider = FutureProvider<AppUser?>((ref) async {
  ref.watch(authStateProvider);
  ref.watch(authRevisionProvider);
  return ref.watch(authSessionServiceProvider).currentUser();
});

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(
    ref.watch(supabaseProvider),
    ref.watch(appDatabaseProvider),
  ),
);

final consentProvider = FutureProvider<bool>(
  (ref) => ref.watch(settingsRepositoryProvider).hasConsent(),
);

final distanceUnitProvider = FutureProvider<String>(
  (ref) async =>
      await ref.watch(appDatabaseProvider).readPreference('distance_unit') ??
      'km',
);

final appLanguageProvider = FutureProvider<String>(
  (ref) async =>
      await ref.watch(appDatabaseProvider).readPreference('app_language') ??
      'en',
);

final themeModePreferenceProvider = FutureProvider<String>(
  (ref) async =>
      await ref.watch(appDatabaseProvider).readPreference('theme_mode') ??
      'system',
);

final analyticsRepositoryProvider = Provider<AnalyticsRepository>(
  (ref) => AnalyticsRepository(
    ref.watch(supabaseProvider),
    ref.watch(settingsRepositoryProvider),
  ),
);

final crashReporterProvider = Provider<CrashReporter>(
  (ref) => CrashReporter(
    ref.watch(settingsRepositoryProvider),
    ref.watch(supabaseProvider),
  ),
);

final promotionRepositoryProvider = Provider<PromotionRepository>(
  (ref) {
    final disabledChainIds =
        ref.watch(remoteLaunchConfigProvider).valueOrNull?.disabledChainIds ??
            const <String>{};
    return PromotionRepository(
      ref.watch(supabaseProvider),
      ref.watch(appDatabaseProvider),
      liveCatalogSync: ref.watch(liveCatalogSyncProvider),
      disabledChainIds: disabledChainIds,
    );
  },
);

final itemStoreFinderProvider = Provider<ItemStoreFinder>(
  (_) => ItemStoreFinder(),
);

final watchlistRepositoryProvider = Provider<WatchlistRepository>(
  (ref) => WatchlistRepository(
    ref.watch(supabaseProvider),
    ref.watch(appDatabaseProvider),
    ref.watch(authSessionServiceProvider),
  ),
);

final savedPromotionsRepositoryProvider = Provider<SavedPromotionsRepository>(
  (ref) => SavedPromotionsRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(supabaseProvider),
    ref.watch(authSessionServiceProvider),
  ),
);

final savedPromotionsProvider = FutureProvider<List<Promotion>>((ref) {
  ref.watch(authStateProvider);
  ref.watch(authRevisionProvider);
  return ref.watch(savedPromotionsRepositoryProvider).all();
});

final savedWatchlistProvider = FutureProvider<SavedWatchlist?>((ref) {
  ref.watch(authStateProvider);
  ref.watch(authRevisionProvider);
  return ref.watch(watchlistRepositoryProvider).load();
});

final firebaseMessagingProvider =
    StateProvider<FirebaseMessaging?>((_) => null);

final pushRegistrationRepositoryProvider =
    Provider<PushRegistrationRepository>((ref) {
  final repository = PushRegistrationRepository(
    ref.watch(supabaseProvider),
    ref.watch(firebaseMessagingProvider),
  );
  ref.onDispose(repository.dispose);
  return repository;
});

final mapAdapterProvider = Provider<PromotionMapAdapter>(
  (_) => MapLibrePromotionMapAdapter(),
);

final deviceLocationServiceProvider = Provider<DeviceLocationService>(
  (_) => const GeolocatorDeviceLocationService(),
);

final adminRepositoryProvider = Provider<AdminRepository>(
  (ref) => AdminRepository(
    ref.watch(supabaseProvider),
    ref.watch(appDatabaseProvider),
  ),
);

final adminStatusProvider = FutureProvider<AdminStatus>((ref) async {
  ref.watch(authStateProvider);
  return ref.watch(adminRepositoryProvider).checkAdminStatus();
});
