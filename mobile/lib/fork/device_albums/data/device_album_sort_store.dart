import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';
import 'package:immich_mobile/fork/device_albums/model/device_album_sort.dart';

/// Persists the "On this device" album list sort.
class DeviceAlbumSortStore extends ForkSettingsStore<DeviceAlbumSort> {
  static const String settingsKey = 'fork.device_albums.sort';

  DeviceAlbumSortStore(Drift db)
    : super.json(
        db,
        settingsKey,
        fromJson: DeviceAlbumSort.fromJson,
        toJson: (sort) => sort.toJson(),
        fallback: DeviceAlbumSort.defaults,
      );
}
