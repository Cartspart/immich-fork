import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:immich_mobile/fork/touch_guard/touch_guard.dart';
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

  final ScrollController _scroll = ScrollController();
  final GlobalKey _viewKey = GlobalKey();

  /// Manual order: the album being dragged, where the finger is, and the timer that scrolls near the edges.
  String? _draggingId;
  double _dragY = 0;
  Timer? _autoScroll;

  @override
  void dispose() {
    _autoScroll?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  static const _sortLabels = {
    LockedAlbumSortField.manual: 'Manual',
    LockedAlbumSortField.modified: 'Last modified',
    LockedAlbumSortField.created: 'Date created',
    LockedAlbumSortField.name: 'Name',
    LockedAlbumSortField.count: 'Number of photos',
  };

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(lockedAlbumsProvider).valueOrNull ?? const LockedAlbumsView();
    final albums = view.sorted;
    final manual = view.sort.field == LockedAlbumSortField.manual;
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
                  for (final asc in f == LockedAlbumSortField.manual ? const [true] : const [false, true])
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
        // One scrolling page: the Favorites / Trash capsules scroll away with the albums, like the Library tab.
        body: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerMove: (e) {
            if (_draggingId != null) {
              _dragY = e.position.dy; // tracked here: a dragged tile that scrolled out of the list stops reporting
            }
          },
          onPointerUp: (_) => _endDrag(),
          onPointerCancel: (_) => _endDrag(),
          child: CustomScrollView(
            key: _viewKey,
            controller: _scroll,
            // Keep far-away tiles built while reordering so a dragged tile is never disposed mid-drag
            cacheExtent: manual ? 6000 : null,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: _Capsule(
                          icon: Icons.favorite_border_rounded,
                          label: 'Favorites',
                          onTap: () => _openPage(context, const LockedAlbumPage(albumId: kLockedFavoritesId)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _Capsule(
                          icon: Icons.delete_outline,
                          label: 'Trash',
                          onTap: () => _openPage(context, const LockedTrashPage()),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.all(12),
                sliver: SliverGrid.builder(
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
                    _ => _albumTile(albums, i - 2, view, manual),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _albumTile(List<LockedAlbum> albums, int index, LockedAlbumsView view, bool manual) {
    final album = albums[index];
    final tile = _AlbumTile(album: album, names: view.names, menuOnLongPress: !manual);
    if (!manual) {
      return tile;
    }
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != album.id,
      onAcceptWithDetails: (details) {
        final from = albums.indexWhere((a) => a.id == details.data);
        if (from >= 0) {
          unawaited(ref.read(lockedAlbumsProvider.notifier).reorder(from, index));
        }
      },
      builder: (context, candidates, _) => LongPressDraggable<String>(
        data: album.id,
        onDragStarted: () {
          unawaited(HapticFeedback.mediumImpact());
          _startDrag(album.id);
        },
        onDragEnd: (_) => _endDrag(),
        onDraggableCanceled: (_, _) => _endDrag(),
        feedback: Material(
          color: Colors.transparent,
          child: SizedBox(width: 150, height: 183, child: Opacity(opacity: 0.92, child: tile)),
        ),
        childWhenDragging: Opacity(opacity: 0.25, child: tile),
        child: AnimatedScale(
          scale: candidates.isEmpty ? 1 : 0.94,
          duration: const Duration(milliseconds: 120),
          child: tile,
        ),
      ),
    );
  }

  void _startDrag(String id) {
    _draggingId = id;
    _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) => _scrollNearEdge());
  }

  void _endDrag() {
    _draggingId = null;
    _autoScroll?.cancel();
    _autoScroll = null;
  }

  /// While dragging near the top or bottom edge the page scrolls: slowly at first, faster (linearly) towards the edge.
  void _scrollNearEdge() {
    final box = _viewKey.currentContext?.findRenderObject();
    if (_draggingId == null || box is! RenderBox || !box.attached || !_scroll.hasClients) {
      return;
    }
    final top = box.localToGlobal(Offset.zero).dy;
    final bottom = top + box.size.height;
    final speed = dragAutoScrollSpeed(_dragY - top, bottom - top, 0.18) / 60; // px per 16 ms frame
    if (speed != 0) {
      final position = _scroll.position;
      _scroll.jumpTo((position.pixels + speed).clamp(position.minScrollExtent, position.maxScrollExtent));
    }
  }

  Widget _recentsTile(BuildContext context) {
    final live = ref.watch(lockedLiveChecksumsProvider).valueOrNull;
    return _TileFrame(
      label: 'Recents',
      count: live?.length,
      cover: ref.watch(lockedRecentsCoverProvider).valueOrNull,
      icon: Icons.access_time_rounded,
      onTap: () => _openPage(context, const LockedTimelinePage(kind: LockedAutoAlbum.recents)),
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
      onTap: () => _openPage(context, const LockedTimelinePage(kind: LockedAutoAlbum.unsorted)),
    );
  }

  static String _arrow(LockedAlbumSortField f, bool asc) => switch (f) {
    LockedAlbumSortField.manual => '(drag to reorder)',
    LockedAlbumSortField.modified => asc ? '(oldest first)' : '(newest first)',
    LockedAlbumSortField.name => asc ? '(A to Z)' : '(Z to A)',
    LockedAlbumSortField.created => asc ? '(oldest first)' : '(newest first)',
    LockedAlbumSortField.count => asc ? '(fewest first)' : '(most first)',
  };
}

class _AlbumTile extends ConsumerWidget {
  final LockedAlbum album;
  final Map<String, String> names;

  /// False while reordering by hand: holding then drags the tile instead of opening the rename/delete menu.
  final bool menuOnLongPress;

  const _AlbumTile({required this.album, required this.names, required this.menuOnLongPress});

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
      onTap: () => _openPage(context, LockedAlbumPage(albumId: album.id)),
      onLongPress: menuOnLongPress ? () => unawaited(_menu(context, ref, label)) : null,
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

void _openPage(BuildContext context, Widget page) =>
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)));
