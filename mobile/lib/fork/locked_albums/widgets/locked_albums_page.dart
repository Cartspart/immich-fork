import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_album_service.dart';
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart';
import 'package:immich_mobile/fork/locked_albums/model/locked_album_models.dart';
import 'package:immich_mobile/fork/locked_albums/widgets/locked_album_dialogs.dart';
import 'package:immich_mobile/fork/locked_albums/widgets/locked_album_page.dart';
import 'package:immich_mobile/fork/privacy/recents_guard.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';

/// FORK(locked-albums): the albums of the locked folder (create, sort, open, rename, delete).
class LockedAlbumsPage extends ConsumerWidget {
  const LockedAlbumsPage({super.key});

  static const _sortLabels = {
    LockedAlbumSortField.created: 'Date created',
    LockedAlbumSortField.name: 'Name',
    LockedAlbumSortField.count: 'Number of photos',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(lockedAlbumsProvider).valueOrNull ?? const LockedAlbumsView();
    final albums = view.sorted;
    return RecentsGuard(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Private albums'),
          actions: [
            PopupMenuButton<LockedAlbumSort>(
              tooltip: 'Sort',
              icon: const Icon(Icons.sort_rounded),
              onSelected: (s) => unawaited(ref.read(lockedAlbumsProvider.notifier).setSort(s)),
              itemBuilder: (_) => [
                for (final f in LockedAlbumSortField.values)
                  for (final asc in const [false, true])
                    CheckedPopupMenuItem(
                      value: LockedAlbumSort(f, asc),
                      checked: view.sort == LockedAlbumSort(f, asc),
                      child: Text('${_sortLabels[f]} ${_arrow(f, asc)}'),
                    ),
              ],
            ),
            IconButton(
              tooltip: 'New album',
              icon: const Icon(Icons.add_rounded),
              onPressed: () async {
                final name = await askAlbumName(context);
                if (name != null) {
                  await ref.read(lockedAlbumsProvider.notifier).create(name);
                }
              },
            ),
          ],
        ),
        body: albums.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'No private albums yet.\nTap + to make one, then add photos from the locked folder with "Add to private album".',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.82,
                ),
                itemCount: albums.length,
                itemBuilder: (context, i) => _AlbumTile(album: albums[i], names: view.names),
              ),
      ),
    );
  }

  static String _arrow(LockedAlbumSortField f, bool asc) => switch (f) {
    LockedAlbumSortField.name => asc ? '(A to Z)' : '(Z to A)',
    LockedAlbumSortField.created => asc ? '(oldest first)' : '(newest first)',
    LockedAlbumSortField.count => asc ? '(fewest first)' : '(most first)',
  };
}

class _AlbumTile extends ConsumerWidget {
  final LockedAlbum album;
  final Map<String, String> names;

  const _AlbumTile({required this.album, required this.names});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover = ref.watch(lockedAlbumCoverProvider(album.id)).valueOrNull;
    final label = lockedAlbumLabel(album.id, names);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LockedAlbumPage(albumId: album.id)))),
      onLongPress: () => unawaited(_menu(context, ref, label)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: cover == null
                    ? const Center(child: Icon(Icons.photo_album_outlined, size: 40))
                    : SizedBox.expand(child: Thumbnail.fromAsset(asset: cover)),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text('${album.checksums.length} photos', style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Future<void> _menu(BuildContext context, WidgetRef ref, String label) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Rename'), onTap: () => Navigator.pop(ctx, 'rename')),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: Theme.of(ctx).colorScheme.error),
              title: Text('Delete album', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) {
      return;
    }
    await renameOrDeleteAlbum(context, ref, album.id, label, choice);
  }
}

/// Shared by the album list and the album screen. Deleting only removes the album: its photos stay in the locked folder.
Future<bool> renameOrDeleteAlbum(BuildContext context, WidgetRef ref, String id, String label, String choice) async {
  final controller = ref.read(lockedAlbumsProvider.notifier);
  if (choice == 'rename') {
    final name = await askAlbumName(context, title: 'Rename album', initial: label);
    if (name != null) {
      await controller.setName(id, name);
    }
    return false;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Delete "$label"?'),
      content: const Text('Only the album is deleted. Its photos stay in the locked folder.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text('Delete', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
        ),
      ],
    ),
  );
  if (ok != true) {
    return false;
  }
  await controller.delete(id);
  return true;
}
