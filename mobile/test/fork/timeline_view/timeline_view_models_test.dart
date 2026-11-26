import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

void main() {
  test('defaults match upstream behaviour (group by day, sort by date taken)', () {
    expect(TimelineViewPrefs.defaults.grouping, TimelineGrouping.day);
    expect(TimelineViewPrefs.defaults.sort, TimelineSortField.taken);
  });

  test('json round trip keeps both surfaces independent', () {
    const state = TimelineViewPrefsState(
      main: TimelineViewPrefs(grouping: TimelineGrouping.week, sort: TimelineSortField.modified),
      album: TimelineViewPrefs(grouping: TimelineGrouping.none, sort: TimelineSortField.added),
    );
    final restored = TimelineViewPrefsState.fromJson(state.toJson());
    expect(restored, state);
    expect(restored.forSurface(TimelineViewSurface.main).grouping, TimelineGrouping.week);
    expect(restored.forSurface(TimelineViewSurface.album).sort, TimelineSortField.added);
  });

  test('malformed or unknown json falls back to defaults instead of throwing', () {
    expect(TimelineViewPrefsState.fromJson(null), TimelineViewPrefsState.defaults);
    expect(TimelineViewPrefsState.fromJson('nope'), TimelineViewPrefsState.defaults);
    expect(
      TimelineViewPrefsState.fromJson({
        'main': {'grouping': 'fortnight', 'sort': 42},
        'album': 7,
      }),
      TimelineViewPrefsState.defaults,
    );
  });

  test('withSurface only changes the requested surface', () {
    const changed = TimelineViewPrefs(grouping: TimelineGrouping.year);
    final next = TimelineViewPrefsState.defaults.withSurface(TimelineViewSurface.album, changed);
    expect(next.album, changed);
    expect(next.main, TimelineViewPrefs.defaults);
  });

  test('only the no-grouping view disables scrubber month snapping', () {
    for (final grouping in TimelineGrouping.values) {
      expect(TimelineViewPrefs(grouping: grouping).snapsToMonth, grouping != TimelineGrouping.none);
    }
  });
}
