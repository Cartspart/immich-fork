/// One photo or video inside a duplicate group, as the server describes it.
class DupAsset {
  final String id;
  final String name;
  final DateTime? date;
  final int? fileSize;
  final int? width;
  final int? height;
  final String? camera;
  final bool isFavorite;
  final bool isVideo;

  const DupAsset({
    required this.id,
    required this.name,
    this.date,
    this.fileSize,
    this.width,
    this.height,
    this.camera,
    this.isFavorite = false,
    this.isVideo = false,
  });

  int? get pixels => (width != null && height != null) ? width! * height! : null;
}

/// A set of photos the server thinks are near-identical.
class DupGroup {
  final String duplicateId;
  final List<DupAsset> assets;

  /// What the server would keep.
  final Set<String> suggestedKeep;

  const DupGroup({required this.duplicateId, required this.assets, required this.suggestedKeep});
}

/// What the person decided for one photo.
enum DupChoice { keep, delete }
