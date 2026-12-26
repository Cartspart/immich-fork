import 'dart:async';

import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.drift.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_album_store.dart';
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart';
import 'package:immich_mobile/fork/locked_albums/model/locked_album_models.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/repositories/album_api_repository.dart';
import 'package:logging/logging.dart';
// ignore: import_rule_openapi
import 'package:openapi/api.dart' show AlbumResponseDto;

/// Everything the private-album screens show.
class LockedAlbumsView {
  final List<LockedAlbum> albums; // unsorted
  final Map<String, String> names; // local only
  final LockedAlbumSort sort;

  const LockedAlbumsView({this.albums = const [], this.names = const {}, this.sort = LockedAlbumSort.defaults});

  List<LockedAlbum> get sorted => sortLockedAlbums(albums, names, sort);

  /// Checksums of the favorite photos.
  Set<String> get favorites => byId(kLockedFavoritesId)?.checksums ?? const {};

  LockedAlbum? byId(String id) {
    for (final a in albums) {
      if (a.id == id) {
        return a;
      }
    }
    return null;
  }
}

final lockedAlbumsProvider = AsyncNotifierProvider<LockedAlbumsController, LockedAlbumsView>(LockedAlbumsController.new);

/// The photos of one album (their checksums), empty when the album is gone.
final lockedAlbumChecksumsProvider = Provider.family<Set<String>, String>(
  (ref, id) => ref.watch(lockedAlbumsProvider.select((v) => v.valueOrNull?.byId(id)?.checksums)) ?? const {},
);

/// FORK(locked-albums): albums inside the locked folder.
///
/// Locked photos cannot be put in server albums, so the albums are kept by the app: a random id per album and the
/// checksums of its photos. They are stored locally and mirrored to the description of one hidden server album (so they
/// survive a reinstall), exactly like the "do not back up" list. **Names are never mirrored**: they stay on this phone.
/// A phone that never had a name shows "Private album xxxx" until it is renamed there.
class LockedAlbumsController extends AsyncNotifier<LockedAlbumsView> {
  static final Logger _log = Logger('LockedAlbums');

  Timer? _mirrorTimer;
  Future<void>? _mirroring;
  bool _pulled = false;

  Drift get _db => ref.read(driftProvider);

  @override
  Future<LockedAlbumsView> build() async {
    ref.onDispose(() => _mirrorTimer?.cancel());
    final state = await LockedAlbumsStore(_db).load();
    final view = LockedAlbumsView(
      albums: state.albums,
      names: await LockedAlbumNamesStore(_db).load(),
      sort: await LockedAlbumSortStore(_db).load(),
    );
    unawaited(Future.microtask(_sync));
    return view;
  }

  LockedAlbumsView get _view => state.valueOrNull ?? const LockedAlbumsView();

  /// Once per app run: read the server copy (first time on this install: merge it in; later: take it when this phone has
  /// nothing newer), and write pending changes.
  Future<void> _sync() async {
    if (_pulled) {
      return;
    }
    _pulled = true;
    try {
      final store = LockedAlbumsStore(_db);
      var local = await store.load();
      final found = await _findServerAlbum();
      final remote = decodeLockedDescription(found?.description);
      if (!local.initialized) {
        final merged = mergeLockedAlbums(local.albums, remote);
        local = local.copyWith(
          initialized: true,
          serverAlbumId: found?.id,
          albums: merged,
          dirty: local.dirty || !sameLockedAlbums(merged, remote),
        );
        await store.save(local);
        _publish(local.albums);
      } else if (!local.dirty && found != null && !sameLockedAlbums(local.albums, remote)) {
        // Changed from another phone.
        local = local.copyWith(serverAlbumId: found.id, albums: remote);
        await store.save(local);
        _publish(local.albums);
      }
      if (local.dirty) {
        _scheduleMirror();
      }
    } catch (error, stack) {
      _log.warning('Could not read the private albums from the server', error, stack);
      _pulled = false;
    }
  }

  void _publish(List<LockedAlbum> albums) {
    final current = _view;
    state = AsyncData(LockedAlbumsView(albums: albums, names: current.names, sort: current.sort));
  }

  Future<AlbumResponseDto?> _findServerAlbum() async {
    final List<AlbumResponseDto> albums = (await ref.read(apiServiceProvider).albumsApi.getAllAlbums()) ?? [];
    for (final album in albums) {
      if (album.albumName == kLockedAlbumsMirrorName) {
        return album;
      }
      if (album.albumName == kLockedAlbumsLegacyMirrorName) {
        // Rename the album an earlier build made. Best effort: it is still found by its old name next time if this fails.
        try {
          final user = ref.read(currentUserProvider);
          if (user != null) {
            await ref.read(albumApiRepositoryProvider).updateAlbum(album.id, user, name: kLockedAlbumsMirrorName);
          }
        } catch (error, stack) {
          _log.warning('Could not rename the private index album', error, stack);
        }
        return album;
      }
    }
    return null;
  }

  Future<void> _commit(List<LockedAlbum> albums) async {
    _publish(albums);
    final store = LockedAlbumsStore(_db);
    final saved = await store.load();
    await store.save(saved.copyWith(albums: albums, dirty: true));
    _scheduleMirror();
  }

  void _scheduleMirror() {
    _mirrorTimer?.cancel();
    _mirrorTimer = Timer(const Duration(seconds: 3), () => unawaited(_mirror()));
  }

  Future<void> _mirror() => _mirroring ??= _doMirror().whenComplete(() => _mirroring = null);

  Future<void> _doMirror() async {
    try {
      final store = LockedAlbumsStore(_db);
      final snapshot = await store.load();
      // Never overwrite a server copy this install has not read yet.
      if (!snapshot.dirty || !snapshot.initialized) {
        return;
      }
      final user = ref.read(currentUserProvider);
      if (user == null) {
        return;
      }
      final api = ref.read(albumApiRepositoryProvider);
      final description = encodeLockedDescription(snapshot.albums);
      var serverId = snapshot.serverAlbumId;
      if (serverId == null) {
        serverId = (await api.createDriftAlbum(kLockedAlbumsMirrorName, user, assetIds: const [], description: description)).id;
      } else {
        await api.updateAlbum(serverId, user, description: description);
      }
      final latest = await store.load();
      final unchanged = sameLockedAlbums(latest.albums, snapshot.albums);
      await store.save(latest.copyWith(serverAlbumId: serverId, dirty: !unchanged));
      if (!unchanged) {
        _scheduleMirror();
      }
    } catch (error, stack) {
      // Stays pending; retried on the next change or app start.
      _log.warning('Could not write the private albums to the server', error, stack);
    }
  }

  // ---- changes ------------------------------------------------------------------------------------------------------

  Future<String> create(String name, {Iterable<String> checksums = const []}) async {
    final id = newLockedAlbumId();
    await setName(id, name);
    await _commit([
      ..._view.albums,
      LockedAlbum(id: id, createdMs: DateTime.now().millisecondsSinceEpoch, checksums: checksums.toSet()),
    ]);
    return id;
  }

  Future<void> setName(String id, String name) async {
    final names = {..._view.names, id: name.trim()};
    final current = _view;
    state = AsyncData(LockedAlbumsView(albums: current.albums, names: names, sort: current.sort));
    await LockedAlbumNamesStore(_db).save(names);
  }

  Future<void> delete(String id) async {
    final names = {..._view.names}..remove(id);
    await LockedAlbumNamesStore(_db).save(names);
    await _commit([for (final a in _view.albums) if (a.id != id) a]);
    final current = _view;
    state = AsyncData(LockedAlbumsView(albums: current.albums, names: names, sort: current.sort));
  }

  Future<void> add(Set<String> albumIds, Iterable<String> checksums) =>
      _commit(addToAlbums(_view.albums, albumIds, checksums, nowMs: _now()));

  Future<void> remove(String albumId, Set<String> checksums) =>
      _commit(removeFromAlbum(_view.albums, albumId, checksums, nowMs: _now()));

  /// Photos deleted for good: forget them in every album.
  Future<void> forget(Set<String> checksums) => _commit([
    for (final a in _view.albums) a.withChecksums(a.checksums.difference(checksums), nowMs: _now()),
  ]);

  Future<void> setFavorite(Set<String> checksums, bool favorite) =>
      _commit(setLockedFavorite(_view.albums, checksums, favorite, DateTime.now().millisecondsSinceEpoch));

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  /// Manual order: moves the album at [from] to [to] (indexes among the shown albums, in the manual order).
  Future<void> reorder(int from, int to) async {
    final next = reorderLockedAlbums(_view.albums, from, to);
    if (!identical(next, _view.albums)) {
      await _commit(next);
    }
  }

  Future<void> setSort(LockedAlbumSort sort) async {
    final current = _view;
    state = AsyncData(LockedAlbumsView(albums: current.albums, names: current.names, sort: sort));
    await LockedAlbumSortStore(_db).save(sort);
  }

  /// A locked photo of [checksums] to use as the album's cover, if any is still in the locked folder.
  Future<RemoteAsset?> cover(Set<String> checksums) async {
    if (checksums.isEmpty) {
      return null;
    }
    final probe = checksums.take(300).toList();
    final query = _db.select(_db.remoteAssetEntity)
      ..where((r) => r.checksum.isIn(probe) & r.deletedAt.isNull() & r.visibility.equalsValue(AssetVisibility.locked))
      ..limit(1);
    final rows = await query.map((row) => row.toDto()).get();
    return rows.isEmpty ? null : rows.first;
  }
}

/// The cover photo of an album tile.
final lockedAlbumCoverProvider = FutureProvider.family.autoDispose<RemoteAsset?, String>((ref, albumId) {
  final checksums = ref.watch(lockedAlbumChecksumsProvider(albumId));
  return ref.read(lockedAlbumsProvider.notifier).cover(checksums);
});

/// FORK(locked-albums): the checksums of an album (or of every private album) as they are *now*, plus a stream that fires
/// when they change. Lets a screen update in place instead of rebuilding its timeline service.
class LiveChecksums {
  final Set<String> Function() current;
  final Stream<void> changes;

  const LiveChecksums(this.current, this.changes);
}

LiveChecksums liveChecksums(Ref ref, Set<String> Function(LockedAlbumsView view) pick) {
  final controller = StreamController<void>.broadcast();
  ref.onDispose(controller.close);
  ref.listen<AsyncValue<LockedAlbumsView>>(lockedAlbumsProvider, (previous, next) {
    final after = next.valueOrNull;
    if (after == null) {
      return;
    }
    final before = previous?.valueOrNull;
    final a = before == null ? null : pick(before);
    final b = pick(after);
    if (a == null || a.length != b.length || !a.containsAll(b)) {
      controller.add(null);
    }
  });
  return LiveChecksums(() {
    final view = ref.read(lockedAlbumsProvider).valueOrNull;
    return view == null ? const <String>{} : pick(view);
  }, controller.stream);
}
