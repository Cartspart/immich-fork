import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart';
import 'package:immich_mobile/fork/locked_albums/model/locked_album_models.dart';

void main() {
  const a = LockedAlbum(id: 'aaaa1111bbbb', createdMs: 10, checksums: {'x', 'y'});
  const b = LockedAlbum(id: 'cccc2222dddd', createdMs: 20, checksums: {'z'});

  test('the server description never contains a name', () {
    final text = encodeLockedDescription([a, b]);
    expect(text.contains('Holiday'), isFalse);
    expect(kLockedAlbumsMirrorName, 'Album Data (Do not delete)');
    final back = decodeLockedDescription(text);
    expect(back.length, 2);
    expect(back.first.checksums, {'x', 'y'});
    expect(back.last.createdMs, 20);
  });

  test('unreadable descriptions give nothing', () {
    expect(decodeLockedDescription(null), isEmpty);
    expect(decodeLockedDescription('hello'), isEmpty);
    expect(decodeLockedDescription('{broken'), isEmpty);
  });

  test('add, remove and merge', () {
    final added = addToAlbums([a, b], {'cccc2222dddd'}, ['x', 'q']);
    expect(added.last.checksums, {'z', 'x', 'q'});
    expect(added.first.checksums, {'x', 'y'});
    expect(removeFromAlbum(added, 'aaaa1111bbbb', {'x'}).first.checksums, {'y'});
    final merged = mergeLockedAlbums([a], [const LockedAlbum(id: 'aaaa1111bbbb', createdMs: 10, checksums: {'w'}), b]);
    expect(merged.length, 2);
    expect(merged.firstWhere((e) => e.id == 'aaaa1111bbbb').checksums, {'x', 'y', 'w'});
    expect(sameLockedAlbums([a, b], [b, a]), isTrue);
    expect(sameLockedAlbums([a], [b]), isFalse);
  });

  test('labels and sorting', () {
    final names = {'aaaa1111bbbb': 'Zebra', 'cccc2222dddd': 'apple'};
    expect(lockedAlbumLabel('eeee5555ffff', names), 'Private album eeee');
    expect(sortLockedAlbums([a, b], names, const LockedAlbumSort(LockedAlbumSortField.name, true)).first.id, 'cccc2222dddd');
    expect(sortLockedAlbums([a, b], names, const LockedAlbumSort(LockedAlbumSortField.count, false)).first.id, 'aaaa1111bbbb');
    expect(sortLockedAlbums([a, b], names, LockedAlbumSort.defaults).first.id, 'cccc2222dddd');
    expect(newLockedAlbumId().length, 12);
  });

  test('unsorted = live locked photos that are in no album', () {
    expect(unsortedChecksums({'x', 'y', 'z', 'w'}, [a]), {'z', 'w'});
    expect(unsortedChecksums({'x'}, const []), {'x'});
    expect(unsortedChecksums(const {}, [a, b]), isEmpty);
  });

  test('locked trash keeps photos 30 days', () {
    final t = DateTime(2026, 1, 1);
    expect(lockedTrashExpired(t, DateTime(2026, 1, 30)), isFalse);
    expect(lockedTrashExpired(t, DateTime(2026, 1, 31)), isTrue);
    expect(lockedTrashExpired(t, DateTime(2025, 12, 1)), isFalse); // clock set back
    expect(lockedTrashDaysLeft(t, DateTime(2026, 1, 11)), 20);
    expect(lockedTrashDaysLeft(t, DateTime(2026, 3, 1)), 0);
  });

  test('the locked folder stays open for 5 minutes away', () {
    final t = DateTime(2026, 1, 1, 12);
    expect(lockedFolderTimedOut(t, t.add(const Duration(minutes: 4, seconds: 59))), isFalse);
    expect(lockedFolderTimedOut(t, t.add(const Duration(minutes: 5))), isTrue);
    expect(lockedFolderTimedOut(t, t.subtract(const Duration(minutes: 1))), isTrue);
  });

  test('favorites are an album with a reserved id that is not listed or counted as sorted', () {
    final withFav = setLockedFavorite([a], {'x', 'q'}, true, 5);
    expect(withFav.length, 2);
    expect(withFav.last.id, kLockedFavoritesId);
    expect(sortLockedAlbums(withFav, const {}, LockedAlbumSort.defaults).any((e) => e.id == kLockedFavoritesId), isFalse);
    expect(unsortedChecksums({'x', 'q', 'n'}, withFav), {'q', 'n'});
    final removed = setLockedFavorite(withFav, {'q'}, false, 6);
    expect(removed.last.checksums, {'x'});
    expect(setLockedFavorite([a], {'x'}, false, 1), [a]);
  });

  test('manual order is the stored order, and can be reordered without touching the favorites list', () {
    const c = LockedAlbum(id: 'eeee3333ffff', createdMs: 30);
    final fav = LockedAlbum(id: kLockedFavoritesId, createdMs: 1);
    final list = [a, b, c, fav];
    const manual = LockedAlbumSort(LockedAlbumSortField.manual, true);
    expect(sortLockedAlbums(list, const {}, manual).map((e) => e.id), [a.id, b.id, c.id]);
    final moved = reorderLockedAlbums(list, 2, 0);
    expect(sortLockedAlbums(moved, const {}, manual).map((e) => e.id), [c.id, a.id, b.id]);
    expect(moved.last.id, kLockedFavoritesId);
    expect(identical(reorderLockedAlbums(list, 1, 1), list), isTrue);
    expect(identical(reorderLockedAlbums(list, 9, 0), list), isTrue);
    // the order survives the server round trip
    expect(decodeLockedDescription(encodeLockedDescription(moved)).map((e) => e.id), moved.map((e) => e.id));
  });

  test('last modified changes only when the photos really change; old data reads as created', () {
    final old = decodeLockedDescription('x {"v":1,"albums":[{"id":"aaaa1111bbbb","t":10,"c":["x"]}]}');
    expect(old.single.modifiedMs, 10);
    final same = addToAlbums(old, {'aaaa1111bbbb'}, ['x'], nowMs: 99);
    expect(same.single.modifiedMs, 10);
    final changed = addToAlbums(old, {'aaaa1111bbbb'}, ['q'], nowMs: 99);
    expect(changed.single.modifiedMs, 99);
    final removed = removeFromAlbum(changed, 'aaaa1111bbbb', {'q'}, nowMs: 120);
    expect(removed.single.modifiedMs, 120);
    final sorted = sortLockedAlbums([b, changed.single], const {}, const LockedAlbumSort(LockedAlbumSortField.modified, false));
    expect(sorted.first.id, 'aaaa1111bbbb');
    expect(decodeLockedDescription(encodeLockedDescription(changed)).single.modifiedMs, 99);
    expect(encodeLockedDescription([b]).contains('"m"'), isFalse);
  });
}
