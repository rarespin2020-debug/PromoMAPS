import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/auth_session.dart';
import '../local/app_database.dart';

class SavedWatchlist {
  const SavedWatchlist({
    required this.watchwords,
    required this.latitude,
    required this.longitude,
    required this.radiusKm,
  });

  final List<String> watchwords;
  final double latitude;
  final double longitude;
  final double radiusKm;
}

class WatchlistRepository {
  WatchlistRepository(
    this._client, [
    this._database,
    this._authService,
  ]);

  final SupabaseClient _client;
  final AppDatabase? _database;
  final AuthSessionService? _authService;

  Future<AppUser?> _resolveUser() async {
    if (_authService != null) return _authService.currentUser();
    final remote = _client.auth.currentUser;
    if (remote != null && !remote.isAnonymous) {
      return AppUser.fromSupabase(remote);
    }
    return null;
  }

  Future<SavedWatchlist?> load() async {
    final user = await _resolveUser();
    if (user == null || user.isAnonymous || !user.isRemote) {
      if (_database == null) return null;
      final ownerKey = (user != null && !user.isAnonymous) ? user.id : 'device';
      final raw = await _database.readPreference(
            '${AuthSessionService.localWatchlistPrefix}$ownerKey',
          ) ??
          (ownerKey != 'device'
              ? await _database.readPreference(
                  '${AuthSessionService.localWatchlistPrefix}device',
                )
              : null);
      if (raw == null || raw.isEmpty) return null;
      final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      return SavedWatchlist(
        watchwords: (decoded['watchwords'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(growable: false),
        latitude: (decoded['latitude'] as num).toDouble(),
        longitude: (decoded['longitude'] as num).toDouble(),
        radiusKm: (decoded['radius_km'] as num).toDouble(),
      );
    }
    final row = await _client
        .from('watchlists')
        .select('latitude, longitude, radius_km')
        .eq('user_id', user.id)
        .maybeSingle();
    if (row == null) return null;
    final termRows = await _client
        .from('watchlist_terms')
        .select('term')
        .eq('user_id', user.id);
    return SavedWatchlist(
      watchwords: termRows
          .map((termRow) => termRow['term']! as String)
          .toList(growable: false),
      latitude: (row['latitude'] as num).toDouble(),
      longitude: (row['longitude'] as num).toDouble(),
      radiusKm: (row['radius_km'] as num).toDouble(),
    );
  }

  Future<void> save({
    required List<String> watchwords,
    required double latitude,
    required double longitude,
    required double radiusKm,
  }) async {
    final user = await _resolveUser();
    if (user == null || user.isAnonymous || !user.isRemote) {
      if (_database == null) {
        throw StateError('WATCH-005: local storage unavailable for watchlist');
      }
      final ownerKey = (user != null && !user.isAnonymous) ? user.id : 'device';
      await _database.writePreference(
        '${AuthSessionService.localWatchlistPrefix}$ownerKey',
        jsonEncode({
          'watchwords': watchwords,
          'latitude': latitude,
          'longitude': longitude,
          'radius_km': radiusKm,
        }),
      );
      return;
    }
    await _client.rpc(
      'save_watchlist',
      params: {
        'p_watchwords': watchwords,
        'p_latitude': latitude,
        'p_longitude': longitude,
        'p_radius_km': radiusKm,
      },
    );
  }
}
