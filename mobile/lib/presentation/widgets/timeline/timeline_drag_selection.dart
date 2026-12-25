import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/touch_guard/touch_guard.dart'; // FORK(touch-guard)
import 'package:immich_mobile/presentation/widgets/timeline/timeline.state.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline_drag_region.dart';
import 'package:immich_mobile/providers/infrastructure/readonly_mode.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/timeline/multiselect.provider.dart';

/// Listens to long hold drags on a timeline [ScrollView] and handles multi-select scenarios with automated scrolling
class TimelineDragSelection extends ConsumerStatefulWidget {
  const TimelineDragSelection({super.key, required this.builder});

  final Widget Function(ScrollPhysics? physics) builder;

  @override
  ConsumerState createState() => _TimelineDragSelectionState();
}

class _TimelineDragSelectionState extends ConsumerState<TimelineDragSelection> {
  bool _dragging = false;
  TimelineAssetIndex? _dragAnchorIndex;
  final Set<BaseAsset> _draggedAssets = HashSet();
  ScrollPhysics? _scrollPhysics;

  void _setDragStartIndex(TimelineAssetIndex index) {
    setState(() {
      _scrollPhysics = const ClampingScrollPhysics();
      _dragAnchorIndex = index;
      _dragging = true;
    });
    timelineDragActive.value = true; // FORK(touch-guard): no pinch-zoom during a drag
  }

  void _stopDrag() {
    timelineDragActive.value = false; // FORK(touch-guard)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Update the physics post frame to prevent sudden change in physics on iOS.
      if (mounted) {
        setState(() {
          _scrollPhysics = null;
        });
      }
    });
    setState(() {
      _dragging = false;
      _draggedAssets.clear();
    });
    final timelineState = ref.read(timelineStateProvider.notifier);
    Future.delayed(const Duration(milliseconds: 300), () {
      timelineState.setScrolling(false);
    });
  }

  /// FORK(touch-guard): moves by exactly the pixels this frame asks for (no animation queue), so the speed is smooth
  void _dragScroll(double delta) {
    final scrollController = PrimaryScrollController.of(context);
    if (!scrollController.hasClients) {
      return;
    }
    final position = scrollController.position;
    final target = (position.pixels + delta).clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target != position.pixels) {
      scrollController.jumpTo(target);
    }
  }

  int _dragGeneration = 0;

  Future<void> _handleDragAssetEnter(TimelineAssetIndex index) async {
    if (_dragAnchorIndex == null || !_dragging) {
      return;
    }

    final timelineService = ref.read(timelineServiceProvider);
    final dragAnchorIndex = _dragAnchorIndex!;

    final startIndex = math.min(dragAnchorIndex.assetIndex, index.assetIndex);
    final endIndex = math.max(dragAnchorIndex.assetIndex, index.assetIndex);
    final count = endIndex - startIndex + 1;
    final generation = ++_dragGeneration;

    // FORK(touch-guard): a range outside the loaded window used to be ignored (the selection froze); load it instead.
    final List<BaseAsset> range;
    if (timelineService.hasRange(startIndex, count)) {
      range = timelineService.getAssets(startIndex, count);
    } else {
      range = await timelineService.loadAssets(startIndex, count);
      if (!mounted || !_dragging || generation != _dragGeneration) {
        return; // a newer position replaced this one
      }
    }

    final next = range.toSet();
    final remove = _draggedAssets.difference(next);
    final add = next.difference(_draggedAssets);
    ref.read(multiSelectProvider.notifier).applyDragSelection(remove: remove, add: add);
    _draggedAssets
      ..removeAll(remove)
      ..addAll(add);
  }

  @override
  void dispose() {
    timelineDragActive.value = false; // FORK(touch-guard)
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isReadonlyModeEnabled = ref.watch(readonlyModeProvider);

    return TimelineDragRegion(
      onStart: !isReadonlyModeEnabled ? _setDragStartIndex : null,
      onAssetEnter: (index) => unawaited(_handleDragAssetEnter(index)),
      onEnd: !isReadonlyModeEnabled ? _stopDrag : null,
      onScroll: _dragScroll,
      onScrollStart: () {
        // Minimize the bottom sheet when drag selection starts
        // TODO(agg23): When isReadonlyModeEnabled, onEnd has not been set, so there is never a trailing setScrolling(false), sticking to isInteracting until the next interaction
        ref.read(timelineStateProvider.notifier).setScrolling(true);
      },
      child: widget.builder(_scrollPhysics),
    );
  }
}
