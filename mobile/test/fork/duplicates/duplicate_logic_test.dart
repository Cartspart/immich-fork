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
}
