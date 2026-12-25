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

  /// File size, largest first (server assets only; device-only assets have no known size and come last). The grid is
  /// not split into dated sections in this order (see [TimelineViewPrefs.effectiveGrouping]). Appended: names persist.
  size,

  // Oldest / smallest first. Appended: names persist.
  takenOldest,
  modifiedOldest,
  addedOldest,
  sizeSmallest,

  /// When the asset was moved to the trash (server `deletedAt`). Offered on the Trash screen only. Appended.
  trashed,
  trashedOldest,
}

extension TimelineSortFieldInfo on TimelineSortField {
  /// The sort without its direction (e.g. [TimelineSortField.takenOldest] -> [TimelineSortField.taken]).
  TimelineSortField get field => switch (this) {
    TimelineSortField.takenOldest => TimelineSortField.taken,
    TimelineSortField.modifiedOldest => TimelineSortField.modified,
    TimelineSortField.addedOldest => TimelineSortField.added,
    TimelineSortField.sizeSmallest => TimelineSortField.size,
    TimelineSortField.trashedOldest => TimelineSortField.trashed,
    _ => this,
  };

  /// Oldest / smallest first.
  bool get ascending => this != field;

  bool get isSize => field == TimelineSortField.size;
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

  /// FORK(locked-albums): one album of the locked folder (appended: names are persisted, never reorder).
  lockedAlbum,

  /// FORK(locked-albums): the "Unsorted" auto album (locked photos in no private album). Appended.
  lockedUnsorted,

  /// FORK(locked-albums): the locked folder's own trash. Appended.
  lockedTrash,
}

extension TimelineViewSurfaceSorts on TimelineViewSurface {
  /// The sort orders offered on this screen.
  ///
  /// * Device screens (device albums, Recents): date taken and date modified (answered by the database). Their photos
  ///   have no upload date and no stored file size.
  /// * Photos tab and cloud albums: the date orders and file size (answered by the database, no photos loaded).
  /// * Trash: the date orders and the date trashed. Other server screens: the date orders.
  Set<TimelineSortField> get allowedSorts => switch (this) {
    TimelineViewSurface.localAlbum || TimelineViewSurface.recents => const {
      TimelineSortField.taken,
      TimelineSortField.takenOldest,
      TimelineSortField.modified,
      TimelineSortField.modifiedOldest,
    },
    TimelineViewSurface.main ||
    TimelineViewSurface.album ||
    TimelineViewSurface.lockedFolder ||
    TimelineViewSurface.lockedAlbum ||
    TimelineViewSurface.lockedUnsorted => const {
      TimelineSortField.taken,
      TimelineSortField.takenOldest,
      TimelineSortField.modified,
      TimelineSortField.modifiedOldest,
      TimelineSortField.added,
      TimelineSortField.addedOldest,
      TimelineSortField.size,
      TimelineSortField.sizeSmallest,
    },
    // Only the trash knows when photos were trashed.
    TimelineViewSurface.trash || TimelineViewSurface.lockedTrash => const {
      TimelineSortField.taken,
      TimelineSortField.takenOldest,
      TimelineSortField.modified,
      TimelineSortField.modifiedOldest,
      TimelineSortField.added,
      TimelineSortField.addedOldest,
      TimelineSortField.trashed,
      TimelineSortField.trashedOldest,
    },
    _ => const {
      TimelineSortField.taken,
      TimelineSortField.takenOldest,
      TimelineSortField.modified,
      TimelineSortField.modifiedOldest,
      TimelineSortField.added,
      TimelineSortField.addedOldest,
    },
  };

}

/// Which kinds of photos a screen shows (Photos tab and cloud albums only; see [TimelineViewSurface.hasFilter]).
///
/// - synced: on the server and on this phone
/// - serverOnly: on the server only
/// - deviceOnly: on this phone only, i.e. waiting to be backed up or excluded from backup (Photos tab and device screens)
/// - trashed: in the server trash (Photos tab and cloud albums)
///
/// On device screens "synced" means "has a server record" (what the cloud badge shows) and "device only" means it has none.
@immutable
class TimelineFilter {
  final bool synced;
  final bool serverOnly;
  final bool deviceOnly;
  final bool trashed;

  /// Only videos (the locked folder only; every other screen leaves this off).
  final bool videosOnly;

  const TimelineFilter({
    this.synced = true,
    this.serverOnly = true,
    this.deviceOnly = true,
    this.trashed = false,
    this.videosOnly = false,
  });

  /// What the app showed before filters existed (trashed photos hidden).
  static const TimelineFilter defaults = TimelineFilter();

  TimelineFilter copyWith({bool? synced, bool? serverOnly, bool? deviceOnly, bool? trashed, bool? videosOnly}) =>
      TimelineFilter(
        synced: synced ?? this.synced,
        serverOnly: serverOnly ?? this.serverOnly,
        deviceOnly: deviceOnly ?? this.deviceOnly,
        trashed: trashed ?? this.trashed,
        videosOnly: videosOnly ?? this.videosOnly,
      );

  Map<String, Object?> toJson() => {
    'synced': synced,
    'serverOnly': serverOnly,
    'deviceOnly': deviceOnly,
    'trashed': trashed,
    'videosOnly': videosOnly,
  };

  factory TimelineFilter.fromJson(Object? json) {
    if (json is! Map) {
      return defaults;
    }
    bool read(String key, bool fallback) => json[key] is bool ? json[key] as bool : fallback;
    return TimelineFilter(
      synced: read('synced', defaults.synced),
      serverOnly: read('serverOnly', defaults.serverOnly),
      deviceOnly: read('deviceOnly', defaults.deviceOnly),
      trashed: read('trashed', defaults.trashed),
      videosOnly: read('videosOnly', defaults.videosOnly),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TimelineFilter &&
          other.synced == synced &&
          other.serverOnly == serverOnly &&
          other.deviceOnly == deviceOnly &&
          other.trashed == trashed &&
          other.videosOnly == videosOnly);

  @override
  int get hashCode => Object.hash(synced, serverOnly, deviceOnly, trashed, videosOnly);
}

extension TimelineViewSurfaceFilter on TimelineViewSurface {
  /// Screens that have the filter button.
  bool get hasFilter =>
      this == TimelineViewSurface.main ||
      this == TimelineViewSurface.album ||
      this == TimelineViewSurface.lockedFolder ||
      isDeviceScreen;

  /// "On this device" album screens and Recents.
  bool get isDeviceScreen => this == TimelineViewSurface.localAlbum || this == TimelineViewSurface.recents;
}

/// Grouping + sort choice for a single screen.
@immutable
class TimelineViewPrefs {
  final TimelineGrouping grouping;
  final TimelineSortField sort;
  final TimelineFilter filter;

  const TimelineViewPrefs({
    this.grouping = TimelineGrouping.day,
    this.sort = TimelineSortField.taken,
    this.filter = TimelineFilter.defaults,
  });

  static const TimelineViewPrefs defaults = TimelineViewPrefs();

  /// The grouping actually applied: sorting by file size has no dates to section by, so it is always one grid.
  TimelineGrouping get effectiveGrouping => sort.isSize ? TimelineGrouping.none : grouping;

  /// The scrubber's "snap to month" jumps between month boundaries. With no sections there is nothing to snap to.
  bool get snapsToMonth => effectiveGrouping != TimelineGrouping.none;

  TimelineViewPrefs copyWith({TimelineGrouping? grouping, TimelineSortField? sort, TimelineFilter? filter}) =>
      TimelineViewPrefs(
        grouping: grouping ?? this.grouping,
        sort: sort ?? this.sort,
        filter: filter ?? this.filter,
      );

  Map<String, Object?> toJson() => {'grouping': grouping.name, 'sort': sort.name, 'filter': filter.toJson()};

  /// Tolerant parsing: anything unknown or malformed falls back to the defaults instead of throwing.
  factory TimelineViewPrefs.fromJson(Object? json) {
    if (json is! Map) {
      return defaults;
    }
    return TimelineViewPrefs(
      grouping: TimelineGrouping.values.asNameMap()[json['grouping']] ?? defaults.grouping,
      sort: TimelineSortField.values.asNameMap()[json['sort']] ?? defaults.sort,
      filter: TimelineFilter.fromJson(json['filter']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is TimelineViewPrefs && other.grouping == grouping && other.sort == sort && other.filter == filter);

  @override
  int get hashCode => Object.hash(grouping, sort, filter);

  @override
  String toString() => 'TimelineViewPrefs(grouping: ${grouping.name}, sort: ${sort.name}, filter: ${filter.toJson()})';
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

  /// The saved choice for [surface], with a sort the screen does not offer (e.g. an old "date added" saved for a device
  /// album) replaced by date taken.
  TimelineViewPrefs forSurface(TimelineViewSurface surface) {
    final saved = _bySurface[surface] ?? TimelineViewPrefs.defaults;
    return surface.allowedSorts.contains(saved.sort) ? saved : saved.copyWith(sort: TimelineSortField.taken);
  }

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
