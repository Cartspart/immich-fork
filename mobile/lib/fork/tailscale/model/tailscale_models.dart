import 'dart:convert';

/// Where the embedded Tailscale node is in its life. The names match the strings the native side sends.
enum TailscaleState {
  /// Switched off, or the node has not been started yet.
  stopped,
  starting,

  /// Needs the user to sign in (a login link is available).
  needsLogin,

  /// Signed in, but the tailnet admin has to approve this device.
  needsMachineAuth,
  running,
  error;

  static TailscaleState parse(String? value) {
    switch (value) {
      case 'starting':
        return starting;
      case 'needs_login':
        return needsLogin;
      case 'needs_machine_auth':
        return needsMachineAuth;
      case 'running':
        return running;
      case 'error':
        return error;
      default:
        return stopped;
    }
  }
}

/// What the settings page shows. Holds no secrets: the login link is one-time and useless without the user's sign-in.
class TailscaleStatus {
  /// The user's on/off switch.
  final bool enabled;

  /// The device name shown in the Tailscale admin console.
  final String hostname;

  /// Keep Tailscale's internal log in memory for troubleshooting.
  final bool verbose;

  final TailscaleState state;
  final String? loginUrl;
  final String? error;

  /// This device's Tailscale IP, once connected.
  final String? ip;
  final String? tailnet;
  final List<String> health;

  /// The native library could not be reached (a build without it, or it failed to load).
  final bool unavailable;

  const TailscaleStatus({
    this.enabled = false,
    this.hostname = 'immich-android',
    this.verbose = false,
    this.state = TailscaleState.stopped,
    this.loginUrl,
    this.error,
    this.ip,
    this.tailnet,
    this.health = const [],
    this.unavailable = false,
  });

  static const TailscaleStatus unavailableStatus = TailscaleStatus(unavailable: true);

  /// Reads the JSON the native side produces (see ForkTailscale.statusJson). Anything unexpected becomes a safe default.
  factory TailscaleStatus.fromJson(String raw) {
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final node = (map['node'] as Map<String, dynamic>?) ?? const {};
      String? text(Object? v) => (v is String && v.isNotEmpty) ? v : null;
      final startError = text(map['startError']);
      return TailscaleStatus(
        enabled: map['enabled'] == true,
        hostname: text(map['hostname']) ?? 'immich-android',
        verbose: map['verbose'] == true,
        state: startError != null ? TailscaleState.error : TailscaleState.parse(node['state'] as String?),
        loginUrl: text(node['loginUrl']),
        error: startError ?? text(node['error']),
        ip: text(node['ip']),
        tailnet: text(node['tailnet']),
        health: [for (final h in (node['health'] as List<dynamic>? ?? const [])) if (h is String) h],
        unavailable: map['unavailable'] != null,
      );
    } catch (_) {
      return unavailableStatus;
    }
  }
}

/// How to reach the node's local proxy. Never logged or persisted.
class TailscaleProxy {
  final String host;
  final int port;
  final String user;
  final String password;

  const TailscaleProxy(this.host, this.port, this.user, this.password);

  /// The string Dart's `HttpClient.findProxy` expects: "PROXY user:password@host:port".
  String get directive => 'PROXY $user:$password@$host:$port';

  @override
  String toString() => 'TailscaleProxy($host:$port)'; // no credentials, even by accident
}
