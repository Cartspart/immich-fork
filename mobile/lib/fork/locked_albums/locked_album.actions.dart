import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_album_service.dart';
import 'package:immich_mobile/fork/locked_albums/widgets/locked_album_dialogs.dart';
import 'package:immich_mobile/presentation/actions/action.dart';

// FORK(locked-albums): actions for the locked folder's own albums. They work on locked photos only.

Set<String> _lockedChecksums(Iterable<BaseAsset> assets) => {
  for (final a in assets)
    if (a is RemoteAsset && a.visibility == AssetVisibility.locked && a.checksum != null) a.checksum!,
};

/// "Add to private album": one or several albums, or a new one.
class LockedAlbumAddAction extends AssetActionBuilder {
  const LockedAlbumAddAction({required super.source});

  @override
  ActionItem? create(BuildContext context, WidgetRef ref) {
    final assets = ref.watch(assetsActionProvider(source));
    if (_lockedChecksums(assets).isEmpty) {
      return null;
    }
    return ActionItem(
      icon: Icons.photo_album_outlined,
      label: 'Add to private album',
      onAction: () async {
        final added = await showLockedAlbumPicker(context, ref, _lockedChecksums(ref.read(assetsActionProvider(source))));
        if (added) {
          ref.read(clearSelectionProvider(source))();
        }
      },
    );
  }
}

/// "Remove from album" inside a private album (the photos stay in the locked folder).
class LockedAlbumRemoveAction extends AssetActionBuilder {
  final String albumId;

  const LockedAlbumRemoveAction({required super.source, required this.albumId});

  @override
  ActionItem? create(BuildContext context, WidgetRef ref) {
    final assets = ref.watch(assetsActionProvider(source));
    if (_lockedChecksums(assets).isEmpty) {
      return null;
    }
    return ActionItem(
      icon: Icons.remove_circle_outline_rounded,
      label: 'Remove from album',
      onAction: () async {
        final checksums = _lockedChecksums(ref.read(assetsActionProvider(source)));
        await ref.read(lockedAlbumsProvider.notifier).remove(albumId, checksums);
        ref.read(clearSelectionProvider(source))();
        if (context.mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(const SnackBar(content: Text('Removed from album (still in the locked folder)')));
        }
      },
    );
  }
}
