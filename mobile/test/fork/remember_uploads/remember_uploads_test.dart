import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/remember_uploads/remember_uploads.dart';

LocalAsset asset(String id, {String? checksum}) => LocalAsset(
  id: id,
  name: id,
  checksum: checksum,
  type: AssetType.image,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  playbackStyle: AssetPlaybackStyle.image,
  isEdited: false,
);

void main() {
  test('only uploaded assets without a checksum are hashed', () {
    final assets = [asset('a'), asset('b', checksum: 'x'), asset('c'), asset('d')];
    expect(uploadedIdsNeedingHash(assets, {'a', 'b', 'c'}), ['a', 'c']);
  });

  test('nothing uploaded means nothing to hash', () {
    expect(uploadedIdsNeedingHash([asset('a')], {}), isEmpty);
  });
}
