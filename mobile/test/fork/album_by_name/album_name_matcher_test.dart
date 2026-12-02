import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/album_by_name/album_name_matcher.dart';

import '../../fixtures/asset.stub.dart';

void main() {
  final asset = LocalAssetStub.image1;
  late List<(String albumId, String remoteId)> linked;
  late List<String> looked;

  AlbumNameMatcher matcher({
    required List<String> deviceAlbums,
    required Map<String, String> serverAlbums,
    int Function(String albumId)? addResult,
    Set<String> throwingAlbums = const {},
  }) {
    linked = [];
    looked = [];
    return AlbumNameMatcher(
      localAlbumNames: (_) async => deviceAlbums,
      findOwnAlbumByName: (name) async {
        looked.add(name);
        return serverAlbums[name];
      },
      link: (albumId, remoteId, _) async {
        if (throwingAlbums.contains(albumId)) {
          throw Exception('server said no');
        }
        linked.add((albumId, remoteId));
        return addResult?.call(albumId) ?? 1;
      },
    );
  }

  test('adds the photo to the server album with the same name', () async {
    final sut = matcher(deviceAlbums: ['Cats'], serverAlbums: {'Cats': 'srv-cats'});
    expect(await sut.addToMatchingAlbums(asset, 'remote1'), 1);
    expect(linked, [('srv-cats', 'remote1')]);
  });

  test('does nothing when no server album has that name (never creates one)', () async {
    final sut = matcher(deviceAlbums: ['Screenshots'], serverAlbums: {'Cats': 'srv-cats'});
    expect(await sut.addToMatchingAlbums(asset, 'remote1'), 0);
    expect(linked, isEmpty);
  });

  test('a photo in several device albums goes into every matching server album', () async {
    final sut = matcher(
      deviceAlbums: ['Cats', 'Holiday', 'Cats', 'Other'],
      serverAlbums: {'Cats': 'srv-cats', 'Holiday': 'srv-holiday'},
    );
    expect(await sut.addToMatchingAlbums(asset, 'remote1'), 2);
    expect(linked.map((e) => e.$1), unorderedEquals(['srv-cats', 'srv-holiday']));
    expect(looked.where((n) => n == 'Cats'), hasLength(1), reason: 'a repeated name is only looked up once');
  });

  test('already being in the album is not counted as added', () async {
    final sut = matcher(deviceAlbums: ['Cats'], serverAlbums: {'Cats': 'srv-cats'}, addResult: (_) => 0);
    expect(await sut.addToMatchingAlbums(asset, 'remote1'), 0);
  });

  test('one failing album does not stop the others, and nothing is thrown', () async {
    final sut = matcher(
      deviceAlbums: ['Cats', 'Holiday'],
      serverAlbums: {'Cats': 'srv-cats', 'Holiday': 'srv-holiday'},
      throwingAlbums: {'srv-cats'},
    );
    expect(await sut.addToMatchingAlbums(asset, 'remote1'), 1);
    expect(linked, [('srv-holiday', 'remote1')]);
  });

  test('a failing device album lookup is swallowed', () async {
    final sut = AlbumNameMatcher(
      localAlbumNames: (_) async => throw Exception('db closed'),
      findOwnAlbumByName: (_) async => 'x',
      link: (_, _, _) async => 1,
    );
    expect(await sut.addToMatchingAlbums(asset, 'remote1'), 0);
  });
}
