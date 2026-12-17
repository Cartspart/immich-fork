import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/duplicates/logic/duplicate_logic.dart';
import 'package:immich_mobile/fork/duplicates/model/duplicate_models.dart';

void main() {
  Map<String, Object?> asset(String id, {int? size}) => {
    'id': id,
    'originalFileName': '$id.jpg',
    'type': 'IMAGE',
    'exifInfo': {'fileSizeInByte': size, 'make': 'Cam', 'model': 'X'},
  };

  test('parses groups and drops single-photo groups', () {
    final groups = parseDuplicateGroups([
      {'duplicateId': 'g1', 'assets': [asset('a', size: 10), asset('b')], 'suggestedKeepAssetIds': ['a']},
      {'duplicateId': 'g2', 'assets': [asset('c')], 'suggestedKeepAssetIds': []},
    ]);
    expect(groups.length, 1);
    expect(groups.first.assets.first.camera, 'Cam X');
    expect(groups.first.suggestedKeep, {'a'});
  });

  test('initial choices never delete everything', () {
    final g = parseDuplicateGroups([
      {'duplicateId': 'g', 'assets': [asset('a'), asset('b')], 'suggestedKeepAssetIds': []},
    ]).first;
    final c = initialChoices(g);
    expect(c['a'], DupChoice.keep);
    expect(c['b'], DupChoice.delete);
  });

  test('labels and sizes', () {
    expect(applyLabel({'a': DupChoice.keep, 'b': DupChoice.keep}), 'Keep all 2');
    expect(applyLabel({'a': DupChoice.delete, 'b': DupChoice.delete}), 'Delete all 2');
    expect(applyLabel({'a': DupChoice.keep, 'b': DupChoice.delete}), 'Delete 1, keep 1');
    expect(sizeText(1536), '1.5 KB');
    expect(sizeText(null), '?');
  });

  test('hint names follow the layout, badges need a single winner', () {
    const a = DupAsset(id: 'a', name: 'a', fileSize: 200, width: 10, height: 10);
    const b = DupAsset(id: 'b', name: 'b', fileSize: 100, width: 20, height: 20);
    expect(compareHint(a, b), 'Left is larger · Right has more pixels');
    expect(compareHint(a, b, first: 'Top', second: 'Bottom'), 'Top is larger · Bottom has more pixels');
    expect(largestFileId([a, b]), 'a');
    expect(mostPixelsId([a, b]), 'b');
    const c = DupAsset(id: 'c', name: 'c', fileSize: 200, width: 20, height: 20);
    expect(largestFileId([a, c]), isNull);
    expect(mostPixelsId([b, c]), isNull);
    expect(largestFileId([a]), isNull);
  });

  test('favourites are kept by default, then the oldest of identical photos', () {
    DupAsset mk(String id, {bool fav = false, int day = 1}) =>
        DupAsset(id: id, name: id, fileSize: 100, width: 10, height: 10, isFavorite: fav, date: DateTime(2020, 1, day));
    DupGroup grp(List<DupAsset> a) => DupGroup(duplicateId: 'g', assets: a, suggestedKeep: {a.last.id});
    var c = initialChoices(grp([mk('a', day: 2), mk('b', fav: true, day: 3), mk('c', day: 1)]));
    expect(c['b'], DupChoice.keep);
    expect(c['a'], DupChoice.delete);
    expect(c['c'], DupChoice.delete);
    c = initialChoices(grp([mk('a', day: 2), mk('b', day: 3), mk('c', day: 1)]));
    expect(c['c'], DupChoice.keep);
    expect(c['a'], DupChoice.delete);
    expect(oldestId([mk('a', day: 2), mk('c', day: 1)]), 'c');
    expect(oldestId([mk('a'), mk('b')]), isNull);
  });
}
