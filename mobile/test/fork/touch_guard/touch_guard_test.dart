import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/touch_guard/touch_guard.dart';

void main() {
  test('only a two-finger pinch outside a drag zooms the grid', () {
    expect(pinchMayZoom(pointerCount: 1, dragging: false), isFalse);
    expect(pinchMayZoom(pointerCount: 2, dragging: false), isTrue);
    expect(pinchMayZoom(pointerCount: 2, dragging: true), isFalse);
    expect(pinchMayZoom(pointerCount: 3, dragging: false), isTrue);
  });

  test('drag auto-scroll: still in the middle, slow at the zone border, linearly faster to the edge', () {
    const h = 1000.0;
    const zone = 0.2;
    expect(dragAutoScrollSpeed(500, h, zone), 0);
    expect(dragAutoScrollSpeed(800, h, zone), 0);
    expect(dragAutoScrollSpeed(801, h, zone), closeTo(kDragScrollMinSpeed, 15));
    expect(dragAutoScrollSpeed(1000, h, zone), kDragScrollMaxSpeed);
    expect(dragAutoScrollSpeed(0, h, zone), -kDragScrollMaxSpeed);
    expect(dragAutoScrollSpeed(100, h, zone), closeTo(-(kDragScrollMinSpeed + kDragScrollMaxSpeed) / 2, 1));
    expect(dragAutoScrollSpeed(900, h, zone).abs(), lessThan(dragAutoScrollSpeed(950, h, zone).abs()));
  });
}
