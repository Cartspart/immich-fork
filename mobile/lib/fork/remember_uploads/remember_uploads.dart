import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:logging/logging.dart';

final _log = Logger('RememberUploads');

/// Ids of the uploaded device assets that still lack a checksum, i.e. the ones worth hashing.
///
/// Upstream only hashes photos in albums selected for automatic backup, so a photo uploaded by hand from any other
/// album never gets a checksum and is therefore never recognised as backed up (it keeps showing the crossed-out
/// cloud). Hashing just these few photos right after the upload fixes that without hashing the whole camera roll.
List<String> uploadedIdsNeedingHash(Iterable<LocalAsset> assets, Set<String> uploadedIds) => [
  for (final asset in assets)
    if (asset.checksum == null && uploadedIds.contains(asset.id)) asset.id,
];

/// Remembers manually uploaded photos by storing their checksum, so the app shows them as backed up.
///
/// Best effort: any failure is logged and ignored, because the upload itself already succeeded.
Future<void> rememberManualUploads(WidgetRef ref, Iterable<LocalAsset> assets, Set<String> uploadedIds) async {
  final ids = uploadedIdsNeedingHash(assets, uploadedIds);
  if (ids.isEmpty) {
    return;
  }

  try {
    final results = await ref.read(nativeSyncApiProvider).hashAssets(ids, allowNetworkAccess: true);
    final hashes = <String, String>{
      for (final result in results)
        if (result.hash != null) result.assetId: result.hash!,
    };
    await ref.read(driftProvider).localAssetRepository.updateHashes(hashes);
    _log.info('Remembered ${hashes.length}/${ids.length} manually uploaded assets');
  } catch (error, stack) {
    _log.warning('Could not remember manually uploaded assets', error, stack);
  }
}
