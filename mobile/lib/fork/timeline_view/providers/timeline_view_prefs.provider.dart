import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/timeline_view/data/timeline_view_prefs_store.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';

/// The persisted grouping/sort choice for the main tab and for albums.
///
/// Loads once (a single settings row), then stays in memory. The value is `AsyncLoading` only until that first read
/// finishes; the timeline services treat "not loaded yet" as "show nothing yet" so the screen never flashes the wrong
/// grouping or sort first.
final timelineViewPrefsProvider = AsyncNotifierProvider<TimelineViewPrefsNotifier, TimelineViewPrefsState>(
  TimelineViewPrefsNotifier.new,
);

/// Whether the scrubber should snap to months for [surface] (off when there are no dated sections).
final timelineViewSnapToMonthProvider = Provider.family<bool, TimelineViewSurface>(
  (ref, surface) => ref.watch(
    timelineViewPrefsProvider.select(
      (value) => (value.valueOrNull ?? TimelineViewPrefsState.defaults).forSurface(surface).snapsToMonth,
    ),
  ),
);

class TimelineViewPrefsNotifier extends AsyncNotifier<TimelineViewPrefsState> {
  @override
  Future<TimelineViewPrefsState> build() {
    return TimelineViewPrefsStore(ref.read(driftProvider)).load();
  }

  Future<void> setGrouping(TimelineViewSurface surface, TimelineGrouping grouping) {
    return _update(surface, (prefs) => prefs.copyWith(grouping: grouping));
  }

  Future<void> setSort(TimelineViewSurface surface, TimelineSortField sort) {
    return _update(surface, (prefs) => prefs.copyWith(sort: sort));
  }

  Future<void> setFilter(TimelineViewSurface surface, TimelineFilter filter) {
    return _update(surface, (prefs) => prefs.copyWith(filter: filter));
  }

  Future<void> _update(TimelineViewSurface surface, TimelineViewPrefs Function(TimelineViewPrefs) change) async {
    final current = state.valueOrNull ?? TimelineViewPrefsState.defaults;
    final next = current.withSurface(surface, change(current.forSurface(surface)));
    if (next == current) {
      return;
    }
    // Update in memory first so the UI reacts immediately; persisting is best-effort.
    state = AsyncData(next);
    await TimelineViewPrefsStore(ref.read(driftProvider)).save(next);
  }
}
