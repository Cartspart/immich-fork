import 'dart:convert';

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
  TimelineQuery main(
    List<String> userIds,
    TimelineSortField sort, {
    TimelineFilter filter = TimelineFilter.defaults,
  }) {
    final order = _AssetOrder(
      load: () => userIds.isEmpty
          ? Future.value(const <_AssetKey>[])
          : _loadKeys(SortedTimelineSql.mainAssetOrder(userIds, sort, filter), {
              _db.remoteAssetEntity,
              _db.localAssetEntity,
              _db.stackEntity,
              _db.localAlbumAssetEntity,
              _db.localAlbumEntity,
              _db.remoteExifEntity, // file-size order reads it
            }),
    );
    return (
      bucketSource: () => _watchMainBuckets(userIds, sort, filter).map(order.invalidateOn),
      assetSource: (offset, count) => order.page(offset, count, _hydrate),
      origin: TimelineOrigin.main,
    );
  }

  /// The locked folder (the user's assets with locked visibility), by any date or by file size, optionally videos only.
  TimelineQuery locked(String userId, TimelineSortField sort, {TimelineFilter filter = TimelineFilter.defaults}) {
    final tables = <ResultSetImplementation>{_db.remoteAssetEntity, _db.localAssetEntity, if (sort.isSize) _db.remoteExifEntity};
    final order = _AssetOrder(load: () => _loadKeys(SortedTimelineSql.lockedAssetOrder(userId, sort, filter), tables));
    final buckets = SortedTimelineSql.lockedBuckets(userId, sort, filter);
    return (
      bucketSource: () => _db
          .customSelect(buckets.sql, variables: buckets.variables, readsFrom: tables)
          .watch()
          .map(_toBuckets)
          .map(order.invalidateOn),
      assetSource: (offset, count) => order.page(offset, count, _hydrate),
      origin: TimelineOrigin.lockedFolder,
    );
  }

  /// A remote album, ordered ascending or descending according to the album's own order setting.
  TimelineQuery remoteAlbum(
    String albumId,
    TimelineSortField sort, {
    TimelineFilter filter = TimelineFilter.defaults,
  }) {
    final order = _AssetOrder(
      load: () async {
        final album = await (_db.remoteAlbumEntity.select()..where((row) => row.id.equals(albumId))).getSingleOrNull();
        if (album == null) {
          return const <_AssetKey>[];
        }
        final statement = SortedTimelineSql.albumAssetOrder(
          albumId,
          sort,
          ascending: album.order == AlbumAssetOrder.asc,
          filter: filter,
        );
        return _loadKeys(statement, {
          _db.remoteAssetEntity,
          _db.localAssetEntity,
          _db.remoteAlbumAssetEntity,
          _db.remoteExifEntity,
        });
      },
    );
    return (
      bucketSource: () => _watchAlbumBuckets(albumId, sort, filter).map(order.invalidateOn),
      assetSource: (offset, count) => order.page(offset, count, _hydrate),
      origin: TimelineOrigin.remoteAlbum,
    );
  }

  /// A device album ([albumId]) or every device photo (null), by date taken or modified, optionally filtered by
  /// whether the photo has a server record.
  TimelineQuery device(String? albumId, TimelineSortField sort, {TimelineFilter filter = TimelineFilter.defaults}) {
    final tables = <ResultSetImplementation>{
      _db.localAssetEntity,
      _db.localAlbumAssetEntity,
      _db.remoteAssetEntity,
      _db.authUserEntity,
    };
    final order = _AssetOrder(
      load: () => _loadKeys(SortedTimelineSql.deviceAssetOrder(albumId, sort, filter), tables),
    );
    final buckets = SortedTimelineSql.deviceBuckets(albumId, sort, filter);
    return (
      bucketSource: () => _db
          .customSelect(buckets.sql, variables: buckets.variables, readsFrom: tables)
          .watch()
          .map(_toBuckets)
          .map(order.invalidateOn),
      assetSource: (offset, count) => order.page(offset, count, (keys) => _hydrate(keys, linkServer: true)),
      origin: TimelineOrigin.localAlbum,
    );
  }

  Stream<List<Bucket>> _watchMainBuckets(List<String> userIds, TimelineSortField sort, TimelineFilter filter) {
    if (userIds.isEmpty) {
      return Stream.value(const <Bucket>[]);
    }
    final statement = SortedTimelineSql.mainBuckets(userIds, sort, filter);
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
            if (sort.isSize) _db.remoteExifEntity,
          },
        )
        .watch()
        .map(_toBuckets);
  }

  Stream<List<Bucket>> _watchAlbumBuckets(String albumId, TimelineSortField sort, TimelineFilter filter) {
    // Re-evaluated whenever the album row changes, so toggling the album's asc/desc order refreshes the timeline.
    return (_db.remoteAlbumEntity.select()..where((row) => row.id.equals(albumId))).watch().switchMap<List<Bucket>>((
      albums,
    ) {
      if (albums.isEmpty) {
        return Stream.value(const <Bucket>[]);
      }
      final ascending = albums.first.order == AlbumAssetOrder.asc;
      final statement = SortedTimelineSql.albumBuckets(albumId, sort, ascending: ascending, filter: filter);
      return _db
          .customSelect(
            statement.sql,
            variables: statement.variables,
            readsFrom: {
              _db.remoteAssetEntity,
              _db.localAssetEntity,
              _db.remoteAlbumAssetEntity,
              if (sort.isSize) _db.remoteExifEntity,
            },
          )
          .watch()
          .map(_toBuckets);
    });
  }

  List<Bucket> _toBuckets(List<QueryRow> rows) {
    return [
      for (final row in rows)
        TimeBucket(date: DateTime.parse(row.read<String>('bucket_date')), assetCount: row.read<int>('asset_count')),
    ];
  }

  Future<List<_AssetKey>> _loadKeys(SqlStatement statement, Set<ResultSetImplementation> readsFrom) async {
    final rows = await _db.customSelect(statement.sql, variables: statement.variables, readsFrom: readsFrom).get();
    return [for (final row in rows) (isRemote: row.read<String>('kind') == 'r', id: row.read<String>('id'))];
  }

  /// Loads the full assets for one page of keys, in the page's order. Runs in one transaction so every lookup sees
  /// the same data.
  Future<List<BaseAsset>> _hydrate(List<_AssetKey> keys, {bool linkServer = false}) {
    if (keys.isEmpty) {
      return Future.value(const <BaseAsset>[]);
    }
    return _db.transaction(() async {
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

      // Link server assets to the device copy with the same checksum (what upstream's SQL does per row), but only for
      // the assets of this page.
      final deviceIdByChecksum = <String, String>{};
      final checksums = {for (final row in remoteRows.values) row.checksum};
      if (checksums.isNotEmpty) {
        final rows = await (_db.select(_db.localAssetEntity)..where((row) => row.checksum.isIn(checksums))).get();
        for (final row in rows) {
          final checksum = row.checksum;
          if (checksum != null) {
            deviceIdByChecksum.putIfAbsent(checksum, () => row.id);
          }
        }
      }

      final localRows = <String, LocalAssetEntityData>{};
      if (localIds.isNotEmpty) {
        final rows = await (_db.select(_db.localAssetEntity)..where((row) => row.id.isIn(localIds))).get();
        for (final row in rows) {
          localRows[row.id] = row;
        }
      }

      // Device screens: link each phone photo to its server record (for the cloud badge and the actions).
      final serverIdByChecksum = <String, String>{};
      if (linkServer) {
        final checksums = [
          for (final row in localRows.values)
            if (row.checksum != null) row.checksum!,
        ];
        if (checksums.isNotEmpty) {
          final rows = await _db
              .customSelect(
                'SELECT checksum, id FROM remote_asset_entity WHERE checksum IN (SELECT value FROM json_each(?1)) '
                'AND owner_id IN (SELECT id FROM auth_user_entity LIMIT 1)',
                variables: [Variable.withString(jsonEncode(checksums))],
                readsFrom: {_db.remoteAssetEntity, _db.authUserEntity},
              )
              .get();
          for (final row in rows) {
            serverIdByChecksum.putIfAbsent(row.read<String>('checksum'), () => row.read<String>('id'));
          }
        }
      }

      final assets = <BaseAsset>[];
      for (final key in keys) {
        if (key.isRemote) {
          final row = remoteRows[key.id];
          if (row != null) {
            assets.add(row.toDto(localId: deviceIdByChecksum[row.checksum]));
          }
        } else {
          final row = localRows[key.id];
          if (row != null) {
            assets.add(row.toDto(remoteId: row.checksum == null ? null : serverIdByChecksum[row.checksum]));
          }
        }
      }
      return assets;
    });
  }
}

typedef _AssetKey = ({bool isRemote, String id});

/// The ordered list of asset keys for one query, loaded once and reused for every page.
///
/// It is dropped whenever the bucket stream emits (the bucket query watches the same tables, so that is exactly when
/// the data changed); the next page request then reloads it. Concurrent page requests share one in-flight load.
class _AssetOrder {
  final Future<List<_AssetKey>> Function() load;
  Future<List<_AssetKey>>? _keys;

  _AssetOrder({required this.load});

  /// Pass-through for the bucket stream that marks the cached order as stale.
  List<Bucket> invalidateOn(List<Bucket> buckets) {
    _keys = null;
    return buckets;
  }

  Future<List<BaseAsset>> page(int offset, int count, Future<List<BaseAsset>> Function(List<_AssetKey>) hydrate) async {
    final pending = _keys ??= load();
    final List<_AssetKey> keys;
    try {
      keys = await pending;
    } catch (_) {
      if (identical(_keys, pending)) {
        _keys = null; // do not cache a failure
      }
      rethrow;
    }
    if (offset >= keys.length) {
      return const <BaseAsset>[];
    }
    return hydrate(keys.sublist(offset, (offset + count).clamp(0, keys.length)));
  }
}
