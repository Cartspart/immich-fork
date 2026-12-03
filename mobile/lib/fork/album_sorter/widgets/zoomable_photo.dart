import 'package:flutter/material.dart';

/// Wraps a carousel photo so it can be pinched to zoom and double-tapped. Reports whether it is zoomed in, so the
/// carousel can stop swiping between photos while the user pans around inside this one.
class ZoomablePhoto extends StatefulWidget {
  final Widget child;
  final ValueChanged<bool> onZoomChanged;

  /// Zoom resets when this turns false (the photo is no longer the current one).
  final bool active;

  const ZoomablePhoto({super.key, required this.child, required this.onZoomChanged, required this.active});

  @override
  State<ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<ZoomablePhoto> with SingleTickerProviderStateMixin {
  static const double _maxScale = 5;

  final TransformationController _controller = TransformationController();
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
  Animation<Matrix4>? _tween;
  Offset _lastTap = Offset.zero;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_check);
    _anim.addListener(() {
      final t = _tween;
      if (t != null) {
        _controller.value = t.value;
      }
    });
  }

  void _check() {
    final zoomed = _controller.value.getMaxScaleOnAxis() > 1.02;
    if (zoomed != _zoomed) {
      _zoomed = zoomed;
      widget.onZoomChanged(zoomed);
    }
  }

  @override
  void didUpdateWidget(ZoomablePhoto old) {
    super.didUpdateWidget(old);
    if (old.active && !widget.active && _zoomed) {
      _controller.value = Matrix4.identity();
    }
  }

  void _animateTo(Matrix4 target) {
    _tween = Matrix4Tween(begin: _controller.value, end: target).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOut));
    _anim.forward(from: 0);
  }

  void _doubleTap() {
    if (_zoomed) {
      _animateTo(Matrix4.identity());
    } else {
      const scale = 2.5;
      final p = _lastTap;
      _animateTo(
        Matrix4.identity()
          ..translateByDouble(-p.dx * (scale - 1), -p.dy * (scale - 1), 0, 1)
          ..scaleByDouble(scale, scale, 1, 1),
      );
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: (d) => _lastTap = d.localPosition,
      onDoubleTap: _doubleTap,
      child: InteractiveViewer(
        transformationController: _controller,
        minScale: 1,
        maxScale: _maxScale,
        clipBehavior: Clip.hardEdge,
        child: SizedBox.expand(child: widget.child),
      ),
    );
  }
}
