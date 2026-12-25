import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:immich_mobile/fork/touch_guard/touch_guard.dart'; // FORK(touch-guard)

part 'timeline_drag_region.freezed.dart';

class TimelineDragRegion extends StatefulWidget {
  final Widget child;

  final void Function(TimelineAssetIndex valueKey)? onStart;
  final void Function(TimelineAssetIndex valueKey)? onAssetEnter;
  final void Function()? onEnd;
  final void Function()? onScrollStart;
  final void Function(ScrollDirection direction)? onScroll;

  const TimelineDragRegion({
    super.key,
    required this.child,
    this.onStart,
    this.onAssetEnter,
    this.onEnd,
    this.onScrollStart,
    this.onScroll,
  });

  @override
  State createState() => _TimelineDragRegionState();
}

class _TimelineDragRegionState extends State<TimelineDragRegion> {
  late TimelineAssetIndex? assetUnderPointer;
  late TimelineAssetIndex? anchorAsset;

  // Scroll related state
  static const double scrollOffset = 0.10;
  double? topScrollOffset;
  double? bottomScrollOffset;
  Timer? scrollTimer;
  late bool scrollNotified;

  /// FORK(touch-guard): where the finger is, so the selection follows the auto-scroll even while the finger rests
  Offset? _lastGlobal;

  @override
  void initState() {
    super.initState();
    assetUnderPointer = null;
    anchorAsset = null;
    scrollNotified = false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    topScrollOffset = null;
    bottomScrollOffset = null;
  }

  @override
  void dispose() {
    scrollTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      gestures: {
        _CustomLongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<_CustomLongPressGestureRecognizer>(
          () => _CustomLongPressGestureRecognizer(),
          _registerCallbacks,
        ),
      },
      child: widget.child,
    );
  }

  void _registerCallbacks(_CustomLongPressGestureRecognizer recognizer) {
    recognizer.onLongPressMoveUpdate = (details) => _onLongPressMove(details);
    recognizer.onLongPressStart = (details) => _onLongPressStart(details);
    recognizer.onLongPressUp = _onLongPressEnd;
    // FORK(touch-guard): the system taking the touch (edge swipe, palm rejection) cancels instead of releasing; end the drag then too
    recognizer.onLongPressCancel = _onLongPressEnd;
  }

  TimelineAssetIndex? _getValueKeyAtPosition(Offset position) {
    final box = context.findAncestorRenderObjectOfType<RenderBox>();
    if (box == null) {
      return null;
    }

    final hitTestResult = BoxHitTestResult();
    final local = box.globalToLocal(position);
    if (box.hitTest(hitTestResult, position: local)) {
      final hit = (hitTestResult.path.firstWhereOrNull((hit) => hit.target is _TimelineAssetIndexProxy)?.target
              as _TimelineAssetIndexProxy?)
          ?.index;
      if (hit != null) {
        return hit;
      }
    }
    // FORK(touch-guard): overlays (the scrubber at the right edge, the bottom bar) swallow the hit test, so the tile
    // under the finger was "nothing" and the selection froze. Look the tile up by its position instead.
    return _findByPosition(position);
  }

  TimelineAssetIndex? _findByPosition(Offset global) {
    final root = context.findRenderObject();
    if (root == null) {
      return null;
    }
    TimelineAssetIndex? found;
    void visit(RenderObject object) {
      if (found != null) {
        return;
      }
      if (object is _TimelineAssetIndexProxy) {
        if (object.attached && object.hasSize) {
          final rect = MatrixUtils.transformRect(object.getTransformTo(null), Offset.zero & object.size);
          if (rect.contains(global)) {
            found = object.index;
          }
        }
        return;
      }
      object.visitChildren(visit);
    }

    root.visitChildren(visit);
    return found;
  }

  void _onLongPressStart(LongPressStartDetails event) {
    /// Calculate widget height and scroll offset when long press starting instead of in [initState]
    /// or [didChangeDependencies] as the grid might still be rendering into view to get the actual size
    final height = context.size?.height;
    if (height != null && (topScrollOffset == null || bottomScrollOffset == null)) {
      topScrollOffset = height * scrollOffset;
      bottomScrollOffset = height - topScrollOffset!;
    }

    final initialHit = _getValueKeyAtPosition(event.globalPosition);
    anchorAsset = initialHit;
    if (initialHit == null) {
      return;
    }

    if (anchorAsset != null) {
      widget.onStart?.call(anchorAsset!);
    }
  }

  void _onLongPressEnd() {
    scrollNotified = false;
    scrollTimer?.cancel();
    scrollTimer = null; // FORK(touch-guard): a cancelled timer left in place stopped auto-scroll in every later drag
    assetUnderPointer = null;
    anchorAsset = null;
    _lastGlobal = null;
    TouchEdgeGuard.release(); // FORK(touch-guard)
    widget.onEnd?.call();
  }

  void _onLongPressMove(LongPressMoveUpdateDetails event) {
    if (anchorAsset == null) {
      return;
    }
    if (topScrollOffset == null || bottomScrollOffset == null) {
      return;
    }

    final currentDy = event.localPosition.dy;
    _lastGlobal = event.globalPosition;
    TouchEdgeGuard.follow(event.globalPosition.dy); // FORK(touch-guard)

    if (currentDy > bottomScrollOffset!) {
      scrollTimer ??= Timer.periodic(
        const Duration(milliseconds: 50),
        (_) {
          widget.onScroll?.call(ScrollDirection.forward);
          _selectUnderFinger(); // FORK(touch-guard)
        },
      );
    } else if (currentDy < topScrollOffset!) {
      scrollTimer ??= Timer.periodic(
        const Duration(milliseconds: 50),
        (_) {
          widget.onScroll?.call(ScrollDirection.reverse);
          _selectUnderFinger(); // FORK(touch-guard)
        },
      );
    } else {
      scrollTimer?.cancel();
      scrollTimer = null;
    }

    _enterAssetAt(event.globalPosition);
  }

  /// FORK(touch-guard): while the grid auto-scrolls under a resting finger no move events arrive, so the tile under
  /// the finger is looked up again on every scroll tick.
  void _selectUnderFinger() {
    final at = _lastGlobal;
    if (at != null && mounted) {
      _enterAssetAt(at);
    }
  }

  void _enterAssetAt(Offset globalPosition) {
    final currentlyTouchingAsset = _getValueKeyAtPosition(globalPosition);
    if (currentlyTouchingAsset == null) {
      return;
    }

    if (assetUnderPointer != currentlyTouchingAsset) {
      if (!scrollNotified) {
        scrollNotified = true;
        widget.onScrollStart?.call();
      }

      widget.onAssetEnter?.call(currentlyTouchingAsset);
      assetUnderPointer = currentlyTouchingAsset;
    }
  }
}

class _CustomLongPressGestureRecognizer extends LongPressGestureRecognizer {
  @override
  void rejectGesture(int pointer) {
    acceptGesture(pointer);
  }
}

class TimelineAssetIndexWrapper extends SingleChildRenderObjectWidget {
  final int assetIndex;
  final int segmentIndex;

  const TimelineAssetIndexWrapper({
    required Widget super.child,
    required this.assetIndex,
    required this.segmentIndex,
    super.key,
  });

  @override
  // ignore: library_private_types_in_public_api
  _TimelineAssetIndexProxy createRenderObject(BuildContext context) {
    return _TimelineAssetIndexProxy(
      index: TimelineAssetIndex(assetIndex: assetIndex, segmentIndex: segmentIndex),
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    // ignore: library_private_types_in_public_api
    _TimelineAssetIndexProxy renderObject,
  ) {
    renderObject.index = TimelineAssetIndex(assetIndex: assetIndex, segmentIndex: segmentIndex);
  }
}

class _TimelineAssetIndexProxy extends RenderProxyBox {
  TimelineAssetIndex index;

  _TimelineAssetIndexProxy({required this.index});
}

@freezed
abstract class TimelineAssetIndex with _$TimelineAssetIndex {
  const factory TimelineAssetIndex({required int assetIndex, required int segmentIndex}) = _TimelineAssetIndex;
}
