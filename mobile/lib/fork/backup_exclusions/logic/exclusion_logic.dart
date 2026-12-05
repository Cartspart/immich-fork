import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';

/// Union of two lists by checksum; for a photo in both, the earlier "added" date and a non-empty album name win.
List<ExclusionEntry> mergeEntries(List<ExclusionEntry> a, List<ExclusionEntry> b) {
  final byChecksum = <String, ExclusionEntry>{};
  for (final e in [...a, ...b]) {
    final old = byChecksum[e.checksum];
    if (old == null) {
      byChecksum[e.checksum] = e;
    } else {
      byChecksum[e.checksum] = ExclusionEntry(
        checksum: e.checksum,
        addedAt: e.addedAt.isBefore(old.addedAt) ? e.addedAt : old.addedAt,
        album: old.album.isNotEmpty ? old.album : e.album,
        device: old.device.isNotEmpty ? old.device : e.device,
      );
    }
  }
  return byChecksum.values.toList();
}

/// Entries without [checksums] removed.
List<ExclusionEntry> withoutChecksums(List<ExclusionEntry> entries, Set<String> checksums) =>
    entries.where((e) => !checksums.contains(e.checksum)).toList();

/// The entries whose photo is no longer on the device. Returns nothing unless the device data can be trusted:
/// every photo has been hashed and the device library is not empty (e.g. permission lost).
///
/// Only entries excluded by this install ([deviceId]) are considered: an entry made on another phone (or from before
/// the device was recorded) says nothing about this phone's library, so a new phone never clears the list.
List<ExclusionEntry> staleEntries(
  List<ExclusionEntry> entries, {
  required String? deviceId,
  required Set<String> presentChecksums,
  required int unhashedCount,
  required int localAssetCount,
}) {
  if (unhashedCount > 0 || localAssetCount == 0) {
    return const [];
  }
  if (deviceId == null) {
    return const [];
  }
  return entries.where((e) => e.device == deviceId && !presentChecksums.contains(e.checksum)).toList();
}
