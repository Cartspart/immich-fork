import 'dart:async';

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:immich_ui/immich_ui.dart' show ImmichColors;

/// The "Moved to trash" message for deletes made in the photo viewer.
///
/// Immich's snackbar floats above the viewer's bottom bar, which is exactly where the stack thumbnails of a stacked photo
/// sit, so it covered them. This one is drawn lower, over the bottom bar, so the stack stays tappable. It has the same
/// look, an Undo button, and the word "trash" underlined: tapping the message opens the trash.
class TrashToast {
  static OverlayEntry? _current;
  static Timer? _timer;

  static void show(
    OverlayState overlay, {
    required String message,
    required String linkWord,
    required String undoLabel,
    required VoidCallback onOpenTrash,
    required Future<void> Function() onUndo,
    Duration duration = const Duration(seconds: 5),
  }) {
    dismiss();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) => _TrashPill(
        message: message,
        linkWord: linkWord,
        undoLabel: undoLabel,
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
    _timer = Timer(duration, dismiss);
  }

  static void dismiss() {
    _timer?.cancel();
    _timer = null;
    _current?.remove();
    _current = null;
  }
}

class _TrashPill extends StatefulWidget {
  final String message;
  final String linkWord;
  final String undoLabel;
  final VoidCallback onOpen;
  final Future<void> Function() onUndo;

  const _TrashPill({
    required this.message,
    required this.linkWord,
    required this.undoLabel,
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
      bottom: media.padding.bottom + 6 + media.viewInsets.bottom,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          type: MaterialType.transparency,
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
                padding: const EdgeInsets.fromLTRB(12, 0, 2, 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IgnorePointer(
                      child: Icon(Icons.check_circle_rounded, color: colors.onSuccess, size: 14),
                    ),
                    const SizedBox(width: 6),
                    Text.rich(
                      _span(),
                      maxLines: 1,
                      style: TextStyle(color: colors.onSuccess, fontWeight: FontWeight.w600, fontSize: 12),
                    ),
                    TextButton(
                      onPressed: widget.onUndo,
                      style: TextButton.styleFrom(
                        foregroundColor: colors.onSuccess,
                        minimumSize: const Size(0, 28),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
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
    );
  }
}
