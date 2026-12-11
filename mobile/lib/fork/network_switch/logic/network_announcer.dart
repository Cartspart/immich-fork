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

  static void register(void Function(String message) show) => _show = show;

  static void announce(String endpoint, {String? localEndpoint}) {
    final kind = classifyEndpoint(endpoint, localEndpoint: localEndpoint);
    final message = announcement(_last, kind);
    _last = kind;
    if (message != null) {
      _show?.call(message);
    }
  }
}
