import 'dart:io';

/// Which hosts go through the embedded Tailscale node. The same rule as `routing.Allows` in
/// mobile/fork_tailscale/internal/routing; both are tested against fork_tailscale/testdata/routing_cases.json.
///
/// Only names and addresses that can exist on a tailnet qualify: a Tailscale IP, a ".ts.net" name, or a single-label
/// MagicDNS short name. Public websites, LAN addresses and localhost keep the normal route.
bool forkTailnetHost(String rawHost) {
  final host = _normalize(rawHost);
  if (host.isEmpty) {
    return false;
  }
  final address = InternetAddress.tryParse(host);
  if (address != null) {
    return _isTailnetIp(address);
  }
  if (!_validName(host)) {
    return false;
  }
  if (host.endsWith('.ts.net')) {
    return true;
  }
  return !host.contains('.') && host != 'localhost';
}

/// Like [forkTailnetHost] but only for addresses that cannot belong to anything else: a Tailscale IP or a `.ts.net`
/// name. A short name such as "homeserver" could just as well be a device on the home network, so it is left out.
bool forkTailnetHostCertain(String rawHost) {
  final host = _normalize(rawHost);
  return forkTailnetHost(host) && (host.contains('.') || host.contains(':'));
}

String _normalize(String host) {
  var h = host.trim().toLowerCase();
  if (h.startsWith('[')) {
    h = h.substring(1);
  }
  if (h.endsWith(']')) {
    h = h.substring(0, h.length - 1);
  }
  final zone = h.indexOf('%');
  if (zone >= 0) {
    h = h.substring(0, zone);
  }
  if (h.endsWith('.')) {
    h = h.substring(0, h.length - 1);
  }
  return h;
}

bool _isTailnetIp(InternetAddress a) {
  final b = a.rawAddress;
  if (b.length == 4) {
    return _cgnat(b[0], b[1]);
  }
  if (b.length == 16) {
    final mapped = b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;
    if (mapped) {
      return _cgnat(b[12], b[13]);
    }
    // fd7a:115c:a1e0::/48
    return b[0] == 0xfd && b[1] == 0x7a && b[2] == 0x11 && b[3] == 0x5c && b[4] == 0xa1 && b[5] == 0xe0;
  }
  return false;
}

/// 100.64.0.0/10
bool _cgnat(int first, int second) => first == 100 && (second & 0xC0) == 0x40;

bool _validName(String name) {
  if (name.isEmpty || name.length > 253) {
    return false;
  }
  for (final label in name.split('.')) {
    if (label.isEmpty || label.length > 63 || !RegExp(r'^[a-z0-9_-]+$').hasMatch(label)) {
      return false;
    }
  }
  return true;
}
