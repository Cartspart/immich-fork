import 'package:drift/drift.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

/// A SQL string together with its positional (`?`) variables, in order of appearance.
class SqlStatement {
  final String sql;
  final List<Variable> variables;

  const SqlStatement(this.sql, this.variables);
}

/// SQL for the non-default sort orders.
///
/// ## Why this exists
/// Upstream's main-timeline query (`merged_asset.drift`) is hard-wired to order by the stored `group_date` /
/// `created_at` ("date taken") and is index-backed. Sorting by modified or added date needs a different ordering *and*
/// matching day buckets, so those two get their own queries here instead of editing upstream's generated SQL. The
/// default sort keeps using upstream's query untouched.
///
/// ## Contract with the timeline
/// For a given sort, the bucket query and the asset query MUST agree: assets are ordered by `(day DESC, timestamp DESC,
/// id DESC)` where `day` is the very same expression the bucket query groups by. That keeps every bucket's assets
/// contiguous, which is what lets the UI pair "rows of N assets" with headers by running offset.
///
/// ## Mirrored upstream logic
/// The WHERE clauses below mirror `lib/data/db/main/query/merged_asset.drift` (same visibility / stack / device-album
/// rules) so the total asset count is identical for every sort. If that file changes upstream, update
/// [_remoteMainFilter] and [_localMainFilter] to match (the fork's update guide has a check for this).
///
/// ## Which date is used
/// * [TimelineSortField.modified]: `updated_at` (the file's modified time, synced from the server's `fileModifiedAt`;
///   for device-only assets the device's modified time).
/// * [TimelineSortField.added]: `uploaded_at` (the server's `createdAt`, i.e. when the asset was added to Immich).
///   Device-only assets have not been added yet, so they fall back to their own created date.
class SortedTimelineSql {
  const SortedTimelineSql._();

  // Remote assets are always aliased `rae`, device assets `lae`, as in upstream's SQL.
  static String _remoteTimestamp(TimelineSortField sort) => switch (sort) {
    TimelineSortField.modified => 'rae.updated_at',
    TimelineSortField.added => 'COALESCE(rae.uploaded_at, rae.created_at)',
    TimelineSortField.taken => throw ArgumentError('The default sort uses the upstream query, not SortedTimelineSql'),
  };

  static String _localTimestamp(TimelineSortField sort) => switch (sort) {
    TimelineSortField.modified => 'lae.updated_at',
    TimelineSortField.added => 'lae.created_at',
    TimelineSortField.taken => throw ArgumentError('The default sort uses the upstream query, not SortedTimelineSql'),
  };

  // Local calendar day as YYYY-MM-DD. The COALESCE keeps a malformed timestamp from producing a NULL bucket.
  static String _day(String timestamp) => "COALESCE(date($timestamp, 'localtime'), '1970-01-01')";

  // julianday() makes ordering independent of how drift happened to format the stored text timestamp.
  static String _order(String timestamp) => 'julianday($timestamp)';

  static String _inList(List<String> ids, List<Variable> variables) {
    variables.addAll(ids.map(Variable.withString));
    return '(${List.filled(ids.length, '?').join(', ')})';
  }

  static String _remoteMainFilter(List<String> userIds, List<Variable> variables) =>
      '''
rae.deleted_at IS NULL
AND rae.visibility = 0
AND rae.owner_id IN ${_inList(userIds, variables)}
AND rae.group_date IS NOT NULL
AND (rae.stack_id IS NULL OR rae.id = se.primary_asset_id)''';

  static String _localMainFilter(List<String> userIds, List<Variable> variables) =>
      '''
NOT EXISTS (
  SELECT 1 FROM remote_asset_entity rae2
  WHERE rae2.checksum = lae.checksum AND rae2.owner_id IN ${_inList(userIds, variables)}
)
AND EXISTS (
  SELECT 1 FROM local_album_asset_entity laa
  INNER JOIN local_album_entity la ON laa.album_id = la.id
  WHERE laa.asset_id = lae.id AND la.backup_selection = 0
)
AND NOT EXISTS (
  SELECT 1 FROM local_album_asset_entity laa
  INNER JOIN local_album_entity la ON laa.album_id = la.id
  WHERE laa.asset_id = lae.id AND la.backup_selection = 2
)
AND lae.group_date IS NOT NULL''';

  /// Day buckets (`asset_count`, `bucket_date`) for the main timeline, newest first.
  static SqlStatement mainBuckets(List<String> userIds, TimelineSortField sort) {
    final variables = <Variable>[];
    final remoteFilter = _remoteMainFilter(userIds, variables);
    final localFilter = _localMainFilter(userIds, variables);
    final sql =
        '''
SELECT COUNT(*) AS asset_count, sort_day AS bucket_date
FROM (
  SELECT ${_day(_remoteTimestamp(sort))} AS sort_day
  FROM remote_asset_entity rae
  LEFT JOIN stack_entity se ON rae.stack_id = se.id
  WHERE $remoteFilter
  UNION ALL
  SELECT ${_day(_localTimestamp(sort))} AS sort_day
  FROM local_asset_entity lae
  WHERE $localFilter
)
GROUP BY sort_day
ORDER BY sort_day DESC''';
    return SqlStatement(sql, variables);
  }

  /// One page of asset keys (`kind` = 'r' remote / 'l' device-only, `id`, `local_id`) for the main timeline.
  static SqlStatement mainAssetKeys(
    List<String> userIds,
    TimelineSortField sort, {
    required int offset,
    required int count,
  }) {
    final variables = <Variable>[];
    final remoteFilter = _remoteMainFilter(userIds, variables);
    final localFilter = _localMainFilter(userIds, variables);
    variables
      ..add(Variable.withInt(count))
      ..add(Variable.withInt(offset));
    final sql =
        '''
SELECT kind, id, local_id
FROM (
  SELECT
    'r' AS kind,
    rae.id AS id,
    (SELECT lae2.id FROM local_asset_entity lae2 WHERE lae2.checksum = rae.checksum LIMIT 1) AS local_id,
    ${_day(_remoteTimestamp(sort))} AS sort_day,
    ${_order(_remoteTimestamp(sort))} AS sort_ts
  FROM remote_asset_entity rae
  LEFT JOIN stack_entity se ON rae.stack_id = se.id
  WHERE $remoteFilter
  UNION ALL
  SELECT
    'l' AS kind,
    lae.id AS id,
    NULL AS local_id,
    ${_day(_localTimestamp(sort))} AS sort_day,
    ${_order(_localTimestamp(sort))} AS sort_ts
  FROM local_asset_entity lae
  WHERE $localFilter
)
ORDER BY sort_day DESC, sort_ts DESC, id DESC
LIMIT ? OFFSET ?''';
    return SqlStatement(sql, variables);
  }

  /// Day buckets for a remote album. [ascending] follows the album's own order setting.
  static SqlStatement albumBuckets(String albumId, TimelineSortField sort, {required bool ascending}) {
    final direction = ascending ? 'ASC' : 'DESC';
    final sql =
        '''
SELECT COUNT(*) AS asset_count, ${_day(_remoteTimestamp(sort))} AS bucket_date
FROM remote_asset_entity rae
INNER JOIN remote_album_asset_entity raa ON raa.asset_id = rae.id
WHERE rae.deleted_at IS NULL AND raa.album_id = ?
GROUP BY bucket_date
ORDER BY bucket_date $direction''';
    return SqlStatement(sql, [Variable.withString(albumId)]);
  }

  /// One page of asset keys for a remote album, in the same order as [albumBuckets].
  static SqlStatement albumAssetKeys(
    String albumId,
    TimelineSortField sort, {
    required bool ascending,
    required int offset,
    required int count,
  }) {
    final direction = ascending ? 'ASC' : 'DESC';
    final sql =
        '''
SELECT
  'r' AS kind,
  rae.id AS id,
  (SELECT lae.id FROM local_asset_entity lae WHERE lae.checksum = rae.checksum LIMIT 1) AS local_id
FROM remote_asset_entity rae
INNER JOIN remote_album_asset_entity raa ON raa.asset_id = rae.id
WHERE rae.deleted_at IS NULL AND raa.album_id = ?
ORDER BY ${_day(_remoteTimestamp(sort))} $direction, ${_order(_remoteTimestamp(sort))} $direction, rae.id $direction
LIMIT ? OFFSET ?''';
    return SqlStatement(sql, [Variable.withString(albumId), Variable.withInt(count), Variable.withInt(offset)]);
  }
}
