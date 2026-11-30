import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/fork/copy_image/copy_image_service.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/providers/infrastructure/storage.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';

// Plain English strings on purpose: keeps the fork out of the translation files (see fork/FORK_CHANGES.md).
const String _label = 'Copy image';
const String _copied = 'Image copied to clipboard';
const String _failed = 'Could not copy the image';

/// The single image the action applies to, or null (video, several selected, no asset, not Android).
final _stateProvider = Provider.family.autoDispose<BaseAsset?, ActionSource>((ref, source) {
  if (!CurrentPlatform.isAndroid) {
    return null;
  }
  final assets = ref.watch(assetsActionProvider(source)).toList(growable: false);
  return assets.length == 1 && assets.single.isImage ? assets.single : null;
}, dependencies: [assetsActionProvider]);

/// "Copy image" in the viewer's three-dot menu.
class CopyImageAction extends AssetActionBuilder {
  const CopyImageAction({required super.source});

  @override
  ActionItem? create(BuildContext context, WidgetRef ref) {
    final asset = ref.watch(_stateProvider(source));
    if (asset == null) {
      return null;
    }

    return ActionItem(icon: Icons.copy_rounded, label: _label, onAction: () => _copy(ref, asset));
  }

  Future<void> _copy(WidgetRef ref, BaseAsset asset) async {
    final toast = ref.read(toastServiceProvider);
    final failure = await CopyImageService(ref.read(storageRepositoryProvider)).copy(asset);
    if (failure == null) {
      await toast.success(_copied);
    } else {
      await toast.error('$_failed: $failure');
    }
  }
}
