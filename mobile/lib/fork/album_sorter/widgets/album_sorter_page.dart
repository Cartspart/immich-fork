import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/album_sorter/data/album_sorter_store.dart';
import 'package:immich_mobile/fork/album_sorter/data/app_album_sorter_ops.dart';
import 'package:immich_mobile/fork/album_sorter/logic/album_sorter_logic.dart';
import 'package:immich_mobile/fork/album_sorter/logic/sorter_session.dart';
import 'package:immich_mobile/fork/album_sorter/model/album_sorter_models.dart';
import 'package:immich_mobile/fork/album_sorter/widgets/zoomable_photo.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/video_viewer.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/presentation/widgets/images/full_image.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';
import 'package:immich_mobile/providers/infrastructure/album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/providers/server_info.provider.dart';
import 'package:intl/intl.dart';

/// The album sorter: a carousel with one photo at a time and, below it, a grid of albums. Tap an album to file the photo
/// there and move on; long press to pick several albums; skip, trash or start a new album from the first tiles.
class AlbumSorterPage extends ConsumerStatefulWidget {
  final AlbumSorterConfig config;

  const AlbumSorterPage({super.key, required this.config});

  @override
  ConsumerState<AlbumSorterPage> createState() => _AlbumSorterPageState();
}

class _AlbumSorterPageState extends ConsumerState<AlbumSorterPage> with SingleTickerProviderStateMixin {
  static const double _fraction = 0.88;

  late final Future<SorterSession> _loading;
  SorterSession? _session;
  PageController? _page;
  Widget? _carousel;
  bool _wasDone = false;
  bool _reorder = false;
  int _columns = 3;

  // Pinching the album grid: [_pinch] is the live size factor, snapped to 3/4/5 per row when the fingers lift.
  final Map<int, Offset> _gridPointers = {};
  final ValueNotifier<double> _pinch = ValueNotifier(1);
  late final AnimationController _snap = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
  double _pinchStartDist = 0;
  bool _pinching = false;
  final ValueNotifier<bool> _zoomed = ValueNotifier(false);

  final GlobalKey _gridKey = GlobalKey();
  final ScrollController _gridScroll = ScrollController();
  Timer? _autoScroll;
  double _dragY = 0;
  double _snapFrom = 1;

  @override
  void initState() {
    super.initState();
    _loading = _load();
    _snap.addListener(() => _pinch.value = _snapFrom + (1 - _snapFrom) * Curves.easeOut.transform(_snap.value));
  }

  Future<SorterSession> _load() async {
    final ops = AppAlbumSorterOps(ref);
    final ids = await ops.orderedAssetIds(widget.config);
    try {
      await ops.refreshAlbums();
    } catch (_) {
      // Work with the albums already in the app.
    }
    final prefs = await AlbumSorterStore(ref.read(driftProvider)).load();
    _columns = prefs.gridColumns;
    final startId = widget.config.startAssetId;
    final start = startId == null ? 0 : max(0, ids.indexOf(startId));
    final session = SorterSession(
      ops: ops,
      ids: ids,
      albums: orderAlbums<SorterAlbum>(ops.ownAlbums(), prefs.albumOrder, (a) => a.id),
      startIndex: start,
      trashEnabled: ref.read(serverInfoProvider).serverFeatures.trash,
      onError: _showError,
      onProgress: (id) => unawaited(_remember(ops, id)),
    );
    await session.start();
    if (!mounted) {
      session.dispose();
      return session;
    }
    _page = PageController(initialPage: session.index, viewportFraction: _fraction);
    _carousel = _buildCarousel(session);
    _wasDone = session.isDone;
    session.addListener(_onSession);
    _session = session;
    return session;
  }

  /// Remembers the time of the photo just dealt with, so the next session can continue after it.
  Future<void> _remember(AppAlbumSorterOps ops, String assetId) async {
    try {
      final ms = await ops.timeOf(assetId, widget.config.field);
      if (ms != null) {
        await ops.saveResume(widget.config.field, widget.config.ascending, ms);
      }
    } catch (_) {
      // Not being able to remember a position must never get in the way of sorting.
    }
  }

  void _saveColumns(int columns) {
    final store = AlbumSorterStore(ref.read(driftProvider));
    unawaited(store.load().then((p) => store.save(p.copyWith(gridColumns: columns))).catchError((Object _) {}));
  }

  void _gridDown(PointerDownEvent e) {
    if (_reorder) {
      return;
    }
    _gridPointers[e.pointer] = e.localPosition;
    if (_gridPointers.length == 2) {
      _snap.stop();
      final pts = _gridPointers.values.toList();
      _pinchStartDist = max((pts[0] - pts[1]).distance, 1);
      _pinch.value = 1;
      setState(() => _pinching = true);
    }
  }

  void _gridMove(PointerMoveEvent e) {
    if (!_gridPointers.containsKey(e.pointer)) {
      return;
    }
    _gridPointers[e.pointer] = e.localPosition;
    if (_pinching && _gridPointers.length >= 2) {
      final pts = _gridPointers.values.toList();
      // Tiles are 3/5 to 3/3 of their 3-column size at the extremes; allow a little extra for a rubber-band feel.
      _pinch.value = ((pts[0] - pts[1]).distance / _pinchStartDist).clamp(0.5, 1.9);
    }
  }

  void _gridUp(PointerEvent e) {
    _gridPointers.remove(e.pointer);
    if (_pinching && _gridPointers.length < 2) {
      final ratio = _pinch.value;
      final columns = (_columns / ratio).round().clamp(3, 5);
      // Carry on from the size the tiles have now, so the snap looks continuous.
      _snapFrom = ratio * columns / _columns;
      final changed = columns != _columns;
      setState(() {
        _columns = columns;
        _pinching = false;
      });
      _pinch.value = _snapFrom;
      unawaited(_snap.forward(from: 0));
      if (changed) {
        _saveColumns(columns);
      }
    }
  }

  void _showError(String message) {
    if (mounted) {
      ref.read(toastServiceProvider).error(message); // returns FutureOr: nothing to await
    }
  }

  /// Moves the carousel when the session moved on, and rebuilds it when coming back from the "all done" page.
  void _onSession() {
    final session = _session;
    final page = _page;
    if (session == null || page == null) {
      return;
    }
    final done = session.isDone;
    if (_wasDone && !done) {
      _page = PageController(initialPage: session.index, viewportFraction: _fraction);
      _carousel = _buildCarousel(session);
      WidgetsBinding.instance.addPostFrameCallback((_) => page.dispose());
    } else if (!done && page.hasClients) {
      final current = page.page?.round();
      if (current != session.index) {
        unawaited(page.animateToPage(session.index, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic));
      }
    }
    _wasDone = done;
  }

  @override
  void dispose() {
    _autoScroll?.cancel();
    _gridScroll.dispose();
    _zoomed.dispose();
    _pinch.dispose();
    _snap.dispose();
    _session?.removeListener(_onSession);
    _session?.dispose();
    _page?.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          // Album counts changed; make the Albums tab show them.
          unawaited(ref.read(remoteAlbumProvider.notifier).refresh());
        }
      },
      child: FutureBuilder<SorterSession>(
        future: _loading,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Scaffold(
              appBar: AppBar(title: const Text('Album sorter')),
              body: Center(child: Text("Couldn't load your photos: ${snapshot.error}")),
            );
          }
          final session = snapshot.data;
          if (session == null) {
            return Scaffold(appBar: AppBar(title: const Text('Album sorter')), body: const Center(child: CircularProgressIndicator()));
          }
          if (session.total == 0) {
            return Scaffold(appBar: AppBar(title: const Text('Album sorter')), body: const Center(child: Text('No photos to sort')));
          }
          return ListenableBuilder(listenable: session, builder: (context, _) => _buildSession(context, session));
        },
      ),
    );
  }

  Widget _buildSession(BuildContext context, SorterSession s) {
    final multi = s.multiSelect;
    final title = multi
        ? 'Choose albums'
        : _reorder
        ? 'Drag albums to reorder'
        : s.isDone
        ? 'All done'
        : '${s.index + 1} / ${s.total}';

    return Scaffold(
      appBar: AppBar(
        leading: multi
            ? IconButton(icon: const Icon(Icons.close_rounded), tooltip: 'Cancel', onPressed: s.cancelMulti)
            : const CloseButton(),
        title: Text(title),
        actions: [
          if (multi)
            IconButton(
              icon: const Icon(Icons.check_rounded),
              tooltip: 'Confirm',
              onPressed: () {
                unawaited(HapticFeedback.mediumImpact());
                s.confirmMulti();
              },
            )
          else if (_reorder)
            TextButton(onPressed: () => setState(() => _reorder = false), child: const Text('Done'))
          else ...[
            IconButton(icon: const Icon(Icons.undo_rounded), tooltip: 'Undo', onPressed: s.canUndo ? s.undo : null),
            IconButton(
              icon: const Icon(Icons.swap_vert_rounded),
              tooltip: 'Reorder albums',
              onPressed: s.isDone ? null : () => setState(() => _reorder = true),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: s.isDone
            ? _DoneView(session: s)
            : Column(
                children: [
                  Expanded(flex: 5, child: _carousel!),
                  Expanded(flex: 4, child: _buildGrid(context, s)),
                ],
              ),
      ),
    );
  }

  Widget _buildCarousel(SorterSession session) {
    final page = _page!;
    return Stack(
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: _zoomed,
          builder: (context, zoomed, _) => PageView.builder(
          controller: page,
          physics: zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
          itemCount: session.total,
          onPageChanged: session.goTo,
          itemBuilder: (context, i) => AnimatedBuilder(
            animation: page,
            builder: (context, child) {
              var scale = 1.0;
              if (page.hasClients && page.position.haveDimensions) {
                scale = (1 - ((page.page ?? i.toDouble()) - i).abs() * 0.08).clamp(0.9, 1.0);
              }
              return Transform.scale(scale: scale, child: child);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: _SorterPhoto(index: i, session: session, zoomed: _zoomed, pager: page),
            ),
          ),
        ),
        ),
        Positioned(
          top: 16,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: ListenableBuilder(
                listenable: session,
                builder: (context, _) => AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  child: session.flash == null
                      ? const SizedBox.shrink(key: ValueKey('none'))
                      : _FlashChip(key: ValueKey(session.flashSerial), text: session.flash!),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ grid

  Widget _buildGrid(BuildContext context, SorterSession s) {
    final multi = s.multiSelect;
    final scheme = Theme.of(context).colorScheme;
    final albums = s.albums;
    final selected = s.currentId == null ? const <String>{} : s.selectedFor(s.currentId!);
    final spacing = _columns == 3 ? 8.0 : 6.0;

    // The first row never scrolls away and shares the width between its tiles.
    final actions = Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: SizedBox(
        height: 60,
        child: Row(
          children: [
            Expanded(
              child: _ActionTile(
                icon: Icons.add_rounded,
                label: 'New album',
                compact: 4,
                onTap: _reorder ? null : () => _newAlbum(s),
              ),
            ),
            if (s.trashEnabled) ...[
              SizedBox(width: spacing),
              Expanded(
                child: _ActionTile(
                  icon: Icons.delete_outline_rounded,
                  label: 'Trash',
                  color: scheme.error,
                  compact: 4,
                  onTap: multi || _reorder
                      ? null
                      : () {
                          unawaited(HapticFeedback.mediumImpact());
                          s.trash();
                        },
                ),
              ),
            ],
            SizedBox(width: spacing),
            Expanded(
              child: _ActionTile(
                icon: Icons.skip_next_rounded,
                label: 'Skip',
                compact: 4,
                onTap: multi || _reorder
                    ? null
                    : () {
                        unawaited(HapticFeedback.selectionClick());
                        s.skip();
                      },
              ),
            ),
          ],
        ),
      ),
    );

    final grid = GridView.builder(
      key: _gridKey,
      controller: _gridScroll,
      physics: _pinching ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: _columns,
        mainAxisSpacing: spacing,
        crossAxisSpacing: spacing,
        childAspectRatio: _columns == 3 ? 1.15 : 1,
      ),
      itemCount: albums.length,
      itemBuilder: (context, albumIndex) {
        final album = albums[albumIndex];
        final tile = _AlbumTile(
          key: ValueKey(album.id),
          album: album,
          compact: _columns,
          selected: selected.contains(album.id),
          onTap: _reorder
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  unawaited(s.tapAlbum(album.id));
                },
          onLongPress: _reorder
              ? null
              : () {
                  unawaited(HapticFeedback.mediumImpact());
                  unawaited(s.longPressAlbum(album.id));
                },
        );
        return _reorder ? _draggable(s, album, albumIndex, tile) : tile;
      },
    );

    return Column(
      children: [
        actions,
        Expanded(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _gridDown,
            onPointerMove: _gridMove,
            onPointerUp: _gridUp,
            onPointerCancel: _gridUp,
            child: ClipRect(
              child: ValueListenableBuilder<double>(
                valueListenable: _pinch,
                child: grid,
                builder: (context, scale, child) => Transform.scale(scale: scale, alignment: Alignment.topCenter, child: child),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _draggable(SorterSession s, SorterAlbum album, int index, Widget tile) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != album.id,
      onAcceptWithDetails: (details) {
        final from = s.albums.indexWhere((a) => a.id == details.data);
        if (from >= 0) {
          s.moveAlbum(from, index);
        }
      },
      builder: (context, candidates, _) => LongPressDraggable<String>(
        data: album.id,
        onDragStarted: () => unawaited(HapticFeedback.mediumImpact()),
        onDragUpdate: (details) {
          _dragY = details.globalPosition.dy;
          _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) => _scrollNearEdge());
        },
        onDragEnd: (_) => _stopAutoScroll(),
        onDraggableCanceled: (_, _) => _stopAutoScroll(),
        feedback: Material(
          color: Colors.transparent,
          child: SizedBox(width: 110, height: 96, child: Opacity(opacity: 0.92, child: tile)),
        ),
        childWhenDragging: Opacity(opacity: 0.25, child: tile),
        child: AnimatedScale(scale: candidates.isEmpty ? 1 : 0.92, duration: const Duration(milliseconds: 120), child: tile),
      ),
    );
  }

  /// While dragging near the top or bottom edge of the grid, scrolls it so albums further away can be reached.
  void _scrollNearEdge() {
    final box = _gridKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !_gridScroll.hasClients) {
      return;
    }
    const zone = 70.0;
    final top = box.localToGlobal(Offset.zero).dy;
    final bottom = top + box.size.height;
    var speed = 0.0;
    if (_dragY < top + zone) {
      speed = -((top + zone - _dragY) / zone).clamp(0.0, 1.0) * 14;
    } else if (_dragY > bottom - zone) {
      speed = ((_dragY - (bottom - zone)) / zone).clamp(0.0, 1.0) * 14;
    }
    if (speed != 0) {
      final position = _gridScroll.position;
      _gridScroll.jumpTo((position.pixels + speed).clamp(position.minScrollExtent, position.maxScrollExtent));
    }
  }

  void _stopAutoScroll() {
    _autoScroll?.cancel();
    _autoScroll = null;
  }

  Future<void> _newAlbum(SorterSession s) async {
    final name = await showDialog<String>(context: context, builder: (_) => const _NewAlbumDialog());
    if (name == null || name.trim().isEmpty || !mounted) {
      return;
    }
    unawaited(HapticFeedback.mediumImpact());
    await s.createAlbumAndPlace(name.trim());
  }
}

// ---------------------------------------------------------------------- carousel pieces

/// One photo in the carousel: pinch or double-tap to zoom, tap the play button on videos to play them in place, with
/// small pictures of the albums it is already in in the top-right corner and a red bin when it is marked for trashing.
class _SorterPhoto extends ConsumerStatefulWidget {
  final int index;
  final SorterSession session;
  final ValueNotifier<bool> zoomed;
  final PageController pager;

  const _SorterPhoto({required this.index, required this.session, required this.zoomed, required this.pager});

  @override
  ConsumerState<_SorterPhoto> createState() => _SorterPhotoState();
}

class _SorterPhotoState extends ConsumerState<_SorterPhoto> {
  bool _playing = false;

  String get _assetId => widget.session.ids[widget.index];

  @override
  Widget build(BuildContext context) {
    final assetId = _assetId;
    final session = widget.session;
    final asset = ref.watch(sorterAssetProvider(assetId)).valueOrNull;
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final active = session.index == widget.index;
        final trashed = session.isTrashed(assetId);
        if (!active && _playing) {
          _playing = false; // swiped away: the player is removed, which stops it
        }
        final isVideo = asset != null && asset.type == AssetType.video;
        return LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            final image = asset == null ? const SizedBox.shrink() : Center(child: FullImage(asset, size: size, fit: BoxFit.contain));
            return ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: scheme.surfaceContainerHighest),
                  if (asset != null && _playing)
                    _InlineVideo(asset: asset, image: image, isCurrent: active)
                  else if (asset != null)
                    ZoomablePhoto(
                      active: active,
                      pager: widget.pager,
                      onBlockPaging: (blocked) {
                        if (active || !blocked) {
                          widget.zoomed.value = blocked;
                        }
                      },
                      child: image,
                    ),
                  if (isVideo && !_playing)
                    Center(
                      child: IconButton.filled(
                        iconSize: 40,
                        style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                        icon: const Icon(Icons.play_arrow_rounded),
                        tooltip: 'Play video',
                        onPressed: () => setState(() => _playing = true),
                      ),
                    ),
                  if (isVideo && _playing)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: IconButton(
                        style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                        icon: const Icon(Icons.close_rounded),
                        tooltip: 'Stop video',
                        onPressed: () => setState(() => _playing = false),
                      ),
                    ),
                  if (trashed) IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: 0.5))),
                  Positioned(top: 10, right: 10, child: _AlbumBadges(session: session, assetId: assetId)),
                  if (trashed)
                    Center(
                      child: Tooltip(
                        message: 'Tap to take it out of the trash',
                        child: Material(
                          color: Colors.red,
                          shape: const CircleBorder(),
                          elevation: 6,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () {
                              unawaited(HapticFeedback.mediumImpact());
                              session.untrash(assetId);
                            },
                            child: const Padding(
                              padding: EdgeInsets.all(22),
                              child: Icon(Icons.delete_rounded, size: 52, color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (asset != null)
                    Positioned(
                      right: 12,
                      bottom: 10,
                      child: _FavoriteBubble(
                        favorite: session.isFavorite(assetId, asset.isFavorite),
                        onTap: () {
                          unawaited(HapticFeedback.selectionClick());
                          session.toggleFavorite(assetId, session.isFavorite(assetId, asset.isFavorite));
                        },
                      ),
                    ),
                  if (asset != null)
                    Positioned(
                      left: 12,
                      bottom: 10,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(10)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            child: Text(
                              DateFormat.yMMMd().format(asset.createdAt.toLocal()),
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _FavoriteBubble extends StatelessWidget {
  final bool favorite;
  final VoidCallback onTap;

  const _FavoriteBubble({required this.favorite, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(
            favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            size: 26,
            color: favorite ? Colors.redAccent : Colors.white,
          ),
        ),
      ),
    );
  }
}

/// The upstream video player, with a tap to pause/resume and a play button while paused.
class _InlineVideo extends ConsumerWidget {
  final BaseAsset asset;
  final Widget image;
  final bool isCurrent;

  const _InlineVideo({required this.asset, required this.image, required this.isCurrent});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(videoPlayerProvider(asset.id).select((v) => v.status));
    final notifier = ref.read(videoPlayerProvider(asset.id).notifier);
    final playing = status == VideoPlaybackStatus.playing || status == VideoPlaybackStatus.buffering;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => unawaited(playing ? notifier.pause() : notifier.play()),
      child: Stack(
        fit: StackFit.expand,
        children: [
          NativeVideoViewer(asset: asset, image: image, isCurrent: isCurrent, loopOverride: false),
          if (!playing)
            const Center(child: Icon(Icons.play_circle_fill_rounded, size: 64, color: Colors.white70)),
        ],
      ),
    );
  }
}

class _AlbumBadges extends StatelessWidget {
  final SorterSession session;
  final String assetId;

  const _AlbumBadges({required this.session, required this.assetId});

  @override
  Widget build(BuildContext context) {
    final inAlbums = session.membershipOf(assetId);
    final albums = session.albums.where((a) => inAlbums.contains(a.id)).toList();
    if (albums.isEmpty) {
      return const SizedBox.shrink();
    }
    const maxShown = 4;
    final extra = albums.length - maxShown;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final album in albums.take(maxShown))
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Tooltip(
              message: album.name,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                child: ClipOval(child: _AlbumCover(assetId: album.coverAssetId)),
              ),
            ),
          ),
        if (extra > 0)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: DecoratedBox(
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(15)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text('+$extra', style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
          ),
      ],
    );
  }
}

class _FlashChip extends StatelessWidget {
  final String text;

  const _FlashChip({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.inverseSurface,
      borderRadius: BorderRadius.circular(20),
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Text(text, style: TextStyle(color: scheme.onInverseSurface, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _DoneView extends StatelessWidget {
  final SorterSession session;

  const _DoneView({required this.session});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.celebration_rounded, size: 72, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 16),
          Text('All done!', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text('${session.sortedCount} photos sorted'),
          const SizedBox(height: 24),
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
          TextButton(onPressed: session.canUndo ? session.undo : null, child: const Text('Undo last')),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------- grid pieces

/// An album's picture (or a placeholder if it has none).
class _AlbumCover extends ConsumerWidget {
  final String? assetId;

  const _AlbumCover({required this.assetId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final id = assetId;
    if (id == null) {
      return ColoredBox(color: scheme.surfaceContainerHighest, child: const Center(child: Icon(Icons.photo_album_outlined)));
    }
    final asset = ref.watch(sorterAssetProvider(id)).valueOrNull;
    return ColoredBox(color: scheme.surfaceContainerHighest, child: Thumbnail.fromAsset(asset: asset));
  }
}

class _AlbumTile extends StatelessWidget {
  final SorterAlbum album;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final int compact;

  const _AlbumTile({
    super.key,
    required this.album,
    required this.selected,
    this.compact = 3,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      color: scheme.surfaceContainerHighest,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _AlbumCover(assetId: album.coverAssetId),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.center,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black87],
                ),
              ),
            ),
            Positioned(
              left: 6,
              right: 6,
              bottom: 4,
              child: Text(
                album.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white, fontSize: compact == 3 ? 12 : compact == 4 ? 10.5 : 9.5, fontWeight: FontWeight.w600),
              ),
            ),
            if (selected) ...[
              ColoredBox(color: scheme.primary.withValues(alpha: 0.35)),
              Positioned(
                top: 5,
                right: 5,
                child: CircleAvatar(
                  radius: compact == 3 ? 11 : 9,
                  backgroundColor: scheme.primary,
                  child: Icon(Icons.check_rounded, size: compact == 3 ? 15 : 12, color: scheme.onPrimary),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? color;
  final VoidCallback? onTap;
  final int compact;

  const _ActionTile({required this.icon, required this.label, this.color, this.compact = 3, this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = (color ?? scheme.primary).withValues(alpha: onTap == null ? 0.35 : 1);
    return Material(
      borderRadius: BorderRadius.circular(14),
      color: scheme.surfaceContainerHigh,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: compact == 3 ? 30 : compact == 4 ? 26 : 22, color: tint),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(color: tint, fontWeight: FontWeight.w600, fontSize: compact == 3 ? 12 : compact == 4 ? 10.5 : 9.5)),
          ],
        ),
      ),
    );
  }
}

class _NewAlbumDialog extends StatefulWidget {
  const _NewAlbumDialog();

  @override
  State<_NewAlbumDialog> createState() => _NewAlbumDialogState();
}

class _NewAlbumDialogState extends State<_NewAlbumDialog> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New album'),
      content: TextField(
        controller: _name,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Album name'),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(context).pop(_name.text), child: const Text('Create')),
      ],
    );
  }
}
