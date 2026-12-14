import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/timeline_view/data/sorted_timeline_sql.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

void main() {
  test('filter round trips and tolerates garbage', () {
    const f = TimelineFilter(synced: false, trashed: true, deviceOnly: false);
    expect(TimelineFilter.fromJson(f.toJson()), f);
    expect(TimelineFilter.fromJson(null), TimelineFilter.defaults);
    expect(TimelineFilter.fromJson({'synced': 'yes'}), TimelineFilter.defaults);
  });

  test('prefs keep the filter', () {
    const prefs = TimelineViewPrefs(filter: TimelineFilter(trashed: true));
    expect(TimelineViewPrefs.fromJson(prefs.toJson()), prefs);
    expect(prefs == TimelineViewPrefs.defaults, isFalse);
  });

  group('SQL', () {
    String main(TimelineFilter f, [TimelineSortField sort = TimelineSortField.taken]) =>
        SortedTimelineSql.mainAssetOrder(['u'], sort, f).sql;

    test('default filter matches upstream: live only, no exclusion lookup', () {
      final sql = main(TimelineFilter.defaults);
      expect(sql, contains('rae.deleted_at IS NULL'));
      expect(sql, isNot(contains('IS NOT NULL)')));
      expect(sql, isNot(contains('fork.backup_exclusions')));
    });

    test('trashed adds trashed rows', () {
      expect(main(const TimelineFilter(trashed: true)), contains('rae.deleted_at IS NOT NULL'));
    });

    test('device only covers waiting and excluded alike: no exclusion lookup', () {
      expect(main(const TimelineFilter(deviceOnly: false)), contains('0\nAND NOT EXISTS'));
      expect(main(TimelineFilter.defaults), isNot(contains('fork.backup_exclusions')));
    });

    test('nothing selected shows nothing', () {
      final sql = main(const TimelineFilter(synced: false, serverOnly: false, deviceOnly: false));
      expect(sql, contains('0\nAND'));
    });

    test('date taken uses group_date', () {
      expect(main(const TimelineFilter(trashed: true)), contains('rae.group_date AS sort_day'));
    });

    test('device screens', () {
      final both = SortedTimelineSql.deviceAssetOrder('a', TimelineSortField.modified, TimelineFilter.defaults).sql;
      expect(both, contains('WHERE 1 ORDER BY'));
      expect(both, contains('lae.updated_at'));
      final synced = SortedTimelineSql.deviceBuckets(null, TimelineSortField.taken, const TimelineFilter(deviceOnly: false)).sql;
      expect(synced, contains('WHERE EXISTS'));
      final device = SortedTimelineSql.deviceBuckets(null, TimelineSortField.taken, const TimelineFilter(synced: false)).sql;
      expect(device, contains('WHERE NOT EXISTS'));
    });

    test('album trashed', () {
      final sql = SortedTimelineSql.albumAssetOrder('a', TimelineSortField.taken, ascending: false, filter: const TimelineFilter(trashed: true)).sql;
      expect(sql, contains('rae.deleted_at IS NOT NULL'));
    });
  });

  group('oldest / smallest first', () {
    test('sort direction helpers', () {
      expect(TimelineSortField.takenOldest.field, TimelineSortField.taken);
      expect(TimelineSortField.sizeSmallest.isSize, isTrue);
      expect(TimelineSortField.size.ascending, isFalse);
      expect(TimelineSortField.addedOldest.ascending, isTrue);
    });

    test('main SQL runs ascending, with unknown sizes still last', () {
      final oldest = SortedTimelineSql.mainAssetOrder(['u'], TimelineSortField.modifiedOldest).sql;
      expect(oldest, contains('ORDER BY sort_day ASC, sort_ts ASC, id ASC'));
      final smallest = SortedTimelineSql.mainAssetOrder(['u'], TimelineSortField.sizeSmallest).sql;
      expect(smallest, contains('9223372036854775807'));
      expect(smallest, contains('sort_ts ASC'));
      expect(SortedTimelineSql.mainBuckets(['u'], TimelineSortField.takenOldest).sql, contains('ORDER BY sort_day ASC'));
    });

    test('album: oldest first always ascends, size follows its own direction', () {
      final a = SortedTimelineSql.albumAssetOrder('a', TimelineSortField.addedOldest, ascending: false).sql;
      expect(a, contains(' ASC, '));
      final b = SortedTimelineSql.albumAssetOrder('a', TimelineSortField.size, ascending: true).sql;
      expect(b, contains('DESC'));
    });

    test('device SQL', () {
      final sql = SortedTimelineSql.deviceAssetOrder(null, TimelineSortField.modifiedOldest, TimelineFilter.defaults).sql;
      expect(sql, contains('lae.updated_at'));
      expect(sql, contains('ASC'));
    });

    test('allowed sorts', () {
      expect(TimelineViewSurface.main.allowedSorts.length, TimelineSortField.values.length);
      expect(TimelineViewSurface.favorite.allowedSorts, contains(TimelineSortField.addedOldest));
      expect(TimelineViewSurface.favorite.allowedSorts, isNot(contains(TimelineSortField.sizeSmallest)));
    });
  });

  test('locked folder: file size sorts, a videos-only filter, and the SQL only reads locked live assets', () {
    expect(TimelineViewSurface.lockedFolder.allowedSorts, containsAll([TimelineSortField.size, TimelineSortField.sizeSmallest]));
    expect(TimelineViewSurface.lockedFolder.hasFilter, isTrue);
    const f = TimelineFilter(videosOnly: true);
    expect(TimelineFilter.fromJson(f.toJson()), f);
    expect(f, isNot(TimelineFilter.defaults));
    final sql = SortedTimelineSql.lockedAssetOrder('user', TimelineSortField.sizeSmallest, f).sql;
    expect(sql, contains('rae.visibility = 3'));
    expect(sql, contains('rae.type = 2'));
    expect(sql, contains('ASC'));
    expect(SortedTimelineSql.lockedBuckets('user', TimelineSortField.size).sql, isNot(contains('rae.type = 2')));
  });
}
