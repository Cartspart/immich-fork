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
/// For a given sort, the bucket query and the asset-order query MUST agree: assets are ordered by `(day DESC, timestamp DESC,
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
/// * [TimelineSortField.size]: the server's `file_size` (largest first, unknown sizes last). There are no dated
///   sections in this order, so the whole result is one bucket and the asset order ignores the day entirely.
class SortedTimelineSql {
  const SortedTimelineSql._();

  // Remote assets are always aliased `rae`, device assets `lae`, as in upstream's SQL.
  static String _remoteTimestamp(TimelineSortField sort) => switch (sort) {
    TimelineSortField.modified => 'rae.updated_at',
    TimelineSortField.added => 'COALESCE(rae.uploaded_at, rae.created_at)',
    // Size and date taken are handled by _remoteDay/_remoteOrder; the ascending variants are normalised by `.field`.
    _ => throw ArgumentError('Not a plain date sort: $sort'),
  };

  static String _localTimestamp(TimelineSortField sort) => switch (sort) {
    TimelineSortField.modified => 'lae.updated_at',
    TimelineSortField.added => 'lae.created_at',
    _ => throw ArgumentError('Not a plain date sort: $sort'),
  };

  static bool _isSize(TimelineSortField sort) => sort == TimelineSortField.size;

  // Size order has no days: every asset shares one constant "day" (a single bucket) and is ordered by size alone.
  static const String _sizeDay = "'1970-01-01'";
  // Unknown sizes (device-only photos) always come last, whichever way the order runs.
  static String _remoteSizeOrder(bool asc) => asc ? 'COALESCE(ex.file_size, 9223372036854775807)' : 'COALESCE(ex.file_size, -1)';
  static String _localSizeOrder(bool asc) => asc ? '9223372036854775807' : '-1';
  static const String _sizeJoin = 'LEFT JOIN remote_exif_entity ex ON ex.asset_id = rae.id';

  // Date taken (used when a filter is active, since upstream's query cannot filter): the stored `group_date` day and
  // `created_at`, exactly what upstream's own query orders by.
  static bool _isTaken(TimelineSortField sort) => sort == TimelineSortField.taken;

  static String _remoteDay(TimelineSortField sort) => _isSize(sort)
      ? _sizeDay
      : _isTaken(sort)
      ? 'rae.group_date'
      : _day(_remoteTimestamp(sort));
  static String _localDay(TimelineSortField sort) => _isSize(sort)
      ? _sizeDay
      : _isTaken(sort)
      ? 'lae.group_date'
      : _day(_localTimestamp(sort));
  static String _remoteOrder(TimelineSortField sort, bool asc) => _isSize(sort)
      ? _remoteSizeOrder(asc)
      : _isTaken(sort)
      ? _order('rae.created_at')
      : _order(_remoteTimestamp(sort));
  static String _localOrder(TimelineSortField sort, bool asc) => _isSize(sort)
      ? _localSizeOrder(asc)
      : _isTaken(sort)
      ? _order('lae.created_at')
      : _order(_localTimestamp(sort));

  // A phone photo with the same checksum exists.
  static const String _hasPhoneCopy = 'EXISTS (SELECT 1 FROM local_asset_entity lx WHERE lx.checksum = rae.checksum)';

  /// The server-side states to show: live and on the phone too (synced), live and server only, and/or in the trash.
  static String _remoteState(TimelineFilter filter) {
    final parts = <String>[];
    if (filter.synced || filter.serverOnly) {
      final copy = filter.synced && filter.serverOnly ? '' : (filter.synced ? ' AND $_hasPhoneCopy' : ' AND NOT $_hasPhoneCopy');
      parts.add('(rae.deleted_at IS NULL$copy)');
    }
    if (filter.trashed) {
      parts.add('rae.deleted_at IS NOT NULL');
    }
    return parts.isEmpty ? '0' : '(${parts.join(' OR ')})';
  }

  /// Phone-only photos (waiting to upload or excluded from backup; the two are not told apart).
  static String _localState(TimelineFilter filter) => filter.deviceOnly ? '1' : '0';

  // Local calendar day as YYYY-MM-DD. The COALESCE keeps a malformed timestamp from producing a NULL bucket.
  static String _day(String timestamp) => "COALESCE(date($timestamp, 'localtime'), '1970-01-01')";

  // julianday() makes ordering independent of how drift happened to format the stored text timestamp.
  static String _order(String timestamp) => 'julianday($timestamp)';

  static String _inList(List<String> ids, List<Variable> variables) {
    variables.addAll(ids.map(Variable.withString));
    return '(${List.filled(ids.length, '?').join(', ')})';
  }

  static String _remoteMainFilter(List<String> userIds, List<Variable> variables, TimelineFilter filter) =>
      '''
${_remoteState(filter)}
AND rae.visibility = 0
AND rae.owner_id IN ${_inList(userIds, variables)}
AND rae.group_date IS NOT NULL
AND (rae.stack_id IS NULL OR rae.id = se.primary_asset_id)''';

  static String _localMainFilter(List<String> userIds, List<Variable> variables, TimelineFilter filter) =>
      '''
${_localState(filter)}
AND NOT EXISTS (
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
  static SqlStatement mainBuckets(
    List<String> userIds,
    TimelineSortField sortChoice, [
    TimelineFilter filter = TimelineFilter.defaults,
  ]) {
    final sort = sortChoice.field;
    final dir = sortChoice.ascending ? 'ASC' : 'DESC';
    final variables = <Variable>[];
    final remoteFilter = _remoteMainFilter(userIds, variables, filter);
    final localFilter = _localMainFilter(userIds, variables, filter);
    final sql =
        '''
SELECT COUNT(*) AS asset_count, sort_day AS bucket_date
FROM (
  SELECT ${_remoteDay(sort)} AS sort_day
  FROM remote_asset_entity rae
  LEFT JOIN stack_entity se ON rae.stack_id = se.id
  WHERE $remoteFilter
  UNION ALL
  SELECT ${_localDay(sort)} AS sort_day
  FROM local_asset_entity lae
  WHERE $localFilter
)
GROUP BY sort_day
ORDER BY sort_day $dir''';
    return SqlStatement(sql, variables);
  }

  /// Every asset key (`kind` = 'r' remote / 'l' device-only, `id`) of the main timeline in display order.
  ///
  /// Returned whole (ids only, so it is small) and cached by the caller; pages are then slices of that list. This
  /// avoids re-sorting the entire library for every page request, which a LIMIT/OFFSET query would do.
  static SqlStatement mainAssetOrder(
    List<String> userIds,
    TimelineSortField sortChoice, [
    TimelineFilter filter = TimelineFilter.defaults,
  ]) {
    final sort = sortChoice.field;
    final asc = sortChoice.ascending;
    final dir = asc ? 'ASC' : 'DESC';
    final variables = <Variable>[];
    final remoteFilter = _remoteMainFilter(userIds, variables, filter);
    final localFilter = _localMainFilter(userIds, variables, filter);
    final sql =
        '''
SELECT kind, id
FROM (
  SELECT
    'r' AS kind,
    rae.id AS id,
    ${_remoteDay(sort)} AS sort_day,
    ${_remoteOrder(sort, asc)} AS sort_ts
  FROM remote_asset_entity rae
  ${_isSize(sort) ? _sizeJoin : ''}
  LEFT JOIN stack_entity se ON rae.stack_id = se.id
  WHERE $remoteFilter
  UNION ALL
  SELECT
    'l' AS kind,
    lae.id AS id,
    ${_localDay(sort)} AS sort_day,
    ${_localOrder(sort, asc)} AS sort_ts
  FROM local_asset_entity lae
  WHERE $localFilter
)
ORDER BY sort_day $dir, sort_ts $dir, id $dir''';
    return SqlStatement(sql, variables);
  }

  /// Day buckets for a remote album. [ascending] follows the album's own order setting.
  static SqlStatement albumBuckets(
    String albumId,
    TimelineSortField sortChoice, {
    required bool ascending,
    TimelineFilter filter = TimelineFilter.defaults,
  }) {
    final sort = sortChoice.field;
    // The album's own order setting applies to the newest-first sorts; "oldest/smallest first" always runs ascending.
    final direction = ascending || sortChoice.ascending ? 'ASC' : 'DESC';
    final sql =
        '''
SELECT COUNT(*) AS asset_count, ${_remoteDay(sort)} AS bucket_date
FROM remote_asset_entity rae
INNER JOIN remote_album_asset_entity raa ON raa.asset_id = rae.id
WHERE ${_remoteState(filter)} AND raa.album_id = ?
GROUP BY bucket_date
ORDER BY bucket_date $direction''';
    return SqlStatement(sql, [Variable.withString(albumId)]);
  }

  /// Every asset key of a remote album in the same order as [albumBuckets] (see [mainAssetOrder] for why it is whole).
  static SqlStatement albumAssetOrder(
    String albumId,
    TimelineSortField sortChoice, {
    required bool ascending,
    TimelineFilter filter = TimelineFilter.defaults,
  }) {
    final sort = sortChoice.field;
    // File size follows the chosen direction only (not the album's date order); dates follow either.
    final direction = _isSize(sort)
        ? (sortChoice.ascending ? 'ASC' : 'DESC')
        : (ascending || sortChoice.ascending ? 'ASC' : 'DESC');
    final sql =
        '''
SELECT 'r' AS kind, rae.id AS id
FROM remote_asset_entity rae
${_isSize(sort) ? _sizeJoin : ''}
INNER JOIN remote_album_asset_entity raa ON raa.asset_id = rae.id
WHERE ${_remoteState(filter)} AND raa.album_id = ?
ORDER BY ${_remoteDay(sort)} $direction, ${_remoteOrder(sort, direction == 'ASC')} $direction, rae.id $direction''';
    return SqlStatement(sql, [Variable.withString(albumId)]);
  }

  // ---- Locked folder -----------------------------------------------------------------------------------------------

  // Same rows as upstream's `locked` query: the signed-in user's live assets whose visibility is "locked" (3).
  // AssetType.video is 2; both numbers are the enum indexes the tables store.
  static String _lockedWhere(TimelineFilter filter) =>
      'rae.deleted_at IS NULL AND rae.visibility = 3 AND rae.group_date IS NOT NULL AND rae.owner_id = ?${filter.videosOnly ? ' AND rae.type = 2' : ''}';

  /// Day buckets for the locked folder.
  static SqlStatement lockedBuckets(String userId, TimelineSortField sortChoice, [TimelineFilter filter = TimelineFilter.defaults]) {
    final sort = sortChoice.field;
    final dir = sortChoice.ascending ? 'ASC' : 'DESC';
    return SqlStatement(
      'SELECT COUNT(*) AS asset_count, ${_remoteDay(sort)} AS bucket_date FROM remote_asset_entity rae '
      'WHERE ${_lockedWhere(filter)} GROUP BY bucket_date ORDER BY bucket_date $dir',
      [Variable.withString(userId)],
    );
  }

  /// Every asset key of the locked folder in the same order as [lockedBuckets].
  static SqlStatement lockedAssetOrder(String userId, TimelineSortField sortChoice, [TimelineFilter filter = TimelineFilter.defaults]) {
    final sort = sortChoice.field;
    final asc = sortChoice.ascending;
    final dir = asc ? 'ASC' : 'DESC';
    return SqlStatement(
      "SELECT 'r' AS kind, rae.id AS id FROM remote_asset_entity rae ${_isSize(sort) ? _sizeJoin : ''} "
      'WHERE ${_lockedWhere(filter)} '
      'ORDER BY ${_remoteDay(sort)} $dir, ${_remoteOrder(sort, asc)} $dir, rae.id $dir',
      [Variable.withString(userId)],
    );
  }

  // ---- Device screens ("On this device" albums and Recents) -------------------------------------------------------

  // A server record of the signed-in user with the same checksum exists (what the cloud badge on a device photo shows).
  static const String _hasServerRecord =
      'EXISTS (SELECT 1 FROM remote_asset_entity r WHERE r.checksum = lae.checksum '
      'AND r.owner_id IN (SELECT id FROM auth_user_entity LIMIT 1))';

  static String _deviceTimestamp(TimelineSortField sort) =>
      sort.field == TimelineSortField.modified ? 'lae.updated_at' : 'lae.created_at';

  static String _deviceState(TimelineFilter filter) {
    if (filter.synced && filter.deviceOnly) {
      return '1';
    }
    if (filter.synced) {
      return _hasServerRecord;
    }
    if (filter.deviceOnly) {
      return 'NOT $_hasServerRecord';
    }
    return '0';
  }

  // [albumId] null = every photo on the device (Recents).
  static String _deviceFrom(String? albumId, List<Variable> variables) {
    if (albumId == null) {
      return 'local_asset_entity lae';
    }
    variables.add(Variable.withString(albumId));
    return 'local_asset_entity lae INNER JOIN local_album_asset_entity laa ON laa.asset_id = lae.id AND laa.album_id = ?';
  }

  /// Day buckets for a device album ([albumId]) or all device photos (null), by date taken or date modified.
  static SqlStatement deviceBuckets(String? albumId, TimelineSortField sort, TimelineFilter filter) {
    final variables = <Variable>[];
    final from = _deviceFrom(albumId, variables);
    final day = _day(_deviceTimestamp(sort));
    return SqlStatement(
      'SELECT COUNT(*) AS asset_count, $day AS bucket_date FROM $from WHERE ${_deviceState(filter)} '
      'GROUP BY bucket_date ORDER BY bucket_date ${sort.ascending ? 'ASC' : 'DESC'}',
      variables,
    );
  }

  /// Every photo key of a device screen in display order (same ordering contract as [mainAssetOrder]).
  static SqlStatement deviceAssetOrder(String? albumId, TimelineSortField sort, TimelineFilter filter) {
    final variables = <Variable>[];
    final from = _deviceFrom(albumId, variables);
    final timestamp = _deviceTimestamp(sort);
    final dir = sort.ascending ? 'ASC' : 'DESC';
    return SqlStatement(
      "SELECT 'l' AS kind, lae.id AS id FROM $from WHERE ${_deviceState(filter)} "
      'ORDER BY ${_day(timestamp)} $dir, ${_order(timestamp)} $dir, lae.id $dir',
      variables,
    );
  }
}
