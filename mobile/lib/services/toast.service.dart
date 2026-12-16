import 'dart:async';

import 'package:immich_ui/immich_ui.dart';

class ToastOption {
  final Duration? timeout;
  final FutureOr<void> Function()? onUndo;

  /// FORK(trash-toast): runs when the message itself is tapped.
  final void Function()? onTap;

  /// FORK(trash-toast): the word of the message to underline (the tappable part).
  final String? linkWord;

  const ToastOption({this.timeout, this.onUndo, this.onTap, this.linkWord});
}

class ToastService {
  const ToastService();

  FutureOr<void> success(String message, {ToastOption? toast}) {
    snackbar.success(message, duration: toast?.timeout, action: toast?.action, onTap: toast?.onTap, linkWord: toast?.linkWord);
  }

  FutureOr<void> error(String message, {ToastOption? toast}) {
    snackbar.error(message, duration: toast?.timeout, action: toast?.action, onTap: toast?.onTap, linkWord: toast?.linkWord);
  }
}

extension on ToastOption {
  SnackbarAction? get action {
    final onUndo = this.onUndo;
    if (onUndo == null) {
      return null;
    }

    return SnackbarAction(onPressed: onUndo);
  }
}
