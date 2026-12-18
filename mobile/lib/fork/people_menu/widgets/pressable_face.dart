import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// FORK(people-menu): a face that reacts to your finger. It shrinks slightly the moment you touch it, a hold of about a
/// third of a second (shorter than the usual half second) gives a firm buzz and a little pop, and then [onLongPress] runs
/// (the menu). A quick tap still calls [onTap].
class PressableFace extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  final void Function(Offset globalPosition) onLongPress;

  const PressableFace({super.key, required this.child, required this.onTap, required this.onLongPress});

  @override
  State<PressableFace> createState() => _PressableFaceState();
}

class _PressableFaceState extends State<PressableFace> {
  double _scale = 1;

  void _set(double v) {
    if (mounted) setState(() => _scale = v);
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          TapGestureRecognizer.new,
          (t) => t
            ..onTapDown = ((_) => _set(0.92))
            ..onTapUp = ((_) {
              _set(1);
              widget.onTap();
            })
            ..onTapCancel = (() => _set(1)),
        ),
        LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(duration: const Duration(milliseconds: 320)),
          (l) => l.onLongPressStart = (d) {
            unawaited(HapticFeedback.mediumImpact());
            _set(1.08); // a little pop as the menu appears
            Future<void>.delayed(const Duration(milliseconds: 160), () => _set(1));
            widget.onLongPress(d.globalPosition);
          },
        ),
      },
      child: AnimatedScale(
        scale: _scale,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
