import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/fork/timeline_view/data/in_memory_sorted_query.dart';
import 'package:immich_mobile/fork/timeline_view/data/local_sync_refresh.dart';
import 'package:immich_mobile/fork/timeline_view/data/sorted_timeline_queries.dart';
import 'package:immich_mobile/fork/timeline_view/logic/bucket_regrouper.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_prefs.provider.dart';
import 'package:immich_mobile/infrastructure/repositories/timeline.repository.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';

// Builders for the timeline services of every screen that has the grouping/sort buttons. Upstream providers/pages call
// these instead of the matching `TimelineFactory.*` method.
//
// Contract, same as the upstream code they replace: the *caller* registers `ref.onDispose(service.dispose)`.
//
// Each builder `ref.watch`es the prefs of its own surface only, so changing one screen's grouping never rebuilds
// another screen's service.

/// The main (photos tab) timeline for [timelineUsers], honouring the saved grouping and sort.
TimelineService createTimelineViewMainService(Ref ref, List<String> timelineUsers) => createTimelineViewService(
  ref,
  TimelineViewSurface.main,
  (repo, groupBy) => repo.main(timelineUsers, groupBy),
  sqlSorted: (queries, sort) => queries.main(timelineUsers, sort),
  filteredSql: (queries, sort, filter) => queries.main(timelineUsers, sort, filter: filter),
);

/// The timeline for the remote album [albumId], honouring the album screen's saved grouping and sort.
TimelineService createTimelineViewAlbumService(Ref ref, String albumId) => createTimelineViewService(
  ref,
  TimelineViewSurface.album,
  (repo, groupBy) => repo.remoteAlbum(albumId, groupBy),
  sqlSorted: (queries, sort) => queries.remoteAlbum(albumId, sort),
  filteredSql: (queries, sort, filter) => queries.remoteAlbum(albumId, sort, filter: filter),
);

/// Builds the service for any other screen.
///
/// [upstreamQuery] is the screen's own upstream query, e.g. `(repo, by) => repo.favorite(userId, by)`; it is always
/// asked for day buckets (the fork regroups them). Sorting by date taken uses it as is. Other sorts use [sqlSorted]
/// when the screen has a dedicated SQL version, otherwise [InMemorySortedQuery] re-sorts the upstream assets.
TimelineService createTimelineViewService(
  Ref ref,
  TimelineViewSurface surface,
  TimelineQuery Function(TimelineRepository repo, GroupAssetsBy groupBy) upstreamQuery, {
  TimelineQuery Function(TimelineViewSortedQueries queries, TimelineSortField sort)? sqlSorted,
  TimelineQuery Function(TimelineViewSortedQueries queries, TimelineSortField sort, TimelineFilter filter)? filteredSql,
}) {
  final prefs = ref.watch(timelineViewPrefsProvider.select((value) => value.valueOrNull?.forSurface(surface)));
  if (prefs == null) {
    // Prefs still loading: show nothing (rather than the default view) until they arrive and this provider re-runs.
    // The origin is irrelevant while nothing is shown.
    return TimelineService(_pendingQuery(TimelineOrigin.main));
  }

  final db = ref.watch(driftProvider);
  final upstream = upstreamQuery(db.timelineRepository, GroupAssetsBy.day);
  // FORK(photo-state): a non-default filter (trashed / device only / ...) needs the fork's own SQL, whatever the sort.
  final filtered = filteredSql != null && prefs.filter != TimelineFilter.defaults
      ? filteredSql(TimelineViewSortedQueries(db), prefs.sort, prefs.filter)
      : null;
  final base = filtered ?? switch (prefs.sort) {
    TimelineSortField.taken => upstream,
    _ when sqlSorted != null => sqlSorted(TimelineViewSortedQueries(db), prefs.sort),
    _ => InMemorySortedQuery(upstream, prefs.sort).query,
  };
  // Device-photo screens: refresh the cloud icons when uploads finish (see local_sync_refresh.dart).
  final live = base.origin == TimelineOrigin.localAlbum ? refreshOnBackupChanges(base, db) : base;
  return TimelineService(_withGrouping(live, prefs.effectiveGrouping));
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
