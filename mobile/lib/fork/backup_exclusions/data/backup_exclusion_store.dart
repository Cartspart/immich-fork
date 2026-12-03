import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/app/settings.drift.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';

/// Keeps [ExclusionState] as one JSON row in the existing `settings` table (no migration; upstream ignores the key).
class BackupExclusionStore {
  static const String settingsKey = 'fork.backup_exclusions';

  final Drift _db;

  const BackupExclusionStore(this._db);

  Future<ExclusionState> load() async {
    try {
      final row = await (_db.select(_db.settingsEntity)..where((t) => t.key.equals(settingsKey))).getSingleOrNull();
      final raw = row?.value;
      return raw == null ? const ExclusionState() : ExclusionState.fromJson(jsonDecode(raw));
    } catch (_) {
      return const ExclusionState();
    }
  }

  Future<void> save(ExclusionState state) {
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
