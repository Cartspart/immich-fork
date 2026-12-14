import 'dart:async';

import 'package:flutter/services.dart';
import 'package:immich_mobile/fork/video_edit/model/video_edit_models.dart';

class ExportOutcome {
  final int sizeBytes;
  final String? mime;

  /// Media3's ExportResult.videoConversionProcess: 1 re-encoded, 2 copied, 3 copied with only the start re-encoded.
  final int videoProcess;

  /// Where a lossless trim really starts (it snaps back to a keyframe), or null.
  final int? startMs;
  const ExportOutcome(this.sizeBytes, this.mime, {this.videoProcess = 0, this.startMs});

  /// What was done to the video, in words.
  String get processLabel => switch (videoProcess) {
    2 => 'copied without re-encoding',
    3 => 'copied, only the first moments re-encoded',
    1 => 're-encoded',
    _ => 'processed',
  };
}

/// The Dart end of the native channel (Kotlin: VideoEditChannel). Method names must match.
class VideoEditChannel {
  static const MethodChannel _channel = MethodChannel('fork.video_edit/control');
  static void Function(double progress)? _onProgress;
  static bool _wired = false;

  static void _wire() {
    if (_wired) return;
    _wired = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'progress') {
        _onProgress?.call(((call.arguments as num?)?.toDouble() ?? 0) / 100);
      }
    });
  }

  static Future<EditVideoInfo> probe(String path) async {
    final m = await _channel.invokeMapMethod<Object?, Object?>('probe', {'path': path});
    return EditVideoInfo.fromMap(m ?? const {});
  }

  /// Trims and/or crops [input] into [output]. [bitrate] applies to the re-encoded video only.
  static Future<ExportOutcome> export({
    required String input,
    required String output,
    required int startMs,
    required int endMs,
    CropRect? crop,
    int? bitrate,
    bool hevc = false,
    int? expectedBytes,
    void Function(double progress)? onProgress,
  }) async {
    _wire();
    _onProgress = onProgress;
    try {
      final m = await _channel.invokeMapMethod<Object?, Object?>('export', {
        'input': input,
        'output': output,
        'startMs': startMs,
        'endMs': endMs,
        'crop': crop == null || crop.isFull ? null : crop.toList(),
        'bitrate': bitrate,
        'hevc': hevc,
        'expectedBytes': expectedBytes,
      });
      return ExportOutcome((m?['sizeBytes'] as num?)?.toInt() ?? 0, m?['mime'] as String?, videoProcess: (m?['videoProcess'] as num?)?.toInt() ?? 0);
    } finally {
      _onProgress = null;
    }
  }

  /// The exact frame at [ms] as JPEG bytes (not the nearest keyframe), for the trim preview.
  static Future<Uint8List?> frameAt(String path, int ms, {int maxSide = 960}) =>
      _channel.invokeMethod<Uint8List>('frameAt', {'path': path, 'ms': ms, 'maxSide': maxSide});

  /// Lossless trim: copies the compressed data, never re-encodes. Throws [PlatformException] when the file can't be
  /// copied this way (the caller then offers a re-encode).
  static Future<ExportOutcome> trimCopy({
    required String input,
    required String output,
    required int startMs,
    required int endMs,
    void Function(double progress)? onProgress,
  }) async {
    _wire();
    _onProgress = onProgress;
    try {
      final m = await _channel.invokeMapMethod<Object?, Object?>('trimCopy', {
        'input': input,
        'output': output,
        'startMs': startMs,
        'endMs': endMs,
      });
      return ExportOutcome(
        (m?['sizeBytes'] as num?)?.toInt() ?? 0,
        null,
        videoProcess: 2,
        startMs: (m?['startMs'] as num?)?.toInt(),
      );
    } finally {
      _onProgress = null;
    }
  }

  static Future<void> cancel() => _channel.invokeMethod<void>('cancel');

  /// Adds the file to the phone's gallery. Returns the new MediaStore id (same as the app's local asset id).
  static Future<String?> saveToGallery({
    required String path,
    required String displayName,
    String? relativePath,
    DateTime? dateTaken,
    bool favorite = false,
  }) async {
    final m = await _channel.invokeMapMethod<Object?, Object?>('saveToGallery', {
      'path': path,
      'displayName': displayName,
      'relativePath': relativePath,
      'dateTakenMs': dateTaken?.millisecondsSinceEpoch,
      'favorite': favorite,
    });
    return m?['id'] as String?;
  }
}
