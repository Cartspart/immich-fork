import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/diagnostics/redact.dart';

void main() {
  test('removes urls, emails, ids, addresses, paths and tokens', () {
    final out = scrubMessage(
      'Failed https://photos.example.com/api/assets/123e4567-e89b-12d3-a456-426614174000 for bob@mail.com '
      'at 192.168.1.20 file /storage/emulated/0/DCIM/Camera/IMG_1.jpg token abcdefghijklmnopqrstuvwxyz0123456789',
    );
    for (final secret in ['example.com', 'bob', 'mail.com', '123e4567', '192.168', 'DCIM', 'IMG_1', 'abcdefghijklmnop']) {
      expect(out, isNot(contains(secret)), reason: secret);
    }
    expect(out, contains('Failed'));
  });

  test('keeps package locations and is one short line', () {
    final out = scrubMessage('Bad state in package:immich_mobile/fork/x.dart\nline two ${'x ' * 300}');
    expect(out, contains('package:immich_mobile/fork/x.dart'));
    expect(out, isNot(contains('\n')));
    expect(out.length, lessThanOrEqualTo(203));
  });

  test('stack traces keep code locations but lose file urls, ids and emails', () {
    final stack = StackTrace.fromString(
      '#0 foo (package:immich_mobile/fork/a.dart:10:5)\n#1 bar (file:///data/user/0/app/x.dart:1:1)\n#2 a@b.com 123e4567-e89b-12d3-a456-426614174000',
    );
    final out = scrubStack(stack);
    expect(out, contains('package:immich_mobile/fork/a.dart:10:5'));
    expect(out, isNot(contains('/data/user')));
    expect(out, isNot(contains('a@b.com')));
    expect(out, isNot(contains('123e4567')));
    expect(scrubStack(null), '');
  });
}
