import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_trash_service.dart';
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/utils/error_handler.dart';

// FORK(locked-albums): "Trash" and "Delete forever" for the locked folder (which has its own trash, kept 30 days).

List<RemoteAsset> _locked(Iterable<BaseAsset> assets, {required bool trashed}) => [
  for (final a in assets)
    if (a is RemoteAsset && a.isLocked && a.isTrashed == trashed) a,
];

/// Replaces "Delete" inside the locked folder: moves the photos to the locked trash (undoable, albums untouched).
class LockedTrashAction extends AssetActionBuilder {
  const LockedTrashAction({required super.source});

  @override
  ActionItem? create(BuildContext context, WidgetRef ref) {
    if (_locked(ref.watch(assetsActionProvider(source)), trashed: false).isEmpty) {
      return null;
    }
    return ActionItem(
      icon: Icons.delete_outline,
      label: 'Trash',
      onAction: () async {
        final assets = _locked(ref.read(assetsActionProvider(source)), trashed: false);
        if (assets.isEmpty) {
          return;
        }
        final ids = [for (final a in assets) a.id];
        final service = ref.read(assetServiceProvider);
        final toast = ref.read(toastServiceProvider);
        final clear = ref.read(clearSelectionProvider(source));
        try {
          await service.trash(ids);
          toast.success(
            assets.length == 1
                ? 'Moved to the locked trash ($kLockedTrashDays days)'
                : '${assets.length} moved to the locked trash ($kLockedTrashDays days)',
            toast: .new(onUndo: () => service.restoreTrash(ids)),
          );
          clear();
        } catch (error, stack) {
          handleError(error, stack: stack, description: 'Failed to trash locked assets');
        }
      },
    );
  }
}

/// In the locked trash: deletes the photos for good (after a confirmation) and removes them from the private albums.
class LockedDeleteForeverAction extends AssetActionBuilder {
  const LockedDeleteForeverAction({required super.source});

  @override
  ActionItem? create(BuildContext context, WidgetRef ref) {
    if (_locked(ref.watch(assetsActionProvider(source)), trashed: true).isEmpty) {
      return null;
    }
    return ActionItem(
      icon: Icons.delete_forever_outlined,
      label: 'Delete',
      onAction: () async {
        final assets = _locked(ref.read(assetsActionProvider(source)), trashed: true);
        if (assets.isEmpty) {
          return;
        }
        final ok = await confirmDeleteForever(context, assets.length);
        if (!ok) {
          return;
        }
        final clear = ref.read(clearSelectionProvider(source));
        try {
          await deleteLockedForever(ref, assets);
          clear();
        } catch (error, stack) {
          handleError(error, stack: stack, description: 'Failed to delete locked assets');
        }
      },
    );
  }
}

Future<bool> confirmDeleteForever(BuildContext context, int count) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(count == 1 ? 'Delete this photo forever?' : 'Delete $count photos forever?'),
      content: const Text('This cannot be undone.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text('Delete', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
        ),
      ],
    ),
  );
  return ok == true;
}
