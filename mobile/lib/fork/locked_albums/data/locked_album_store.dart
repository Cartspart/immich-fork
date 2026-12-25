import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';
import 'package:immich_mobile/fork/locked_albums/model/locked_album_models.dart';

/// The private albums (ids + photo hashes) and their server-mirror bookkeeping.
class LockedAlbumsStore extends ForkSettingsStore<LockedAlbumsState> {
  LockedAlbumsStore(Drift db)
    : super.json(
        db,
        'fork.locked_albums',
        fromJson: LockedAlbumsState.fromJson,
        toJson: (s) => s.toJson(),
        fallback: const LockedAlbumsState(),
      );
}

/// Album names. LOCAL ONLY: never sent to the server (see [LockedAlbum]).
class LockedAlbumNamesStore extends ForkSettingsStore<Map<String, String>> {
  LockedAlbumNamesStore(Drift db)
    : super.json(
        db,
        'fork.locked_albums.names',
        fromJson: (json) => json is Map
            ? {for (final e in json.entries) if (e.key is String && e.value is String) e.key as String: e.value as String}
            : <String, String>{},
        toJson: (names) => names,
        fallback: const <String, String>{},
      );
}

class LockedAlbumSortStore extends ForkSettingsStore<LockedAlbumSort> {
  LockedAlbumSortStore(Drift db)
    : super.json(
        db,
        'fork.locked_albums.sort',
        fromJson: LockedAlbumSort.fromJson,
        toJson: (s) => s.toJson(),
        fallback: LockedAlbumSort.defaults,
      );
}
