import 'dart:math' as math;

import 'package:immich_mobile/fork/video_edit/model/video_edit_models.dart';

/// Pure sizing rules of the video editor (no I/O, unit tested).
///
/// Goal: the edited file is never bigger than what was cut away would allow. A trim copies the video as is (no
/// quality loss). A crop has to be re-encoded, so it gets a bitrate proportional to the part of the picture that is
/// kept, which gives the same quality per pixel as the source and a smaller file.
class VideoEditLogic {
  /// Space for container overhead and rate-control wobble: the encoder is asked for slightly less than the budget.
  static const double headroom = 0.95;

  /// HEVC reaches the same quality as H.264 at roughly this fraction of the bitrate.
  static const double hevcFactor = 0.65;

  static const int minBitrate = 150000;
  static const int maxRetries = 2;

  static double keptFraction(EditPlan plan, EditVideoInfo info) =>
      info.durationMs <= 0 ? 1 : (plan.keptMs / info.durationMs).clamp(0.0, 1.0);

  /// Video bitrate to ask the encoder for, or null when nothing is re-encoded (trim only).
  static int? targetBitrate(EditPlan plan, EditVideoInfo info) {
    if (plan.isTrimOnly() || info.bitrate <= 0) {
      return null;
    }
    var rate = info.bitrate * plan.crop.area * headroom;
    if (plan.toHevc && info.isH264) {
      rate *= hevcFactor;
    }
    return math.max(minBitrate, rate.round());
  }

  /// Rough size of the result, for the pre-flight line in the editor.
  static int estimateBytes(EditPlan plan, EditVideoInfo info) {
    final fraction = keptFraction(plan, info);
    if (plan.isTrimOnly()) {
      return (info.sizeBytes * fraction).round();
    }
    final rate = targetBitrate(plan, info);
    if (rate == null) {
      return (info.sizeBytes * fraction * plan.crop.area).round();
    }
    final seconds = plan.keptMs / 1000;
    return math.min(info.sizeBytes, (rate * seconds / 8).round());
  }

  /// The most bytes a finished export may have before it is retried at a lower bitrate.
  static int budgetBytes(EditPlan plan, EditVideoInfo info) {
    final est = estimateBytes(plan, info);
    return math.min(info.sizeBytes, (est * 1.08).round());
  }

  /// Bitrate for the next attempt after an export of [actualBytes] used [usedBitrate] against [budget].
  static int retryBitrate({required int usedBitrate, required int actualBytes, required int budget}) {
    if (actualBytes <= 0) {
      return math.max(minBitrate, (usedBitrate * 0.8).round());
    }
    final scaled = usedBitrate * (budget / actualBytes) * 0.92;
    return math.max(minBitrate, math.min(scaled.round(), (usedBitrate * 0.9).round()));
  }

  /// The largest centered crop with the given aspect ratio (width / height), in displayed-frame fractions.
  static CropRect centeredAspect(double aspect, int width, int height) {
    final frameAspect = width / height;
    if (aspect <= 0 || (aspect - frameAspect).abs() < 0.001) {
      return CropRect.full;
    }
    if (aspect < frameAspect) {
      final w = aspect / frameAspect;
      return CropRect((1 - w) / 2, 0, (1 + w) / 2, 1);
    }
    final h = frameAspect / aspect;
    return CropRect(0, (1 - h) / 2, 1, (1 + h) / 2);
  }

  /// `IMG_0001.mp4` becomes `IMG_0001_edited.mp4` (and `_edited` is not stacked on a second edit).
  static String editedName(String original) {
    final dot = original.lastIndexOf('.');
    final stem = dot <= 0 ? original : original.substring(0, dot);
    final base = stem.endsWith('_edited') ? stem : '${stem}_edited';
    return '$base.mp4';
  }

  static String formatBytes(int bytes) {
    if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
    if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    return '${(bytes / 1024).round()} KB';
  }
}
