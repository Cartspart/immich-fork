import 'package:flutter/foundation.dart';

/// What the "On this device" list is ordered by (within the synced and the not-synced section).
///
/// Enum names are persisted: never rename them.
enum DeviceAlbumSortField {
  name,

  /// Number of photos in the album ("Size" in the menu).
  size,

  /// The album's last-updated time. The app does not store a creation date for device albums, so there is no
  /// "date created" option.
  updated,
}

@immutable
class DeviceAlbumSort {
  final DeviceAlbumSortField field;

  /// A-Z / smallest first / oldest first.
  final bool ascending;

  const DeviceAlbumSort(this.field, {required this.ascending});

  /// Biggest albums first.
  static const DeviceAlbumSort defaults = DeviceAlbumSort(DeviceAlbumSortField.size, ascending: false);

  /// The six choices shown in the sort menu, in menu order.
  static const List<DeviceAlbumSort> options = [
    DeviceAlbumSort(DeviceAlbumSortField.name, ascending: true),
    DeviceAlbumSort(DeviceAlbumSortField.name, ascending: false),
    DeviceAlbumSort(DeviceAlbumSortField.size, ascending: false),
    DeviceAlbumSort(DeviceAlbumSortField.size, ascending: true),
    DeviceAlbumSort(DeviceAlbumSortField.updated, ascending: false),
    DeviceAlbumSort(DeviceAlbumSortField.updated, ascending: true),
  ];

  Map<String, Object> toJson() => {'field': field.name, 'ascending': ascending};

  /// Tolerant of missing, corrupt or future values: anything unreadable gives [defaults].
  factory DeviceAlbumSort.fromJson(Object? json) {
    if (json is! Map) {
      return defaults;
    }
    final field = DeviceAlbumSortField.values.where((f) => f.name == json['field']).firstOrNull;
    final ascending = json['ascending'];
    if (field == null || ascending is! bool) {
      return defaults;
    }
    return DeviceAlbumSort(field, ascending: ascending);
  }

  @override
  bool operator ==(Object other) => other is DeviceAlbumSort && other.field == field && other.ascending == ascending;

  @override
  int get hashCode => Object.hash(field, ascending);
}
