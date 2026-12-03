import 'dart:math';

import 'package:flutter/material.dart';

enum _Mode { none, pan, page }

/// A carousel photo that zooms with two fingers, a double tap, and pans with one finger while zoomed.
///
/// It reads raw pointer events instead of joining the gesture arena, so a pinch works whichever finger lands first (the
/// carousel's swipe cannot steal it). While the photo is zoomed in, dragging that starts on its very edge swipes the
/// carousel instead of panning the photo.
class ZoomablePhoto extends StatefulWidget {
  final Widget child;

  /// The carousel, driven by hand for edge drags while the photo is zoomed.
  final PageController? pager;

  /// Called with true while the photo is zoomed in or being pinched, i.e. while the carousel must not swipe by itself.
  final ValueChanged<bool> onBlockPaging;

  /// Zoom resets once this turns false (the photo is no longer the current one).
  final bool active;

  const ZoomablePhoto({super.key, required this.child, required this.pager, required this.onBlockPaging, required this.active});

  @override
  State<ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<ZoomablePhoto> with SingleTickerProviderStateMixin {
  static const double _maxScale = 5;
  static const double _edge = 30;

  final Map<int, Offset> _pointers = {};
  late final AnimationController _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));

  double _scale = 1;
  Offset _offset = Offset.zero;
  Size _size = Size.zero;
  bool _blocked = false;

  _Mode _mode = _Mode.none;
  double _pageDx = 0;

  double _pinchStartDist = 1;
  double _pinchStartScale = 1;
  Offset _pinchContent = Offset.zero;

  Offset _downPos = Offset.zero;
  DateTime _downAt = DateTime.now();
  bool _moved = false;
  bool _multi = false;
  DateTime? _lastTapAt;
  Offset _lastTapPos = Offset.zero;

  double _animFromScale = 1;
  double _animToScale = 1;
  Offset _animFromOffset = Offset.zero;
  Offset _animToOffset = Offset.zero;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      final t = Curves.easeOut.transform(_anim.value);
      setState(() {
        _scale = _animFromScale + (_animToScale - _animFromScale) * t;
        _offset = Offset.lerp(_animFromOffset, _animToOffset, t)!;
      });
      _report();
    });
  }

  @override
  void didUpdateWidget(ZoomablePhoto old) {
    super.didUpdateWidget(old);
    if (old.active && !widget.active) {
      _anim.stop();
      _pointers.clear();
      _scale = 1;
      _offset = Offset.zero;
      _mode = _Mode.none;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _report();
        }
      });
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _report() {
    final blocked = _scale > 1.02 || _pointers.length >= 2;
    if (blocked != _blocked) {
      _blocked = blocked;
      widget.onBlockPaging(blocked);
    }
  }

  Offset _clampOffset(Offset o, double scale) {
    final minX = _size.width * (1 - scale);
    final minY = _size.height * (1 - scale);
    return Offset(o.dx.clamp(minX, 0.0), o.dy.clamp(minY, 0.0));
  }

  bool _nearEdge(Offset p) =>
      p.dx < _edge || p.dy < _edge || p.dx > _size.width - _edge || p.dy > _size.height - _edge;

  void _animateTo(double scale, Offset offset) {
    _animFromScale = _scale;
    _animToScale = scale;
    _animFromOffset = _offset;
    _animToOffset = _clampOffset(offset, scale);
    _anim.forward(from: 0);
  }

  // ------------------------------------------------------------------ pointers

  void _down(PointerDownEvent e) {
    if (!widget.active) {
      return;
    }
    _anim.stop();
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length == 1) {
      _downPos = e.localPosition;
      _downAt = DateTime.now();
      _moved = false;
      _multi = false;
      _pageDx = 0;
      _mode = _scale > 1.02 ? (_nearEdge(e.localPosition) ? _Mode.page : _Mode.pan) : _Mode.none;
    } else if (_pointers.length == 2) {
      _multi = true;
      _mode = _Mode.none;
      final pts = _pointers.values.toList();
      _pinchStartDist = max((pts[0] - pts[1]).distance, 1);
      _pinchStartScale = _scale;
      final focal = (pts[0] + pts[1]) / 2;
      _pinchContent = (focal - _offset) / _scale;
    }
    _report();
  }

  void _move(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) {
      return;
    }
    _pointers[e.pointer] = e.localPosition;
    if ((e.localPosition - _downPos).distance > 18) {
      _moved = true;
    }
    if (_pointers.length >= 2) {
      final pts = _pointers.values.toList();
      final scale = (_pinchStartScale * (pts[0] - pts[1]).distance / _pinchStartDist).clamp(1.0, _maxScale);
      final focal = (pts[0] + pts[1]) / 2;
      setState(() {
        _scale = scale;
        _offset = _clampOffset(focal - _pinchContent * scale, scale);
      });
      _report();
    } else if (_mode == _Mode.pan) {
      setState(() => _offset = _clampOffset(_offset + e.delta, _scale));
    } else if (_mode == _Mode.page) {
      _dragPage(e.delta.dx);
    }
  }

  void _up(PointerEvent e) {
    if (!_pointers.containsKey(e.pointer)) {
      return;
    }
    final wasSingle = _pointers.length == 1;
    _pointers.remove(e.pointer);
    if (_pointers.isNotEmpty) {
      // Went from two fingers to one: carry on panning with the remaining finger if zoomed.
      _mode = _scale > 1.02 ? _Mode.pan : _Mode.none;
      _report();
      return;
    }
    if (_mode == _Mode.page) {
      _settlePage();
    }
    _mode = _Mode.none;
    if (_multi && _scale < 1.08) {
      _animateTo(1, Offset.zero);
    }
    if (e is PointerUpEvent && wasSingle && !_multi && !_moved && DateTime.now().difference(_downAt).inMilliseconds < 300) {
      _tap(e.localPosition);
    }
    _report();
  }

  void _tap(Offset p) {
    final now = DateTime.now();
    final last = _lastTapAt;
    if (last != null && now.difference(last).inMilliseconds < 320 && (p - _lastTapPos).distance < 48) {
      _lastTapAt = null;
      if (_scale > 1.02) {
        _animateTo(1, Offset.zero);
      } else {
        const target = 2.6;
        _animateTo(target, p - (p - _offset) / _scale * target);
      }
    } else {
      _lastTapAt = now;
      _lastTapPos = p;
    }
  }

  // ------------------------------------------------------------------ carousel edge drag

  void _dragPage(double dx) {
    final pager = widget.pager;
    if (pager == null || !pager.hasClients) {
      return;
    }
    _pageDx += dx;
    final position = pager.position;
    position.jumpTo((position.pixels - dx).clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  void _settlePage() {
    final pager = widget.pager;
    if (pager == null || !pager.hasClients) {
      return;
    }
    final position = pager.position;
    final extent = position.viewportDimension * pager.viewportFraction;
    final start = ((position.pixels + _pageDx) / extent).round();
    final target = _pageDx < -40 ? start + 1 : (_pageDx > 40 ? start - 1 : start);
    final pixels = (target * extent).clamp(position.minScrollExtent, position.maxScrollExtent);
    position.animateTo(pixels, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _size = Size(constraints.maxWidth, constraints.maxHeight);
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _up,
          child: ClipRect(
            child: Transform(
              transform: Matrix4.identity()
                ..translateByDouble(_offset.dx, _offset.dy, 0, 1)
                ..scaleByDouble(_scale, _scale, 1, 1),
              child: SizedBox.expand(child: widget.child),
            ),
          ),
        );
      },
    );
  }
}
