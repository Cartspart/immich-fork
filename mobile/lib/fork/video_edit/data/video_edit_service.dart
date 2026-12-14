import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart' show PlatformException;
import 'package:http/http.dart' as http;
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_service.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';
import 'package:immich_mobile/fork/remember_uploads/share_upload_matcher.dart';
import 'package:immich_mobile/fork/video_edit/data/video_edit_channel.dart';
import 'package:immich_mobile/fork/video_edit/logic/video_edit_logic.dart';
import 'package:immich_mobile/fork/video_edit/model/video_edit_models.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/providers/infrastructure/album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/storage.provider.dart';
import 'package:immich_mobile/repositories/upload.repository.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/utils/option.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

/// Where the original video comes from, prepared for editing.
class EditSource {
  final File file;

  /// True when the file was downloaded to the cache for this edit (server-only video) and must be removed afterwards.
  final bool isTemporary;

  const EditSource(this.file, {required this.isTemporary});
}

/// What happened to the edited copy, for the summary the user sees.
/// A trim that cannot be done as a lossless copy for this file; re-encoding would lose some quality.
class NeedsReencode implements Exception {
  final String reason;
  const NeedsReencode(this.reason);
}

class ExportReport {
  final File file;
  final ExportOutcome outcome;
  final Duration took;

  const ExportReport(this.file, this.outcome, this.took);
}

class SaveOutcome {
  final bool savedToPhone;
  final bool uploaded;
  final bool excluded;
  final List<String> warnings;

  const SaveOutcome({this.savedToPhone = false, this.uploaded = false, this.excluded = false, this.warnings = const []});
}

/// Gets the file to edit, exports it, then saves the copy and gives it the original's data (see FORK_CHANGES.md).
class VideoEditService {
  static final Logger _log = Logger('VideoEditService');
  static const String cacheFolder = 'fork_video_edit';

  final Ref _ref;

  VideoEditService(this._ref);

  Future<Directory> _workDir() async {
    final dir = Directory(p.join((await getTemporaryDirectory()).path, cacheFolder));
    await dir.create(recursive: true);
    return dir;
  }

  /// How long a downloaded server video (and anything else in the work folder) is kept after the editor closes, so
  /// editing the same video again right away does not download it again.
  static const Duration keepFor = Duration(minutes: 5);

  Timer? _purgeTimer;
  int _inUse = 0;

  /// Deletes work-folder files that were last used more than [keepFor] ago ([all]: everything). Nothing is deleted
  /// while an editor is open.
  Future<void> purgeExpired({bool all = false}) async {
    if (_inUse > 0) return;
    try {
      final dir = Directory(p.join((await getTemporaryDirectory()).path, cacheFolder));
      if (!dir.existsSync()) return;
      final now = DateTime.now();
      for (final entity in dir.listSync()) {
        if (_inUse > 0) return;
        if (all || now.difference(entity.statSync().modified) > keepFor) {
          try {
            entity.deleteSync(recursive: true);
          } catch (_) {}
        }
      }
    } catch (e) {
      _log.warning('Cleaning the editor cache failed', e);
    }
  }

  /// Called when the editor closes: the cached download stays for [keepFor] more, then everything stale is removed.
  void release() {
    if (_inUse > 0) _inUse--;
    _purgeTimer?.cancel();
    _purgeTimer = Timer(keepFor + const Duration(seconds: 5), () => unawaited(purgeExpired()));
  }

  /// Removes an exported file as soon as it has been saved or uploaded (it is never reused).
  Future<void> deleteOutput(File file) async {
    try {
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }

  /// The phone's file when there is one, otherwise the server original: reused from the cache when it was downloaded
  /// in the last few minutes, else downloaded. Pair every call with [release].
  Future<EditSource> prepare(BaseAsset asset, {void Function(double)? onProgress}) async {
    _inUse++;
    _purgeTimer?.cancel();
    try {
      final localId = asset.localId;
      if (localId != null) {
        final file = await _ref.read(storageRepositoryProvider).getFileForAsset(localId);
        if (file != null) return EditSource(file, isTemporary: false);
      }
      final remoteId = asset.remoteId;
      if (remoteId == null) throw 'The video file could not be found';

      final dir = await _workDir();
      final safeId = remoteId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final cached = File(p.join(dir.path, 'src_$safeId.mp4'));
      if (cached.existsSync() && cached.lengthSync() > 0 && DateTime.now().difference(cached.statSync().modified) <= keepFor) {
        cached.setLastModifiedSync(DateTime.now());
        return EditSource(cached, isTemporary: true);
      }

      // Download to a .part file and rename when complete, so an interrupted download is never mistaken for the video.
      final part = File('${cached.path}.part');
      final request = http.Request('GET', Uri.parse(getOriginalUrlForRemoteId(remoteId, edited: asset.isEdited)))
        ..headers.addAll(ApiService.getRequestHeaders());
      final response = await NetworkRepository.client.send(request);
      if (response.statusCode != 200) throw 'The server answered ${response.statusCode}';
      final total = response.contentLength ?? 0;
      var received = 0;
      final sink = part.openWrite();
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress?.call(received / total);
        }
      } catch (_) {
        await sink.close();
        await deleteOutput(part);
        rethrow;
      }
      await sink.close();
      if (total > 0 && received != total) {
        await deleteOutput(part);
        throw 'The download was interrupted';
      }
      await part.rename(cached.path);
      return EditSource(cached, isTemporary: true);
    } catch (_) {
      release();
      rethrow;
    }
  }

  /// Exports the plan. A crop is checked against its size budget and retried at a lower bitrate; a result bigger than
  /// the original is never returned.
  Future<ExportReport> export(
    EditSource source,
    EditVideoInfo info,
    EditPlan plan, {
    void Function(double)? onProgress,
    void Function(String)? onStage,
    bool allowReencode = false,
  }) async {
    final dir = await _workDir();
    final out = File(p.join(dir.path, 'edit_${DateTime.now().microsecondsSinceEpoch}.mp4'));
    final end = plan.range.endMs >= info.durationMs ? -1 : plan.range.endMs;
    var bitrate = VideoEditLogic.targetBitrate(plan, info);
    final budget = VideoEditLogic.budgetBytes(plan, info);
    final started = DateTime.now();

    // Trim only: copy the data as it is. No re-encode, so no quality loss; the start snaps back to a keyframe.
    if (plan.isTrimOnly() && !allowReencode) {
      onStage?.call('Trimming');
      try {
        final result = await VideoEditChannel.trimCopy(
          input: source.file.path,
          output: out.path,
          startMs: plan.range.startMs,
          endMs: end,
          onProgress: onProgress,
        );
        return ExportReport(out, result, DateTime.now().difference(started));
      } on PlatformException catch (e) {
        _log.info('Lossless trim not possible: ${e.message}');
        throw NeedsReencode(e.message ?? 'unsupported file');
      }
    }

    for (var attempt = 0;; attempt++) {
      onStage?.call(attempt == 0 ? 'Re-encoding' : 'Re-encoding again to fit the size (${attempt + 1})');
      final result = await VideoEditChannel.export(
        input: source.file.path,
        output: out.path,
        startMs: plan.range.startMs,
        endMs: end,
        crop: plan.crop,
        bitrate: bitrate,
        hevc: plan.toHevc,
        expectedBytes: VideoEditLogic.estimateBytes(plan, info),
        onProgress: onProgress,
      );
      if (plan.toHevc && result.mime != null && result.mime != 'video/hevc') {
        await out.delete();
        throw 'This phone cannot encode HEVC';
      }
      final tooBig = result.sizeBytes > budget;
      final tookRetry = attempt < VideoEditLogic.maxRetries;

      // A trim that could not be done as a plain copy (the file was re-encoded with default settings) can come out
      // bigger than the original. Redo it as a re-encode at the source's own bitrate, which cannot be bigger.
      if (bitrate == null && tookRetry && info.bitrate > 0 && (tooBig || result.videoProcess == 1)) {
        bitrate = math.max(VideoEditLogic.minBitrate, (info.bitrate * VideoEditLogic.headroom * (plan.toHevc ? VideoEditLogic.hevcFactor : 1)).round());
        _log.info('Trim was not a plain copy and came out too big, redoing it at the source bitrate');
        continue;
      }
      if (!tooBig || bitrate == null) {
        if (result.sizeBytes > info.sizeBytes) {
          await out.delete();
          throw _tooBigMessage(result, info);
        }
        return ExportReport(out, result, DateTime.now().difference(started));
      }
      if (!tookRetry) {
        if (result.sizeBytes <= info.sizeBytes) return ExportReport(out, result, DateTime.now().difference(started));
        await out.delete();
        throw _tooBigMessage(result, info);
      }
      bitrate = VideoEditLogic.retryBitrate(usedBitrate: bitrate, actualBytes: result.sizeBytes, budget: budget);
      _log.info('Export was over budget, retrying at a lower bitrate');
    }
  }

  String _tooBigMessage(ExportOutcome result, EditVideoInfo info) =>
      'The edited video (${VideoEditLogic.formatBytes(result.sizeBytes)}, ${result.processLabel}) would be bigger than the '
      'original (${VideoEditLogic.formatBytes(info.sizeBytes)}), so it was not saved';

  /// Saves the edited [file] and gives it the original's data. Never throws for the optional steps: each failure is
  /// reported in [SaveOutcome.warnings].
  Future<SaveOutcome> save(BaseAsset original, File file, EditSource source, {required int keptMs, void Function(double)? onUploadProgress}) async {
    final warnings = <String>[];
    var savedToPhone = false;
    var uploaded = false;
    var excluded = false;

    final exclusions = await _ref.read(backupExclusionServiceProvider).load();
    final originalExcluded = original.checksum != null && exclusions.checksums.contains(original.checksum);
    final hasRemote = original.remoteId != null;
    final hasLocal = original.localId != null && !source.isTemporary;
    final name = VideoEditLogic.editedName(original.name);

    if (hasLocal) {
      try {
        final entity = await AssetEntity.fromId(original.localId!);
        await VideoEditChannel.saveToGallery(
          path: file.path,
          displayName: name,
          relativePath: entity?.relativePath,
          dateTaken: original.createdAt,
          favorite: original.isFavorite,
        );
        savedToPhone = true;
      } catch (e) {
        _log.warning('Saving to the gallery failed', e);
        warnings.add('Could not save the copy to the phone gallery');
      }
    }

    if (originalExcluded) {
      try {
        final checksum = await fileChecksum(file);
        await _ref.read(backupExclusionServiceProvider).add([ExclusionEntry(checksum: checksum, addedAt: DateTime.now())]);
        excluded = true;
      } catch (e) {
        _log.warning('Excluding the copy failed', e);
        warnings.add('Could not exclude the copy from backup; it may be uploaded');
      }
    } else if (hasRemote) {
      try {
        warnings.addAll(await _uploadAndInherit(original, file, name, keptMs, onUploadProgress));
        uploaded = true;
      } catch (e) {
        _log.warning('Upload of the edited copy failed', e);
        warnings.add('Could not upload the copy to the server');
      }
    }

    return SaveOutcome(savedToPhone: savedToPhone, uploaded: uploaded, excluded: excluded, warnings: warnings);
  }

  Future<List<String>> _uploadAndInherit(BaseAsset original, File file, String name, int keptMs, void Function(double)? onProgress) async {
    final result = await _ref
        .read(uploadRepositoryProvider)
        .uploadFile(
          file: file,
          originalFileName: name,
          fields: {
            'deviceAssetId': 'fork-edit-${DateTime.now().microsecondsSinceEpoch}',
            'deviceId': Store.get(StoreKey.deviceId),
            'fileCreatedAt': original.createdAt.toUtc().toIso8601String(),
            'fileModifiedAt': DateTime.now().toUtc().toIso8601String(),
            'isFavorite': original.isFavorite.toString(),
            'duration': keptMs.toString(),
          },
          cancelToken: null,
          onProgress: (sent, total) {
            if (total > 0) onProgress?.call(sent / total);
          },
          logContext: 'video edit',
        );
    final newId = result.remoteAssetId;
    if (!result.isSuccess || newId == null) throw result.errorMessage ?? 'upload failed';

    final warnings = <String>[];
    final assets = _ref.read(assetServiceProvider);
    final albums = _ref.read(remoteAlbumServiceProvider);
    final oldId = original.remoteId!;

    try {
      for (final album in await albums.getAlbumsContainingAsset(oldId)) {
        await albums.addAssets(albumId: album.id, assetIds: [newId]);
      }
    } catch (e) {
      _log.warning('Adding the copy to albums failed', e);
      warnings.add('Could not add the copy to the original\'s albums');
    }
    if (original is RemoteAsset) {
      // A copy of a private (or archived) video stays private (or archived).
      if (original.visibility != AssetVisibility.timeline) {
        try {
          await assets.update([newId], visibility: Option.some(original.visibility));
        } catch (e) {
          _log.warning('Copying the visibility failed', e);
          warnings.add(original.visibility == AssetVisibility.locked
              ? 'The copy could NOT be moved to the Locked folder: it is in your main timeline, please move it'
              : 'Could not copy the archived state to the copy');
        }
      }
      if (original.isTrashed) await assets.trash([newId]);
    }
    return warnings;
  }

  /// Moves the original to the trash: the phone copy to the phone's trash and the server copy to the server's.
  Future<void> trashOriginal(BaseAsset original) async {
    final assets = _ref.read(assetServiceProvider);
    final remoteId = original.remoteId;
    final localId = original.localId;
    if (remoteId != null) await assets.trash([remoteId]);
    if (localId != null) await assets.deleteLocal([localId], trash: true);
  }
}

final videoEditServiceProvider = Provider((ref) => VideoEditService(ref));
