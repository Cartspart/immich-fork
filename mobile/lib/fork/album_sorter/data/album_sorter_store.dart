import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/app/settings.drift.dart';
import 'package:immich_mobile/fork/album_sorter/model/album_sorter_models.dart';

/// Persists [AlbumSorterPrefs] as one JSON row in the existing `settings` table (same approach as the other fork
/// features: no migration, upstream ignores unknown keys).
class AlbumSorterStore {
  static const String settingsKey = 'fork.album_sorter.prefs';

  final Drift _db;

  const AlbumSorterStore(this._db);

  Future<AlbumSorterPrefs> load() async {
    try {
      final row = await (_db.select(_db.settingsEntity)..where((t) => t.key.equals(settingsKey))).getSingleOrNull();
      final raw = row?.value;
      return raw == null ? const AlbumSorterPrefs() : AlbumSorterPrefs.fromJson(jsonDecode(raw));
    } catch (_) {
      return const AlbumSorterPrefs();
    }
  }

  Future<void> save(AlbumSorterPrefs prefs) {
    return _db
        .into(_db.settingsEntity)
        .insertOnConflictUpdate(
          SettingsEntityCompanion.insert(
            key: settingsKey,
            value: Value(jsonEncode(prefs.toJson())),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }
}
