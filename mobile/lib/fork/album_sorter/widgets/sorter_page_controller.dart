import 'package:flutter/material.dart';

/// The carousel's [PageController], which settles by itself and also knows which page it is at rest on *or on its
/// way to*.
///
/// Two things matter for swiping quickly:
/// * The settle is driven here, one `jumpTo` per frame, not with `ScrollPosition.animateTo`. Flutter marks a position
///   running such an animation as "ignore pointer", which turns every touch on the carousel off until it stops: the
///   photo that was just swiped could not be swiped again until it came to rest.
/// * [restingPage] is the destination of a running settle. A swipe that starts mid-settle is measured from there; taken
///   from the pixel position it would count the half-arrived page as the one being left and settle back onto it.
class SorterPageController extends PageController {
  SorterPageController({required TickerProvider vsync, super.initialPage, super.viewportFraction})
    : _settle = AnimationController(vsync: vsync) {
    _settle
      ..addListener(() {
        if (hasClients && _settling != null) {
          position.jumpTo(_settling!.evaluate(_settle));
        }
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _settlingOn = null;
          _settling = null;
        }
      });
  }

  final AnimationController _settle;
  Animatable<double>? _settling;
  int? _settlingOn;

  double get _extent => position.viewportDimension * viewportFraction;

  /// The page the carousel is resting on, or the page the running settle will rest on.
  int get restingPage => _settlingOn ?? (page ?? initialPage.toDouble()).round();

  void _cancelSettle() {
    _settle.stop();
    _settlingOn = null;
    _settling = null;
  }

  /// Follows a finger: moves the carousel by [dx] and cancels any running settle (the finger now owns it).
  void dragBy(double dx) {
    _cancelSettle();
    position.jumpTo((position.pixels - dx).clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  /// Animates to [target] (clamped to the existing pages), replacing any running settle.
  Future<void> settleOn(
    int target, {
    Duration duration = const Duration(milliseconds: 260),
    Curve curve = Curves.easeOutCubic,
  }) {
    if (!hasClients) {
      return Future.value();
    }
    _cancelSettle();
    final extent = _extent;
    final pixels = (target * extent).clamp(position.minScrollExtent, position.maxScrollExtent);
    _settlingOn = (pixels / extent).round();
    _settling = Tween<double>(begin: position.pixels, end: pixels).chain(CurveTween(curve: curve));
    _settle.duration = duration;
    return _settle.forward(from: 0);
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  /// The page to settle on when a drag that began on [startPage] is released: one page on for a flick or a long
  /// enough drag in that direction, otherwise back to [startPage]. A drag that already went further keeps going.
  int releaseTarget({required int startPage, required double dragDx, required double velocityX}) {
    final extent = _extent;
    final shown = (position.pixels / extent).round();
    if (velocityX < -600 || dragDx < -extent * 0.15) {
      return shown > startPage ? shown : startPage + 1;
    }
    if (velocityX > 600 || dragDx > extent * 0.15) {
      return shown < startPage ? shown : startPage - 1;
    }
    return startPage;
  }
}
