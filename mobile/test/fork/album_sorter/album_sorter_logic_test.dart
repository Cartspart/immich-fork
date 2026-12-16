import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/album_sorter/data/album_sorter_sql.dart';
import 'package:immich_mobile/fork/album_sorter/logic/album_sorter_logic.dart';
import 'package:immich_mobile/fork/album_sorter/model/album_sorter_models.dart';

String same(String id) => id;

void main() {
  group('orderAlbums', () {
    test('new albums come first, then the saved arrangement', () {
      expect(orderAlbums(['a', 'b', 'c', 'new'], ['c', 'a', 'b'], same), ['new', 'c', 'a', 'b']);
    });

    test('drops albums that no longer exist and ignores duplicates in the saved order', () {
      expect(orderAlbums(['a', 'b'], ['gone', 'b', 'b', 'a'], same), ['b', 'a']);
    });

    test('with nothing saved keeps the given order', () {
      expect(orderAlbums(['x', 'y', 'z'], const [], same), ['x', 'y', 'z']);
    });
  });

  group('moveItem', () {
    test('moves forward and backward', () {
      expect(moveItem([1, 2, 3, 4], 0, 2), [2, 3, 1, 4]);
      expect(moveItem([1, 2, 3, 4], 3, 0), [4, 1, 2, 3]);
    });

    test('out of range or same index changes nothing and never mutates the input', () {
      final input = [1, 2, 3];
      expect(moveItem(input, 1, 1), [1, 2, 3]);
      expect(moveItem(input, -1, 2), [1, 2, 3]);
      expect(moveItem(input, 0, 9), [1, 2, 3]);
      moveItem(input, 0, 2);
      expect(input, [1, 2, 3]);
    });
  });

  group('AlbumSorterPrefs', () {
    test('resume points and grid columns survive a round trip, bad values are ignored', () {
      const prefs = AlbumSorterPrefs(gridColumns: 5, resume: {'taken': 1700000000000});
      final back = AlbumSorterPrefs.fromJson(prefs.toJson());
      expect(back.gridColumns, 5);
      expect(back.resume, {'taken': 1700000000000});
      final bad = AlbumSorterPrefs.fromJson({'gridColumns': 99, 'resume': {'taken': 'x', 'added': 5}});
      expect(bad.gridColumns, 5);
      expect(bad.resume, {'added': 5});
    });

    test('resume points are kept per album and order', () {
      final prefs = AlbumSorterPrefs(
        resume: {
          AlbumSorterPrefs.resumeKey('a1', SorterOrderField.taken): 100,
          AlbumSorterPrefs.resumeKey(null, SorterOrderField.taken): 200,
          'added': 300, // saved by an older version: counts for all photos only
        },
      );
      expect(prefs.resumeFor('a1', SorterOrderField.taken), 100);
      expect(prefs.resumeFor('a2', SorterOrderField.taken), isNull);
      expect(prefs.resumeFor(null, SorterOrderField.taken), 200);
      expect(prefs.resumeFor(null, SorterOrderField.added), 300);
      expect(prefs.resumeFor('a1', SorterOrderField.added), isNull);
    });

    test('round trips', () {
      const prefs = AlbumSorterPrefs(field: SorterOrderField.added, ascending: true, albumOrder: ['a', 'b']);
      final back = AlbumSorterPrefs.fromJson(prefs.toJson());
      expect(back.field, SorterOrderField.added);
      expect(back.ascending, isTrue);
      expect(back.albumOrder, ['a', 'b']);
    });

    test('bad input gives defaults', () {
      final back = AlbumSorterPrefs.fromJson({'field': 'nope', 'albumOrder': 5});
      expect(back.field, SorterOrderField.taken);
      expect(back.ascending, isFalse);
      expect(back.albumOrder, isEmpty);
      expect(AlbumSorterPrefs.fromJson(null).field, SorterOrderField.taken);
    });
  });

  group('AlbumSorterSql', () {
    int placeholders(String sql) => '?'.allMatches(sql).length;

    test('binds album id first, then owners, and the counts match', () {
      final statement = AlbumSorterSql.orderedIds(userIds: ['u1', 'u2'], field: SorterOrderField.modified, ascending: true, albumId: 'alb');
      expect(statement.variables, hasLength(3));
      expect(placeholders(statement.sql), 3);
      expect(statement.sql, contains('raa.album_id = ?'));
      expect(statement.sql, contains('rae.updated_at'));
      expect(statement.sql, contains('ASC'));
    });

    test('all photos has no album join; each field uses its own date', () {
      for (final field in SorterOrderField.values) {
        final statement = AlbumSorterSql.orderedIds(userIds: ['u'], field: field, ascending: false);
        expect(statement.sql, isNot(contains('remote_album_asset_entity')));
        expect(placeholders(statement.sql), statement.variables.length);
        expect(statement.sql, contains('DESC'));
      }
      expect(AlbumSorterSql.orderedIds(userIds: ['u'], field: SorterOrderField.added, ascending: false).sql, contains('uploaded_at'));
    });

    test('only unsorted: no album at all, or no other album than the chosen one', () {
      final all = AlbumSorterSql.orderedIds(userIds: ['u'], field: SorterOrderField.taken, ascending: false, onlyUnsorted: true, afterMs: 5);
      expect(all.sql, contains('NOT EXISTS'));
      expect(all.sql, isNot(contains('album_id <> ?')));
      expect(placeholders(all.sql), all.variables.length);

      final one = AlbumSorterSql.orderedIds(
        userIds: ['u1', 'u2'],
        field: SorterOrderField.taken,
        ascending: false,
        albumId: 'alb',
        onlyUnsorted: true,
        afterMs: 5,
      );
      expect(one.sql, contains('o.album_id <> ?'));
      expect(placeholders(one.sql), one.variables.length);
      // join album, owners, other-album check, then the resume point
      expect(one.variables.map((v) => v.value), ['alb', 'u1', 'u2', 'alb', 5]);
    });

    test('membership binds one variable per photo', () {
      final statement = AlbumSorterSql.membership(['a', 'b', 'c']);
      expect(statement.variables, hasLength(3));
      expect(placeholders(statement.sql), 3);
    });
  });
}
