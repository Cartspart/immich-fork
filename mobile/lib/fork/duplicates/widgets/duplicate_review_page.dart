import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart' show TimelineOrigin;
import 'package:immich_mobile/fork/diagnostics/fork_diagnostics.dart';
import 'package:immich_mobile/fork/duplicates/widgets/duplicate_pill.dart';
import 'package:immich_mobile/fork/duplicates/data/duplicate_service.dart';
import 'package:immich_mobile/fork/duplicates/logic/duplicate_logic.dart';
import 'package:immich_mobile/fork/duplicates/model/duplicate_models.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_viewer.page.dart' show AssetViewer;
import 'package:immich_mobile/presentation/widgets/images/full_image.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart' show timelineFactoryProvider;
import 'package:immich_mobile/routing/router.dart';
import 'package:intl/intl.dart';

// FORK(duplicates): review the server's duplicate groups one by one, comparing two photos at once.

final _dupAssetProvider = FutureProvider.autoDispose.family<RemoteAsset?, String>(
  (ref, id) => ref.watch(driftProvider).remoteAssetRepository.get(id),
);

class DuplicateReviewPage extends ConsumerStatefulWidget {
  const DuplicateReviewPage({super.key});

  @override
  ConsumerState<DuplicateReviewPage> createState() => _DuplicateReviewPageState();
}

class _DuplicateReviewPageState extends ConsumerState<DuplicateReviewPage> {
  static const _service = DuplicateService();

  List<DupGroup> _groups = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  int _index = 0;
  final Map<String, Map<String, DupChoice>> _choices = {};
  int _left = 0;
  int _right = 1;
  bool _nextIsRight = true;
  bool _linkZoom = true;
  bool? _stacked; // null: decide from the screen orientation
  final _ctrlA = TransformationController();
  final _ctrlB = TransformationController();
  int _handled = 0;
  static const _undoWindow = Duration(seconds: 7);
  // Groups whose photos are trashed but which the server has not been told about yet (Undo still possible).
  final Map<String, Timer> _pending = {};

  void _flush(String duplicateId) {
    _pending.remove(duplicateId)?.cancel();
    unawaited(_service.dismiss(duplicateId).catchError((_) {}));
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final id in _pending.keys.toList()) {
      _flush(id); // leaving the screen ends the Undo window
    }
    _ctrlA.dispose();
    _ctrlB.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final groups = await _service.fetchGroups();
      if (!mounted) return;
      setState(() {
        _groups = groups;
        _index = 0;
        _loading = false;
      });
      _enterGroup();
    } catch (e) {
      ForkDiagnostics.event('duplicates', 'load failed');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  DupGroup? get _group => _index < _groups.length ? _groups[_index] : null;

  Map<String, DupChoice> get _groupChoices {
    final g = _group!;
    return _choices.putIfAbsent(g.duplicateId, () => initialChoices(g));
  }

  void _enterGroup() {
    _left = 0;
    _right = 1;
    _nextIsRight = true;
    _resetZoom();
  }

  void _resetZoom() {
    _ctrlA.value = Matrix4.identity();
    _ctrlB.value = Matrix4.identity();
  }

  void _go(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= _groups.length) return;
    setState(() => _index = next);
    _enterGroup();
  }

  void _pick(int i) {
    setState(() {
      if (_nextIsRight) {
        _right = i == _left ? _right : i;
      } else {
        _left = i == _right ? _left : i;
      }
      _nextIsRight = !_nextIsRight;
    });
    _resetZoom();
  }

  Future<void> _openViewer(DupAsset a) async {
    final asset = await ref.read(driftProvider).remoteAssetRepository.get(a.id);
    if (asset == null || !mounted) return;
    final timelineService = ref.read(timelineFactoryProvider).fromAssets([asset], TimelineOrigin.main);
    AssetViewer.setAsset(ref, asset);
    try {
      await ref.read(appRouterProvider).push(AssetViewerRoute(initialIndex: 0, timelineService: timelineService));
    } finally {
      timelineService.dispose();
    }
    if (!mounted) return;
    // The viewer has every normal action (favourite, trash, share...). If the photo was trashed there, take it out.
    final after = await ref.read(driftProvider).remoteAssetRepository.get(a.id);
    if (!mounted) return;
    if (after == null || after.deletedAt != null) _dropAsset(a.id);
  }

  void _dropAsset(String id) {
    final g = _group;
    if (g == null) return;
    final rest = g.assets.where((a) => a.id != id).toList();
    setState(() {
      if (rest.length < 2) {
        // A single photo is no longer a duplicate: let the server forget the group.
        unawaited(_service.dismiss(g.duplicateId).catchError((_) {}));
        _groups = [..._groups]..removeAt(_index);
        if (_index >= _groups.length) _index = _groups.isEmpty ? 0 : _groups.length - 1;
      } else {
        _groups = [..._groups]..[_index] = DupGroup(duplicateId: g.duplicateId, assets: rest, suggestedKeep: g.suggestedKeep);
        _choices.remove(g.duplicateId);
      }
    });
    if (_group != null) _enterGroup();
  }

  /// Undo: the group goes back where it was (same position, same choices) so the arrows reach it again.
  void _reinstate(DupGroup g, int at, Map<String, DupChoice> choices) {
    // Cancelled before the server was told: the group is still a duplicate group over there.
    _pending.remove(g.duplicateId)?.cancel();
    if (!mounted || _groups.any((x) => x.duplicateId == g.duplicateId)) return;
    final pos = at.clamp(0, _groups.length);
    setState(() {
      _groups = [..._groups]..insert(pos, g);
      _choices[g.duplicateId] = Map.of(choices);
      _index = pos;
      if (_handled > 0) _handled--;
    });
    _enterGroup();
    ForkDiagnostics.event('duplicates', 'undo: group restored');
  }

  Future<void> _apply() async {
    final g = _group;
    if (g == null || _busy) return;
    final choices = _groupChoices;
    final trashIds = [for (final e in choices.entries) if (e.value == DupChoice.delete) e.key];
    if (trashIds.length == g.assets.length) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Delete every photo in this group?'),
          content: const Text('They will be moved to the trash, where you can still restore them.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete all')),
          ],
        ),
      );
      if (ok != true) return;
    }
    final removedAt = _index;
    setState(() => _busy = true);
    try {
      final assetService = ref.read(assetServiceProvider);
      if (trashIds.isNotEmpty) await assetService.trash(trashIds);
      if (trashIds.isEmpty) {
        await _service.dismiss(g.duplicateId);
      } else {
        // The server cannot bring a dismissed group back, so tell it only once the Undo window has passed.
        _pending[g.duplicateId] = Timer(_undoWindow, () => _flush(g.duplicateId));
      }
      if (!mounted) return;
      ForkDiagnostics.event('duplicates', 'resolved group, trashed ${trashIds.length}');
      _handled++;
      setState(() {
        _groups = [..._groups]..removeAt(_index);
        _choices.remove(g.duplicateId);
        if (_index >= _groups.length) _index = _groups.isEmpty ? 0 : _groups.length - 1;
      });
      if (_group != null) _enterGroup();
      if (trashIds.isNotEmpty) {
        // The same small click-through pill as in the viewer, with Undo and a tappable "trash".
        final router = ref.read(appRouterProvider);
        DuplicatePill.show(
          Overlay.of(context),
          message: 'Moved ${trashIds.length} to trash',
          linkWord: 'trash',
          undoLabel: 'Undo',
          onOpenTrash: () => unawaited(router.push(TrashRoute())),
          onUndo: () async {
            await assetService.restoreTrash(trashIds);
            _reinstate(g, removedAt, choices);
          },
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not apply: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final stacked = _stacked ?? portrait;
    final g = _group;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Duplicates'),
        actions: [
          if (g != null) ...[
            IconButton(
              tooltip: _linkZoom ? 'Zoom is linked' : 'Zoom is separate',
              icon: Icon(_linkZoom ? Icons.link_rounded : Icons.link_off_rounded),
              onPressed: () {
                setState(() => _linkZoom = !_linkZoom);
                _resetZoom();
              },
            ),
            IconButton(
              tooltip: stacked ? 'Show side by side' : 'Show stacked',
              icon: Icon(stacked ? Icons.view_column_rounded : Icons.view_agenda_rounded),
              onPressed: () => setState(() => _stacked = !stacked),
            ),
            IconButton(tooltip: 'Reset zoom', icon: const Icon(Icons.zoom_out_map_rounded), onPressed: _resetZoom),
          ],
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _Message(
              icon: Icons.error_outline_rounded,
              text: 'Could not load duplicates.\n$_error',
              action: FilledButton(onPressed: _load, child: const Text('Try again')),
            )
          : g == null
          ? _Message(
              icon: Icons.check_circle_outline_rounded,
              text: _handled > 0 ? 'All done. Nothing left to review.' : 'No duplicates found on the server.',
              action: OutlinedButton(onPressed: _load, child: const Text('Check again')),
            )
          : SafeArea(
              child: Column(
                children: [
                  Expanded(child: _compare(g, stacked)),
                  if (g.assets.length > 2) _strip(g, scheme),
                  _bottomBar(g),
                ],
              ),
            ),
    );
  }

  Widget _compare(DupGroup g, bool stacked) {
    final l = g.assets[_left.clamp(0, g.assets.length - 1)];
    final r = g.assets[_right.clamp(0, g.assets.length - 1)];
    final hint = compareHint(l, r);
    final panes = [
      Expanded(child: _pane(l, _ctrlA, 'Left')),
      SizedBox(width: stacked ? 0 : 6, height: stacked ? 6 : 0),
      Expanded(child: _pane(r, _linkZoom ? _ctrlA : _ctrlB, 'Right')),
    ];
    return Column(
      children: [
        // The count lives here, not in the app bar, where the buttons used to cut it off.
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            'Group ${_index + 1} of ${_groups.length}${hint.isEmpty ? '' : '  ·  $hint'}',
            style: Theme.of(context).textTheme.labelLarge,
            textAlign: TextAlign.center,
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: stacked ? Column(children: panes) : Row(children: panes),
          ),
        ),
      ],
    );
  }

  Widget _pane(DupAsset a, TransformationController ctrl, String side) {
    final scheme = Theme.of(context).colorScheme;
    final choice = _groupChoices[a.id] ?? DupChoice.keep;
    final keep = choice == DupChoice.keep;
    final asset = ref.watch(_dupAssetProvider(a.id)).valueOrNull;
    final date = a.date == null ? '?' : DateFormat.yMMMd().add_jm().format(a.date!.toLocal());
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: keep ? scheme.primary : scheme.error, width: 2),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(
                color: Colors.black,
                child: asset == null
                    ? const Center(child: Text('Not synced to this phone yet', style: TextStyle(color: Colors.white70)))
                    : _ZoomPane(asset: asset, controller: ctrl),
              ),
            ),
            Container(
              color: scheme.surfaceContainerHigh,
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                      if (a.isFavorite) const Icon(Icons.favorite_rounded, size: 14),
                      InkWell(
                        onTap: () => _openViewer(a),
                        child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.open_in_full_rounded, size: 18)),
                      ),
                    ],
                  ),
                  Text(
                    '$date\n${sizeText(a.fileSize)}${a.width != null ? ' · ${a.width}×${a.height}' : ''}${a.camera != null ? '\n${a.camera}' : ''}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<DupChoice>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                      segments: const [
                        ButtonSegment(value: DupChoice.keep, label: Text('Keep')),
                        ButtonSegment(value: DupChoice.delete, label: Text('Delete')),
                      ],
                      selected: {choice},
                      onSelectionChanged: (s) => setState(() => _groupChoices[a.id] = s.first),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _strip(DupGroup g, ColorScheme scheme) {
    return SizedBox(
      height: 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        itemCount: g.assets.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final a = g.assets[i];
          final shown = i == _left || i == _right;
          final keep = (_groupChoices[a.id] ?? DupChoice.keep) == DupChoice.keep;
          final asset = ref.watch(_dupAssetProvider(a.id)).valueOrNull;
          return GestureDetector(
            onTap: () => _pick(i),
            child: Container(
              width: 52,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: keep ? scheme.primary : scheme.error, width: shown ? 3 : 1),
              ),
              child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Thumbnail.fromAsset(asset: asset)),
            ),
          );
        },
      ),
    );
  }

  Widget _bottomBar(DupGroup g) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
      child: Row(
        children: [
          IconButton(tooltip: 'Previous', onPressed: _index > 0 ? () => _go(-1) : null, icon: const Icon(Icons.chevron_left_rounded)),
          IconButton(tooltip: 'Skip', onPressed: _index < _groups.length - 1 ? () => _go(1) : null, icon: const Icon(Icons.chevron_right_rounded)),
          const SizedBox(width: 4),
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : _apply,
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text('${applyLabel(_groupChoices)} & next'),
            ),
          ),
        ],
      ),
    );
  }
}

/// A photo that zooms with pinch and double tap.
class _ZoomPane extends StatelessWidget {
  final RemoteAsset asset;
  final TransformationController controller;

  const _ZoomPane({required this.asset, required this.controller});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        Offset tap = Offset.zero;
        return GestureDetector(
          onDoubleTapDown: (d) => tap = d.localPosition,
          onDoubleTap: () {
            if (controller.value.getMaxScaleOnAxis() > 1.05) {
              controller.value = Matrix4.identity();
            } else {
              controller.value = Matrix4.diagonal3Values(3, 3, 1)..setTranslationRaw(-tap.dx * 2, -tap.dy * 2, 0);
            }
          },
          child: InteractiveViewer(
            transformationController: controller,
            minScale: 1,
            maxScale: 10,
            child: SizedBox.expand(child: FullImage(asset, size: size, fit: BoxFit.contain)),
          ),
        );
      },
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget action;

  const _Message({required this.icon, required this.text, required this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            action,
          ],
        ),
      ),
    );
  }
}
