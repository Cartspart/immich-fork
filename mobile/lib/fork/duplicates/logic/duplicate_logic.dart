import 'package:immich_mobile/fork/duplicates/model/duplicate_models.dart';

/// Reads the server's `GET /duplicates` answer. Groups with fewer than two photos are dropped (nothing to compare).
List<DupGroup> parseDuplicateGroups(Object? json) {
  if (json is! List) return const [];
  final groups = <DupGroup>[];
  for (final raw in json) {
    if (raw is! Map) continue;
    final id = raw['duplicateId'];
    final rawAssets = raw['assets'];
    if (id is! String || rawAssets is! List) continue;
    final assets = <DupAsset>[
      for (final a in rawAssets)
        if (a is Map && a['id'] is String) _parseAsset(a),
    ];
    if (assets.length < 2) continue;
    final suggested = <String>{
      if (raw['suggestedKeepAssetIds'] is List)
        for (final s in raw['suggestedKeepAssetIds'] as List)
          if (s is String) s,
    };
    groups.add(DupGroup(duplicateId: id, assets: assets, suggestedKeep: suggested));
  }
  return groups;
}

DupAsset _parseAsset(Map a) {
  final exif = a['exifInfo'] is Map ? a['exifInfo'] as Map : const {};
  int? asInt(Object? v) => v is num ? v.toInt() : null;
  final make = exif['make'] is String ? exif['make'] as String : null;
  final model = exif['model'] is String ? exif['model'] as String : null;
  final camera = [make, model].whereType<String>().where((s) => s.isNotEmpty).join(' ');
  final dateText = (a['localDateTime'] ?? a['fileCreatedAt']) as Object?;
  return DupAsset(
    id: a['id'] as String,
    name: a['originalFileName'] is String ? a['originalFileName'] as String : 'Unnamed',
    date: dateText is String ? DateTime.tryParse(dateText) : null,
    fileSize: asInt(exif['fileSizeInByte']),
    width: asInt(a['width']) ?? asInt(exif['exifImageWidth']),
    height: asInt(a['height']) ?? asInt(exif['exifImageHeight']),
    camera: camera.isEmpty ? null : camera,
    isFavorite: a['isFavorite'] == true,
    isVideo: a['type'] == 'VIDEO',
  );
}

/// The starting choices for a group, never "delete everything":
/// 1. Favourites are always kept (and the rest deleted).
/// 2. Otherwise, if the photos are the same in file size and pixels, the single oldest one is kept.
/// 3. Otherwise, what the server suggests, or the first photo.
Map<String, DupChoice> initialChoices(DupGroup group) {
  Set<String> keep = group.assets.where((a) => a.isFavorite).map((a) => a.id).toSet();
  if (keep.isEmpty) {
    final same = group.assets.every(
      (a) => a.fileSize == group.assets.first.fileSize && a.pixels == group.assets.first.pixels,
    );
    final oldest = oldestId(group.assets);
    if (same && oldest != null) keep = {oldest};
  }
  if (keep.isEmpty) {
    keep = group.suggestedKeep.where((id) => group.assets.any((a) => a.id == id)).toSet();
  }
  if (keep.isEmpty) keep = {group.assets.first.id};
  return {for (final a in group.assets) a.id: keep.contains(a.id) ? DupChoice.keep : DupChoice.delete};
}

/// Short sentence for the apply button.
String applyLabel(Map<String, DupChoice> choices) {
  final del = choices.values.where((c) => c == DupChoice.delete).length;
  final keep = choices.length - del;
  if (del == 0) return 'Keep all $keep';
  if (keep == 0) return 'Delete all $del';
  return 'Delete $del, keep $keep';
}

/// "1.2 MB" style size, or "?" when the server gave none.
String sizeText(int? bytes) {
  if (bytes == null) return '?';
  const units = ['B', 'KB', 'MB', 'GB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${units[i]}';
}

/// Which differences are worth pointing out between two photos. [first] / [second] name their places on screen
/// ("Left"/"Right" side by side, "Top"/"Bottom" stacked).
String compareHint(DupAsset a, DupAsset b, {String first = 'Left', String second = 'Right'}) {
  final parts = <String>[];
  if (a.fileSize != null && b.fileSize != null && a.fileSize != b.fileSize) {
    parts.add('${a.fileSize! > b.fileSize! ? first : second} is larger');
  }
  if (a.pixels != null && b.pixels != null && a.pixels != b.pixels) {
    parts.add('${a.pixels! > b.pixels! ? first : second} has more pixels');
  }
  return parts.join(' · ');
}

/// The id of the photo with the biggest file, or null when there is no single biggest one (a tie, or sizes unknown).
String? largestFileId(List<DupAsset> assets) => _uniqueMax(assets, (a) => a.fileSize);

/// The id of the photo with the most pixels, or null when there is no single one.
String? mostPixelsId(List<DupAsset> assets) => _uniqueMax(assets, (a) => a.pixels);

String? _uniqueMax(List<DupAsset> assets, int? Function(DupAsset) value) {
  final known = assets.where((a) => value(a) != null).toList();
  if (known.length < 2) return null;
  known.sort((x, y) => value(y)!.compareTo(value(x)!));
  return value(known[0]) == value(known[1]) ? null : known[0].id;
}

/// The id of the photo with the earliest date, or null when there is no single oldest one.
String? oldestId(List<DupAsset> assets) {
  final dated = assets.where((a) => a.date != null).toList();
  if (dated.length < 2) return null;
  dated.sort((x, y) => x.date!.compareTo(y.date!));
  return dated[0].date == dated[1].date ? null : dated[0].id;
}
