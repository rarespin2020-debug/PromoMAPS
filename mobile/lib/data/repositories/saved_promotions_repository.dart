import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/auth_session.dart';
import '../local/app_database.dart';
import '../models/promotion.dart';

class SavedPromotionsRepository {
  SavedPromotionsRepository(
    this._database, [
    this._client,
    this._authService,
  ]);

  final AppDatabase _database;
  final SupabaseClient? _client;
  final AuthSessionService? _authService;
  static const _prefix = 'saved-promotion:';
  static const _lastSyncKey = 'saved_promotions_last_sync';

  Future<AppUser?> _resolveUser() async {
    if (_authService != null) return _authService.currentUser();
    final remote = _client?.auth.currentUser;
    if (remote != null && !remote.isAnonymous) {
      return AppUser.fromSupabase(remote);
    }
    return null;
  }

  Future<List<Promotion>> all() async {
    final client = _client;
    if (client != null || _authService != null) {
      final user = await _resolveUser();
      if (user == null || user.isAnonymous || !user.isRemote || client == null) {
        return _localAll();
      }
      try {
        final idRows = await client
            .from('saved_promotions')
            .select('promotion_id')
            .eq('user_id', user.id);
        final remoteIds = idRows
            .map((row) => row['promotion_id'] as String)
            .toSet();

        final localRows = await _localAll();
        final localById = <String, Promotion>{
          for (final item in localRows) item.id: item,
        };
        for (final localId in localById.keys.toList()) {
          if (!remoteIds.contains(localId)) {
            await (_database.delete(_database.localPreferences)
                  ..where((preference) =>
                      preference.key.equals('$_prefix$localId')))
                .go();
            localById.remove(localId);
          }
        }

        final lastSync = await _database.readPreference(_lastSyncKey);
        final deltaQuery = client
            .from('saved_promotions')
            .select('created_at, promotion:promotions(*)')
            .eq('user_id', user.id);
        final deltaRows = (lastSync != null && lastSync.isNotEmpty)
            ? await deltaQuery.gt('created_at', lastSync)
            : await deltaQuery;

        var newestSync = lastSync;
        for (final row in deltaRows) {
          final createdAt = row['created_at'] as String?;
          if (createdAt != null &&
              (newestSync == null || createdAt.compareTo(newestSync) > 0)) {
            newestSync = createdAt;
          }
          final promotion = row['promotion'];
          if (promotion is Map) {
            final parsed =
                Promotion.fromJson(Map<String, dynamic>.from(promotion));
            localById[parsed.id] = parsed;
            await _database.writePreference(
              '$_prefix${parsed.id}',
              jsonEncode(parsed.toJson()),
            );
          }
        }

        final missingIds = remoteIds
            .where((id) => !localById.containsKey(id))
            .toList(growable: false);
        if (missingIds.isNotEmpty) {
          final backfilled = await client
              .from('saved_promotions')
              .select('promotion:promotions(*)')
              .eq('user_id', user.id)
              .inFilter('promotion_id', missingIds);
          for (final row in backfilled) {
            final promotion = row['promotion'];
            if (promotion is Map) {
              final parsed =
                  Promotion.fromJson(Map<String, dynamic>.from(promotion));
              localById[parsed.id] = parsed;
              await _database.writePreference(
                '$_prefix${parsed.id}',
                jsonEncode(parsed.toJson()),
              );
            }
          }
        }

        if (newestSync != null && newestSync != lastSync) {
          await _database.writePreference(_lastSyncKey, newestSync);
        }

        return remoteIds
            .where(localById.containsKey)
            .map((id) => localById[id]!)
            .toList(growable: false);
      } on Exception catch (error) {
        debugPrint(
          'APP-019: remote saved offers unavailable (${error.runtimeType})',
        );
        return _localAll();
      }
    }
    return _localAll();
  }

  Future<List<Promotion>> _localAll() async {
    final rows = await (_database.select(_database.localPreferences)
          ..where((preference) => preference.key.like('$_prefix%'))
          ..orderBy([(preference) => OrderingTerm.desc(preference.key)]))
        .get();
    return rows
        .map(
          (row) => Promotion.fromJson(
            Map<String, dynamic>.from(
              jsonDecode(row.value) as Map<String, dynamic>,
            ),
          ),
        )
        .toList(growable: false);
  }

  Future<bool> contains(String promotionId) async {
    final client = _client;
    if (client != null || _authService != null) {
      final user = await _resolveUser();
      if (user != null && !user.isAnonymous && user.isRemote && client != null) {
        try {
          final result = await client
              .from('saved_promotions')
              .select('promotion_id')
              .eq('user_id', user.id)
              .eq('promotion_id', promotionId)
              .maybeSingle();
          return result != null;
        } on Exception {
          return await _database.readPreference('$_prefix$promotionId') != null;
        }
      }
    }
    return await _database.readPreference('$_prefix$promotionId') != null;
  }

  Future<void> save(Promotion promotion) async {
    final client = _client;
    if (client != null || _authService != null) {
      final user = await _resolveUser();
      if (user != null && !user.isAnonymous && user.isRemote && client != null) {
        await client.from('saved_promotions').upsert({
          'user_id': user.id,
          'promotion_id': promotion.id,
        });
      }
    }
    await _database.writePreference(
      '$_prefix${promotion.id}',
      jsonEncode(promotion.toJson()),
    );
  }

  Future<void> remove(String promotionId) async {
    final client = _client;
    if (client != null || _authService != null) {
      final user = await _resolveUser();
      if (user != null && !user.isAnonymous && user.isRemote && client != null) {
        await client
            .from('saved_promotions')
            .delete()
            .eq('user_id', user.id)
            .eq('promotion_id', promotionId);
      }
    }
    await (_database.delete(_database.localPreferences)
          ..where(
              (preference) => preference.key.equals('$_prefix$promotionId')))
        .go();
  }
}
