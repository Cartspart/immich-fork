import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

// FORK(touch-guard): steadier touch handling on the photo grid. See FORK_CHANGES.md ("touch-guard").

/// True while a hold-and-drag selection is running. The pinch-to-zoom of the grid ignores input meanwhile.
final ValueNotifier<bool> timelineDragActive = ValueNotifier<bool>(false);

/// Whether a scale update may change the grid's column count: needs two fingers, and no drag selection under way
/// (a stray second touch, e.g. a palm, used to zoom the grid out in the middle of a drag).
bool pinchMayZoom({required int pointerCount, required bool dragging}) => pointerCount >= 2 && !dragging;

/// Slowest auto-scroll while dragging a selection (finger just inside the edge zone), in px/s.
const double kDragScrollMinSpeed = 60;

/// Fastest auto-scroll (finger at the very edge of the screen), in px/s.
const double kDragScrollMaxSpeed = 2400;

/// Auto-scroll speed (px/s, positive = down, negative = up) for a finger at [y] in a view of [height].
///
/// Nothing happens in the middle. Inside the top/bottom [zone] (a fraction of the height) the speed starts slow and grows
/// linearly up to the maximum at the edge itself, so it is easy to stop at the photo you want.
double dragAutoScrollSpeed(double y, double height, double zone) {
  if (height <= 0 || zone <= 0) {
    return 0;
  }
  final zoneHeight = height * zone;
  double depth;
  double sign;
  if (y > height - zoneHeight) {
    depth = (y - (height - zoneHeight)) / zoneHeight;
    sign = 1;
  } else if (y < zoneHeight) {
    depth = (zoneHeight - y) / zoneHeight;
    sign = -1;
  } else {
    return 0;
  }
  depth = depth.clamp(0.0, 1.0);
  return sign * (kDragScrollMinSpeed + (kDragScrollMaxSpeed - kDragScrollMinSpeed) * depth);
}

/// Asks Android not to treat swipes at the screen edges as "back" around the finger while a selection is dragged.
///
/// Android allows about 200dp of height per edge, so the strip follows the finger. Best effort: other platforms and
/// older Android versions ignore it.
class TouchEdgeGuard {
  static const MethodChannel _channel = MethodChannel('fork.touch/edges');
  static final Logger _log = Logger('TouchEdgeGuard');
  static DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  /// [y] is the finger's vertical position in logical pixels.
  static void follow(double y) {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_last) < const Duration(milliseconds: 80)) {
      return;
    }
    _last = now;
    unawaited(_send('exclude', {'y': y}));
  }

  static void release() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_send('clear', null));
    }
  }

  static Future<void> _send(String method, Object? args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } catch (error) {
      _log.fine('edge guard unavailable: $error');
    }
  }
}

