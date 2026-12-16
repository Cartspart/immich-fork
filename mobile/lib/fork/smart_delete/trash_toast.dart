import 'dart:async';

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

class _TrashPill extends StatelessWidget {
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

  TextSpan _span() {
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
    return Positioned(
      left: 16,
      right: 16,
      bottom: media.padding.bottom + 8 + media.viewInsets.bottom,
      child: Material(
        color: colors.success,
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: colors.onSuccess, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: InkWell(
                  onTap: onOpen,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text.rich(
                      _span(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colors.onSuccess, fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                  ),
                ),
              ),
              TextButton(
                onPressed: onUndo,
                style: TextButton.styleFrom(foregroundColor: colors.onSuccess),
                child: Text(undoLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
