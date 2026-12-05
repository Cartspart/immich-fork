import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/fork/timeline_view/data/in_memory_sorted_query.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

// Local noon so the calendar day is the same in every time zone.
DateTime noon(int y, int m, int d, [int minute = 0]) => DateTime(y, m, d, 12, minute);

RemoteAsset remote(
  String id, {
  required DateTime created,
  required DateTime updated,
  DateTime? uploaded,
  DateTime? deleted,
}) => RemoteAsset(
  id: id,
  name: id,
  checksum: id,
  type: AssetType.image,
  ownerId: 'owner',
  createdAt: created,
  updatedAt: updated,
  uploadedAt: uploaded,
  deletedAt: deleted,
  isFavorite: false,
  isEdited: false,
);

LocalAsset local(String id, {required DateTime created, required DateTime updated}) =>
    LocalAsset(
      id: id,
      name: id,
      type: AssetType.image,
      createdAt: created,
      updatedAt: updated,
      playbackStyle: AssetPlaybackStyle.image,
      isEdited: false,
    );

void main() {
  test('sorts newest first by the modified date and keeps ties in upstream order', () {
    final a = remote('a', created: noon(2020, 1, 1), updated: noon(2026, 3, 10));
    final b = remote('b', created: noon(2026, 1, 1), updated: noon(2025, 5, 5));
    final c = remote('c', created: noon(2024, 6, 1), updated: noon(2026, 3, 10));
    final sorted = InMemorySortedQuery.sortAssets([a, b, c], TimelineSortField.modified);
    expect(sorted.map((x) => x.name), ['a', 'c', 'b']);
  });

  test('added date uses the upload date, falling back to the created date (device-only assets too)', () {
    final uploaded = remote('uploaded', created: noon(2019, 1, 1), updated: noon(2019, 1, 1), uploaded: noon(2026, 2, 2));
    final noUpload = remote('noUpload', created: noon(2025, 9, 9), updated: noon(2019, 1, 1));
    final deviceOnly = local('deviceOnly', created: noon(2026, 5, 5), updated: noon(2019, 1, 1));
    final sorted = InMemorySortedQuery.sortAssets([uploaded, noUpload, deviceOnly], TimelineSortField.added);
    expect(sorted.map((x) => x.name), ['deviceOnly', 'uploaded', 'noUpload']);
  });

  test('trashed date sorts newest first and oldest first by deletedAt', () {
    final a = remote('a', created: noon(2026, 1, 1), updated: noon(2026, 1, 1), deleted: noon(2026, 3, 1));
    final b = remote('b', created: noon(2020, 1, 1), updated: noon(2020, 1, 1), deleted: noon(2026, 5, 1));
    final c = remote('c', created: noon(2024, 1, 1), updated: noon(2024, 1, 1), deleted: noon(2026, 4, 1));
    expect(InMemorySortedQuery.sortAssets([a, b, c], TimelineSortField.trashed).map((x) => x.name), ['b', 'c', 'a']);
    expect(InMemorySortedQuery.sortAssets([a, b, c], TimelineSortField.trashedOldest).map((x) => x.name), ['a', 'c', 'b']);
  });

  test('buckets are one per calendar day of the sort date and cover contiguous runs', () {
    final assets = InMemorySortedQuery.sortAssets([
      remote('a', created: noon(2020, 1, 1), updated: noon(2026, 3, 10)),
      remote('b', created: noon(2020, 1, 1), updated: noon(2026, 3, 10, 30)),
      remote('c', created: noon(2020, 1, 1), updated: noon(2025, 5, 5)),
    ], TimelineSortField.modified);
    final buckets = InMemorySortedQuery.bucketsFor(assets, TimelineSortField.modified).cast<TimeBucket>();
    expect(buckets.map((b) => (b.date, b.assetCount)), [(DateTime(2026, 3, 10), 2), (DateTime(2025, 5, 5), 1)]);
  });

  test('no assets means no buckets', () {
    expect(InMemorySortedQuery.bucketsFor(const [], TimelineSortField.added), isEmpty);
  });

  test('the query pages through the sorted list and re-sorts when upstream emits', () async {
    final assets = [
      remote('old', created: noon(2020, 1, 1), updated: noon(2021, 1, 1)),
      remote('new', created: noon(2020, 1, 1), updated: noon(2026, 1, 1)),
      remote('mid', created: noon(2020, 1, 1), updated: noon(2024, 1, 1)),
    ];
    final TimelineQuery base = (
      origin: TimelineOrigin.main,
      bucketSource: () => Stream.value([TimeBucket(date: DateTime(2020, 1, 1), assetCount: assets.length)]),
      assetSource: (offset, count) async => assets.skip(offset).take(count).toList(),
    );
    final query = InMemorySortedQuery(base, TimelineSortField.modified).query;

    final buckets = await query.bucketSource().first;
    expect(buckets.fold<int>(0, (sum, b) => sum + b.assetCount), 3);
    expect((await query.assetSource(0, 2)).map((a) => a.name), ['new', 'mid']);
    expect((await query.assetSource(2, 5)).map((a) => a.name), ['old']);
    expect(await query.assetSource(3, 5), isEmpty);
  });
}
