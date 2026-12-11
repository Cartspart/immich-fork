import 'package:immich_mobile/fork/network_switch/logic/network_switch_logic.dart';

/// Which kind of address the app is using.
enum EndpointKind { local, tailscale, remote }

/// Host and port of [url] (scheme, path and a trailing `/api` do not matter), lower-cased; null if it is not a URL.
String? endpointIdentity(String? url) {
  if (url == null || url.trim().isEmpty) {
    return null;
  }
  final text = url.trim();
  final uri = Uri.tryParse(text.contains('://') ? text : 'http://$text');
  if (uri == null || uri.host.isEmpty) {
    return null;
  }
  final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
  return '${uri.host.toLowerCase()}:$port';
}

bool sameEndpoint(String? a, String? b) {
  final ia = endpointIdentity(a);
  return ia != null && ia == endpointIdentity(b);
}

/// Names the address in use: the saved local address, a Tailscale address, or any other (external) address.
EndpointKind classifyEndpoint(String current, {String? localEndpoint}) {
  if (sameEndpoint(current, localEndpoint)) {
    return EndpointKind.local;
  }
  return ForkNetworkSwitch.isTailnetUrl(current) ? EndpointKind.tailscale : EndpointKind.remote;
}

String switchMessage(EndpointKind kind) => switch (kind) {
  EndpointKind.local => 'Switched to your local network',
  EndpointKind.tailscale => 'Switched to Tailscale',
  EndpointKind.remote => 'Switched to your remote server',
};

String usingMessage(EndpointKind kind) => switch (kind) {
  EndpointKind.local => 'Using local network',
  EndpointKind.tailscale => 'Using Tailscale',
  EndpointKind.remote => 'Using remote network',
};

/// What to tell the person when the address in use is [now] and the last one told about was [previous] (null = nothing
/// told yet in this app run): "Using X" the first time, "Switched to X" when it changed, nothing when it did not.
String? announcement(EndpointKind? previous, EndpointKind now) {
  if (previous == null) {
    return usingMessage(now);
  }
  return previous == now ? null : switchMessage(now);
}

/// [list] with [url] first, unless the same server is already in it (then it is returned unchanged).
List<String> withEndpointFirst(List<String> list, String url) =>
    list.any((e) => sameEndpoint(e, url)) ? list : [url, ...list];
