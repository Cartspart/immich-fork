import 'package:drift/drift.dart';
import 'package:immich_mobile/fork/album_sorter/model/album_sorter_models.dart';
import 'package:immich_mobile/fork/timeline_view/data/sorted_timeline_sql.dart' show SqlStatement;

/// SQL for the album sorter. Only server photos are sorted (a photo has to be on the server to join an album).
class AlbumSorterSql {
  const AlbumSorterSql._();

  // Same timestamps as the timeline: "taken" is the asset's created date. julianday() keeps the order independent of how
  // drift formats the stored text timestamp.
  static String _timestamp(SorterOrderField field) => switch (field) {
    SorterOrderField.taken => 'julianday(rae.created_at)',
    SorterOrderField.modified => 'julianday(rae.updated_at)',
    SorterOrderField.added => 'julianday(COALESCE(rae.uploaded_at, rae.created_at))',
  };

  /// Ids of the photos to sort, in order. The same photos the Photos tab shows (own, not trashed, not archived or
  /// locked, one per stack), optionally limited to one album. Ids only, so even a very large library is a small result.
  static SqlStatement orderedIds({
    required List<String> userIds,
    required SorterOrderField field,
    required bool ascending,
    String? albumId,
  }) {
    final variables = <Variable>[];
    final String albumJoin;
    if (albumId == null) {
      albumJoin = '';
    } else {
      albumJoin = 'INNER JOIN remote_album_asset_entity raa ON raa.asset_id = rae.id AND raa.album_id = ?';
      variables.add(Variable.withString(albumId));
    }
    variables.addAll(userIds.map(Variable.withString));
    final owners = List.filled(userIds.length, '?').join(', ');
    final direction = ascending ? 'ASC' : 'DESC';
    final sql =
        '''
SELECT rae.id AS id
FROM remote_asset_entity rae
LEFT JOIN stack_entity se ON rae.stack_id = se.id
$albumJoin
WHERE rae.deleted_at IS NULL
  AND rae.visibility = 0
  AND rae.owner_id IN ($owners)
  AND rae.group_date IS NOT NULL
  AND (rae.stack_id IS NULL OR rae.id = se.primary_asset_id)
ORDER BY ${_timestamp(field)} $direction, rae.id $direction''';
    return SqlStatement(sql, variables);
  }

  /// (`asset_id`, `album_id`) rows for the given photos.
  static SqlStatement membership(List<String> assetIds) {
    final marks = List.filled(assetIds.length, '?').join(', ');
    return SqlStatement(
      'SELECT asset_id, album_id FROM remote_album_asset_entity WHERE asset_id IN ($marks)',
      assetIds.map(Variable.withString).toList(),
    );
  }
}
