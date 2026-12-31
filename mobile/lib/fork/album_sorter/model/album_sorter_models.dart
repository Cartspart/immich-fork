import 'package:flutter/foundation.dart';

/// Which date the photos are ordered by. Enum names are persisted: never rename them.
enum SorterOrderField {
  taken('Date taken'),
  modified('Date modified'),
  added('Date added to Immich');

  final String label;

  const SorterOrderField(this.label);
}

/// What to sort through and where to start.
@immutable
class AlbumSorterConfig {
  /// The album to sort through, or null for all photos.
  final String? albumId;
  final SorterOrderField field;

  /// Oldest first when true, newest first when false.
  final bool ascending;

  /// Photo to begin with, or null for the beginning of the order.
  final String? startAssetId;

  /// Only photos that are not filed yet: in no album at all when sorting all photos, or in no album besides
  /// [albumId] when sorting one album.
  final bool onlyUnsorted;

  const AlbumSorterConfig({
    this.albumId,
    required this.field,
    required this.ascending,
    this.startAssetId,
    this.onlyUnsorted = false,
    this.tapToMulti = false,
  });
}

/// An album as the sorter shows it (a tile in the grid).
@immutable
class SorterAlbum {
  final String id;
  final String name;

  /// Photo used as the tile picture.
  final String? coverAssetId;

  const SorterAlbum({required this.id, required this.name, this.coverAssetId});
}

/// Remembered between sessions.
@immutable
class AlbumSorterPrefs {
  final SorterOrderField field;
  final bool ascending;

  /// Album ids in the order the user arranged the grid. Albums not listed here are new and shown first.
  final List<String> albumOrder;

  /// Album tiles per row in the sorting grid (3 to 5).
  final int gridColumns;

  /// Where to continue, per album and order: key `<albumId or "all">|<order field name>` (see [resumeKey]), value the
  /// timestamp (ms since epoch, UTC) of the last photo sorted. A time rather than a photo id, so it still works if
  /// that photo is deleted. Every album (and "all photos") has its own point, because a date reached in one album
  /// means nothing in another. Older saves used the bare field name; that point is read for "all photos" only.
  final Map<String, int> resume;

  /// Key of the saved point for sorting [albumId] (null: all photos) in [field] order.
  static String resumeKey(String? albumId, SorterOrderField field) => '${albumId ?? 'all'}|${field.name}';

  /// The saved point for that album and order, or null.
  int? resumeFor(String? albumId, SorterOrderField field) =>
      resume[resumeKey(albumId, field)] ?? (albumId == null ? resume[field.name] : null);

  /// The start screen's "Only unsorted photos" switch (see [AlbumSorterConfig.onlyUnsorted]).
  final bool onlyUnsorted;

  /// Tap albums to tick several; Next files them (see [SorterSession.tapToMulti]).
  final bool tapToMulti;

  const AlbumSorterPrefs({
    this.field = SorterOrderField.taken,
    this.ascending = false,
    this.albumOrder = const [],
    this.gridColumns = 3,
    this.resume = const {},
    this.onlyUnsorted = false,
  });

  AlbumSorterPrefs copyWith({
    SorterOrderField? field,
    bool? ascending,
    List<String>? albumOrder,
    int? gridColumns,
    Map<String, int>? resume,
    bool? onlyUnsorted,
    bool? tapToMulti,
  }) => AlbumSorterPrefs(
    field: field ?? this.field,
    ascending: ascending ?? this.ascending,
    albumOrder: albumOrder ?? this.albumOrder,
    gridColumns: gridColumns ?? this.gridColumns,
    resume: resume ?? this.resume,
    onlyUnsorted: onlyUnsorted ?? this.onlyUnsorted,
    tapToMulti: tapToMulti ?? this.tapToMulti,
  );

  Map<String, Object> toJson() => {
    'field': field.name,
    'ascending': ascending,
    'albumOrder': albumOrder,
    'gridColumns': gridColumns,
    'resume': resume,
    'onlyUnsorted': onlyUnsorted,
    'tapToMulti': tapToMulti,
  };

  /// Tolerant of missing or corrupt data: anything unreadable falls back to the default for that value.
  factory AlbumSorterPrefs.fromJson(Object? json) {
    if (json is! Map) {
      return const AlbumSorterPrefs();
    }
    final field = SorterOrderField.values.where((f) => f.name == json['field']).firstOrNull ?? SorterOrderField.taken;
    final order = json['albumOrder'];
    return AlbumSorterPrefs(
      field: field,
      ascending: json['ascending'] == true,
      albumOrder: order is List ? order.whereType<String>().toList() : const [],
      resume: json['resume'] is Map
          ? {
              for (final e in (json['resume'] as Map).entries)
                if (e.key is String && e.value is num) e.key as String: (e.value as num).toInt(),
            }
          : const {},
      onlyUnsorted: json['onlyUnsorted'] == true,
      tapToMulti: json['tapToMulti'] == true,
      gridColumns: json['gridColumns'] is int ? (json['gridColumns'] as int).clamp(3, 5) : 3,
    );
  }
}
