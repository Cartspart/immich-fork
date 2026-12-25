import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/touch_guard/touch_guard.dart';

void main() {
  test('only a two-finger pinch outside a drag zooms the grid', () {
    expect(pinchMayZoom(pointerCount: 1, dragging: false), isFalse);
    expect(pinchMayZoom(pointerCount: 2, dragging: false), isTrue);
    expect(pinchMayZoom(pointerCount: 2, dragging: true), isFalse);
    expect(pinchMayZoom(pointerCount: 3, dragging: false), isTrue);
  });
}
