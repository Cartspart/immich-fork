import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';

/// Id of the virtual "Recents" album. It is never stored; `LocalTimelinePage` recognises it.
const String recentsAlbumId = 'fork.recents';

/// A timeline over *every* photo and video on the device, whichever album it is in (a photo that is in several albums
/// appears once). Mirrors upstream's `TimelineRepository.localAlbum` query, minus the album filter, and always yields
/// day buckets like upstream does (the fork regroups them in memory).
///
/// Origin is `localAlbum` so the viewer and actions treat the assets exactly as in a real device album (upload, share,
/// delete, ...).
class RecentsTimelineQuery {
  final Drift _db;

  const RecentsTimelineQuery(this._db);

  TimelineQuery get query =>
      (bucketSource: _watchBuckets, assetSource: _assets, origin: TimelineOrigin.localAlbum);

  /// Number of photos on the device (every album).
  Stream<int> watchCount() => _db.localAssetEntity.count().watchSingle();

  /// The newest photo, used as the tile thumbnail.
  Future<LocalAsset?> newest() async {
    final rows = await (_db.localAssetEntity.select()
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
          ..limit(1))
        .get();
    return rows.isEmpty ? null : rows.first.toDto();
  }

  Stream<List<Bucket>> _watchBuckets() {
    // Only the timestamps are read (one small column), newest first; days are counted in Dart in local time. This
    // avoids depending on how the database stores dates.
    final query = _db.localAssetEntity.selectOnly()
      ..addColumns([_db.localAssetEntity.createdAt])
      ..orderBy([OrderingTerm.desc(_db.localAssetEntity.createdAt)]);
    return query.map((row) => row.read(_db.localAssetEntity.createdAt)!).watch().map(bucketsByLocalDay);
  }

  /// Newest-first timestamps -> one bucket per local calendar day.
  static List<Bucket> bucketsByLocalDay(List<DateTime> newestFirst) {
    final buckets = <Bucket>[];
    DateTime? currentDay;
    var count = 0;
    for (final timestamp in newestFirst) {
      final local = timestamp.toLocal();
      final day = DateTime(local.year, local.month, local.day);
      if (day != currentDay) {
        if (currentDay != null) {
          buckets.add(TimeBucket(date: currentDay, assetCount: count));
        }
        currentDay = day;
        count = 0;
      }
      count++;
    }
    if (currentDay != null) {
      buckets.add(TimeBucket(date: currentDay, assetCount: count));
    }
    return buckets;
  }

  Future<List<BaseAsset>> _assets(int offset, int count) {
    final query =
        _db.localAssetEntity.select().join([
            leftOuterJoin(
              _db.remoteAssetEntity,
              _db.localAssetEntity.checksum.equalsExp(_db.remoteAssetEntity.checksum) &
                  _db.remoteAssetEntity.ownerId.isInQuery(
                    _db.selectOnly(_db.authUserEntity)
                      ..addColumns([_db.authUserEntity.id])
                      ..limit(1),
                  ),
              useColumns: false,
            ),
          ])
          ..addColumns([_db.remoteAssetEntity.id])
          ..orderBy([OrderingTerm.desc(_db.localAssetEntity.createdAt)])
          ..limit(count, offset: offset);

    return query
        .map((row) => row.readTable(_db.localAssetEntity).toDto(remoteId: row.read(_db.remoteAssetEntity.id)))
        .get();
  }
}
