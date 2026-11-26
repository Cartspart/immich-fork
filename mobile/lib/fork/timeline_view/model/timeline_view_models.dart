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
enum TimelineViewSurface { main, album }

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
@immutable
class TimelineViewPrefsState {
  final TimelineViewPrefs main;
  final TimelineViewPrefs album;

  const TimelineViewPrefsState({this.main = TimelineViewPrefs.defaults, this.album = TimelineViewPrefs.defaults});

  static const TimelineViewPrefsState defaults = TimelineViewPrefsState();

  TimelineViewPrefs forSurface(TimelineViewSurface surface) => switch (surface) {
    TimelineViewSurface.main => main,
    TimelineViewSurface.album => album,
  };

  TimelineViewPrefsState withSurface(TimelineViewSurface surface, TimelineViewPrefs prefs) => switch (surface) {
    TimelineViewSurface.main => TimelineViewPrefsState(main: prefs, album: album),
    TimelineViewSurface.album => TimelineViewPrefsState(main: main, album: prefs),
  };

  Map<String, Object?> toJson() => {'version': 1, 'main': main.toJson(), 'album': album.toJson()};

  factory TimelineViewPrefsState.fromJson(Object? json) {
    if (json is! Map) {
      return defaults;
    }
    return TimelineViewPrefsState(
      main: TimelineViewPrefs.fromJson(json['main']),
      album: TimelineViewPrefs.fromJson(json['album']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is TimelineViewPrefsState && other.main == main && other.album == album);

  @override
  int get hashCode => Object.hash(main, album);
}
