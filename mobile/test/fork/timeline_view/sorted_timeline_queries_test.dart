import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.drift.dart';
import 'package:immich_mobile/data/db/main/table/remote/exif.drift.dart';
import 'package:immich_mobile/domain/models/album/album.model.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/fork/timeline_view/data/sorted_timeline_queries.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

import '../../medium/repository_context.dart';

// Timestamps use 12:00 UTC so the local calendar day is the same in every common time zone.
DateTime noon(int year, int month, int day, [int minute = 0]) => DateTime.utc(year, month, day, 12, minute);

void main() {
  late MediumRepositoryContext ctx;
  late TimelineViewSortedQueries queries;
  late String userId;

  setUp(() async {
    ctx = MediumRepositoryContext();
    queries = TimelineViewSortedQueries(ctx.db);
    userId = (await ctx.newUser()).id;
  });

  tearDown(() async {
    await ctx.dispose();
  });

  Future<void> addRemote(String id, {required DateTime created, DateTime? modified, DateTime? uploaded}) async {
    await ctx.newRemoteAsset(id: id, ownerId: userId, createdAt: created, updatedAt: modified);
    if (uploaded != null) {
      await (ctx.db.update(ctx.db.remoteAssetEntity)..where((row) => row.id.equals(id))).write(
        RemoteAssetEntityCompanion(uploadedAt: Value(uploaded)),
      );
    }
  }

  // The timeline pairs headers with assets by running offset into one flat list, so this is the real contract.
  Future<List<(String, String)>> idsWithBucketDate(TimelineQuery query) async {
    final buckets = await query.bucketSource().first;
    final assets = await query.assetSource(0, 1000);
    expect(assets.length, buckets.fold<int>(0, (sum, b) => sum + b.assetCount));

    final pairs = <(String, String)>[];
    var offset = 0;
    for (final bucket in buckets.cast<TimeBucket>()) {
      final label = '${bucket.date.year}-${bucket.date.month.toString().padLeft(2, '0')}-'
          '${bucket.date.day.toString().padLeft(2, '0')}';
      for (final asset in assets.skip(offset).take(bucket.assetCount)) {
        pairs.add(((asset.remoteId ?? asset.localId)!, label));
      }
      offset += bucket.assetCount;
    }
    return pairs;
  }

  group('main timeline', () {
    test('modified sort orders by modified date and buckets by modified day', () async {
      await addRemote('a', created: noon(2020, 1, 1), modified: noon(2026, 3, 10));
      await addRemote('b', created: noon(2026, 1, 1), modified: noon(2025, 5, 5));
      await addRemote('c', created: noon(2024, 6, 1), modified: noon(2026, 3, 10, 30));

      final query = queries.main([userId], TimelineSortField.modified);
      expect(await idsWithBucketDate(query), [('c', '2026-03-10'), ('a', '2026-03-10'), ('b', '2025-05-05')]);
    });

    test('added sort uses the upload date and falls back to the created date', () async {
      await addRemote('old-upload', created: noon(2026, 6, 1), uploaded: noon(2025, 1, 1));
      await addRemote('new-upload', created: noon(2019, 6, 1), uploaded: noon(2026, 2, 2));
      await addRemote('no-upload-date', created: noon(2025, 9, 9));

      final query = queries.main([userId], TimelineSortField.added);
      expect(await idsWithBucketDate(query), [
        ('new-upload', '2026-02-02'),
        ('no-upload-date', '2025-09-09'),
        ('old-upload', '2025-01-01'),
      ]);
    });

    test('size sort is one bucket, largest first, unknown sizes last', () async {
      Future<void> withSize(String id, int? bytes) async {
        await addRemote(id, created: noon(2026, 1, 1));
        if (bytes != null) {
          await ctx.db.into(ctx.db.remoteExifEntity).insert(
            RemoteExifEntityCompanion.insert(assetId: id, fileSize: Value(bytes)),
          );
        }
      }

      await withSize('small', 10);
      await withSize('unknown', null);
      await withSize('big', 5000);
      await withSize('medium', 300);

      final query = queries.main([userId], TimelineSortField.size);
      final buckets = await query.bucketSource().first;
      expect(buckets, hasLength(1));
      expect(buckets.single.assetCount, 4);
      final assets = await query.assetSource(0, 10);
      expect(assets.map((a) => a.remoteId), ['big', 'medium', 'small', 'unknown']);
    });

    test('paging returns consecutive slices of the same order', () async {
      for (var i = 1; i <= 5; i++) {
        await addRemote('asset-$i', created: noon(2020, 1, 1), modified: noon(2026, 1, i));
      }
      final query = queries.main([userId], TimelineSortField.modified);
      final firstPage = await query.assetSource(0, 2);
      final secondPage = await query.assetSource(2, 2);
      final all = await query.assetSource(0, 5);
      expect([...firstPage, ...secondPage].map((a) => a.remoteId), all.take(4).map((a) => a.remoteId));
      expect(all.map((a) => a.remoteId), ['asset-5', 'asset-4', 'asset-3', 'asset-2', 'asset-1']);
    });

    test('hides trashed assets and other users assets like the upstream query', () async {
      final other = (await ctx.newUser()).id;
      await addRemote('mine', created: noon(2026, 1, 1), modified: noon(2026, 1, 1));
      await ctx.newRemoteAsset(id: 'theirs', ownerId: other, updatedAt: noon(2026, 1, 2));
      await ctx.newRemoteAsset(
        id: 'trashed',
        ownerId: userId,
        updatedAt: noon(2026, 1, 3),
        deletedAt: noon(2026, 1, 4),
      );

      final query = queries.main([userId], TimelineSortField.modified);
      expect((await query.assetSource(0, 10)).map((a) => a.remoteId), ['mine']);
    });

    test('device-only assets are included and sort by their own dates', () async {
      await addRemote('remote', created: noon(2026, 1, 1), modified: noon(2026, 1, 1));
      final album = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
      final local = await ctx.newLocalAsset(createdAt: noon(2026, 5, 5), updatedAt: noon(2026, 8, 8));
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: local.id);

      final query = queries.main([userId], TimelineSortField.modified);
      final assets = await query.assetSource(0, 10);
      expect(assets.map((a) => a.remoteId ?? a.localId), [local.id, 'remote']);
    });

    test('reports the same total as the upstream query for the same data', () async {
      await addRemote('a', created: noon(2026, 1, 1), modified: noon(2026, 2, 1));
      await addRemote('b', created: noon(2026, 1, 2), modified: noon(2026, 2, 2));

      final upstream = ctx.db.timelineRepository.main([userId], GroupAssetsBy.day);
      final upstreamTotal = (await upstream.bucketSource().first).fold<int>(0, (sum, b) => sum + b.assetCount);
      final sorted = queries.main([userId], TimelineSortField.modified);
      final sortedTotal = (await sorted.bucketSource().first).fold<int>(0, (sum, b) => sum + b.assetCount);
      expect(sortedTotal, upstreamTotal);
    });
  });

  group('remote album', () {
    Future<String> albumWith(List<String> assetIds, {AlbumAssetOrder order = AlbumAssetOrder.desc}) async {
      final album = await ctx.newRemoteAlbum(ownerId: userId, order: order);
      for (final id in assetIds) {
        await ctx.newRemoteAlbumAsset(albumId: album.id, assetId: id);
      }
      return album.id;
    }

    test('descending album shows the newest modified first', () async {
      await addRemote('a', created: noon(2026, 1, 1), modified: noon(2026, 1, 10));
      await addRemote('b', created: noon(2026, 1, 1), modified: noon(2026, 3, 10));
      await addRemote('outside', created: noon(2026, 1, 1), modified: noon(2026, 9, 9));
      final albumId = await albumWith(['a', 'b']);

      final query = queries.remoteAlbum(albumId, TimelineSortField.modified);
      expect(await idsWithBucketDate(query), [('b', '2026-03-10'), ('a', '2026-01-10')]);
    });

    test('ascending album flips the order but keeps buckets and assets aligned', () async {
      await addRemote('a', created: noon(2026, 1, 1), modified: noon(2026, 1, 10));
      await addRemote('b', created: noon(2026, 1, 1), modified: noon(2026, 3, 10));
      final albumId = await albumWith(['a', 'b'], order: AlbumAssetOrder.asc);

      final query = queries.remoteAlbum(albumId, TimelineSortField.modified);
      expect(await idsWithBucketDate(query), [('a', '2026-01-10'), ('b', '2026-03-10')]);
    });

    test('added sort uses the upload date', () async {
      await addRemote('early', created: noon(2026, 6, 1), uploaded: noon(2025, 1, 1));
      await addRemote('late', created: noon(2020, 6, 1), uploaded: noon(2026, 4, 4));
      final albumId = await albumWith(['early', 'late']);

      final query = queries.remoteAlbum(albumId, TimelineSortField.added);
      expect(await idsWithBucketDate(query), [('late', '2026-04-04'), ('early', '2025-01-01')]);
    });

    test('an unknown album yields nothing', () async {
      final query = queries.remoteAlbum('does-not-exist', TimelineSortField.modified);
      expect(await query.bucketSource().first, isEmpty);
      expect(await query.assetSource(0, 10), isEmpty);
    });
  });
}
