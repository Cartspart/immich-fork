import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/fork/video_edit/widgets/video_editor_page.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';

/// The single video the action applies to, or null (image, several selected, no asset, not Android).
final _stateProvider = Provider.family.autoDispose<BaseAsset?, ActionSource>((ref, source) {
  if (!CurrentPlatform.isAndroid) {
    return null;
  }
  final assets = ref.watch(assetsActionProvider(source)).toList(growable: false);
  return assets.length == 1 && assets.single.isVideo ? assets.single : null;
}, dependencies: [assetsActionProvider]);

/// "Edit video" (trim and crop) in the viewer's three-dot menu.
class VideoEditAction extends AssetActionBuilder {
  const VideoEditAction({required super.source});

  @override
  ActionItem? create(BuildContext context, WidgetRef ref) {
    final asset = ref.watch(_stateProvider(source));
    if (asset == null) {
      return null;
    }
    return ActionItem(
      icon: Icons.content_cut_rounded,
      label: 'Edit',
      onAction: () async {
        // Stop the video that may be playing in the gallery; the editor has its own player.
        await ref.read(videoPlayerProvider(asset.id).notifier).pause();
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VideoEditorPage(asset: asset)));
      },
    );
  }
}
