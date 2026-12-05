import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';
import 'package:immich_mobile/fork/photo_state/logic/photo_state_logic.dart';
import 'package:immich_mobile/fork/photo_state/model/photo_state_models.dart';

WatchItem w(String c) => WatchItem(checksum: c, name: '$c.jpg', album: 'Camera', since: DateTime.utc(2026, 1, 1));
ExclusionEntry e(String c) => ExclusionEntry(checksum: c, addedAt: DateTime.utc(2026, 1, 1), device: 'me');

void main() {
  group('derivePhotoState', () {
    PhotoState s(bool phone, ServerPresence srv, {bool excluded = false, bool album = true}) =>
        derivePhotoState(onPhone: phone, server: srv, excluded: excluded, inBackedUpAlbum: album);

    test('covers the table', () {
      expect(s(true, ServerPresence.none), PhotoState.pendingUpload);
      expect(s(true, ServerPresence.none, excluded: true), PhotoState.notBackedUp);
      expect(s(true, ServerPresence.none, album: false), PhotoState.phoneOnly);
      expect(s(true, ServerPresence.live), PhotoState.synced);
      expect(s(true, ServerPresence.trashed), PhotoState.inServerTrash);
      expect(s(false, ServerPresence.live), PhotoState.serverOnly);
      expect(s(false, ServerPresence.trashed), PhotoState.inServerTrash);
      expect(s(false, ServerPresence.none), PhotoState.gone);
      expect(s(true, ServerPresence.live, excluded: true), PhotoState.invalid);
    });
  });

  group('planDelete', () {
    const sel = DeleteSelection(
      serverIds: ['s1'],
      deviceOnly: [(localId: 'l1', checksum: 'c1')],
      both: [(remoteId: 'r2', localId: 'l2', checksum: 'c2')],
    );

    test('both', () {
      final p = planDelete(sel, DualDeleteMode.both);
      expect(p.trashServerIds, ['s1', 'r2']);
      expect(p.deleteLocalIds, ['l1', 'l2']);
      expect(p.clearExclusionFor, {'c1', 'c2'});
    });

    test('server only never touches the exclusion list or the phone copy of synced photos', () {
      final p = planDelete(sel, DualDeleteMode.serverOnly);
      expect(p.trashServerIds, ['s1', 'r2']);
      expect(p.deleteLocalIds, ['l1']);
      expect(p.clearExclusionFor, {'c1'});
    });

    test('device only keeps the server copy', () {
      final p = planDelete(sel, DualDeleteMode.deviceOnly);
      expect(p.trashServerIds, ['s1']);
      expect(p.deleteLocalIds, ['l1', 'l2']);
    });
  });

  test('invalidExclusions: live on server, or gone from a trusted phone', () {
    final r = invalidExclusions(
      [e('a'), e('b'), e('c')],
      liveOnServer: {'a'},
      presentOnPhone: {'a', 'c'},
      deviceId: 'me',
      unhashedCount: 0,
      localAssetCount: 10,
    );
    expect(r, {'a', 'b'});
    expect(
      invalidExclusions([e('b')], liveOnServer: {}, presentOnPhone: {}, deviceId: 'me', unhashedCount: 3, localAssetCount: 10),
      isEmpty,
    );
  });

  group('updateWatch', () {
    WatchUpdate run({
      List<WatchItem> watch = const [],
      List<WatchItem> trashedNow = const [],
      Set<String> live = const {},
      Set<String> trashed = const {},
      Map<String, String> onPhone = const {},
      Set<String> excluded = const {},
      bool trusted = true,
    }) => updateWatch(
      watch: watch,
      trashedNow: trashedNow,
      liveOnServer: live,
      trashedOnServer: trashed,
      backedUpOnPhone: onPhone,
      excluded: excluded,
      serverDataTrusted: trusted,
    );

    test('starts watching trashed photos', () {
      final u = run(trashedNow: [w('a')], trashed: {'a'});
      expect(u.items.map((i) => i.checksum), ['a']);
      expect(u.promote, isEmpty);
    });

    test('keeps watching while in the trash', () {
      final u = run(watch: [w('a')], trashedNow: [w('a')], trashed: {'a'});
      expect(u.items.length, 1);
      expect(u.promote, isEmpty);
    });

    test('restored photo is dropped', () {
      final u = run(watch: [w('a')], live: {'a'}, onPhone: {'a': 'Camera'});
      expect(u.items, isEmpty);
      expect(u.promote, isEmpty);
    });

    test('vanished from the server but still on the phone is promoted', () {
      final u = run(watch: [w('a')], onPhone: {'a': 'Camera'});
      expect(u.promote.map((i) => i.checksum), ['a']);
      expect(u.items, isEmpty);
    });

    test('vanished and gone from the phone is just dropped', () {
      final u = run(watch: [w('a')]);
      expect(u.promote, isEmpty);
      expect(u.items, isEmpty);
    });

    test('already excluded is dropped, not promoted twice', () {
      final u = run(watch: [w('a')], onPhone: {'a': 'Camera'}, excluded: {'a'});
      expect(u.promote, isEmpty);
      expect(u.items, isEmpty);
    });

    test('untrusted server data changes nothing', () {
      final u = run(watch: [w('a')], onPhone: {'a': 'Camera'}, trusted: false);
      expect(u.promote, isEmpty);
      expect(u.items.length, 1);
    });
  });

  test('WatchState round trips', () {
    final s = WatchState(userId: 'u', items: [w('a')], pendingNotice: 2);
    final back = WatchState.fromJson(s.toJson());
    expect(back.userId, 'u');
    expect(back.pendingNotice, 2);
    expect(back.items.single.checksum, 'a');
  });
}
