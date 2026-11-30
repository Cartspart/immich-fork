import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/device_albums/data/device_album_sort_store.dart';
import 'package:immich_mobile/fork/device_albums/data/recents_timeline_query.dart';
import 'package:immich_mobile/fork/device_albums/logic/device_album_organizer.dart';
import 'package:immich_mobile/fork/device_albums/model/device_album_sort.dart';
import 'package:immich_mobile/providers/infrastructure/album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';

/// The saved sort of the "On this device" screen. `AsyncLoading` only until the single settings row is read.
final deviceAlbumSortProvider = AsyncNotifierProvider<DeviceAlbumSortNotifier, DeviceAlbumSort>(
  DeviceAlbumSortNotifier.new,
);

class DeviceAlbumSortNotifier extends AsyncNotifier<DeviceAlbumSort> {
  @override
  Future<DeviceAlbumSort> build() => DeviceAlbumSortStore(ref.read(driftProvider)).load();

  Future<void> setSort(DeviceAlbumSort sort) async {
    if (state.valueOrNull == sort) {
      return;
    }
    state = AsyncData(sort); // react immediately; persisting is best-effort
    await DeviceAlbumSortStore(ref.read(driftProvider)).save(sort);
  }
}

/// Device albums split into synced / not synced and sorted. Re-sorting only re-runs this cheap in-memory step.
final deviceAlbumSectionsProvider = Provider<AsyncValue<DeviceAlbumSections>>((ref) {
  final sort = ref.watch(deviceAlbumSortProvider).valueOrNull ?? DeviceAlbumSort.defaults;
  return ref.watch(localAlbumProvider).whenData((albums) => organizeDeviceAlbums(albums, sort));
});

/// Number of photos in the virtual "Recents" album.
final recentsCountProvider = StreamProvider<int>((ref) => RecentsTimelineQuery(ref.watch(driftProvider)).watchCount());

/// The newest device photo (tile thumbnail of "Recents").
final recentsThumbnailProvider = FutureProvider<LocalAsset?>((ref) {
  // Refresh when the number of photos changes.
  ref.watch(recentsCountProvider);
  return RecentsTimelineQuery(ref.watch(driftProvider)).newest();
});
