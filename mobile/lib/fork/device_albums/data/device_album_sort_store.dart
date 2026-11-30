import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/app/settings.drift.dart';
import 'package:immich_mobile/fork/device_albums/model/device_album_sort.dart';

/// Persists the "On this device" sort as one JSON row in the existing `settings` table (same approach as the
/// timeline-view prefs: no migration, upstream ignores unknown keys).
class DeviceAlbumSortStore {
  static const String settingsKey = 'fork.device_albums.sort';

  final Drift _db;

  const DeviceAlbumSortStore(this._db);

  Future<DeviceAlbumSort> load() async {
    try {
      final row = await (_db.select(_db.settingsEntity)..where((t) => t.key.equals(settingsKey))).getSingleOrNull();
      final raw = row?.value;
      return raw == null ? DeviceAlbumSort.defaults : DeviceAlbumSort.fromJson(jsonDecode(raw));
    } catch (_) {
      return DeviceAlbumSort.defaults;
    }
  }

  Future<void> save(DeviceAlbumSort sort) {
    return _db
        .into(_db.settingsEntity)
        .insertOnConflictUpdate(
          SettingsEntityCompanion.insert(
            key: settingsKey,
            value: Value(jsonEncode(sort.toJson())),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }
}
