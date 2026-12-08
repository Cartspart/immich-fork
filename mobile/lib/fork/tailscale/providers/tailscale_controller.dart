import 'dart:async';

import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/diagnostics/redact.dart';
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

  /// The in-memory network log (only filled while "Keep a network log" is on), as the page shows it: scrubbed.
  final String log;

  const TailscaleViewState({this.status = const TailscaleStatus(), this.busy = false, this.message, this.log = ''});

  TailscaleViewState copyWith({TailscaleStatus? status, bool? busy, String? Function()? message, String? log}) =>
      TailscaleViewState(
        status: status ?? this.status,
        busy: busy ?? this.busy,
        message: message != null ? message() : this.message,
        log: log ?? this.log,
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
    final log = status.verbose ? scrubLog(await verboseLog(), names: [status.hostname, status.tailnet ?? '']) : '';
    if (ref.exists(tailscaleControllerProvider)) {
      state = state.copyWith(status: status, log: log);
    }
  }

  /// Same scrubbing as the app's diagnostic log: addresses, device names and ids are removed. Newest lines last.
  ///
  /// [names] are this device's own name and the tailnet's name: they are removed too, because a short device name
  /// ("pixel") is not recognisable as a name by pattern.
  static String scrubLog(String raw, {int lines = 80, List<String> names = const []}) {
    if (raw.isEmpty) {
      return '';
    }
    final known = names.map((n) => n.trim()).where((n) => n.length >= 3).toList();
    String hideNames(String line) {
      var out = line;
      for (final name in known) {
        out = out.replaceAll(RegExp(RegExp.escape(name), caseSensitive: false), '<name>');
      }
      return out;
    }

    final all = raw.split('\n');
    return all
        .skip(all.length > lines ? all.length - lines : 0)
        .map((l) => scrubMessage(hideNames(l), maxLength: 240))
        .join('\n');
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
