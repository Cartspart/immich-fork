import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/app/settings.drift.dart';
import 'package:immich_mobile/fork/photo_state/model/photo_state_models.dart';

/// Keeps [WatchState] as one JSON row in the existing `settings` table (local only, never mirrored to the server).
class WatchStore {
  static const String settingsKey = 'fork.photo_state.watch';

  final Drift _db;

  const WatchStore(this._db);

  Future<WatchState> load() async {
    try {
      final row = await (_db.select(_db.settingsEntity)..where((t) => t.key.equals(settingsKey))).getSingleOrNull();
      final raw = row?.value;
      return raw == null ? const WatchState() : WatchState.fromJson(jsonDecode(raw));
    } catch (_) {
      return const WatchState();
    }
  }

  Future<void> save(WatchState state) {
    return _db
        .into(_db.settingsEntity)
        .insertOnConflictUpdate(
          SettingsEntityCompanion.insert(
            key: settingsKey,
            value: Value(jsonEncode(state.toJson())),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }
}
