import 'dart:async';

import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_album_service.dart';
import 'package:immich_mobile/fork/timeline_view/data/in_memory_sorted_query.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

/// With [keepOrder] the order and buckets of [base] are kept (used with the size sorts).
/// With [invert] it is the photos that are *not* in the set (the "Unsorted" album).
///
/// FORK(locked-albums): the photos of an upstream query (the locked folder) that are in a private album.
///
/// Membership is by checksum, so it is checked in memory against the album's set: the locked folder is small, and this
/// avoids SQL variable limits for big albums. Order and day buckets are "date taken, newest first", like the upstream
/// locked folder; the timeline-view layer on top then re-sorts and regroups as usual.
/// The membership is *live*: when [live] reports a change (a photo was added to or removed from an album) the buckets are
/// recomputed on the same timeline service, so the screen keeps its scroll position, selection and open viewer instead of
/// being rebuilt from scratch.
TimelineQuery checksumFilteredQuery(
  TimelineQuery base,
  LiveChecksums live, {
  bool invert = false,
  bool keepOrder = false,
}) {
  List<BaseAsset> filtered = const [];

  bool member(BaseAsset a, Set<String> checksums) => a.checksum != null && checksums.contains(a.checksum) != invert;

  Stream<List<Bucket>> buckets() {
    late final StreamController<List<Bucket>> controller;
    StreamSubscription<List<Bucket>>? upstreamSub;
    StreamSubscription<void>? changesSub;
    List<Bucket>? upstream;
    // Per subscription: several listeners may share this query, and one must never cancel another's result.
    var generation = 0;

    Future<void> recompute() async {
      final current = upstream;
      if (current == null) {
        return;
      }
      final mine = ++generation;
      final checksums = live.current();
      final total = current.fold<int>(0, (sum, b) => sum + b.assetCount);
      final all = total == 0 ? <BaseAsset>[] : await base.assetSource(0, total);
      if (mine != generation || controller.isClosed) {
        return; // a newer change replaced this one
      }
      final members = [for (final a in all) if (member(a, checksums)) a];
      final List<Bucket> result;
      if (!keepOrder) {
        filtered = InMemorySortedQuery.sortAssets(members, TimelineSortField.taken);
        result = InMemorySortedQuery.bucketsFor(filtered, TimelineSortField.taken);
      } else {
        // Keep the upstream order (e.g. by file size) and its buckets, only dropping the photos that are not members.
        filtered = members;
        result = <Bucket>[];
        var offset = 0;
        for (final b in current) {
          final end = (offset + b.assetCount).clamp(0, all.length);
          final n = all.sublist(offset, end).where((a) => member(a, checksums)).length;
          offset = end;
          if (n > 0 && b is TimeBucket) {
            result.add(TimeBucket(date: b.date, assetCount: n));
          }
        }
      }
      controller.add(result);
    }

    controller = StreamController<List<Bucket>>(
      onListen: () {
        upstreamSub = base.bucketSource().listen((u) {
          upstream = u;
          unawaited(recompute());
        }, onError: controller.addError);
        changesSub = live.changes.listen((_) => unawaited(recompute()));
      },
      onCancel: () async {
        await upstreamSub?.cancel();
        await changesSub?.cancel();
      },
    );
    return controller.stream;
  }

  Future<List<BaseAsset>> assets(int offset, int count) async {
    if (offset >= filtered.length) {
      return const [];
    }
    return filtered.sublist(offset, (offset + count).clamp(0, filtered.length));
  }

  return (assetSource: assets, bucketSource: buckets, origin: base.origin);
}
