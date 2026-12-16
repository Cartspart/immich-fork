import 'dart:async';

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:immich_ui/immich_ui.dart' show ImmichColors;

/// FORK(duplicates): the small "Moved to trash" pill of the duplicates screen. It sits at the top (clear of the Keep /
/// Delete buttons), fades in and out, and lets taps through everywhere except the underlined word and Undo.
class DuplicatePill {
  static OverlayEntry? _current;
  static Timer? _timer;
  static ValueNotifier<bool>? _visible;
  static const _fade = Duration(milliseconds: 300);

  static void show(
    OverlayState overlay, {
    required String message,
    required String linkWord,
    required String undoLabel,
    required VoidCallback onOpenTrash,
    required Future<void> Function() onUndo,
    Duration duration = const Duration(seconds: 5),
  }) {
    _remove();
    final visible = ValueNotifier<bool>(false);
    _visible = visible;
    final entry = OverlayEntry(
      builder: (context) => _TrashPill(
        message: message,
        linkWord: linkWord,
        undoLabel: undoLabel,
        visible: visible,
        fade: _fade,
        onOpen: () {
          dismiss();
          onOpenTrash();
        },
        onUndo: () async {
          dismiss();
          await onUndo();
        },
      ),
    );
    _current = entry;
    overlay.insert(entry);
    // Start transparent, then fade in on the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => visible.value = true);
    _timer = Timer(duration, dismiss);
  }

  /// Fades out, then removes.
  static void dismiss() {
    _timer?.cancel();
    final entry = _current;
    final visible = _visible;
    if (entry == null || visible == null) return;
    visible.value = false;
    _timer = Timer(_fade, () {
      if (_current == entry) _remove();
    });
  }

  static void _remove() {
    _timer?.cancel();
    _timer = null;
    _current?.remove();
    _current = null;
    _visible?.dispose();
    _visible = null;
  }
}

class _TrashPill extends StatefulWidget {
  final String message;
  final String linkWord;
  final String undoLabel;
  final ValueNotifier<bool> visible;
  final Duration fade;
  final VoidCallback onOpen;
  final Future<void> Function() onUndo;

  const _TrashPill({
    required this.message,
    required this.linkWord,
    required this.undoLabel,
    required this.visible,
    required this.fade,
    required this.onOpen,
    required this.onUndo,
  });

  @override
  State<_TrashPill> createState() => _TrashPillState();
}

class _TrashPillState extends State<_TrashPill> {
  late final TapGestureRecognizer _tap = TapGestureRecognizer()..onTap = widget.onOpen;

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  TextSpan _span() {
    final message = widget.message;
    final linkWord = widget.linkWord;
    final i = message.toLowerCase().indexOf(linkWord.toLowerCase());
    if (i < 0) {
      return TextSpan(text: message);
    }
    return TextSpan(
      children: [
        TextSpan(text: message.substring(0, i)),
        TextSpan(
          text: message.substring(i, i + linkWord.length),
          style: const TextStyle(decoration: TextDecoration.underline),
          recognizer: _tap,
        ),
        TextSpan(text: message.substring(i + linkWord.length)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<ImmichColors>() ?? ImmichColors.harmonized(theme.colorScheme);
    final media = MediaQuery.of(context);
    // A small pill that touches never stop at: only the underlined word and Undo react, everything else (including the
    // pill's own background) lets taps through to the buttons underneath.
    return Positioned(
      left: 0,
      right: 0,
      top: media.padding.top + 6, // over the app bar, clear of the "Group x of N" line
      child: Align(
        alignment: Alignment.topCenter,
        child: ValueListenableBuilder<bool>(
          valueListenable: widget.visible,
          builder: (context, on, child) => AnimatedOpacity(opacity: on ? 1 : 0, duration: widget.fade, child: child),
          child: Material(
          type: MaterialType.transparency,
          // Swipe the pill sideways or up to put it away. Translucent: a plain tap still reaches what is underneath.
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0).abs() > 150) DuplicatePill.dismiss();
            },
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) < -150) DuplicatePill.dismiss();
            },
            child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: colors.success, borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IgnorePointer(
                      child: Icon(Icons.check_circle_rounded, color: colors.onSuccess, size: 18),
                    ),
                    const SizedBox(width: 8),
                    Text.rich(
                      _span(),
                      maxLines: 1,
                      style: TextStyle(color: colors.onSuccess, fontWeight: FontWeight.w600, fontSize: 15),
                    ),
                    TextButton(
                      onPressed: widget.onUndo,
                      style: TextButton.styleFrom(
                        foregroundColor: colors.onSuccess,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      child: Text(widget.undoLabel),
                    ),
                  ],
                ),
              ),
            ],
          ),
          ),
          ),
        ),
      ),
    );
  }
}
