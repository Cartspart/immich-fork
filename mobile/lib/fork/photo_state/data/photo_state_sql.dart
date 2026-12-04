import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';

/// Read-only queries on the local database for the photo state model (no network).
class PhotoStateSql {
  final Drift _db;

  const PhotoStateSql(this._db);

  /// For [checksums] owned by [userId]: those live on the server, and those in the server trash.
  Future<({Set<String> live, Set<String> trashed})> serverPresence(String userId, Iterable<String> checksums) async {
    final list = checksums.toSet().toList();
    if (list.isEmpty) {
      return (live: <String>{}, trashed: <String>{});
    }
    final rows = await _db
        .customSelect(
          '''
SELECT checksum, MAX(CASE WHEN deleted_at IS NULL THEN 1 ELSE 0 END) AS live
FROM remote_asset_entity
WHERE owner_id = ?1 AND checksum IN (SELECT value FROM json_each(?2))
GROUP BY checksum
''',
          variables: [Variable.withString(userId), Variable.withString(jsonEncode(list))],
        )
        .get();
    final live = <String>{};
    final trashed = <String>{};
    for (final r in rows) {
      (r.read<int>('live') == 1 ? live : trashed).add(r.read<String>('checksum'));
    }
    return (live: live, trashed: trashed);
  }

  /// Of [checksums], those on the phone in a backed-up album (and not in an excluded one), with that album's name.
  Future<Map<String, String>> backedUpOnPhone(Iterable<String> checksums) async {
    final list = checksums.toSet().toList();
    if (list.isEmpty) {
      return {};
    }
    final rows = await _db
        .customSelect(
          '''
SELECT lae.checksum AS checksum, MIN(la.name) AS album
FROM local_asset_entity lae
JOIN local_album_asset_entity laa ON laa.asset_id = lae.id
JOIN local_album_entity la ON la.id = laa.album_id
WHERE lae.checksum IN (SELECT value FROM json_each(?1))
  AND la.backup_selection = 0
  AND NOT EXISTS (
    SELECT 1 FROM local_album_asset_entity x
    JOIN local_album_entity xa ON xa.id = x.album_id
    WHERE x.asset_id = lae.id AND xa.backup_selection = 2
  )
GROUP BY lae.checksum
''',
          variables: [Variable.withString(jsonEncode(list))],
        )
        .get();
    return {for (final r in rows) r.read<String>('checksum'): r.read<String>('album')};
  }

  /// How many server photos [userId] has locally. Zero means the server data has not been synced (yet), so nothing
  /// can be concluded from a photo's absence.
  Future<int> remoteCount(String userId) async {
    final row = await _db
        .customSelect('SELECT COUNT(*) AS n FROM remote_asset_entity WHERE owner_id = ?1', variables: [Variable.withString(userId)])
        .getSingle();
    return row.read<int>('n');
  }
}
