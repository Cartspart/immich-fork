import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/app/settings.drift.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

/// Persists [TimelineViewPrefsState] as one JSON row in the app's existing `settings` table.
///
/// Upstream's `SettingsRepository` ignores rows whose key it does not know, so this row is invisible to it. Using that
/// table (instead of a new one) means no schema migration and nothing to regenerate.
class TimelineViewPrefsStore {
  static const String settingsKey = 'fork.timeline_view.prefs';

  final Drift _db;

  const TimelineViewPrefsStore(this._db);

  Future<TimelineViewPrefsState> load() async {
    try {
      final row = await (_db.select(_db.settingsEntity)..where((t) => t.key.equals(settingsKey))).getSingleOrNull();
      final raw = row?.value;
      if (raw == null) {
        return TimelineViewPrefsState.defaults;
      }
      return TimelineViewPrefsState.fromJson(jsonDecode(raw));
    } catch (_) {
      // A corrupt or unreadable row must never break the photos tab; fall back to the defaults.
      return TimelineViewPrefsState.defaults;
    }
  }

  Future<void> save(TimelineViewPrefsState state) {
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
