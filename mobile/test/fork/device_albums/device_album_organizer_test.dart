import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/device_albums/data/recents_timeline_query.dart';
import 'package:immich_mobile/fork/device_albums/logic/device_album_organizer.dart';
import 'package:immich_mobile/fork/device_albums/model/device_album_sort.dart';

LocalAlbum album(
  String id,
  String name,
  int count, {
  BackupSelection selection = BackupSelection.none,
  DateTime? updated,
}) => LocalAlbum(
  id: id,
  name: name,
  updatedAt: updated ?? DateTime(2026, 1, 1),
  assetCount: count,
  backupSelection: selection,
);

List<String> ids(List<LocalAlbum> albums) => albums.map((a) => a.id).toList();

void main() {
  final albums = [
    album('a', 'Camera', 500, selection: BackupSelection.selected, updated: DateTime(2026, 3, 1)),
    album('b', 'WhatsApp', 900, updated: DateTime(2026, 5, 1)),
    album('c', 'Screenshots', 100, selection: BackupSelection.selected, updated: DateTime(2026, 4, 1)),
    album('d', 'Download', 100, selection: BackupSelection.excluded, updated: DateTime(2026, 2, 1)),
    album('e', 'Empty', 0),
    album('isAll', 'Recent', 5000),
  ];

  test('default: synced first section, biggest first, hides empty and system albums', () {
    final result = organizeDeviceAlbums(albums, DeviceAlbumSort.defaults);
    expect(ids(result.synced), ['a', 'c']);
    expect(ids(result.notSynced), ['b', 'd']);
  });

  test('excluded albums count as not synced', () {
    final result = organizeDeviceAlbums(albums, DeviceAlbumSort.defaults);
    expect(result.notSynced.map((a) => a.id), contains('d'));
  });

  test('smallest first reverses size; ties fall back to name', () {
    final result = organizeDeviceAlbums(albums, const DeviceAlbumSort(DeviceAlbumSortField.size, ascending: true));
    expect(ids(result.synced), ['c', 'a']);
    final tie = organizeDeviceAlbums([
      album('x', 'Zed', 10),
      album('y', 'alpha', 10),
    ], DeviceAlbumSort.defaults);
    expect(ids(tie.notSynced), ['y', 'x']);
  });

  test('name sort is case-insensitive in both directions', () {
    final az = organizeDeviceAlbums(albums, const DeviceAlbumSort(DeviceAlbumSortField.name, ascending: true));
    expect(ids(az.notSynced), ['d', 'b']);
    final za = organizeDeviceAlbums(albums, const DeviceAlbumSort(DeviceAlbumSortField.name, ascending: false));
    expect(ids(za.synced), ['c', 'a']);
  });

  test('updated sort', () {
    final newest = organizeDeviceAlbums(albums, const DeviceAlbumSort(DeviceAlbumSortField.updated, ascending: false));
    expect(ids(newest.synced), ['c', 'a']);
    final oldest = organizeDeviceAlbums(albums, const DeviceAlbumSort(DeviceAlbumSortField.updated, ascending: true));
    expect(ids(oldest.notSynced), ['d', 'b']);
  });

  test('isSystemAllAlbum', () {
    expect(isSystemAllAlbum(album('isAll', 'x', 1)), isTrue);
    expect(isSystemAllAlbum(album('1', 'Recents', 1)), isTrue);
    expect(isSystemAllAlbum(album('1', 'Camera', 1)), isFalse);
  });

  group('DeviceAlbumSort json', () {
    test('round trips every option', () {
      for (final option in DeviceAlbumSort.options) {
        expect(DeviceAlbumSort.fromJson(option.toJson()), option);
      }
    });

    test('bad input gives the default', () {
      expect(DeviceAlbumSort.fromJson(null), DeviceAlbumSort.defaults);
      expect(DeviceAlbumSort.fromJson({'field': 'nope', 'ascending': true}), DeviceAlbumSort.defaults);
      expect(DeviceAlbumSort.fromJson({'field': 'name'}), DeviceAlbumSort.defaults);
    });
  });

  group('RecentsTimelineQuery.bucketsByLocalDay', () {
    test('counts contiguous days, newest first', () {
      final result = RecentsTimelineQuery.bucketsByLocalDay([
        DateTime(2026, 5, 2, 20),
        DateTime(2026, 5, 2, 8),
        DateTime(2026, 5, 1, 23),
        DateTime(2026, 4, 30, 1),
      ]);
      expect(result, [
        TimeBucket(date: DateTime(2026, 5, 2), assetCount: 2),
        TimeBucket(date: DateTime(2026, 5, 1), assetCount: 1),
        TimeBucket(date: DateTime(2026, 4, 30), assetCount: 1),
      ]);
    });

    test('empty gives no buckets', () {
      expect(RecentsTimelineQuery.bucketsByLocalDay(const []), isEmpty);
    });
  });
}
