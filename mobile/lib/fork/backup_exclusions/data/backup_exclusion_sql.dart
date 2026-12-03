import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';

/// A photo in the server trash that also sits on the phone in an album that is backed up.
class TrashedSyncedPhoto {
  final String checksum;
  final String name;
  final String album;
  final String? localId;

  const TrashedSyncedPhoto({required this.checksum, required this.name, required this.album, this.localId});
}

/// Read-only queries on the local database (nothing here touches the network).
class BackupExclusionSql {
  final Drift _db;

  const BackupExclusionSql(this._db);

  /// Trashed server photos (owned by [userId]) whose phone copy is in a backed-up album and not in an excluded one.
  /// One row per photo.
  Future<List<TrashedSyncedPhoto>> trashedWithSyncedCopy(String userId) async {
    final rows = await _db
        .customSelect(
          '''
SELECT rae.checksum AS checksum, rae.name AS name, MIN(la.name) AS album, MIN(lae.id) AS local_id
FROM remote_asset_entity rae
JOIN local_asset_entity lae ON lae.checksum = rae.checksum
JOIN local_album_asset_entity laa ON laa.asset_id = lae.id
JOIN local_album_entity la ON la.id = laa.album_id
WHERE rae.owner_id = ?1
  AND rae.deleted_at IS NOT NULL
  AND la.backup_selection = ?2
  AND NOT EXISTS (
    SELECT 1 FROM local_album_asset_entity x
    JOIN local_album_entity xa ON xa.id = x.album_id
    WHERE x.asset_id = lae.id AND xa.backup_selection = ?3
  )
GROUP BY rae.checksum
ORDER BY rae.name COLLATE NOCASE
''',
          variables: [
            Variable.withString(userId),
            Variable.withInt(0), // BackupSelection.selected
            Variable.withInt(2), // BackupSelection.excluded
          ],
        )
        .get();
    return [
      for (final r in rows)
        TrashedSyncedPhoto(
          checksum: r.read<String>('checksum'),
          name: r.read<String>('name'),
          album: r.read<String>('album'),
          localId: r.read<String?>('local_id'),
        ),
    ];
  }

  /// For the given phone photos: checksum and album name of those that sit in a backed-up album (and not in an excluded
  /// one), i.e. the ones automatic backup would upload again if their server copy disappeared.
  Future<List<({String checksum, String album})>> syncedInfo(Iterable<String> localIds) async {
    final list = localIds.toList();
    if (list.isEmpty) {
      return [];
    }
    final rows = await _db
        .customSelect(
          '''
SELECT lae.checksum AS checksum, MIN(la.name) AS album
FROM local_asset_entity lae
JOIN local_album_asset_entity laa ON laa.asset_id = lae.id
JOIN local_album_entity la ON la.id = laa.album_id
WHERE lae.id IN (SELECT value FROM json_each(?1))
  AND lae.checksum IS NOT NULL
  AND la.backup_selection = ?2
  AND NOT EXISTS (
    SELECT 1 FROM local_album_asset_entity x
    JOIN local_album_entity xa ON xa.id = x.album_id
    WHERE x.asset_id = lae.id AND xa.backup_selection = ?3
  )
GROUP BY lae.id
''',
          variables: [Variable.withString(jsonEncode(list)), Variable.withInt(0), Variable.withInt(2)],
        )
        .get();
    return [for (final r in rows) (checksum: r.read<String>('checksum'), album: r.read<String>('album'))];
  }

  /// Which of [checksums] exist on the phone.
  Future<Set<String>> presentChecksums(Iterable<String> checksums) async {
    final list = checksums.toList();
    if (list.isEmpty) {
      return {};
    }
    final rows = await _db
        .customSelect(
          'SELECT DISTINCT checksum FROM local_asset_entity WHERE checksum IN (SELECT value FROM json_each(?1))',
          variables: [Variable.withString(jsonEncode(list))],
        )
        .get();
    return {for (final r in rows) r.read<String>('checksum')};
  }

  /// Number of phone photos not hashed yet, and the total number of phone photos.
  Future<({int unhashed, int total})> deviceCounts() async {
    final row = await _db
        .customSelect(
          'SELECT COUNT(*) AS total, COUNT(*) FILTER (WHERE checksum IS NULL) AS unhashed FROM local_asset_entity',
        )
        .getSingle();
    return (unhashed: row.read<int>('unhashed'), total: row.read<int>('total'));
  }

  /// The phone photo for each of [checksums] (one per checksum).
  Future<Map<String, LocalAsset>> localAssets(Iterable<String> checksums) async {
    final list = checksums.toList();
    if (list.isEmpty) {
      return {};
    }
    final rows = await (_db.select(_db.localAssetEntity)..where((t) => t.checksum.isIn(list))).get();
    final result = <String, LocalAsset>{};
    for (final row in rows) {
      final checksum = row.checksum;
      if (checksum != null) {
        result.putIfAbsent(checksum, () => row.toDto());
      }
    }
    return result;
  }
}
