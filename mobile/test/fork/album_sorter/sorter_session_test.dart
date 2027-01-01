import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/album_sorter/logic/sorter_session.dart';
import 'package:immich_mobile/fork/album_sorter/model/album_sorter_models.dart';

class FakeOps implements AlbumSorterOps {
  final Map<String, Set<String>> membership;
  final List<String> calls = [];
  final Set<String> failingAlbums;
  List<String>? savedOrder;
  int created = 0;
  bool failingFavorites = false;
  bool failOnce;

  FakeOps({Map<String, Set<String>>? membership, this.failingAlbums = const {}, this.failOnce = false}) : membership = membership ?? {};

  @override
  Future<List<String>> orderedAssetIds(AlbumSorterConfig config) async => const [];

  @override
  Future<Map<String, Set<String>>> loadMembership(List<String> assetIds) async => {
    for (final id in assetIds)
      if (membership.containsKey(id)) id: {...membership[id]!},
  };

  @override
  Future<void> addToAlbum(String albumId, String assetId) async {
    if (failingAlbums.contains(albumId)) {
      throw Exception('refused');
    }
    if (failOnce) {
      failOnce = false;
      throw Exception('timeout');
    }
    calls.add('add $albumId $assetId');
  }

  @override
  Future<void> removeFromAlbum(String albumId, String assetId) async {
    calls.add('remove $albumId $assetId');
  }

  @override
  Future<SorterAlbum> createAlbum(String name, String assetId) async {
    created++;
    calls.add('create $name $assetId');
    return SorterAlbum(id: 'new$created', name: name, coverAssetId: assetId);
  }

  @override
  Future<void> trash(String assetId) async => calls.add('trash $assetId');

  @override
  Future<void> restore(String assetId) async => calls.add('restore $assetId');

  @override
  Future<void> setFavorite(String assetId, bool favorite) async {
    if (failingFavorites) {
      throw Exception('refused');
    }
    calls.add('favorite $assetId $favorite');
  }

  @override
  Future<void> saveAlbumOrder(List<String> albumIds) async => savedOrder = albumIds;
}

void main() {
  const cats = SorterAlbum(id: 'cats', name: 'Cats');
  const dogs = SorterAlbum(id: 'dogs', name: 'Dogs');
  const art = SorterAlbum(id: 'art', name: 'Art');

  late FakeOps ops;
  late List<String> errors;

  Future<SorterSession> session({List<String> ids = const ['p1', 'p2', 'p3'], int start = 0, bool trash = true}) async {
    final s = SorterSession(
      ops: ops,
      ids: ids,
      albums: [cats, dogs, art],
      startIndex: start,
      trashEnabled: trash,
      retryDelays: const [],
      onError: errors.add,
    );
    await s.start();
    return s;
  }

  Future<void> settle() => pumpEventQueue();

  setUp(() {
    ops = FakeOps();
    errors = [];
  });

  test('tapping an album files the photo there and moves to the next one', () async {
    final s = await session();
    await s.tapAlbum('cats');
    await settle();
    expect(ops.calls, ['add cats p1']);
    expect(s.index, 1);
    expect(s.membershipOf('p1'), {'cats'});
    expect(s.sortedCount, 1);
  });

  test('photos already in an album start with it selected; tapping it takes the photo out and stays', () async {
    ops = FakeOps(membership: {'p1': {'cats'}});
    final s = await session();
    expect(s.selectedFor('p1'), {'cats'});
    await s.tapAlbum('cats');
    await settle();
    expect(ops.calls, ['remove cats p1']);
    expect(s.index, 0);
    expect(s.membershipOf('p1'), isEmpty);
  });

  test('skip moves on without touching the server', () async {
    final s = await session();
    s.skip();
    await settle();
    expect(s.index, 1);
    expect(ops.calls, isEmpty);
    expect(s.sortedCount, 0);
  });

  test('multi-select: long press ticks, taps toggle, confirm applies the difference and moves on', () async {
    ops = FakeOps(membership: {'p1': {'dogs'}});
    final s = await session();
    await s.longPressAlbum('cats');
    expect(s.multiSelect, isTrue);
    expect(s.selectedFor('p1'), {'dogs', 'cats'});
    await s.tapAlbum('art');
    await s.tapAlbum('dogs'); // untick
    expect(s.selectedFor('p1'), {'cats', 'art'});
    expect(ops.calls, isEmpty, reason: 'nothing is sent until confirmed');
    s.confirmMulti();
    await settle();
    expect(ops.calls, unorderedEquals(['add cats p1', 'add art p1', 'remove dogs p1']));
    expect(s.multiSelect, isFalse);
    expect(s.index, 1);
    expect(s.membershipOf('p1'), {'cats', 'art'});
  });

  test('cancelling multi-select changes nothing', () async {
    final s = await session();
    await s.longPressAlbum('cats');
    s.cancelMulti();
    await settle();
    expect(s.multiSelect, isFalse);
    expect(s.index, 0);
    expect(ops.calls, isEmpty);
  });

  test('trash moves the photo to the trash and on; it is not offered when the server has no trash', () async {
    final s = await session();
    s.trash();
    await settle();
    expect(ops.calls, ['trash p1']);
    expect(s.index, 1);

    final noTrash = await session(trash: false);
    noTrash.trash();
    await settle();
    expect(noTrash.index, 0);
  });

  test('a new album is created with the photo, shown first, remembered, and the session moves on', () async {
    final s = await session();
    expect(await s.createAlbumAndPlace('Trips'), isTrue);
    await settle();
    expect(ops.calls, ['create Trips p1']);
    expect(s.albums.first.name, 'Trips');
    expect(ops.savedOrder!.first, 'new1');
    expect(s.membershipOf('p1'), {'new1'});
    expect(s.index, 1);
  });

  test('in multi-select a new album is ticked and the photo stays', () async {
    final s = await session();
    await s.longPressAlbum('cats');
    await s.createAlbumAndPlace('Trips');
    expect(s.index, 0);
    expect(s.selectedFor('p1'), {'cats', 'new1'});
  });

  test('moving an album tile saves the new arrangement', () async {
    final s = await session();
    s.moveAlbum(2, 0);
    await settle();
    expect(s.albums.map((a) => a.id), ['art', 'cats', 'dogs']);
    expect(ops.savedOrder, ['art', 'cats', 'dogs']);
  });

  test('undo reverts an album change and goes back to that photo', () async {
    final s = await session();
    await s.tapAlbum('cats');
    await settle();
    s.undo();
    await settle();
    expect(s.index, 0);
    expect(s.membershipOf('p1'), isEmpty);
    expect(ops.calls, ['add cats p1', 'remove cats p1']);
    expect(s.canUndo, isFalse);
  });

  test('undo of a trash restores the photo', () async {
    final s = await session();
    s.trash();
    await settle();
    s.undo();
    await settle();
    expect(ops.calls, ['trash p1', 'restore p1']);
    expect(s.index, 0);
  });

  test('a refused change is reverted on screen and reported, and later changes still go through', () async {
    ops = FakeOps(failingAlbums: {'cats'});
    final s = await session();
    await s.tapAlbum('cats');
    await settle();
    expect(errors, ["Couldn't add to Cats"]);
    expect(s.membershipOf('p1'), isEmpty);
    await s.tapAlbum('dogs');
    await settle();
    expect(ops.calls, ['add dogs p2']);
  });

  test('finishing the last photo marks the session done', () async {
    final s = await session(ids: ['only']);
    s.skip();
    expect(s.isDone, isTrue);
    expect(s.currentId, isNull);
    await s.tapAlbum('cats'); // does nothing once done
    expect(ops.calls, isEmpty);
  });

  test('swiping to another photo cancels multi-select but is not a decision', () async {
    final s = await session();
    await s.longPressAlbum('cats');
    s.goTo(2);
    expect(s.multiSelect, isFalse);
    expect(s.index, 2);
    expect(s.canUndo, isFalse);
  });

  test('starts at the chosen photo', () async {
    final s = await session(start: 2);
    expect(s.currentId, 'p3');
  });

  test('a trashed photo is marked, album taps are refused on it, and untrash restores it', () async {
    final s = await session();
    s.trash();
    await settle();
    expect(s.isTrashed('p1'), isTrue);
    s.goTo(0);
    await s.tapAlbum('cats');
    await settle();
    expect(ops.calls, ['trash p1']);
    s.untrash('p1');
    await settle();
    expect(s.isTrashed('p1'), isFalse);
    expect(s.canUndo, isFalse);
    expect(ops.calls, ['trash p1', 'restore p1']);
    await s.tapAlbum('cats');
    await settle();
    expect(ops.calls.last, 'add cats p1');
  });

  test('undo clears the trashed mark', () async {
    final s = await session();
    s.trash();
    s.undo();
    await settle();
    expect(s.isTrashed('p1'), isFalse);
  });

  test('toggling favorite shows at once, is sent, and is reverted if refused', () async {
    final s = await session();
    expect(s.isFavorite('p1', false), isFalse);
    s.toggleFavorite('p1', false);
    expect(s.isFavorite('p1', false), isTrue);
    await settle();
    expect(ops.calls, ['favorite p1 true']);
    s.toggleFavorite('p1', true);
    await settle();
    expect(s.isFavorite('p1', true), isFalse);

    ops.failingFavorites = true;
    s.toggleFavorite('p2', false);
    await settle();
    expect(s.isFavorite('p2', false), isFalse);
    expect(errors, ["Couldn't change the favorite"]);
  });

  test('progress is reported for filed, trashed and skipped photos, not for swipes', () async {
    final seen = <String>[];
    final s = SorterSession(ops: ops, ids: const ['p1', 'p2', 'p3', 'p4'], albums: [cats], onProgress: seen.add);
    await s.start();
    s.goTo(1);
    expect(seen, isEmpty);
    s.skip();
    await s.tapAlbum('cats');
    s.trash();
    await settle();
    expect(seen, ['p2', 'p3', 'p4']);
  });

  test('skip while multi-selecting leaves multi-select and changes nothing', () async {
    final s = await session();
    await s.longPressAlbum('cats');
    expect(s.pendingCount, 1);
    s.longPressAlbum('cats');
    await settle();
    expect(s.pendingCount, 0);
    expect(s.multiSelect, isTrue);
    s.skip();
    expect(s.multiSelect, isFalse);
    expect(s.index, 1);
    expect(ops.calls, isEmpty);
  });

  test('repeat is unavailable until a photo was filed, then files the next photos the same way', () async {
    final s = await session();
    expect(s.canRepeat, isFalse);
    await s.tapAlbum('cats');
    await settle();
    expect(s.canRepeat, isTrue);
    s.repeatLast();
    await settle();
    s.repeatLast();
    await settle();
    expect(ops.calls, ['add cats p1', 'add cats p2', 'add cats p3']);
    expect(s.isDone, isTrue);
  });

  test('repeat remembers the whole multi-select set', () async {
    final s = await session();
    await s.longPressAlbum('cats');
    await s.tapAlbum('dogs');
    s.confirmMulti();
    s.repeatLast();
    await settle();
    expect(s.membershipOf('p2'), {'cats', 'dogs'});
    expect(s.index, 2);
  });

  test('tap to multi: taps tick albums and only next moves on', () async {
    final s = SorterSession(ops: ops, ids: const ['p1', 'p2'], albums: [cats, dogs, art], tapToMulti: true);
    await s.start();
    await s.tapAlbum('cats');
    await s.tapAlbum('art');
    expect(s.index, 0);
    expect(s.multiSelect, isTrue);
    s.next();
    await settle();
    expect(s.index, 1);
    expect(s.membershipOf('p1'), {'cats', 'art'});
    s.next();
    expect(s.isDone, isTrue);
  });

  test('a change that fails once is retried and not reported', () async {
    ops = FakeOps(failOnce: true);
    final s = SorterSession(ops: ops, ids: const ['p1', 'p2'], albums: [cats], retryDelays: const [Duration.zero], onError: errors.add);
    await s.start();
    await s.tapAlbum('cats');
    await settle();
    expect(errors, isEmpty);
    expect(s.membershipOf('p1'), {'cats'});
  });
}
