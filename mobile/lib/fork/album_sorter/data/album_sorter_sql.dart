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

  /// The timestamp as whole milliseconds since the epoch (the unit of the saved "continue from" point).
  static String _timestampMs(SorterOrderField field) => 'CAST(ROUND((${_timestamp(field)} - 2440587.5) * 86400000.0) AS INTEGER)';

  /// The [field] timestamp (`t`, in ms) of one photo.
  static SqlStatement timeOf(String assetId, SorterOrderField field) => SqlStatement(
    'SELECT ${_timestampMs(field)} AS t FROM remote_asset_entity rae WHERE rae.id = ?',
    [Variable.withString(assetId)],
  );

  /// Ids of the photos to sort, in order. The same photos the Photos tab shows (own, not trashed, not archived or
  /// locked, one per stack), optionally limited to one album. Ids only, so even a very large library is a small result.
  static SqlStatement orderedIds({
    required List<String> userIds,
    required SorterOrderField field,
    required bool ascending,
    String? albumId,
    bool onlyUnsorted = false,
    int? afterMs,
    int? limit,
  }) {
    final variables = <Variable>[];
    Variable? afterVariable;
    final String albumJoin;
    if (albumId == null) {
      albumJoin = '';
    } else {
      albumJoin = 'INNER JOIN remote_album_asset_entity raa ON raa.asset_id = rae.id AND raa.album_id = ?';
      variables.add(Variable.withString(albumId));
    }
    variables.addAll(userIds.map(Variable.withString));
    final owners = List.filled(userIds.length, '?').join(', ');
    // "Not filed yet": in no album, or (sorting one album) in no other album than that one.
    var unsorted = '';
    if (onlyUnsorted) {
      if (albumId == null) {
        unsorted = '\n  AND NOT EXISTS (SELECT 1 FROM remote_album_asset_entity o WHERE o.asset_id = rae.id)';
      } else {
        unsorted = '\n  AND NOT EXISTS (SELECT 1 FROM remote_album_asset_entity o WHERE o.asset_id = rae.id AND o.album_id <> ?)';
        variables.add(Variable.withString(albumId));
      }
    }
    // Only photos strictly after [afterMs] in the chosen direction.
    var after = '';
    if (afterMs != null) {
      after = '\n  AND ${_timestampMs(field)} ${ascending ? '>' : '<'} ?';
      afterVariable = Variable.withInt(afterMs);
    }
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
  AND (rae.stack_id IS NULL OR rae.id = se.primary_asset_id)$unsorted$after
ORDER BY ${_timestamp(field)} $direction, rae.id $direction${limit == null ? '' : ' LIMIT $limit'}''';
    if (afterVariable != null) {
      variables.add(afterVariable);
    }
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
