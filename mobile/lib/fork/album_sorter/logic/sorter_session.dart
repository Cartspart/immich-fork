import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:immich_mobile/fork/album_sorter/logic/album_sorter_logic.dart';
import 'package:immich_mobile/fork/diagnostics/fork_diagnostics.dart';
import 'package:immich_mobile/fork/album_sorter/model/album_sorter_models.dart';

/// Everything the sorter needs from the outside world. Implemented on top of Immich's services in
/// `app_album_sorter_ops.dart`; faked in tests.
abstract interface class AlbumSorterOps {
  /// Ids of the photos to sort, in the order to show them.
  Future<List<String>> orderedAssetIds(AlbumSorterConfig config);

  /// For each photo, the ids of the albums it is in. Photos in no album may be missing from the result.
  Future<Map<String, Set<String>>> loadMembership(List<String> assetIds);

  /// These throw when the server refuses.
  Future<void> addToAlbum(String albumId, String assetId);
  Future<void> removeFromAlbum(String albumId, String assetId);

  /// Creates the album already containing [assetId].
  Future<SorterAlbum> createAlbum(String name, String assetId);
  Future<void> trash(String assetId);
  Future<void> restore(String assetId);
  Future<void> setFavorite(String assetId, bool favorite);

  Future<void> saveAlbumOrder(List<String> albumIds);
}

class _Undo {
  final int index;
  final String assetId;
  final Set<String> added;
  final Set<String> removed;
  final bool trashed;

  const _Undo({
    required this.index,
    required this.assetId,
    this.added = const {},
    this.removed = const {},
    this.trashed = false,
  });
}

/// The state of one sorting session: where we are in the photo list, which albums each photo is in, the multi-select
/// state and the undo history.
///
/// Changes are applied to the screen immediately and sent to the server in order, in the background, so tapping
/// never waits for the network. If the server refuses a change it is reverted and [onError] is told.
class SorterSession extends ChangeNotifier {
  static const _prefetchBefore = 1;
  static const _prefetchAhead = 8;

  final AlbumSorterOps ops;

  /// Photos to sort, in display order.
  final List<String> ids;
  final bool trashEnabled;

  /// Setting: a plain tap ticks albums (several at once) and nothing moves on until Next is pressed.
  final bool tapToMulti;

  /// Pauses before each retry of a change the server refused or did not answer (a flaky connection usually works the
  /// second time); the change is only reverted and reported once all retries failed.
  final List<Duration> retryDelays;
  final void Function(String message)? onError;

  /// Called with the id of a photo once the user has dealt with it (filed, trashed or skipped, not just swiped past).
  final void Function(String assetId)? onProgress;

  SorterSession({
    required this.ops,
    required this.ids,
    required List<SorterAlbum> albums,
    int startIndex = 0,
    this.trashEnabled = true,
    this.tapToMulti = false,
    this.retryDelays = const [Duration(milliseconds: 600), Duration(milliseconds: 2000)],
    this.onError,
    this.onProgress,
  }) : _albums = List.of(albums),
       _index = ids.isEmpty ? 0 : startIndex.clamp(0, ids.length);

  List<SorterAlbum> _albums;
  int _index;
  final Map<String, Set<String>> _membership = {};
  bool _multi = false;
  Set<String> _pending = {};
  final List<_Undo> _undo = [];
  final Set<String> _trashed = {};
  final Map<String, bool> _favorites = {};

  /// The albums the last filed photo was put in (what the repeat button applies again).
  Set<String> _lastAlbums = {};
  int _sorted = 0;
  String? _flash;
  int _flashSerial = 0;
  Timer? _flashTimer;
  Future<void> _queue = Future.value();
  bool _disposed = false;

  List<SorterAlbum> get albums => List.unmodifiable(_albums);
  int get index => _index;
  int get total => ids.length;
  bool get isDone => _index >= ids.length;
  String? get currentId => isDone ? null : ids[_index];
  bool get multiSelect => _multi;

  /// How many albums are ticked while multi-selecting.
  int get pendingCount => _multi ? _pending.length : 0;
  bool get canUndo => _undo.isNotEmpty;

  /// Whether the repeat button can be used: some photo was filed before and the current one is not in the trash.
  bool get canRepeat => _lastAlbums.isNotEmpty && !isDone && !_multi && !_trashed.contains(currentId);

  /// Whether the photo is a favorite; [initial] is what the server data said when it was loaded.
  bool isFavorite(String assetId, bool initial) => _favorites[assetId] ?? initial;

  /// Flips the favorite state of a photo ([current] is what is shown now).
  void toggleFavorite(String assetId, bool current) {
    final wanted = !current;
    _favorites[assetId] = wanted;
    _setFlash(wanted ? 'Added to favorites' : 'Removed from favorites');
    _send(
      () => ops.setFavorite(assetId, wanted),
      revert: () => _favorites[assetId] = current,
      failure: "Couldn't change the favorite",
    );
    _changed();
  }

  /// Whether [assetId] was moved to the trash in this session (and not restored since).
  bool isTrashed(String assetId) => _trashed.contains(assetId);

  /// Photos that were put in an album or trashed (skips do not count).
  int get sortedCount => _sorted;

  /// A short message about the last action ("Added to Cats"), or null once it has faded.
  String? get flash => _flash;
  int get flashSerial => _flashSerial;

  /// The albums [assetId] is in (empty while still loading).
  Set<String> membershipOf(String assetId) => _membership[assetId] ?? const {};

  /// What the grid should show as selected for [assetId]: while multi-selecting that is the pending choice.
  Set<String> selectedFor(String assetId) => _multi && assetId == currentId ? _pending : membershipOf(assetId);

  /// Loads the albums of the first photos. Call once before showing the session.
  Future<void> start() => _ensureWindow(_index);

  // ------------------------------------------------------------------ moving around

  /// The user swiped to another photo (this is not a decision about the photo they left).
  void goTo(int index) {
    if (index == _index || index < 0 || index > ids.length) {
      return;
    }
    _multi = false;
    _pending = {};
    _index = index;
    _diag('swipe');
    _changed();
    unawaited(_ensureWindow(_index));
  }

  /// One line in the diagnostic log: what happened and where in the list (numbers only, never ids or names).
  void _diag(String what) => ForkDiagnostics.event('sorter', '$what at=$_index/${ids.length} albums=${_albums.length}');

  void skip() {
    if (isDone) {
      return;
    }
    _multi = false;
    _pending = {};
    _diag('skip');
    _setFlash('Skipped');
    _advance();
  }

  /// The Next button of the tap-to-multi mode: files the ticked albums (if any) and moves on.
  void next() => _multi ? confirmMulti() : skip();

  /// Puts the current photo in the albums the last filed photo went in, then moves on.
  void repeatLast() {
    final id = currentId;
    if (id == null || !canRepeat) {
      return;
    }
    final add = _lastAlbums.difference(membershipOf(id)).where((a) => _albums.any((x) => x.id == a)).toSet();
    _diag('repeat');
    if (add.isEmpty) {
      _setFlash('Already in those albums');
      _advance();
      return;
    }
    _membership[id] = {...membershipOf(id), ...add};
    _undo.add(_Undo(index: _index, assetId: id, added: add));
    for (final albumId in add) {
      _send(
        () => ops.addToAlbum(albumId, id),
        revert: () => _membership[id]?.remove(albumId),
        failure: "Couldn't add to ${_nameOf(albumId)}",
      );
    }
    _sorted++;
    _setFlash(add.length == 1 ? 'Added to ${_nameOf(add.first)}' : 'Added to ${add.length} albums');
    _advance();
  }

  // ------------------------------------------------------------------ albums

  /// Tap on an album tile. Normal mode: add the photo to the album and move on, or, if it is already in it, take it
  /// out (staying on the photo). While multi-selecting: tick/untick the album.
  Future<void> tapAlbum(String albumId) async {
    final id = currentId;
    if (id == null) {
      return;
    }
    if (_trashed.contains(id)) {
      _setFlash('In the trash: tap the bin to restore');
      _changed();
      return;
    }
    await _ensureLoaded(id);
    if (id != currentId) {
      return; // swiped away while loading
    }
    if (_multi) {
      _toggle(albumId);
      _changed();
    } else if (tapToMulti) {
      _multi = true;
      _pending = {...membershipOf(id)};
      _toggle(albumId);
      _changed();
    } else if (membershipOf(id).contains(albumId)) {
      _removeFrom(id, albumId);
    } else {
      _addTo(id, albumId);
      _advance();
    }
  }

  /// Long press on an album tile: start multi-selecting, with the albums the photo is already in ticked.
  Future<void> longPressAlbum(String albumId) async {
    final id = currentId;
    if (id == null) {
      return;
    }
    if (_trashed.contains(id)) {
      _setFlash('In the trash: tap the bin to restore');
      _changed();
      return;
    }
    await _ensureLoaded(id);
    if (id != currentId) {
      return;
    }
    if (!_multi) {
      _multi = true;
      _pending = {...membershipOf(id)};
    }
    _toggle(albumId);
    _changed();
  }

  /// The check mark: make the photo's albums match the ticked ones, then move on.
  void confirmMulti() {
    final id = currentId;
    if (id == null || !_multi) {
      return;
    }
    final current = membershipOf(id);
    final target = {..._pending};
    final add = target.difference(current);
    final remove = current.difference(target);
    _multi = false;
    _pending = {};
    if (add.isNotEmpty) {
      _lastAlbums = target;
    }
    if (add.isNotEmpty || remove.isNotEmpty) {
      _membership[id] = target;
      _undo.add(_Undo(index: _index, assetId: id, added: add, removed: remove));
      for (final albumId in add) {
        _send(
          () => ops.addToAlbum(albumId, id),
          revert: () => _membership[id]?.remove(albumId),
          failure: "Couldn't add to ${_nameOf(albumId)}",
        );
      }
      for (final albumId in remove) {
        _send(
          () => ops.removeFromAlbum(albumId, id),
          revert: () => _membership[id]?.add(albumId),
          failure: "Couldn't remove from ${_nameOf(albumId)}",
        );
      }
      _sorted++;
      _setFlash(add.length == 1 && remove.isEmpty ? 'Added to ${_nameOf(add.first)}' : 'Albums updated');
    } else {
      _setFlash('Skipped');
    }
    _advance();
  }

  void cancelMulti() {
    if (_multi) {
      _multi = false;
      _pending = {};
      _changed();
    }
  }

  /// Creates a new album containing the current photo. Normal mode: moves on. While multi-selecting: the new album
  /// is ticked and the photo stays. Returns false if the server refused.
  Future<bool> createAlbumAndPlace(String name) async {
    final id = currentId;
    if (id == null) {
      return false;
    }
    final SorterAlbum album;
    try {
      album = await ops.createAlbum(name, id);
    } catch (_) {
      onError?.call("Couldn't create the album");
      return false;
    }
    _albums.insert(0, album);
    _saveOrder();
    _membership[id] = {...membershipOf(id), album.id};
    if (_multi && id == currentId) {
      _pending = {..._pending, album.id};
      _changed();
    } else {
      _undo.add(_Undo(index: _index, assetId: id, added: {album.id}));
      _lastAlbums = {album.id};
      _sorted++;
      _setFlash('Added to ${album.name}');
      if (id == currentId) {
        _advance();
      } else {
        _changed();
      }
    }
    return true;
  }

  /// Moves the album tile at [from] to position [to] (indexes into [albums]) and remembers the arrangement.
  void moveAlbum(int from, int to) {
    final moved = moveItem(_albums, from, to);
    if (listEquals(moved, _albums)) {
      return;
    }
    _albums = moved;
    _saveOrder();
    _changed();
  }

  // ------------------------------------------------------------------ trash and undo

  /// Moves the photo to Immich's trash (never deletes it outright) and moves on.
  void trash() {
    final id = currentId;
    if (id == null || !trashEnabled) {
      return;
    }
    _diag('trash');
    if (_trashed.contains(id)) {
      return;
    }
    _undo.add(_Undo(index: _index, assetId: id, trashed: true));
    _trashed.add(id);
    _send(() => ops.trash(id), revert: () => _trashed.remove(id), failure: "Couldn't move the photo to the trash");
    _sorted++;
    _setFlash('Moved to trash');
    _advance();
  }

  /// Takes a photo marked as trashed back out of the trash (tapping the red bin on it).
  void untrash(String assetId) {
    if (!_trashed.remove(assetId)) {
      return;
    }
    _diag('restore');
    final at = _undo.lastIndexWhere((u) => u.assetId == assetId && u.trashed);
    if (at >= 0) {
      _undo.removeAt(at);
    }
    _sorted = max(0, _sorted - 1);
    _setFlash('Restored from trash');
    _send(() => ops.restore(assetId), revert: () => _trashed.add(assetId), failure: "Couldn't restore the photo");
    _changed();
  }

  /// Reverts the last decision and goes back to that photo.
  void undo() {
    if (_undo.isEmpty) {
      return;
    }
    _diag('undo');
    final entry = _undo.removeLast();
    _multi = false;
    _pending = {};
    final albums = {...membershipOf(entry.assetId)}
      ..removeAll(entry.added)
      ..addAll(entry.removed);
    _membership[entry.assetId] = albums;
    for (final albumId in entry.added) {
      _send(() => ops.removeFromAlbum(albumId, entry.assetId), revert: () {}, failure: "Couldn't undo the album change");
    }
    for (final albumId in entry.removed) {
      _send(() => ops.addToAlbum(albumId, entry.assetId), revert: () {}, failure: "Couldn't undo the album change");
    }
    if (entry.trashed) {
      _trashed.remove(entry.assetId);
      _send(() => ops.restore(entry.assetId), revert: () {}, failure: "Couldn't restore the photo from the trash");
    }
    if (entry.added.isNotEmpty || entry.trashed) {
      _sorted = max(0, _sorted - 1);
    }
    _index = entry.index;
    _setFlash('Undone');
    _changed();
    unawaited(_ensureWindow(_index));
  }

  // ------------------------------------------------------------------ internals

  void _addTo(String id, String albumId) {
    _diag('add');
    _lastAlbums = {albumId};
    _membership[id] = {...membershipOf(id), albumId};
    _undo.add(_Undo(index: _index, assetId: id, added: {albumId}));
    _sorted++;
    _setFlash('Added to ${_nameOf(albumId)}');
    _send(
      () => ops.addToAlbum(albumId, id),
      revert: () => _membership[id]?.remove(albumId),
      failure: "Couldn't add to ${_nameOf(albumId)}",
    );
  }

  void _removeFrom(String id, String albumId) {
    _diag('remove');
    _membership[id] = {...membershipOf(id)}..remove(albumId);
    _undo.add(_Undo(index: _index, assetId: id, removed: {albumId}));
    _setFlash('Removed from ${_nameOf(albumId)}');
    _send(
      () => ops.removeFromAlbum(albumId, id),
      revert: () => _membership[id]?.add(albumId),
      failure: "Couldn't remove from ${_nameOf(albumId)}",
    );
    _changed();
  }

  void _toggle(String albumId) {
    _pending = {..._pending};
    if (!_pending.add(albumId)) {
      _pending.remove(albumId);
    }
  }

  void _advance() {
    if (_index < ids.length) {
      onProgress?.call(ids[_index]);
    }
    _index = min(_index + 1, ids.length);
    if (_index % 10 == 0) {
      ForkDiagnostics.memory('sorter'); // every ten photos, to see memory grow
    }
    _changed();
    unawaited(_ensureWindow(_index));
  }

  /// Runs [job] after the previously queued ones. A failure is reverted on screen and reported.
  void _send(Future<void> Function() job, {required void Function() revert, required String failure}) {
    _queue = _queue.then((_) async {
      try {
        for (var attempt = 0;; attempt++) {
          try {
            await job();
            break;
          } catch (error) {
            if (attempt >= retryDelays.length) {
              rethrow;
            }
            ForkDiagnostics.event('sorter', 'change failed (${error.runtimeType}), retry ${attempt + 1}');
            await Future<void>.delayed(retryDelays[attempt]);
          }
        }
      } catch (error) {
        ForkDiagnostics.event('sorter', 'server refused a change (${error.runtimeType})');
        revert();
        onError?.call(failure);
        _changed();
      }
    });
  }

  Future<void> _ensureLoaded(String id) async {
    if (_membership.containsKey(id)) {
      return;
    }
    await _load([id]);
  }

  Future<void> _ensureWindow(int around) async {
    final from = max(0, around - _prefetchBefore);
    final to = min(ids.length, around + _prefetchAhead);
    final missing = [
      for (var i = from; i < to; i++)
        if (!_membership.containsKey(ids[i])) ids[i],
    ];
    if (missing.isNotEmpty) {
      await _load(missing);
    }
  }

  Future<void> _load(List<String> assetIds) async {
    try {
      final loaded = await ops.loadMembership(assetIds);
      for (final id in assetIds) {
        _membership.putIfAbsent(id, () => {...?loaded[id]});
      }
      _changed();
    } catch (_) {
      // Left unloaded: the next attempt (a tap or moving on) tries again.
    }
  }

  void _saveOrder() {
    unawaited(ops.saveAlbumOrder([for (final album in _albums) album.id]).catchError((Object _) {}));
  }

  String _nameOf(String albumId) => _albums.where((a) => a.id == albumId).firstOrNull?.name ?? 'the album';

  void _setFlash(String message) {
    _flash = message;
    _flashSerial++;
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 1400), () {
      _flash = null;
      _changed();
    });
  }

  void _changed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _flashTimer?.cancel();
    super.dispose();
  }
}
