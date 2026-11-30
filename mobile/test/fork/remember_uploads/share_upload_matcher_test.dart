import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/remember_uploads/share_upload_matcher.dart';

void main() {
  test('fileChecksum is the base64 SHA-1 of the file, the format used for checksums everywhere', () async {
    final dir = await Directory.systemTemp.createTemp('fork_checksum');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/hello.txt')..writeAsStringSync('hello');

    // sha1("hello") = aaf4c61ddcc5e8a2dabede0f3b482cd9aea9434d
    expect(await fileChecksum(file), 'qvTGHdzF6KLavt4PO0gs2a6pQ00=');
  });
}
