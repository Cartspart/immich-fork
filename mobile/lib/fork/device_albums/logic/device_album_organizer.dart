import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/fork/device_albums/model/device_album_sort.dart';

/// The device albums split the way the "On this device" screen shows them.
class DeviceAlbumSections {
  /// Albums selected for backup (cloud icon).
  final List<LocalAlbum> synced;

  /// Every other album (crossed-out cloud icon).
  final List<LocalAlbum> notSynced;

  const DeviceAlbumSections({required this.synced, required this.notSynced});

  bool get isEmpty => synced.isEmpty && notSynced.isEmpty;
}

/// True for the platform's built-in "all photos" album (Android "Recent"). The fork shows its own virtual "Recents"
/// entry instead, so this one is hidden to avoid a duplicate. Same test upstream's backup page uses.
bool isSystemAllAlbum(LocalAlbum album) => isSystemAllAlbumRef(album.id, album.name);

/// [isSystemAllAlbum] for callers that only have the id and name.
bool isSystemAllAlbumRef(String id, String name) => id == 'isAll' || name == 'Recent' || name == 'Recents';

/// Splits [albums] into synced / not synced and sorts each section by [sort]. Pure function, no I/O.
///
/// Ties always fall back to name (A-Z, case-insensitive) and then id, so the order is stable between rebuilds.
DeviceAlbumSections organizeDeviceAlbums(Iterable<LocalAlbum> albums, DeviceAlbumSort sort) {
  final synced = <LocalAlbum>[];
  final notSynced = <LocalAlbum>[];
  for (final album in albums) {
    if (album.assetCount <= 0 || isSystemAllAlbum(album)) {
      continue;
    }
    (album.backupSelection == BackupSelection.selected ? synced : notSynced).add(album);
  }
  final compare = _comparator(sort);
  return DeviceAlbumSections(synced: synced..sort(compare), notSynced: notSynced..sort(compare));
}

int Function(LocalAlbum, LocalAlbum) _comparator(DeviceAlbumSort sort) {
  int primary(LocalAlbum a, LocalAlbum b) => switch (sort.field) {
    DeviceAlbumSortField.name => _byName(a, b),
    DeviceAlbumSortField.size => a.assetCount.compareTo(b.assetCount),
    DeviceAlbumSortField.updated => a.updatedAt.compareTo(b.updatedAt),
  };
  return (a, b) {
    final result = primary(a, b);
    if (result != 0) {
      return sort.ascending ? result : -result;
    }
    final byName = _byName(a, b);
    return byName != 0 ? byName : a.id.compareTo(b.id);
  };
}

int _byName(LocalAlbum a, LocalAlbum b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
