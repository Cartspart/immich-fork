import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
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
TimelineQuery checksumFilteredQuery(TimelineQuery base, Set<String> checksums, {bool invert = false, bool keepOrder = false}) {
  List<BaseAsset> filtered = const [];

  Stream<List<Bucket>> buckets() => base.bucketSource().asyncMap((upstream) async {
    final total = upstream.fold<int>(0, (sum, b) => sum + b.assetCount);
    final all = total == 0 ? <BaseAsset>[] : await base.assetSource(0, total);
    final members = [for (final a in all) if (a.checksum != null && checksums.contains(a.checksum) != invert) a];
    if (!keepOrder) {
      filtered = InMemorySortedQuery.sortAssets(members, TimelineSortField.taken);
      return InMemorySortedQuery.bucketsFor(filtered, TimelineSortField.taken);
    }
    // Keep the upstream order (e.g. by file size) and its buckets, only dropping the photos that are not members.
    filtered = members;
    final result = <Bucket>[];
    var offset = 0;
    for (final b in upstream) {
      final n = all.sublist(offset, offset + b.assetCount).where((a) => a.checksum != null && checksums.contains(a.checksum) != invert).length;
      offset += b.assetCount;
      if (n > 0 && b is TimeBucket) {
        result.add(TimeBucket(date: b.date, assetCount: n));
      }
    }
    return result;
  });

  Future<List<BaseAsset>> assets(int offset, int count) async {
    if (offset >= filtered.length) {
      return const [];
    }
    return filtered.sublist(offset, (offset + count).clamp(0, filtered.length));
  }

  return (assetSource: assets, bucketSource: buckets, origin: base.origin);
}
