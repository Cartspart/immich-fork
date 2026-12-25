import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/infrastructure/repositories/remote_asset.repository.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/repositories/asset_api.repository.dart';

final actionServiceProvider = Provider<ActionService>(
  (ref) => ActionService(ref.watch(assetApiRepositoryProvider), ref.watch(driftProvider).remoteAssetRepository),
);

class ActionService {
  final AssetApiRepository _assetApiRepository;
  final RemoteAssetRepository _remoteAssetRepository;

  const ActionService(this._assetApiRepository, this._remoteAssetRepository);

  Future<int> emptyTrash(String userId) async {
    // FORK(locked-albums): the locked folder has its own trash, which "Empty trash" here must leave alone
    if ((await _remoteAssetRepository.trashedIds(userId, locked: true)).isNotEmpty) {
      final ids = await _remoteAssetRepository.trashedIds(userId, locked: false);
      for (var i = 0; i < ids.length; i += 500) {
        await _assetApiRepository.delete(ids.sublist(i, (i + 500).clamp(0, ids.length)), true);
      }
      await _remoteAssetRepository.deleteAssets(ids);
      return ids.length;
    }
    final count = await _assetApiRepository.emptyTrash();
    await _remoteAssetRepository.emptyTrash(userId);
    return count;
  }

  Future<int> restoreAllTrash(String userId) async {
    // FORK(locked-albums): leave the locked folder's trash alone
    if ((await _remoteAssetRepository.trashedIds(userId, locked: true)).isNotEmpty) {
      final ids = await _remoteAssetRepository.trashedIds(userId, locked: false);
      for (var i = 0; i < ids.length; i += 500) {
        await _assetApiRepository.restoreTrash(ids.sublist(i, (i + 500).clamp(0, ids.length)));
      }
      await _remoteAssetRepository.restoreTrash(ids);
      return ids.length;
    }
    final count = await _assetApiRepository.restoreAllTrash();
    await _remoteAssetRepository.restoreAllTrash(userId);
    return count;
  }

  Future<bool> updateDescription(String assetId, String description) async {
    // update remote first, then local to ensure consistency
    await _assetApiRepository.updateDescription(assetId, description);
    await _remoteAssetRepository.updateDescription(assetId, description);

    return true;
  }

  Future<bool> updateRating(String assetId, int? rating) async {
    // update remote first, then local to ensure consistency
    await _assetApiRepository.updateRating(assetId, rating);
    await _remoteAssetRepository.updateRating(assetId, rating);

    return true;
  }
}
