import 'dart:async';

import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.drift.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_album_service.dart';
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:logging/logging.dart';

// FORK(locked-albums): the live and trashed photos of the locked folder, for the album home and the locked trash.

final _log = Logger('LockedTrash');

/// Checksums of the locked photos that are not in the trash.
final lockedLiveChecksumsProvider = StreamProvider.autoDispose<Set<String>>((ref) {
  final db = ref.watch(driftProvider);
  final t = db.remoteAssetEntity;
  final query = db.selectOnly(t)
    ..addColumns([t.checksum])
    ..where(t.deletedAt.isNull() & t.visibility.equalsValue(AssetVisibility.locked));
  return query.map((row) => row.read(t.checksum)!).watch().map((rows) => rows.toSet());
});

/// Locked photos in the trash, newest trashed first.
final lockedTrashedProvider = StreamProvider.autoDispose<List<RemoteAsset>>((ref) {
  final db = ref.watch(driftProvider);
  final query = db.select(db.remoteAssetEntity)
    ..where((r) => r.deletedAt.isNotNull() & r.visibility.equalsValue(AssetVisibility.locked))
    ..orderBy([(r) => OrderingTerm.desc(r.deletedAt)]);
  return query.map((row) => row.toDto()).watch();
});

/// The newest live locked photo, as the cover of "Recents".
final lockedRecentsCoverProvider = FutureProvider.autoDispose<RemoteAsset?>((ref) async {
  ref.watch(lockedLiveChecksumsProvider); // refresh when the folder changes
  return _newest(ref.read(driftProvider));
});

final lockedUnsortedCoverProvider = FutureProvider.autoDispose<RemoteAsset?>((ref) async {
  final live = ref.watch(lockedLiveChecksumsProvider).valueOrNull ?? const <String>{};
  final albums = ref.watch(lockedAlbumsProvider.select((v) => v.valueOrNull?.albums)) ?? const [];
  final unsorted = unsortedChecksums(live, albums);
  if (unsorted.isEmpty) {
    return null;
  }
  return _newest(ref.read(driftProvider), accept: unsorted);
});

Future<RemoteAsset?> _newest(Drift db, {Set<String>? accept}) async {
  final query = db.select(db.remoteAssetEntity)
    ..where((r) => r.deletedAt.isNull() & r.visibility.equalsValue(AssetVisibility.locked))
    ..orderBy([(r) => OrderingTerm.desc(r.createdAt)])
    ..limit(accept == null ? 1 : 400);
  final rows = await query.map((row) => row.toDto()).get();
  for (final asset in rows) {
    if (accept == null || accept.contains(asset.checksum)) {
      return asset;
    }
  }
  return null;
}

/// Deletes [assets] from the server for good and forgets them in the private albums.
Future<void> deleteLockedForever(WidgetRef ref, List<RemoteAsset> assets) async {
  if (assets.isEmpty) {
    return;
  }
  await ref.read(assetServiceProvider).delete([for (final a in assets) a.id]);
  await ref.read(lockedAlbumsProvider.notifier).forget({for (final a in assets) if (a.checksum != null) a.checksum!});
}

/// Restores [assets] from the locked trash. They keep their private albums: the album lists were never touched.
Future<void> restoreLocked(WidgetRef ref, List<RemoteAsset> assets) =>
    ref.read(assetServiceProvider).restoreTrash([for (final a in assets) a.id]);

/// Deletes what has been in the locked trash for 30 days. Best effort, run when the locked folder opens.
Future<void> purgeExpiredLockedTrash(WidgetRef ref) async {
  try {
    final db = ref.read(driftProvider);
    final query = db.select(db.remoteAssetEntity)
      ..where((r) => r.deletedAt.isNotNull() & r.visibility.equalsValue(AssetVisibility.locked));
    final trashed = await query.map((row) => row.toDto()).get();
    final now = DateTime.now();
    final expired = [
      for (final a in trashed)
        if (a.deletedAt != null && lockedTrashExpired(a.deletedAt!, now)) a,
    ];
    if (expired.isNotEmpty && ref.context.mounted) {
      await deleteLockedForever(ref, expired);
    }
  } catch (error, stack) {
    _log.warning('Could not purge the locked trash', error, stack);
  }
}
