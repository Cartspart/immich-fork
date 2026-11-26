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
        SortedTimelineSql.mainAssetKeys(users, sort, offset: 10, count: 20),
        SortedTimelineSql.albumBuckets('album', sort, ascending: true),
        SortedTimelineSql.albumAssetKeys('album', sort, ascending: false, offset: 0, count: 5),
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

  test('limit and offset are the last two variables of a page query', () {
    final statement = SortedTimelineSql.mainAssetKeys(users, TimelineSortField.added, offset: 40, count: 10);
    final values = statement.variables.map((v) => v.value).toList();
    expect(values.sublist(values.length - 2), [10, 40]);
    expect(statement.sql.trimRight(), endsWith('LIMIT ? OFFSET ?'));
  });

  test('bucket and asset queries group and order by the same day expression', () {
    for (final sort in sorts) {
      final buckets = SortedTimelineSql.mainBuckets(users, sort).sql;
      final assets = SortedTimelineSql.mainAssetKeys(users, sort, offset: 0, count: 1).sql;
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

  test('the default sort is not served by this class', () {
    expect(() => SortedTimelineSql.mainBuckets(users, TimelineSortField.taken), throwsArgumentError);
  });
}
