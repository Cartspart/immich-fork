import 'package:flutter/foundation.dart';

/// How the photo grid is split into dated sections.
enum TimelineGrouping {
  /// One continuous grid, no section headers.
  none,

  /// One section per calendar day.
  day,

  /// One section per week, Sunday to Saturday.
  week,

  /// One section per calendar month.
  month,

  /// One section per calendar year.
  year,
}

/// Which of an asset's dates the grid is ordered and grouped by.
enum TimelineSortField {
  /// When the photo was taken (upstream default).
  taken,

  /// When the file was last modified.
  modified,

  /// When the asset was added to Immich (server upload date).
  added,
}

/// Screens that carry their own, separately persisted, view settings.
///
/// The enum value's `name` is the persisted JSON key, so never rename a value (add new ones instead).
enum TimelineViewSurface {
  main,
  album,
  favorite,
  archive,
  trash,
  lockedFolder,
  recentlyAdded,
  recentlyTaken,
  video,
  localAlbum,
  partner,
  place,
  person,

  /// The "select photos to add to an album" picker.
  picker,

  /// The virtual "Recents" album of the "On this device" screen (appended: names are persisted, never reorder).
  recents,
}

/// Grouping + sort choice for a single screen.
@immutable
class TimelineViewPrefs {
  final TimelineGrouping grouping;
  final TimelineSortField sort;

  const TimelineViewPrefs({this.grouping = TimelineGrouping.day, this.sort = TimelineSortField.taken});

  static const TimelineViewPrefs defaults = TimelineViewPrefs();

  /// The scrubber's "snap to month" jumps between month boundaries. With no sections there is nothing to snap to.
  bool get snapsToMonth => grouping != TimelineGrouping.none;

  TimelineViewPrefs copyWith({TimelineGrouping? grouping, TimelineSortField? sort}) =>
      TimelineViewPrefs(grouping: grouping ?? this.grouping, sort: sort ?? this.sort);

  Map<String, Object?> toJson() => {'grouping': grouping.name, 'sort': sort.name};

  /// Tolerant parsing: anything unknown or malformed falls back to the defaults instead of throwing.
  factory TimelineViewPrefs.fromJson(Object? json) {
    if (json is! Map) {
      return defaults;
    }
    return TimelineViewPrefs(
      grouping: TimelineGrouping.values.asNameMap()[json['grouping']] ?? defaults.grouping,
      sort: TimelineSortField.values.asNameMap()[json['sort']] ?? defaults.sort,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is TimelineViewPrefs && other.grouping == grouping && other.sort == sort);

  @override
  int get hashCode => Object.hash(grouping, sort);

  @override
  String toString() => 'TimelineViewPrefs(grouping: ${grouping.name}, sort: ${sort.name})';
}

/// Everything that gets persisted: one [TimelineViewPrefs] per [TimelineViewSurface].
///
/// Surfaces that were never changed are simply absent and read as [TimelineViewPrefs.defaults]. The JSON keeps the
/// version-1 shape (`main` / `album` keys) and adds one key per further surface, so older saved data still loads.
@immutable
class TimelineViewPrefsState {
  final Map<TimelineViewSurface, TimelineViewPrefs> _bySurface;

  const TimelineViewPrefsState([this._bySurface = const {}]);

  static const TimelineViewPrefsState defaults = TimelineViewPrefsState();

  TimelineViewPrefs forSurface(TimelineViewSurface surface) => _bySurface[surface] ?? TimelineViewPrefs.defaults;

  TimelineViewPrefs get main => forSurface(TimelineViewSurface.main);

  TimelineViewPrefs get album => forSurface(TimelineViewSurface.album);

  TimelineViewPrefsState withSurface(TimelineViewSurface surface, TimelineViewPrefs prefs) {
    final next = Map<TimelineViewSurface, TimelineViewPrefs>.of(_bySurface);
    if (prefs == TimelineViewPrefs.defaults) {
      next.remove(surface);
    } else {
      next[surface] = prefs;
    }
    return TimelineViewPrefsState(next);
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    for (final surface in TimelineViewSurface.values) surface.name: forSurface(surface).toJson(),
  };

  factory TimelineViewPrefsState.fromJson(Object? json) {
    if (json is! Map) {
      return defaults;
    }
    var state = defaults;
    for (final surface in TimelineViewSurface.values) {
      state = state.withSurface(surface, TimelineViewPrefs.fromJson(json[surface.name]));
    }
    return state;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TimelineViewPrefsState && TimelineViewSurface.values.every((s) => forSurface(s) == other.forSurface(s)));

  @override
  int get hashCode => Object.hashAll(TimelineViewSurface.values.map(forSurface));
}
