import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

/// SHA-1 of a file as base64: the same format the server and the app's own hasher use for checksums.
Future<String> fileChecksum(File file) async => base64.encode((await sha1.bind(file.openRead()).first).bytes);

/// Remembers photos uploaded through the share sheet, so the device copy shows as backed up.
///
/// A shared file is a temporary copy: nothing says which device photo it came from. So the device photos with the
/// same file name and no checksum yet are hashed (a handful at most) and the one whose hash equals the uploaded file's
/// hash gets its checksum stored. Best effort: a renamed or re-encoded file simply matches nothing.
class ShareUploadMatcher {
  static final Logger _log = Logger('ShareUploadMatcher');

  /// Upper bound on same-named photos that get hashed per shared file.
  static const int maxCandidates = 20;

  final Drift _db;
  final NativeSyncApi _nativeSyncApi;

  ShareUploadMatcher(this._db, this._nativeSyncApi);

  Future<void> rememberSharedFile(File file) async {
    try {
      final candidates =
          await (_db.localAssetEntity.select()
                ..where((row) => row.name.equals(p.basename(file.path)) & row.checksum.isNull())
                ..limit(maxCandidates))
              .map((row) => row.id)
              .get();
      if (candidates.isEmpty) {
        return;
      }

      final uploaded = await fileChecksum(file);
      final results = await _nativeSyncApi.hashAssets(candidates, allowNetworkAccess: false);
      final matches = <String, String>{
        for (final result in results)
          if (result.hash == uploaded) result.assetId: uploaded,
      };
      await _db.localAssetRepository.updateHashes(matches);
      _log.info('Remembered ${matches.length} device photo(s) for a shared upload');
    } catch (error, stack) {
      _log.warning('Could not remember a shared upload', error, stack);
    }
  }
}
