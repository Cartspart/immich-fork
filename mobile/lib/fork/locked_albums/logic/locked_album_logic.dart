import 'dart:math' show Random;

import 'package:immich_mobile/fork/locked_albums/model/locked_album_models.dart';

/// A random id with no meaning (it is what the server sees instead of a name).
String newLockedAlbumId([Random? random]) {
  final r = random ?? Random.secure();
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(12, (_) => chars[r.nextInt(chars.length)]).join();
}

/// What to show for an album: its local name, or a neutral placeholder (on a phone that never had the name).
String lockedAlbumLabel(String id, Map<String, String> names) {
  final name = names[id]?.trim();
  if (name != null && name.isNotEmpty) {
    return name;
  }
  return 'Private album ${id.substring(0, id.length < 4 ? id.length : 4)}';
}

List<LockedAlbum> sortLockedAlbums(List<LockedAlbum> albums, Map<String, String> names, LockedAlbumSort sort) {
  final sorted = [for (final a in albums) if (a.id != kLockedFavoritesId) a];
  if (sort.field == LockedAlbumSortField.manual) {
    return sorted; // the stored order is the user's order
  }
  sorted.sort((a, b) {
    final int c = switch (sort.field) {
      LockedAlbumSortField.name => lockedAlbumLabel(a.id, names).toLowerCase().compareTo(lockedAlbumLabel(b.id, names).toLowerCase()),
      LockedAlbumSortField.count => a.checksums.length.compareTo(b.checksums.length),
      LockedAlbumSortField.created => a.createdMs.compareTo(b.createdMs),
      LockedAlbumSortField.modified => a.modifiedMs.compareTo(b.modifiedMs),
      LockedAlbumSortField.manual => 0,
    };
    final ordered = sort.ascending ? c : -c;
    return ordered != 0 ? ordered : a.id.compareTo(b.id);
  });
  return sorted;
}

/// [albums] with [checksums] added to every album whose id is in [albumIds].
List<LockedAlbum> addToAlbums(List<LockedAlbum> albums, Set<String> albumIds, Iterable<String> checksums, {int? nowMs}) => [
  for (final a in albums) albumIds.contains(a.id) ? a.withChecksums({...a.checksums, ...checksums}, nowMs: nowMs) : a,
];

List<LockedAlbum> removeFromAlbum(List<LockedAlbum> albums, String albumId, Set<String> checksums, {int? nowMs}) => [
  for (final a in albums) a.id == albumId ? a.withChecksums(a.checksums.difference(checksums), nowMs: nowMs) : a,
];

/// Moves the visible album at [from] to position [to] (indexes in the manual order). The favorites list, which is
/// never shown among the albums, keeps its place at the end.
List<LockedAlbum> reorderLockedAlbums(List<LockedAlbum> albums, int from, int to) {
  final visible = [for (final a in albums) if (a.id != kLockedFavoritesId) a];
  final hidden = [for (final a in albums) if (a.id == kLockedFavoritesId) a];
  if (from < 0 || from >= visible.length || to < 0 || to >= visible.length || from == to) {
    return albums;
  }
  visible.insert(to, visible.removeAt(from));
  return [...visible, ...hidden];
}

/// Reading the server copy on a new install: albums from both sides are kept, photos of albums on both are united.
List<LockedAlbum> mergeLockedAlbums(List<LockedAlbum> local, List<LockedAlbum> server) {
  final byId = {for (final a in server) a.id: a};
  for (final a in local) {
    final other = byId[a.id];
    byId[a.id] = other == null
        ? a
        : LockedAlbum(
            id: a.id,
            createdMs: a.createdMs,
            modifiedMs: a.modifiedMs > other.modifiedMs ? a.modifiedMs : other.modifiedMs,
            checksums: {...a.checksums, ...other.checksums},
          );
  }
  return byId.values.toList();
}

bool sameLockedAlbums(List<LockedAlbum> a, List<LockedAlbum> b) {
  if (a.length != b.length) {
    return false;
  }
  final byId = {for (final x in b) x.id: x};
  for (final x in a) {
    final y = byId[x.id];
    if (y == null || y.createdMs != x.createdMs || y.modifiedMs != x.modifiedMs || y.checksums.length != x.checksums.length || !y.checksums.containsAll(x.checksums)) {
      return false;
    }
  }
  return true;
}

/// FORK(locked-albums): how long a photo stays in the locked folder's trash.
const kLockedTrashDays = 30;

/// Locked photos that are in no private album (the "Unsorted" auto album).
Set<String> unsortedChecksums(Set<String> live, Iterable<LockedAlbum> albums) {
  final sorted = <String>{for (final a in albums) if (a.id != kLockedFavoritesId) ...a.checksums};
  return live.difference(sorted);
}

/// Whether a photo trashed at [trashedAt] is past the 30 days (a clock set back never expires anything).
bool lockedTrashExpired(DateTime trashedAt, DateTime now) =>
    now.isAfter(trashedAt) && now.difference(trashedAt) >= const Duration(days: kLockedTrashDays);

/// Days left before a photo trashed at [trashedAt] is deleted for good.
int lockedTrashDaysLeft(DateTime trashedAt, DateTime now) {
  final used = now.isAfter(trashedAt) ? now.difference(trashedAt).inDays : 0;
  return (kLockedTrashDays - used).clamp(0, kLockedTrashDays);
}

/// Whether the locked folder must ask for the PIN again after the app was in the background since [leftAt].
bool lockedFolderTimedOut(DateTime leftAt, DateTime now, {Duration limit = const Duration(minutes: 5)}) =>
    now.isBefore(leftAt) || now.difference(leftAt) >= limit;

/// The favorites list (an album with a reserved id) after adding or removing [checksums].
List<LockedAlbum> setLockedFavorite(List<LockedAlbum> albums, Set<String> checksums, bool favorite, int nowMs) {
  final exists = albums.any((a) => a.id == kLockedFavoritesId);
  if (!exists) {
    return favorite
        ? [...albums, LockedAlbum(id: kLockedFavoritesId, createdMs: nowMs, checksums: checksums)]
        : albums;
  }
  return [
    for (final a in albums)
      a.id != kLockedFavoritesId
          ? a
          : a.withChecksums(favorite ? {...a.checksums, ...checksums} : a.checksums.difference(checksums)),
  ];
}
