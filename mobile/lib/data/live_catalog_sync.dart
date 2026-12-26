import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config.dart';
import 'local/app_database.dart';
import 'models/promotion.dart';
import 'town_promotions_catalog.dart';

/// Top-level isolate entrypoint so UTF-8 decoding and JSON parsing of large
/// OTA catalogs never block the Flutter UI thread.
Object? _decodeOtaCatalogBytes(Uint8List bytes) =>
    jsonDecode(utf8.decode(bytes));

class LiveCatalogSyncResult {
  const LiveCatalogSyncResult({
    required this.updated,
    required this.notModified,
    required this.activeCount,
    required this.removedCount,
    required this.source,
    required this.syncedAt,
    this.catalogVersion,
  });

  final bool updated;
  final bool notModified;
  final int activeCount;
  final int removedCount;
  final String source;
  final DateTime syncedAt;
  final String? catalogVersion;
}

/// Synchronizes promotion status changes (added, price-changed, paused,
/// hidden, expired, or removed sales) over the air so users never need an app
/// store update when a sale changes status.
class LiveCatalogSyncService {
  LiveCatalogSyncService(
    this._database,
    this._supabase, {
    http.Client? httpClient,
    Uri? liveCatalogUri,
    DateTime Function()? now,
    Duration minSyncInterval = Duration.zero,
    Duration maxJitter = Duration.zero,
    bool? hasRemoteBackend,
  })  : _httpClient = httpClient ?? _sharedClient,
        _liveCatalogUri =
            liveCatalogUri ?? Uri.tryParse(AppConfig.liveCatalogUrl),
        _now = now ?? DateTime.now,
        _minSyncInterval = minSyncInterval,
        _maxJitter = maxJitter,
        _hasRemoteBackend = hasRemoteBackend ?? AppConfig.hasRemoteBackend;

  static final http.Client _sharedClient = http.Client();
  static const _etagKey = 'ota_catalog_etag';
  static const _versionKey = 'ota_catalog_version';
  static const _syncedIdsKey = 'ota_synced_promotion_ids';
  static const _lastSyncKey = 'ota_last_sync_at';
  static const _jitterSeedKey = 'ota_sync_jitter_seconds';
  static const _backoffUntilKey = 'ota_sync_backoff_until';
  static const int _maxPayloadBytes = 5 * 1024 * 1024; // 5 MB safety cap

  final AppDatabase _database;
  final SupabaseClient _supabase;
  final http.Client _httpClient;
  final Uri? _liveCatalogUri;
  final DateTime Function() _now;
  final Duration _minSyncInterval;
  final Duration _maxJitter;
  final bool _hasRemoteBackend;
  Future<LiveCatalogSyncResult>? _inflightSync;

  Future<String?> currentCatalogVersion() =>
      _database.readPreference(_versionKey);

  Future<DateTime?> lastSyncedAt() async {
    final raw = await _database.readPreference(_lastSyncKey);
    return raw == null || raw.isEmpty ? null : DateTime.tryParse(raw);
  }

  /// Syncs active promotions from Supabase (when configured) or the hosted OTA
  /// JSON catalog feed (`If-None-Match` ETag supported). Uses single-flight
  /// coalescing, per-install jittered cooldowns, and 429/5xx backoff so 5,000+
  /// simultaneous active users never trigger a thundering herd.
  Future<LiveCatalogSyncResult> sync({
    bool force = false,
    int maxAgeDays = 7,
  }) {
    final inflight = _inflightSync;
    if (inflight != null && !force) {
      return inflight;
    }
    final task = _executeSync(force: force, maxAgeDays: maxAgeDays);
    _inflightSync = task;
    return task.whenComplete(() {
      if (identical(_inflightSync, task)) {
        _inflightSync = null;
      }
    });
  }

  Future<Duration> _effectiveCooldown() async {
    if (_minSyncInterval <= Duration.zero) return Duration.zero;
    final maxSec = _maxJitter.inSeconds;
    if (maxSec <= 0) return _minSyncInterval;
    var seed = int.tryParse(
      await _database.readPreference(_jitterSeedKey) ?? '',
    );
    if (seed == null || seed < 0 || seed > maxSec) {
      seed = math.Random.secure().nextInt(maxSec + 1);
      await _database.writePreference(_jitterSeedKey, '$seed');
    }
    return _minSyncInterval + Duration(seconds: seed);
  }

  Future<LiveCatalogSyncResult> _executeSync({
    required bool force,
    required int maxAgeDays,
  }) async {
    final current = _now().toUtc();

    // 0. Cooldown + circuit-breaker check to protect CDN/backend under 5,000+
    // concurrent users while allowing immediate user-triggered force refreshes.
    if (!force) {
      final backoffRaw = await _database.readPreference(_backoffUntilKey);
      final backoffUntil =
          backoffRaw == null ? null : DateTime.tryParse(backoffRaw);
      if (backoffUntil != null && current.isBefore(backoffUntil)) {
        final cached = await _database.readCachedPromotions();
        return LiveCatalogSyncResult(
          updated: false,
          notModified: true,
          activeCount: cached.length,
          removedCount: 0,
          source: 'backoff',
          syncedAt: current,
          catalogVersion: await _database.readPreference(_versionKey),
        );
      }

      final cooldown = await _effectiveCooldown();
      if (cooldown > Duration.zero) {
        final last = await lastSyncedAt();
        if (last != null && current.difference(last.toUtc()) < cooldown) {
          final cached = await _database.readCachedPromotions();
          if (cached.isNotEmpty) {
            return LiveCatalogSyncResult(
              updated: false,
              notModified: true,
              activeCount: cached.length,
              removedCount: 0,
              source: 'cooldown',
              syncedAt: current,
              catalogVersion: await _database.readPreference(_versionKey),
            );
          }
        }
      }
    }

    // 1. Live Supabase backend sync (when SUPABASE_URL is configured).
    if (_hasRemoteBackend) {
      try {
        final rows = await _supabase
            .from('active_promotions')
            .select()
            .limit(200);
        final active = <Promotion>[];
        for (final raw in rows as List<dynamic>) {
          final map = Map<String, dynamic>.from(raw as Map);
          if (_isInactiveStatus(map)) continue;
          final parsed = Promotion.fromJson(map);
          final check = PromotionActualiser.verifyPromotion(
            parsed,
            now: current,
            maxAgeDays: maxAgeDays,
          );
          if (check.isValid) {
            active.add(check.normalized);
          }
        }
        final removed = await _applySnapshot(
          activePromotions: active,
          revokedIds: const [],
          version: 'supabase-${current.toIso8601String()}',
          etag: null,
          syncedAt: current,
        );
        return LiveCatalogSyncResult(
          updated: true,
          notModified: false,
          activeCount: active.length,
          removedCount: removed,
          source: 'supabase',
          syncedAt: current,
          catalogVersion: 'supabase',
        );
      } on Exception catch (error) {
        debugPrint('OTA-001: Supabase live sync fallback (${error.runtimeType})');
      }
    }

    // 2. Hosted Over-The-Air JSON feed (works with static CDN / Firebase
    // Hosting — zero app update on sale status change).
    final uri = _liveCatalogUri;
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      try {
        final storedEtag =
            force ? null : await _database.readPreference(_etagKey);
        final response = await _httpClient.get(
          uri,
          headers: {
            'Accept': 'application/json',
            'Cache-Control': force ? 'no-cache' : 'max-age=300',
            if (storedEtag != null && storedEtag.isNotEmpty)
              'If-None-Match': storedEtag,
          },
        ).timeout(const Duration(seconds: 6));

        if (response.statusCode == 429 || response.statusCode >= 500) {
          final retrySec =
              int.tryParse(response.headers['retry-after'] ?? '') ??
                  (response.statusCode == 429 ? 300 : 120);
          final clamped = retrySec.clamp(30, 900);
          await _database.writePreference(
            _backoffUntilKey,
            current.add(Duration(seconds: clamped)).toIso8601String(),
          );
        } else if (response.statusCode == 304) {
          await _database.writePreference(_backoffUntilKey, '');
          await _database.writePreference(_lastSyncKey, current.toIso8601String());
          final cached = await _database.readCachedPromotions();
          return LiveCatalogSyncResult(
            updated: false,
            notModified: true,
            activeCount: cached.length,
            removedCount: 0,
            source: 'ota_feed',
            syncedAt: current,
            catalogVersion: await _database.readPreference(_versionKey),
          );
        } else if (response.statusCode == 200 &&
            response.bodyBytes.length <= _maxPayloadBytes) {
          await _database.writePreference(_backoffUntilKey, '');
          final decoded = response.bodyBytes.length >= 65536
              ? await compute(_decodeOtaCatalogBytes, response.bodyBytes)
              : _decodeOtaCatalogBytes(response.bodyBytes);
          if (decoded is Map<String, dynamic>) {
            final rawList = decoded['promotions'] as List<dynamic>? ?? const [];
            final revokedIds = <String>{
              for (final id
                  in (decoded['revoked_ids'] as List<dynamic>? ?? const []))
                if (id is String && id.trim().isNotEmpty) id.trim(),
            };
            final active = <Promotion>[];
            for (final entry in rawList) {
              if (entry is! Map) continue;
              final map = Map<String, dynamic>.from(entry);
              final id = map['id']?.toString() ?? '';
              if (_isInactiveStatus(map)) {
                if (id.isNotEmpty) revokedIds.add(id);
                continue;
              }
              final parsed = Promotion.fromJson(map);
              final check = PromotionActualiser.verifyPromotion(
                parsed,
                now: current,
                maxAgeDays: maxAgeDays,
              );
              if (check.isValid) {
                active.add(check.normalized);
              } else if (id.isNotEmpty) {
                revokedIds.add(id);
              }
            }

            final version = (decoded['catalog_version'] as String?) ??
                (decoded['generated_at'] as String?) ??
                current.toIso8601String();
            final removed = await _applySnapshot(
              activePromotions: active,
              revokedIds: revokedIds.toList(growable: false),
              version: version,
              etag: response.headers['etag'],
              syncedAt: current,
            );
            return LiveCatalogSyncResult(
              updated: true,
              notModified: false,
              activeCount: active.length,
              removedCount: removed,
              source: 'ota_feed',
              syncedAt: current,
              catalogVersion: version,
            );
          }
        }
      } on Object catch (error) {
        debugPrint('OTA-002: Live feed unavailable (${error.runtimeType})');
      }
    }

    final existing = await _database.readCachedPromotions();
    return LiveCatalogSyncResult(
      updated: false,
      notModified: false,
      activeCount: existing.length,
      removedCount: 0,
      source: 'cache',
      syncedAt: current,
      catalogVersion: await _database.readPreference(_versionKey),
    );
  }

  static bool _isInactiveStatus(Map<String, dynamic> map) {
    if (map['is_hidden'] == true || map['hidden'] == true) return true;
    final status = (map['status'] as String?)?.trim().toLowerCase();
    if (status != null &&
        status.isNotEmpty &&
        status != 'active' &&
        status != 'published') {
      return true;
    }
    return false;
  }

  Future<int> _applySnapshot({
    required List<Promotion> activePromotions,
    required List<String> revokedIds,
    required String version,
    required String? etag,
    required DateTime syncedAt,
  }) async {
    final activeIds = activePromotions.map((p) => p.id).toSet();
    final previousSynced = await _readSyncedIds();

    // Remove promotions explicitly revoked OR previously synced via OTA/catalog
    // that are no longer active in the latest live feed.
    final toRemove = <String>{...revokedIds};
    for (final prevId in previousSynced) {
      if (!activeIds.contains(prevId)) {
        toRemove.add(prevId);
      }
    }
    // Also remove any bundled catalog row (`30000000-...`) that disappeared
    // from the live feed when its sale ended or was paused.
    final cachedIds = await _database.readCachedPromotionIds();
    for (final id in cachedIds) {
      if (id.startsWith('30000000-0000-4000-8000-') && !activeIds.contains(id)) {
        toRemove.add(id);
      }
    }

    var removedCount = 0;
    if (toRemove.isNotEmpty) {
      removedCount =
          await _database.deletePromotionsByIds(toRemove.toList(growable: false));
    }
    if (activePromotions.isNotEmpty) {
      await _database.cachePromotions(
        activePromotions.map((p) => p.toCacheRow()).toList(growable: false),
      );
    }

    await _database.writePreference(_versionKey, version);
    await _database.writePreference(_lastSyncKey, syncedAt.toIso8601String());
    await _database.writePreference(
      _syncedIdsKey,
      jsonEncode(activeIds.toList(growable: false)),
    );
    if (etag != null && etag.isNotEmpty) {
      await _database.writePreference(_etagKey, etag);
    }
    return removedCount;
  }

  Future<Set<String>> _readSyncedIds() async {
    final raw = await _database.readPreference(_syncedIdsKey);
    if (raw == null || raw.isEmpty) return const <String>{};
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.map((e) => e.toString()).toSet();
    } on Object {
      return const <String>{};
    }
  }
}
