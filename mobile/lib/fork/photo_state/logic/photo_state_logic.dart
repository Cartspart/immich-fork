import 'package:immich_mobile/fork/backup_exclusions/logic/exclusion_logic.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';
import 'package:immich_mobile/fork/photo_state/model/photo_state_models.dart';

/// The single place that decides which state a photo is in.
PhotoState derivePhotoState({
  required bool onPhone,
  required ServerPresence server,
  required bool excluded,
  required bool inBackedUpAlbum,
}) {
  if (server == ServerPresence.live && excluded) {
    return PhotoState.invalid;
  }
  if (!onPhone) {
    return switch (server) {
      ServerPresence.live => PhotoState.serverOnly,
      ServerPresence.trashed => PhotoState.inServerTrash,
      ServerPresence.none => PhotoState.gone,
    };
  }
  return switch (server) {
    ServerPresence.live => PhotoState.synced,
    ServerPresence.trashed => PhotoState.inServerTrash,
    ServerPresence.none =>
      excluded
          ? PhotoState.notBackedUp
          : (inBackedUpAlbum ? PhotoState.pendingUpload : PhotoState.phoneOnly),
  };
}

typedef LocalRef = ({String localId, String? checksum});
typedef BothRef = ({String remoteId, String localId, String? checksum});

/// A delete request split by where each photo lives.
class DeleteSelection {
  final List<String> serverIds;
  final List<LocalRef> deviceOnly;
  final List<BothRef> both;

  const DeleteSelection({this.serverIds = const [], this.deviceOnly = const [], this.both = const []});
}

class DeletePlan {
  final List<String> trashServerIds;
  final List<String> deleteLocalIds;

  /// Photos that leave the phone: they can no longer be on the exclusion list.
  final Set<String> clearExclusionFor;

  const DeletePlan({required this.trashServerIds, required this.deleteLocalIds, required this.clearExclusionFor});
}

/// What a delete does for [mode] (which only matters for photos on both). Deleting never adds to the exclusion list:
/// that happens only when the trash is emptied (or its content vanishes), see [updateWatch].
DeletePlan planDelete(DeleteSelection selection, DualDeleteMode mode) {
  final serverToo = mode != DualDeleteMode.deviceOnly;
  final deviceToo = mode != DualDeleteMode.serverOnly;
  return DeletePlan(
    trashServerIds: [...selection.serverIds, if (serverToo) ...selection.both.map((b) => b.remoteId)],
    deleteLocalIds: [...selection.deviceOnly.map((d) => d.localId), if (deviceToo) ...selection.both.map((b) => b.localId)],
    clearExclusionFor: {
      for (final d in selection.deviceOnly)
        if (d.checksum != null) d.checksum!,
      if (deviceToo)
        for (final b in selection.both)
          if (b.checksum != null) b.checksum!,
    },
  );
}

/// Exclusion entries that are no longer valid: the server has a live copy (uploaded or restored), or the photo is gone
/// from a phone whose data can be trusted. An entry whose photo is only in the server trash is left alone (it is about
/// to be purged).
Set<String> invalidExclusions(
  List<ExclusionEntry> entries, {
  required Set<String> liveOnServer,
  required Set<String> presentOnPhone,
  required String? deviceId,
  required int unhashedCount,
  required int localAssetCount,
}) {
  return {
    for (final e in entries)
      if (liveOnServer.contains(e.checksum)) e.checksum,
    for (final e in staleEntries(
      entries,
      deviceId: deviceId,
      presentChecksums: presentOnPhone,
      unhashedCount: unhashedCount,
      localAssetCount: localAssetCount,
    ))
      e.checksum,
  };
}

class WatchUpdate {
  /// The new watch list.
  final List<WatchItem> items;

  /// Photos that disappeared from the server trash while still on the phone: exclude them.
  final List<WatchItem> promote;

  const WatchUpdate({required this.items, required this.promote});
}

/// Follows photos in the server trash. A watched photo that
/// - is excluded already, or is live on the server again (restored/uploaded), or whose phone copy is gone: dropped;
/// - is still in the trash: kept;
/// - has no server record any more but is still on the phone in a backed-up album: promoted (excluded automatically).
/// If [serverDataTrusted] is false (e.g. the server data was just reset) nothing is promoted or dropped.
WatchUpdate updateWatch({
  required List<WatchItem> watch,
  required List<WatchItem> trashedNow,
  required Set<String> liveOnServer,
  required Set<String> trashedOnServer,
  required Map<String, String> backedUpOnPhone,
  required Set<String> excluded,
  required bool serverDataTrusted,
}) {
  final kept = <WatchItem>[];
  final promote = <WatchItem>[];
  for (final w in watch) {
    if (excluded.contains(w.checksum) || liveOnServer.contains(w.checksum)) {
      continue;
    }
    if (trashedOnServer.contains(w.checksum) || !serverDataTrusted) {
      kept.add(w);
      continue;
    }
    final album = backedUpOnPhone[w.checksum];
    if (album != null) {
      promote.add(WatchItem(checksum: w.checksum, name: w.name, album: album, since: w.since));
    }
  }
  final known = {for (final w in kept) w.checksum};
  for (final t in trashedNow) {
    if (!excluded.contains(t.checksum) && known.add(t.checksum)) {
      kept.add(t);
    }
  }
  return WatchUpdate(items: kept, promote: promote);
}
