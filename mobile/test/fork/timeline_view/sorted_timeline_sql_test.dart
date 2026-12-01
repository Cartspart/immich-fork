import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/timeline_view/data/sorted_timeline_sql.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

int placeholders(String sql) => '?'.allMatches(sql).length;

void main() {
  const users = ['u1', 'u2'];
  const sorts = [TimelineSortField.modified, TimelineSortField.added];

  test('every statement binds exactly as many variables as it has placeholders', () {
    for (final sort in sorts) {
      final statements = [
        SortedTimelineSql.mainBuckets(users, sort),
        SortedTimelineSql.mainAssetOrder(users, sort),
        SortedTimelineSql.albumBuckets('album', sort, ascending: true),
        SortedTimelineSql.albumAssetOrder('album', sort, ascending: false),
      ];
      for (final statement in statements) {
        expect(statement.variables, hasLength(placeholders(statement.sql)), reason: '$sort\n${statement.sql}');
      }
    }
  });

  test('the user list is bound twice for the main timeline (remote filter and device-asset filter)', () {
    final statement = SortedTimelineSql.mainBuckets(users, TimelineSortField.modified);
    expect(statement.variables, hasLength(users.length * 2));
  });

  test('the asset order is returned whole (paging happens in memory on the cached key list)', () {
    final sql = SortedTimelineSql.mainAssetOrder(users, TimelineSortField.added).sql;
    expect(sql, isNot(contains('LIMIT')));
    expect(sql, isNot(contains('OFFSET')));
    // Only ids are selected: no per-row correlated lookups for assets that are never shown.
    expect(sql, isNot(contains('local_id')));
  });

  test('bucket and asset queries group and order by the same day expression', () {
    for (final sort in sorts) {
      final buckets = SortedTimelineSql.mainBuckets(users, sort).sql;
      final assets = SortedTimelineSql.mainAssetOrder(users, sort).sql;
      // The first day expression in each statement is the remote-asset one; lazy match copes with nested parentheses.
      final dayExpression = RegExp(r"COALESCE\(date\(.*?, 'localtime'\), '1970-01-01'\)");
      expect(dayExpression.stringMatch(buckets), isNotNull);
      expect(dayExpression.stringMatch(buckets), dayExpression.stringMatch(assets));
    }
  });

  test('album queries follow the requested direction', () {
    final asc = SortedTimelineSql.albumBuckets('a', TimelineSortField.modified, ascending: true).sql;
    final desc = SortedTimelineSql.albumBuckets('a', TimelineSortField.modified, ascending: false).sql;
    expect(asc, contains('ORDER BY bucket_date ASC'));
    expect(desc, contains('ORDER BY bucket_date DESC'));
  });

  test('date added falls back to the created date for assets without an upload date', () {
    final sql = SortedTimelineSql.mainBuckets(users, TimelineSortField.added).sql;
    expect(sql, contains('COALESCE(rae.uploaded_at, rae.created_at)'));
  });

  group('file size sort', () {
    const size = TimelineSortField.size;

    test('binds the right number of variables and joins exif only for the asset order', () {
      for (final statement in [
        SortedTimelineSql.mainBuckets(users, size),
        SortedTimelineSql.mainAssetOrder(users, size),
        SortedTimelineSql.albumBuckets('a', size, ascending: true),
        SortedTimelineSql.albumAssetOrder('a', size, ascending: true),
      ]) {
        expect(statement.variables, hasLength(placeholders(statement.sql)), reason: statement.sql);
      }
      expect(SortedTimelineSql.mainAssetOrder(users, size).sql, contains('remote_exif_entity'));
      expect(SortedTimelineSql.mainBuckets(users, size).sql, isNot(contains('remote_exif_entity')));
    });

    test('is a single bucket and orders by size, largest first, even for an ascending album', () {
      expect(SortedTimelineSql.mainBuckets(users, size).sql, contains("'1970-01-01' AS sort_day"));
      final albumOrder = SortedTimelineSql.albumAssetOrder('a', size, ascending: true).sql;
      expect(albumOrder, contains('COALESCE(ex.file_size, -1) DESC'));
      expect(albumOrder, isNot(contains(' ASC')));
    });
  });

  test('the default sort is not served by this class', () {
    expect(() => SortedTimelineSql.mainBuckets(users, TimelineSortField.taken), throwsArgumentError);
  });
}
