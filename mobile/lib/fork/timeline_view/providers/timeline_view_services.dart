import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/fork/timeline_view/data/sorted_timeline_queries.dart';
import 'package:immich_mobile/fork/timeline_view/logic/bucket_regrouper.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_prefs.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';

// Builders for the timeline services used by the photos tab and by albums. Upstream providers call these instead of
// `TimelineFactory.main` / `TimelineFactory.remoteAlbum`.
//
// Contract, same as the upstream code they replace: the *caller* registers `ref.onDispose(service.dispose)`.
//
// Both builders `ref.watch` the prefs of their own surface only, so changing the album's grouping never rebuilds the
// photos tab's service (and vice versa).

/// The main (photos tab) timeline for [timelineUsers], honouring the saved grouping and sort.
TimelineService createTimelineViewMainService(Ref ref, List<String> timelineUsers) {
  final prefs = ref.watch(timelineViewPrefsProvider.select((value) => value.valueOrNull?.main));
  if (prefs == null) {
    return TimelineService(_pendingQuery(TimelineOrigin.main));
  }

  final db = ref.watch(driftProvider);
  final base = prefs.sort == TimelineSortField.taken
      // Upstream's own (indexed) query, forced to day-level buckets, which are then regrouped below.
      ? db.timelineRepository.main(timelineUsers, GroupAssetsBy.day)
      : TimelineViewSortedQueries(db).main(timelineUsers, prefs.sort);
  return TimelineService(_withGrouping(base, prefs.grouping));
}

/// The timeline for the remote album [albumId], honouring the album screen's saved grouping and sort.
TimelineService createTimelineViewAlbumService(Ref ref, String albumId) {
  final prefs = ref.watch(timelineViewPrefsProvider.select((value) => value.valueOrNull?.album));
  if (prefs == null) {
    return TimelineService(_pendingQuery(TimelineOrigin.remoteAlbum));
  }

  final db = ref.watch(driftProvider);
  final base = prefs.sort == TimelineSortField.taken
      ? db.timelineRepository.remoteAlbum(albumId, GroupAssetsBy.day)
      : TimelineViewSortedQueries(db).remoteAlbum(albumId, prefs.sort);
  return TimelineService(_withGrouping(base, prefs.grouping));
}

/// Same assets in the same order as [base]; only the bucket stream is regrouped.
TimelineQuery _withGrouping(TimelineQuery base, TimelineGrouping grouping) => (
  assetSource: base.assetSource,
  bucketSource: () => base.bucketSource().map((buckets) => regroupBuckets(buckets, grouping)),
  origin: base.origin,
);

/// A query that never emits: the timeline stays in its loading state until the saved prefs have been read, after which
/// the calling provider re-runs and builds the real query. Avoids briefly showing the default view first.
TimelineQuery _pendingQuery(TimelineOrigin origin) => (
  assetSource: (offset, count) async => const [],
  bucketSource: () => const Stream<List<Bucket>>.empty(),
  origin: origin,
);
