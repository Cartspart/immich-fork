import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.drift.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.drift.dart';
import 'package:immich_mobile/domain/models/album/album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/fork/timeline_view/data/sorted_timeline_sql.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:stream_transform/stream_transform.dart';

/// Timeline queries for the sort orders upstream does not offer (modified date, date added).
///
/// Each method returns an upstream-shaped `TimelineQuery`, so the result plugs straight into `TimelineService`. Buckets
/// are always **day-level**; week/month/year/none grouping is applied afterwards by `regroupBuckets`.
///
/// Assets are fetched in two steps: a raw-SQL query returns only the ordered keys (`kind`, `id`, `local_id`), then the
/// full rows are loaded with drift's typed API and mapped with upstream's own `toDto` helpers. That avoids duplicating
/// upstream's row-to-asset mapping, and it runs inside one transaction so both steps see the same data.
class TimelineViewSortedQueries {
  final Drift _db;

  const TimelineViewSortedQueries(this._db);

  /// Main timeline (own + partner assets and not-yet-backed-up device assets).
  TimelineQuery main(List<String> userIds, TimelineSortField sort) => (
    bucketSource: () => _watchMainBuckets(userIds, sort),
    assetSource: (offset, count) => _loadMainAssets(userIds, sort, offset: offset, count: count),
    origin: TimelineOrigin.main,
  );

  /// A remote album, ordered ascending or descending according to the album's own order setting.
  TimelineQuery remoteAlbum(String albumId, TimelineSortField sort) => (
    bucketSource: () => _watchAlbumBuckets(albumId, sort),
    assetSource: (offset, count) => _loadAlbumAssets(albumId, sort, offset: offset, count: count),
    origin: TimelineOrigin.remoteAlbum,
  );

  Stream<List<Bucket>> _watchMainBuckets(List<String> userIds, TimelineSortField sort) {
    if (userIds.isEmpty) {
      return Stream.value(const <Bucket>[]);
    }
    final statement = SortedTimelineSql.mainBuckets(userIds, sort);
    return _db
        .customSelect(
          statement.sql,
          variables: statement.variables,
          readsFrom: {
            _db.remoteAssetEntity,
            _db.localAssetEntity,
            _db.stackEntity,
            _db.localAlbumAssetEntity,
            _db.localAlbumEntity,
          },
        )
        .watch()
        .map(_toBuckets);
  }

  Future<List<BaseAsset>> _loadMainAssets(
    List<String> userIds,
    TimelineSortField sort, {
    required int offset,
    required int count,
  }) {
    if (userIds.isEmpty) {
      return Future.value(const <BaseAsset>[]);
    }
    final statement = SortedTimelineSql.mainAssetKeys(userIds, sort, offset: offset, count: count);
    return _loadAssets(statement);
  }

  Stream<List<Bucket>> _watchAlbumBuckets(String albumId, TimelineSortField sort) {
    // Re-evaluated whenever the album row changes, so toggling the album's asc/desc order refreshes the timeline.
    return (_db.remoteAlbumEntity.select()..where((row) => row.id.equals(albumId))).watch().switchMap<List<Bucket>>((
      albums,
    ) {
      if (albums.isEmpty) {
        return Stream.value(const <Bucket>[]);
      }
      final ascending = albums.first.order == AlbumAssetOrder.asc;
      final statement = SortedTimelineSql.albumBuckets(albumId, sort, ascending: ascending);
      return _db
          .customSelect(
            statement.sql,
            variables: statement.variables,
            readsFrom: {_db.remoteAssetEntity, _db.remoteAlbumAssetEntity},
          )
          .watch()
          .map(_toBuckets);
    });
  }

  Future<List<BaseAsset>> _loadAlbumAssets(
    String albumId,
    TimelineSortField sort, {
    required int offset,
    required int count,
  }) async {
    final album = await (_db.remoteAlbumEntity.select()..where((row) => row.id.equals(albumId))).getSingleOrNull();
    if (album == null) {
      return const <BaseAsset>[];
    }
    final statement = SortedTimelineSql.albumAssetKeys(
      albumId,
      sort,
      ascending: album.order == AlbumAssetOrder.asc,
      offset: offset,
      count: count,
    );
    return _loadAssets(statement);
  }

  List<Bucket> _toBuckets(List<QueryRow> rows) {
    return [
      for (final row in rows)
        TimeBucket(date: DateTime.parse(row.read<String>('bucket_date')), assetCount: row.read<int>('asset_count')),
    ];
  }

  Future<List<BaseAsset>> _loadAssets(SqlStatement statement) {
    return _db.transaction(() async {
      final keyRows = await _db
          .customSelect(
            statement.sql,
            variables: statement.variables,
            readsFrom: {_db.remoteAssetEntity, _db.localAssetEntity, _db.remoteAlbumAssetEntity},
          )
          .get();

      final keys = [
        for (final row in keyRows)
          (
            isRemote: row.read<String>('kind') == 'r',
            id: row.read<String>('id'),
            localId: row.readNullable<String>('local_id'),
          ),
      ];

      final remoteIds = [
        for (final key in keys)
          if (key.isRemote) key.id,
      ];
      final localIds = [
        for (final key in keys)
          if (!key.isRemote) key.id,
      ];

      final remoteRows = <String, RemoteAssetEntityData>{};
      if (remoteIds.isNotEmpty) {
        final rows = await (_db.select(_db.remoteAssetEntity)..where((row) => row.id.isIn(remoteIds))).get();
        for (final row in rows) {
          remoteRows[row.id] = row;
        }
      }

      final localRows = <String, LocalAssetEntityData>{};
      if (localIds.isNotEmpty) {
        final rows = await (_db.select(_db.localAssetEntity)..where((row) => row.id.isIn(localIds))).get();
        for (final row in rows) {
          localRows[row.id] = row;
        }
      }

      final assets = <BaseAsset>[];
      for (final key in keys) {
        if (key.isRemote) {
          final row = remoteRows[key.id];
          if (row != null) {
            assets.add(row.toDto(localId: key.localId));
          }
        } else {
          final row = localRows[key.id];
          if (row != null) {
            assets.add(row.toDto());
          }
        }
      }
      return assets;
    });
  }
}
