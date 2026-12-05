import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/backup_exclusions/logic/exclusion_logic.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';

ExclusionEntry e(String c, int day, [String album = '', String device = 'me']) =>
    ExclusionEntry(checksum: c, addedAt: DateTime.utc(2026, 1, day), album: album, device: device);

void main() {
  test('server description round trips and tolerates garbage', () {
    final entries = [e('a', 1, 'Camera'), e('b', 2)];
    final back = decodeServerDescription(encodeServerDescription(entries));
    expect(back.map((x) => x.checksum), ['a', 'b']);
    expect(back.first.album, 'Camera');
    expect(back.first.addedAt, entries.first.addedAt);
    expect(decodeServerDescription(null), isEmpty);
    expect(decodeServerDescription('no json here'), isEmpty);
    expect(decodeServerDescription('x {broken'), isEmpty);
  });

  test('merge keeps one entry per checksum, earliest date, non-empty album', () {
    final merged = mergeEntries([e('a', 5), e('b', 1, 'X')], [e('a', 2, 'Camera'), e('c', 3)]);
    expect(merged.map((x) => x.checksum).toSet(), {'a', 'b', 'c'});
    final a = merged.firstWhere((x) => x.checksum == 'a');
    expect(a.addedAt, DateTime.utc(2026, 1, 2));
    expect(a.album, 'Camera');
  });

  test('state round trip', () {
    final state = ExclusionState(initialized: true, dirty: true, albumId: 'x', entries: [e('a', 1, 'Cam')]);
    final back = ExclusionState.fromJson(state.toJson());
    expect(back.initialized, isTrue);
    expect(back.dirty, isTrue);
    expect(back.albumId, 'x');
    expect(back.checksums, {'a'});
    expect(ExclusionState.fromJson('nope').entries, isEmpty);
  });

  test('stale entries are only reported when the device data can be trusted', () {
    final entries = [e('a', 1), e('b', 2)];
    List<ExclusionEntry> stale({int unhashed = 0, int total = 10}) =>
        staleEntries(entries, deviceId: 'me', presentChecksums: {'a'}, unhashedCount: unhashed, localAssetCount: total);
    expect(stale().map((x) => x.checksum), ['b']);
    expect(stale(unhashed: 3), isEmpty);
    expect(stale(total: 0), isEmpty);
  });

  test('a new phone never clears entries made elsewhere (or before devices were recorded)', () {
    final entries = [e('a', 1, '', 'old phone'), e('b', 2, '', ''), e('c', 3)];
    final stale = staleEntries(
      entries,
      deviceId: 'me',
      presentChecksums: <String>{},
      unhashedCount: 0,
      localAssetCount: 10,
    );
    expect(stale.map((x) => x.checksum), ['c']);
    expect(
      staleEntries(entries, deviceId: null, presentChecksums: <String>{}, unhashedCount: 0, localAssetCount: 10),
      isEmpty,
    );
  });

  test('device survives JSON and merging', () {
    final back = decodeServerDescription(encodeServerDescription([e('a', 1, 'x', 'me')]));
    expect(back.single.device, 'me');
    expect(mergeEntries([e('a', 2, '', '')], back).single.device, 'me');
  });

  test('withoutChecksums removes matches', () {
    expect(withoutChecksums([e('a', 1), e('b', 2)], {'a'}).map((x) => x.checksum), ['b']);
  });
}
