import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/app/settings.drift.dart';

/// One value of type [T] kept as a single row of the app's existing `settings` table (key/value).
///
/// Every fork feature that needs to remember something uses this, instead of a table of its own: no schema migration,
/// nothing to regenerate, and upstream's `SettingsRepository` ignores keys it does not know. A missing, unreadable or
/// corrupt row yields [fallback], so a bad value can never break a screen.
///
/// Keys in use (all start with `fork.`): `timeline_view.prefs`, `device_albums.sort`, `album_sorter.prefs`,
/// `backup_exclusions`, `photo_state.watch`, `smart_delete.dual_mode`.
class ForkSettingsStore<T> {
  final Drift _db;
  final String key;
  final T fallback;
  final T Function(String raw) _decode;
  final String Function(T value) _encode;

  /// Stores [T] as the raw string produced by [encode].
  ForkSettingsStore.raw(
    this._db,
    this.key, {
    required T Function(String raw) decode,
    required String Function(T value) encode,
    required this.fallback,
  }) : _decode = decode,
       _encode = encode;

  /// Stores [T] as JSON.
  ForkSettingsStore.json(
    Drift db,
    String key, {
    required T Function(Object? json) fromJson,
    required Object? Function(T value) toJson,
    required T fallback,
  }) : this.raw(
         db,
         key,
         decode: (raw) => fromJson(jsonDecode(raw)),
         encode: (value) => jsonEncode(toJson(value)),
         fallback: fallback,
       );

  Future<T> load() async {
    try {
      final row = await (_db.select(_db.settingsEntity)..where((t) => t.key.equals(key))).getSingleOrNull();
      final raw = row?.value;
      return raw == null ? fallback : _decode(raw);
    } catch (_) {
      return fallback;
    }
  }

  Future<void> save(T value) {
    return _db
        .into(_db.settingsEntity)
        .insertOnConflictUpdate(
          SettingsEntityCompanion.insert(key: key, value: Value(_encode(value)), updatedAt: Value(DateTime.now())),
        );
  }
}
