import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'app_database.g.dart';

class CachedPromotions extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text().nullable()();
  TextColumn get product => text().nullable()();
  TextColumn get discount => text().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get validFrom => text().nullable()();
  TextColumn get validTo => text().nullable()();
  TextColumn get terms => text().nullable()();
  RealColumn get latitude => real().nullable()();
  RealColumn get longitude => real().nullable()();
  TextColumn get sourceUrl => text().nullable()();
  TextColumn get detailsJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class LocalPreferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(tables: [CachedPromotions, LocalPreferences])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (migrator) async {
          await migrator.createAll();
          await customStatement(
            'CREATE INDEX IF NOT EXISTS idx_cached_promotions_lat_lng '
            'ON cached_promotions (latitude, longitude)',
          );
        },
        onUpgrade: (migrator, from, to) async {
          if (from < 2) {
            await migrator.addColumn(
                cachedPromotions, cachedPromotions.validFrom);
            await migrator.addColumn(cachedPromotions, cachedPromotions.terms);
            await migrator.addColumn(
                cachedPromotions, cachedPromotions.sourceUrl);
          }
          if (from < 3) {
            await migrator.addColumn(
              cachedPromotions,
              cachedPromotions.detailsJson,
            );
          }
          if (from < 4) {
            await customStatement(
              'CREATE INDEX IF NOT EXISTS idx_cached_promotions_lat_lng '
              'ON cached_promotions (latitude, longitude)',
            );
          }
        },
      );

  Future<void> initialize() async {
    await customSelect('SELECT 1').get();
  }

  Future<List<Map<String, Object?>>> readCachedPromotions() =>
      customSelect('SELECT * FROM cached_promotions ORDER BY created_at DESC')
          .get()
          .then(
            (rows) => rows
                .map(
                  (row) => {
                    for (final entry in row.data.entries)
                      entry.key: entry.value,
                  },
                )
                .toList(),
          );

  /// Fast indexed bounding-box query so map panning and nearby searches only
  /// hydrate promotions in the active geographic region instead of scanning
  /// the entire nationwide catalog.
  Future<List<Map<String, Object?>>> readCachedPromotionsInBounds({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
  }) =>
      customSelect(
        'SELECT * FROM cached_promotions '
        'WHERE latitude >= ? AND latitude <= ? '
        'AND longitude >= ? AND longitude <= ? '
        'ORDER BY created_at DESC',
        variables: [
          Variable.withReal(minLat),
          Variable.withReal(maxLat),
          Variable.withReal(minLng),
          Variable.withReal(maxLng),
        ],
      ).get().then(
            (rows) => rows
                .map(
                  (row) => {
                    for (final entry in row.data.entries)
                      entry.key: entry.value,
                  },
                )
                .toList(growable: false),
          );

  Future<Map<String, Object?>?> readCachedPromotionById(String id) async {
    final rows = await customSelect(
      'SELECT * FROM cached_promotions WHERE id = ? LIMIT 1',
      variables: [Variable.withString(id)],
    ).get();
    if (rows.isEmpty) return null;
    final row = rows.first;
    return {
      for (final entry in row.data.entries) entry.key: entry.value,
    };
  }

  Future<bool> hasAnyCachedPromotions() async {
    final rows =
        await customSelect('SELECT 1 FROM cached_promotions LIMIT 1').get();
    return rows.isNotEmpty;
  }

  Future<List<String>> readCachedPromotionIds() async {
    final rows = await customSelect('SELECT id FROM cached_promotions').get();
    return rows
        .map((row) => row.data['id'] as String? ?? '')
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> cachePromotions(List<Map<String, Object?>> rows) async {
    await batch((batch) {
      batch.insertAllOnConflictUpdate(
        cachedPromotions,
        rows.map(
          (row) => CachedPromotionsCompanion.insert(
            id: row['id']! as String,
            title: row['title']! as String,
            description: Value(row['description'] as String?),
            product: Value(row['product'] as String?),
            discount: Value(row['discount'] as String?),
            createdAt: row['created_at']! as String,
            validFrom: Value(row['valid_from'] as String?),
            validTo: Value(row['valid_to'] as String?),
            terms: Value(row['terms'] as String?),
            latitude: Value((row['latitude'] as num?)?.toDouble()),
            longitude: Value((row['longitude'] as num?)?.toDouble()),
            sourceUrl: Value(row['source_url'] as String?),
            detailsJson: Value(row['details_json'] as String?),
          ),
        ),
      );
    });
  }

  static const int _deleteChunkSize = 400;

  /// Deletes promotions by ID in safe SQLite chunks (<= 400 bind variables per
  /// statement) inside a single transaction so legacy Android SQLite (< 3.32,
  /// 999 variable cap) and modern SQLite (32,766 cap) never throw
  /// `SqliteException(1): too many SQL variables`.
  Future<int> deletePromotionsByIds(List<String> ids) async {
    if (ids.isEmpty) return 0;
    if (ids.length <= _deleteChunkSize) {
      return (delete(cachedPromotions)..where((row) => row.id.isIn(ids))).go();
    }
    return transaction(() async {
      var totalDeleted = 0;
      for (var i = 0; i < ids.length; i += _deleteChunkSize) {
        final end =
            (i + _deleteChunkSize < ids.length) ? i + _deleteChunkSize : ids.length;
        final chunk = ids.sublist(i, end);
        totalDeleted += await (delete(cachedPromotions)
              ..where((row) => row.id.isIn(chunk)))
            .go();
      }
      return totalDeleted;
    });
  }

  Future<String?> readPreference(String key) async =>
      (await (select(localPreferences)..where((row) => row.key.equals(key)))
              .getSingleOrNull())
          ?.value;

  Future<void> writePreference(String key, String value) =>
      into(localPreferences).insertOnConflictUpdate(
        LocalPreferencesCompanion.insert(key: key, value: value),
      );

  /// Clears user-scoped local preferences (saved offers, watchlists, saved
  /// stores, local auth session, consent, sync cursor) during account deletion
  /// so no personal data lingers on device.
  Future<void> clearUserSessionData() async {
    await (delete(localPreferences)
          ..where((row) =>
              row.key.like('saved-promotion:%') |
              row.key.like('local_watchlist:%') |
              row.key.like('local_saved_stores:%') |
              row.key.like('local_auth_%') |
              row.key.like('local_moderation_%') |
              row.key.equals('telemetry_consent') |
              row.key.equals('saved_promotions_last_sync') |
              row.key.equals('positive_action_count') |
              row.key.equals('feedback_prompt_shown')))
        .go();
  }
}

LazyDatabase _openConnection() => LazyDatabase(() async {
      final directory = await getApplicationDocumentsDirectory();
      final file = File(p.join(directory.path, 'promotions.sqlite'));
      return NativeDatabase.createInBackground(file);
    });
