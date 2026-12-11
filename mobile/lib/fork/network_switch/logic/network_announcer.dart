import 'package:flutter/foundation.dart';
import 'package:immich_mobile/fork/network_switch/logic/endpoint_kind.dart';

/// Tells the person which network the app is using ("Using Tailscale", "Switched to local network").
///
/// The upstream auth service calls [announce] each time it has chosen an address; this class decides whether anything is
/// worth saying (first choice after the app starts, or a change) and passes the text to whoever registered with
/// [register] (the network watcher, which owns the UI side). Nothing is said when no one is listening, for example in
/// the background isolate.
class NetworkAnnouncer {
  static EndpointKind? _last;
  static void Function(String message)? _show;

  /// A message that arrived before anyone was listening (the address is chosen during start-up, which can be before the
  /// watcher exists). It is handed over as soon as someone registers.
  static String? _pending;

  static void register(void Function(String message) show) {
    _show = show;
    final pending = _pending;
    _pending = null;
    if (pending != null) {
      show(pending);
    }
  }

  @visibleForTesting
  static void reset() {
    _last = null;
    _show = null;
    _pending = null;
  }

  static void announce(String endpoint, {String? localEndpoint}) {
    final kind = classifyEndpoint(endpoint, localEndpoint: localEndpoint);
    final message = announcement(_last, kind);
    _last = kind;
    if (message == null) {
      return;
    }
    final show = _show;
    if (show == null) {
      _pending = message;
    } else {
      show(message);
    }
  }
}
