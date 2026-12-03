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

  const AlbumSorterConfig({this.albumId, required this.field, required this.ascending, this.startAssetId});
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

  /// Per order field (`SorterOrderField.name`): the timestamp (ms since epoch, UTC) of the last photo sorted, so a
  /// later session can continue after it. A time rather than a photo id, so it still works if that photo is deleted.
  final Map<String, int> resume;

  const AlbumSorterPrefs({
    this.field = SorterOrderField.taken,
    this.ascending = false,
    this.albumOrder = const [],
    this.gridColumns = 3,
    this.resume = const {},
  });

  AlbumSorterPrefs copyWith({
    SorterOrderField? field,
    bool? ascending,
    List<String>? albumOrder,
    int? gridColumns,
    Map<String, int>? resume,
  }) => AlbumSorterPrefs(
    field: field ?? this.field,
    ascending: ascending ?? this.ascending,
    albumOrder: albumOrder ?? this.albumOrder,
    gridColumns: gridColumns ?? this.gridColumns,
    resume: resume ?? this.resume,
  );

  Map<String, Object> toJson() => {
    'field': field.name,
    'ascending': ascending,
    'albumOrder': albumOrder,
    'gridColumns': gridColumns,
    'resume': resume,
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
      gridColumns: json['gridColumns'] is int ? (json['gridColumns'] as int).clamp(3, 5) : 3,
    );
  }
}
