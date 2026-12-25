import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_album_service.dart';
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart';
import 'package:immich_mobile/fork/locked_albums/model/locked_album_models.dart';
import 'package:immich_mobile/fork/locked_albums/widgets/locked_album_dialogs.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_trash_service.dart';
import 'package:immich_mobile/fork/locked_albums/widgets/locked_album_page.dart';
import 'package:immich_mobile/fork/locked_albums/widgets/locked_timeline_page.dart';
import 'package:immich_mobile/fork/locked_albums/widgets/locked_trash_page.dart';
import 'package:immich_mobile/fork/privacy/recents_guard.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';

/// FORK(locked-albums): the albums of the locked folder (create, sort, open, rename, delete).
///
/// It is the home of the locked folder: the Favorites and Trash capsules, then the auto albums (Recents, Unsorted) and the private albums.
class LockedAlbumsPage extends ConsumerStatefulWidget {
  const LockedAlbumsPage({super.key});

  @override
  ConsumerState<LockedAlbumsPage> createState() => _LockedAlbumsPageState();
}

class _LockedAlbumsPageState extends ConsumerState<LockedAlbumsPage> {
  @override
  void initState() {
    super.initState();
    // 30 days in the locked trash is the end: delete what is older.
    unawaited(Future<void>.microtask(() {
      if (mounted) {
        return purgeExpiredLockedTrash(ref);
      }
    }));
  }

  static const _sortLabels = {
    LockedAlbumSortField.created: 'Date created',
    LockedAlbumSortField.name: 'Name',
    LockedAlbumSortField.count: 'Number of photos',
  };

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(lockedAlbumsProvider).valueOrNull ?? const LockedAlbumsView();
    final albums = view.sorted;
    return RecentsGuard(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Locked folder'),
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
        body: Column(
          children: [
            // Like the Library tab: wide capsule buttons above the albums
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: _Capsule(
                      icon: Icons.favorite_border_rounded,
                      label: 'Favorites',
                      onTap: () => _open(context, const LockedAlbumPage(albumId: kLockedFavoritesId)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _Capsule(
                      icon: Icons.delete_outline,
                      label: 'Trash',
                      onTap: () => _open(context, const LockedTrashPage()),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.82,
                ),
                itemCount: albums.length + 2,
                itemBuilder: (context, i) => switch (i) {
                  0 => _recentsTile(context),
                  1 => _unsortedTile(context),
                  _ => _AlbumTile(album: albums[i - 2], names: view.names),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _recentsTile(BuildContext context) {
    final live = ref.watch(lockedLiveChecksumsProvider).valueOrNull;
    return _TileFrame(
      label: 'Recents',
      count: live?.length,
      cover: ref.watch(lockedRecentsCoverProvider).valueOrNull,
      icon: Icons.access_time_rounded,
      onTap: () => _open(context, const LockedTimelinePage(kind: LockedAutoAlbum.recents)),
    );
  }

  Widget _unsortedTile(BuildContext context) {
    final live = ref.watch(lockedLiveChecksumsProvider).valueOrNull;
    final albums = ref.watch(lockedAlbumsProvider.select((v) => v.valueOrNull?.albums)) ?? const [];
    return _TileFrame(
      label: 'Unsorted',
      count: live == null ? null : unsortedChecksums(live, albums).length,
      cover: ref.watch(lockedUnsortedCoverProvider).valueOrNull,
      icon: Icons.inbox_outlined,
      onTap: () => _open(context, const LockedTimelinePage(kind: LockedAutoAlbum.unsorted)),
    );
  }

  static void _open(BuildContext context, Widget page) =>
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)));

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
    final live = ref.watch(lockedLiveChecksumsProvider).valueOrNull;
    final label = lockedAlbumLabel(album.id, names);
    return _TileFrame(
      label: label,
      count: live == null ? album.checksums.length : album.checksums.intersection(live).length,
      cover: cover,
      icon: Icons.photo_album_outlined,
      onTap: () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LockedAlbumPage(albumId: album.id)))),
      onLongPress: () => unawaited(_menu(context, ref, label)),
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

/// One tile of the grid: cover, name and number of photos.
class _TileFrame extends StatelessWidget {
  final String label;
  final int? count;
  final RemoteAsset? cover;
  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _TileFrame({required this.label, required this.count, required this.cover, required this.icon, required this.onTap, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final cover = this.cover;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: cover == null
                    ? Center(child: Icon(icon, size: 40))
                    : SizedBox.expand(child: Thumbnail.fromAsset(asset: cover)),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(count == null ? ' ' : '$count photos', style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _Capsule extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _Capsule({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}
