import 'package:flutter/material.dart';

/// The carousel's [PageController], which also knows which page it is at rest on *or on its way to*.
///
/// A swipe settles with an animation. If the next swipe starts while that animation is still running, "the current
/// page" taken from the pixel position is the page being left, not the one arriving, so the new swipe would settle
/// back onto the page that was just coming in and look like it did nothing. [restingPage] is the destination of the
/// running settle instead, so every swipe is measured from where the carousel is heading and can start at any moment.
class SorterPageController extends PageController {
  SorterPageController({super.initialPage, super.viewportFraction});

  int? _settlingOn;

  double get _extent => position.viewportDimension * viewportFraction;

  /// The page the carousel is resting on, or the page the running settle animation will rest on.
  int get restingPage => _settlingOn ?? (page ?? initialPage.toDouble()).round();

  /// Follows a finger: moves the carousel by [dx] and cancels any running settle (the finger now owns it).
  void dragBy(double dx) {
    _settlingOn = null;
    position.jumpTo((position.pixels - dx).clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  /// Animates to [target] (clamped to the existing pages).
  Future<void> settleOn(
    int target, {
    Duration duration = const Duration(milliseconds: 260),
    Curve curve = Curves.easeOutCubic,
  }) async {
    if (!hasClients) {
      return;
    }
    final extent = _extent;
    final pixels = (target * extent).clamp(position.minScrollExtent, position.maxScrollExtent);
    final destination = (pixels / extent).round();
    _settlingOn = destination;
    await position.animateTo(pixels, duration: duration, curve: curve);
    if (_settlingOn == destination) {
      _settlingOn = null;
    }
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
