import 'dart:io';

import 'package:flutter/services.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/storage.repository.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Puts a single image on the system clipboard (Android).
///
/// Flutter's `Clipboard` only handles text, so the actual clipboard write is done by a tiny native channel
/// (`android/.../fork/CopyImageChannel.kt`) that wraps the file in a `content://` URI. This class only prepares a file.
///
/// Which file is copied, in order of preference:
///  1. the on-device original, when it is in a format other apps can paste (JPEG/PNG/WebP/GIF) and not edited on the
///     server;
///  2. the server's "preview" rendition (a JPEG/WebP of the photo), which also covers HEIC and edited photos;
///  3. whatever on-device file exists, as a last resort.
class CopyImageService {
  static const MethodChannel _channel = MethodChannel('fork.copy_image/clipboard');
  static final Logger _log = Logger('CopyImageService');

  /// Subfolder of the app cache directory. It must match `res/xml/fork_copy_image_paths.xml`.
  static const String cacheFolder = 'fork_copy_image';

  static const Set<String> _pasteableExtensions = {'.jpg', '.jpeg', '.png', '.webp', '.gif'};

  final StorageRepository _storage;

  CopyImageService(this._storage);

  /// Whether the on-device file can be pasted into other apps as it is.
  static bool isPasteableExtension(String path) => _pasteableExtensions.contains(p.extension(path).toLowerCase());

  /// File extension for a downloaded image, from its HTTP content type (defaults to `.jpg`).
  static String extensionForContentType(String? contentType) {
    final type = contentType?.split(';').first.trim().toLowerCase();
    return switch (type) {
      'image/png' => '.png',
      'image/webp' => '.webp',
      'image/gif' => '.gif',
      _ => '.jpg',
    };
  }

  /// Puts the image on the clipboard. Returns `null` on success, otherwise a short human-readable reason.
  Future<String?> copy(BaseAsset asset) async {
    try {
      final file = await _prepareFile(asset);
      if (file == null) {
        return 'no image file available';
      }
      final copied = await _channel.invokeMethod<bool>('copyImage', {'path': file.path}) ?? false;
      return copied ? null : 'the system rejected it';
    } on _CopyFailure catch (failure) {
      return failure.reason;
    } on PlatformException catch (error, stack) {
      _log.warning('Clipboard channel failed', error, stack);
      return 'clipboard error (${error.code}: ${error.message})';
    } catch (error, stack) {
      _log.warning('Failed to copy image to clipboard', error, stack);
      return error.toString();
    }
  }

  Future<File?> _prepareFile(BaseAsset asset) async {
    final localId = asset.localId;
    File? local;
    if (localId != null && !asset.isEdited) {
      local = await _storage.getFileForAsset(localId);
      if (local != null && isPasteableExtension(local.path)) {
        return _copyIntoCache(local);
      }
    }

    final remoteId = asset.remoteId;
    if (remoteId != null) {
      final preview = await _downloadPreview(asset, remoteId);
      if (preview != null) {
        return preview;
      }
    }

    return local == null ? null : _copyIntoCache(local);
  }

  Future<Directory> _freshCacheDir() async {
    final dir = Directory(p.join((await getTemporaryDirectory()).path, cacheFolder));
    // Only the latest copied image is kept; older ones are no longer needed once the clipboard changed.
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);
    return dir;
  }

  Future<File> _copyIntoCache(File source) async {
    final dir = await _freshCacheDir();
    return source.copy(p.join(dir.path, 'image${p.extension(source.path).toLowerCase()}'));
  }

  Future<File?> _downloadPreview(BaseAsset asset, String remoteId) async {
    final url = getThumbnailUrlForRemoteId(remoteId, type: AssetMediaSize.preview, edited: asset.isEdited);
    // The app's own HTTP client: it carries the login session, custom headers and certificate settings. A plain
    // dart:io request would be rejected as unauthenticated.
    final response = await NetworkRepository.client.get(Uri.parse(url));
    if (response.statusCode != 200) {
      _log.warning('Preview download failed with status ${response.statusCode}');
      throw _CopyFailure('server answered ${response.statusCode}');
    }

    final dir = await _freshCacheDir();
    final extension = extensionForContentType(response.headers['content-type']);
    final file = File(p.join(dir.path, 'image$extension'));
    await file.writeAsBytes(response.bodyBytes, flush: true);
    return file;
  }
}

/// A failure with a reason that is safe to show to the user.
class _CopyFailure implements Exception {
  final String reason;

  const _CopyFailure(this.reason);
}
