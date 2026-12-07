import 'dart:async';

import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/tailscale/data/tailscale_channel.dart';
import 'package:immich_mobile/fork/tailscale/logic/tailscale_routing.dart';
import 'package:immich_mobile/fork/tailscale/model/tailscale_models.dart';

/// What the settings page shows: the node's status plus the state of the action the user just started.
class TailscaleViewState {
  final TailscaleStatus status;

  /// An action (sign out, reset) is in progress.
  final bool busy;

  /// Result of the last action that failed, in words the user can act on. Never contains addresses or keys.
  final String? message;

  const TailscaleViewState({this.status = const TailscaleStatus(), this.busy = false, this.message});

  TailscaleViewState copyWith({TailscaleStatus? status, bool? busy, String? Function()? message}) => TailscaleViewState(
    status: status ?? this.status,
    busy: busy ?? this.busy,
    message: message != null ? message() : this.message,
  );
}

/// Polls the native status while the settings page is open (autoDispose: nothing runs when it is closed) and runs the
/// user's actions. All state lives on the native side; this only mirrors it.
final tailscaleControllerProvider = NotifierProvider.autoDispose<TailscaleController, TailscaleViewState>(
  TailscaleController.new,
);

class TailscaleController extends AutoDisposeNotifier<TailscaleViewState> {
  Timer? _timer;

  @override
  TailscaleViewState build() {
    ref.onDispose(() => _timer?.cancel());
    _timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => unawaited(refresh()));
    unawaited(refresh());
    return const TailscaleViewState();
  }

  Future<void> refresh() async {
    final status = await TailscaleChannel.status();
    await ForkTailscaleRouting.refresh(); // keep Dart's own HttpClient routing in step
    if (ref.exists(tailscaleControllerProvider)) {
      state = state.copyWith(status: status);
    }
  }

  Future<T?> _run<T>(Future<T> Function() action, {bool busy = false}) async {
    if (busy) {
      state = state.copyWith(busy: true, message: () => null);
    }
    try {
      return await action();
    } on PlatformException catch (e) {
      state = state.copyWith(message: () => e.message ?? 'Something went wrong.');
      return null;
    } finally {
      if (busy) {
        state = state.copyWith(busy: false);
      }
      await refresh();
    }
  }

  Future<void> setEnabled(bool enabled) => _run(() => TailscaleChannel.setEnabled(enabled));

  /// Starts Tailscale. With no [authKey], the page shows a link to sign in with the browser.
  Future<void> signIn({String? authKey}) => _run(() => TailscaleChannel.signIn(authKey: authKey));

  Future<void> signOut() => _run(TailscaleChannel.signOut, busy: true);

  Future<void> resetIdentity() => _run(TailscaleChannel.resetIdentity, busy: true);

  Future<void> setHostname(String hostname) => _run(() => TailscaleChannel.setHostname(hostname));

  Future<void> setVerbose(bool verbose) => _run(() => TailscaleChannel.setVerbose(verbose));

  Future<String> verboseLog() async {
    try {
      return await TailscaleChannel.verboseLog();
    } on PlatformException {
      return '';
    }
  }

  void clearMessage() => state = state.copyWith(message: () => null);
}
