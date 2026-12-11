import 'dart:async';

import 'package:flutter/material.dart';

/// A small rounded message pill at the bottom centre, above the bottom bar, that fades in and out by itself.
///
/// Immich's own toast (`ImmichToast`) needs a context from inside a page, which a background decision such as "the
/// network changed" does not have, so this inserts itself straight into the app's overlay. It looks like Immich's toast
/// (same colours and border) but smaller, and it never takes touches.
class NetworkToast {
  static OverlayEntry? _current;
  static Timer? _timer;

  static void show(OverlayState overlay, String message, {Duration duration = const Duration(seconds: 2)}) {
    dismiss();
    final entry = OverlayEntry(builder: (context) => _Pill(message: message, duration: duration));
    _current = entry;
    overlay.insert(entry);
    _timer = Timer(duration + const Duration(milliseconds: 500), dismiss);
  }

  static void dismiss() {
    _timer?.cancel();
    _timer = null;
    _current?.remove();
    _current = null;
  }
}

class _Pill extends StatefulWidget {
  final String message;
  final Duration duration;

  const _Pill({required this.message, required this.duration});

  @override
  State<_Pill> createState() => _PillState();
}

class _PillState extends State<_Pill> {
  bool _visible = false;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() => _visible = true);
      }
    });
    _hide = Timer(widget.duration, () {
      if (mounted) {
        setState(() => _visible = false);
      }
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    return Positioned(
      left: 0,
      right: 0,
      // above the bottom navigation bar (about 80 logical pixels) and the system gesture area
      bottom: media.padding.bottom + 96 + media.viewInsets.bottom,
      child: IgnorePointer(
        child: Center(
          child: AnimatedOpacity(
            opacity: _visible ? 1 : 0,
            duration: const Duration(milliseconds: 250),
            child: Material(
              type: MaterialType.transparency,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.surfaceContainer,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: colors.outline.withValues(alpha: .5)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.wifi_rounded, size: 16, color: colors.primary),
                    const SizedBox(width: 8),
                    Text(
                      widget.message,
                      style: TextStyle(color: colors.primary, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
