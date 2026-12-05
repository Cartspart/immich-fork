import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

void main() {
  test('defaults match upstream behaviour (group by day, sort by date taken)', () {
    expect(TimelineViewPrefs.defaults.grouping, TimelineGrouping.day);
    expect(TimelineViewPrefs.defaults.sort, TimelineSortField.taken);
  });

  test('json round trip keeps both surfaces independent', () {
    final state = TimelineViewPrefsState.defaults
        .withSurface(
          TimelineViewSurface.main,
          const TimelineViewPrefs(grouping: TimelineGrouping.week, sort: TimelineSortField.modified),
        )
        .withSurface(
          TimelineViewSurface.album,
          const TimelineViewPrefs(grouping: TimelineGrouping.none, sort: TimelineSortField.added),
        )
        .withSurface(TimelineViewSurface.favorite, const TimelineViewPrefs(grouping: TimelineGrouping.year));
    final restored = TimelineViewPrefsState.fromJson(state.toJson());
    expect(restored, state);
    expect(restored.forSurface(TimelineViewSurface.main).grouping, TimelineGrouping.week);
    expect(restored.forSurface(TimelineViewSurface.album).sort, TimelineSortField.added);
    expect(restored.forSurface(TimelineViewSurface.favorite).grouping, TimelineGrouping.year);
    expect(restored.forSurface(TimelineViewSurface.trash), TimelineViewPrefs.defaults);
  });

  test('malformed or unknown json falls back to defaults instead of throwing', () {
    expect(TimelineViewPrefsState.fromJson(null), TimelineViewPrefsState.defaults);
    expect(TimelineViewPrefsState.fromJson('nope'), TimelineViewPrefsState.defaults);
    expect(
      TimelineViewPrefsState.fromJson(const {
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

  test('version 1 json (only main and album) still loads', () {
    final restored = TimelineViewPrefsState.fromJson(const {
      'version': 1,
      'main': {'grouping': 'month', 'sort': 'added'},
      'album': {'grouping': 'week', 'sort': 'taken'},
    });
    expect(restored.main, const TimelineViewPrefs(grouping: TimelineGrouping.month, sort: TimelineSortField.added));
    expect(restored.album.grouping, TimelineGrouping.week);
    expect(restored.forSurface(TimelineViewSurface.picker), TimelineViewPrefs.defaults);
  });

  test('device screens offer taken and modified only; the photos tab and cloud albums offer file size', () {
    expect(TimelineViewSurface.localAlbum.allowedSorts.contains(TimelineSortField.size), isFalse);
    expect(TimelineViewSurface.recents.allowedSorts, contains(TimelineSortField.modified));
    expect(TimelineViewSurface.main.allowedSorts, contains(TimelineSortField.size));
    expect(TimelineViewSurface.album.allowedSorts, contains(TimelineSortField.size));
    expect(TimelineViewSurface.favorite.allowedSorts, isNot(contains(TimelineSortField.size)));
  });

  test('only the trash offers the date trashed', () {
    expect(TimelineViewSurface.trash.allowedSorts, containsAll([TimelineSortField.trashed, TimelineSortField.trashedOldest]));
    for (final s in TimelineViewSurface.values.where((s) => s != TimelineViewSurface.trash)) {
      expect(s.allowedSorts, isNot(contains(TimelineSortField.trashed)), reason: s.name);
    }
  });

  test('a saved sort the screen does not offer reads as date taken', () {
    final state = TimelineViewPrefsState.fromJson(const {
      'localAlbum': {'grouping': 'month', 'sort': 'added'},
    });
    expect(state.forSurface(TimelineViewSurface.localAlbum).sort, TimelineSortField.taken);
    expect(state.forSurface(TimelineViewSurface.localAlbum).grouping, TimelineGrouping.month);
  });

  test('sorting by size is one ungrouped grid with no month snapping', () {
    const prefs = TimelineViewPrefs(grouping: TimelineGrouping.month, sort: TimelineSortField.size);
    expect(prefs.effectiveGrouping, TimelineGrouping.none);
    expect(prefs.snapsToMonth, isFalse);
    expect(prefs.copyWith(sort: TimelineSortField.taken).effectiveGrouping, TimelineGrouping.month);
  });

  test('only the no-grouping view disables scrubber month snapping', () {
    for (final grouping in TimelineGrouping.values) {
      expect(TimelineViewPrefs(grouping: grouping).snapsToMonth, grouping != TimelineGrouping.none);
    }
  });
}
