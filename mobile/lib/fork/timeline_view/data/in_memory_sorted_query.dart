import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

/// Re-sorts *any* upstream [TimelineQuery] (favorites, archive, trash, person, place, ...) by modified or added date.
///
/// ## Why in memory
/// Each of those screens has its own SQL filter. Mirroring every one of them (as the fork does for the photos tab and
/// albums in `sorted_timeline_sql.dart`) would be a lot of upstream-coupled code. These screens show a (usually much)
/// smaller set of assets, so it is simpler and update-proof to ask the upstream query for all of its assets once, sort
/// them here and derive day buckets from the sort date. Memory cost is one list of asset DTOs per open screen.
///
/// ## Contract with the timeline
/// Same as the SQL version: assets are ordered newest first and each bucket (a calendar day of the sort date) covers
/// a contiguous run of the asset list, so headers pair with rows by running offset.
class InMemorySortedQuery {
  final TimelineQuery base;
  final TimelineSortField sort;

  List<BaseAsset> _sorted = const [];

  InMemorySortedQuery(this.base, this.sort) : assert(sort != TimelineSortField.taken);

  TimelineQuery get query => (assetSource: _assets, bucketSource: _buckets, origin: base.origin);

  /// The date an asset is sorted and bucketed by.
  static DateTime sortDate(BaseAsset asset, TimelineSortField sort) => switch (sort.field) {
    TimelineSortField.modified => asset.updatedAt,
    // Only server assets have an upload date; device-only assets have not been added to Immich yet.
    TimelineSortField.added => (asset is RemoteAsset ? asset.uploadedAt : null) ?? asset.createdAt,
    // Trash screen only: when the photo went to the trash.
    TimelineSortField.trashed => (asset is RemoteAsset ? asset.deletedAt : null) ?? asset.createdAt,
    // Not offered on the screens that sort in memory (see TimelineViewSurfaceSorts.allowedSorts).
    _ => asset.createdAt,
  };

  Stream<List<Bucket>> _buckets() => base.bucketSource().asyncMap((upstreamBuckets) async {
    final total = upstreamBuckets.fold<int>(0, (sum, bucket) => sum + bucket.assetCount);
    final assets = total == 0 ? <BaseAsset>[] : await base.assetSource(0, total);
    _sorted = sortAssets(assets, sort);
    return bucketsFor(_sorted, sort);
  });

  Future<List<BaseAsset>> _assets(int offset, int count) async {
    if (offset >= _sorted.length) {
      return const [];
    }
    final end = (offset + count).clamp(0, _sorted.length);
    return _sorted.sublist(offset, end);
  }

  /// Newest first (oldest first for the ascending sorts) by the chosen date. Ties keep the upstream order (the sort below is made stable by the index).
  static List<BaseAsset> sortAssets(List<BaseAsset> assets, TimelineSortField sort) {
    final indexed = [for (var i = 0; i < assets.length; i++) (i, assets[i], sortDate(assets[i], sort))];
    indexed.sort((a, b) {
      final byDate = sort.ascending ? a.$3.compareTo(b.$3) : b.$3.compareTo(a.$3);
      return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
    });
    return [for (final entry in indexed) entry.$2];
  }

  /// One bucket per run of assets that share a local calendar day of their (already sorted) sort date.
  static List<Bucket> bucketsFor(List<BaseAsset> sortedAssets, TimelineSortField sort) {
    final buckets = <Bucket>[];
    DateTime? currentDay;
    var count = 0;
    for (final asset in sortedAssets) {
      final local = sortDate(asset, sort).toLocal();
      final day = DateTime(local.year, local.month, local.day);
      if (currentDay != null && day != currentDay) {
        buckets.add(TimeBucket(date: currentDay, assetCount: count));
        count = 0;
      }
      currentDay = day;
      count++;
    }
    if (currentDay != null) {
      buckets.add(TimeBucket(date: currentDay, assetCount: count));
    }
    return buckets;
  }
}
