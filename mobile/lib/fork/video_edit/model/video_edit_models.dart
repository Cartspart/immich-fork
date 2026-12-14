import 'dart:math' as math;

/// What the native side reports about a video file. [width] and [height] are as displayed (rotation applied).
class EditVideoInfo {
  final int width;
  final int height;
  final int durationMs;
  final int bitrate;
  final int sizeBytes;
  final String mime;
  final bool hasAudio;
  final bool isHdr;

  const EditVideoInfo({
    required this.width,
    required this.height,
    required this.durationMs,
    required this.bitrate,
    required this.sizeBytes,
    required this.mime,
    this.hasAudio = true,
    this.isHdr = false,
  });

  factory EditVideoInfo.fromMap(Map<Object?, Object?> m) => EditVideoInfo(
    width: (m['width'] as num?)?.toInt() ?? 0,
    height: (m['height'] as num?)?.toInt() ?? 0,
    durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
    bitrate: (m['bitrate'] as num?)?.toInt() ?? 0,
    sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
    mime: (m['mime'] as String?) ?? '',
    hasAudio: (m['hasAudio'] as bool?) ?? true,
    isHdr: (m['isHdr'] as bool?) ?? false,
  );

  bool get isH264 => mime == 'video/avc';
  bool get isHevc => mime == 'video/hevc';
}

/// The kept part of the frame as fractions (0..1) of the displayed frame, top-left origin.
class CropRect {
  final double left;
  final double top;
  final double right;
  final double bottom;

  const CropRect(this.left, this.top, this.right, this.bottom);

  static const CropRect full = CropRect(0, 0, 1, 1);

  double get width => right - left;
  double get height => bottom - top;
  double get area => width * height;
  /// Within 1% of the whole frame counts as no crop, so a frame dragged back by hand stays a fast, lossless trim.
  bool get isFull => left <= 0.01 && top <= 0.01 && right >= 0.99 && bottom >= 0.99;

  /// Rounds each edge to an even pixel (video encoders need even dimensions) and keeps at least [minPx] pixels.
  CropRect snapped(int videoWidth, int videoHeight, {int minPx = 64}) {
    double snap(double f, int total) => (((f * total) / 2).round() * 2) / total;
    var l = snap(left, videoWidth).clamp(0.0, 1.0);
    var r = snap(right, videoWidth).clamp(0.0, 1.0);
    var t = snap(top, videoHeight).clamp(0.0, 1.0);
    var b = snap(bottom, videoHeight).clamp(0.0, 1.0);
    final minW = math.min(minPx, videoWidth) / videoWidth;
    final minH = math.min(minPx, videoHeight) / videoHeight;
    if (r - l < minW) {
      r = math.min(1.0, l + minW);
      l = r - minW;
    }
    if (b - t < minH) {
      b = math.min(1.0, t + minH);
      t = b - minH;
    }
    return CropRect(l, t, r, b);
  }

  List<double> toList() => [left, top, right, bottom];

  @override
  bool operator ==(Object other) =>
      other is CropRect && other.left == left && other.top == top && other.right == right && other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

/// Everything the user chose in the editor. Segments are a list so mid-video cuts can be added later without
/// changing this shape: v1 always has exactly one (the kept range).
class TrimSegment {
  final int startMs;
  final int endMs;

  const TrimSegment(this.startMs, this.endMs);

  int get lengthMs => endMs - startMs;
}

class EditPlan {
  final List<TrimSegment> segments;
  final CropRect crop;
  final bool toHevc;

  const EditPlan({required this.segments, this.crop = CropRect.full, this.toHevc = false});

  /// v1 supports a single kept range.
  TrimSegment get range => segments.first;
  int get keptMs => segments.fold(0, (sum, s) => sum + s.lengthMs);

  /// Only trimming: the file's compressed video can be copied as is.
  bool isTrimOnly() => crop.isFull && !toHevc;

  bool isNoop(EditVideoInfo info) => isTrimOnly() && segments.length == 1 && range.startMs <= 0 && range.endMs >= info.durationMs;
}
