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
}
