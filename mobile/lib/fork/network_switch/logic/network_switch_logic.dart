import 'dart:async';

import 'package:immich_mobile/fork/network_switch/model/network_switch_prefs.dart';
import 'package:immich_mobile/fork/tailscale/data/tailscale_channel.dart';
import 'package:immich_mobile/fork/tailscale/logic/route_rule.dart';
import 'package:immich_mobile/fork/tailscale/model/tailscale_models.dart';

/// Decisions and waits used by the upstream endpoint switching (`AuthService.setOpenApiServiceEndpoint`).
class ForkNetworkSwitch {
  /// How long the local address gets to answer when it is probed on a network that is not the saved Wi-Fi.
  static const Duration quickProbe = Duration(milliseconds: 1500);

  /// The longest the app waits for the Tailscale node before trying a Tailscale address.
  static const Duration tailscaleWait = Duration(seconds: 20);

  static NetworkSwitchPrefs _prefs = const NetworkSwitchPrefs();
  static Future<NetworkSwitchPrefs> Function()? _loader;
  static Future<NetworkSwitchPrefs>? _loading;

  /// Registers how to read the saved prefs. Called once by the watcher provider.
  static void configure(Future<NetworkSwitchPrefs> Function() loader) {
    _loader = loader;
    _loading = null;
  }

  static void update(NetworkSwitchPrefs prefs) => _prefs = prefs;

  static NetworkSwitchPrefs get current => _prefs;

  /// The saved prefs (defaults when nothing was configured, e.g. in a background isolate).
  static Future<NetworkSwitchPrefs> prefs() async {
    final loader = _loader;
    if (loader == null) {
      return _prefs;
    }
    _loading ??= loader().then((value) => _prefs = value);
    return _loading!;
  }

  /// Whether to try the local address although the Wi-Fi name does not match the saved one.
  static Future<bool> probeLocalAnywhere({required bool hasLocalEndpoint}) async =>
      hasLocalEndpoint && (await prefs()).detectByReachability;

  /// True when any of [urls] points into the tailnet.
  static bool anyTailnet(Iterable<String> urls) => urls.any(isTailnetUrl);

  static bool isTailnetUrl(String url) {
    final withScheme = url.contains('://') ? url : 'http://$url';
    final host = Uri.tryParse(withScheme)?.host;
    return host != null && host.isNotEmpty && forkTailnetHost(host);
  }

  /// Waits (up to [tailscaleWait]) until the Tailscale node is running, but only when Tailscale is switched on and one
  /// of [urls] is a tailnet address. Returns at once otherwise, so non-Tailscale setups are not slowed down.
  static Future<void> waitForTailscale(Iterable<String> urls, {Duration? timeout}) async {
    if (!anyTailnet(urls)) {
      return;
    }
    final reply = await TailscaleChannel.proxy();
    if (reply == null || !reply.enabled) {
      return;
    }
    final deadline = DateTime.now().add(timeout ?? tailscaleWait);
    while (DateTime.now().isBefore(deadline)) {
      final status = await TailscaleChannel.status();
      if (status.state == TailscaleState.running) {
        return;
      }
      if (status.state == TailscaleState.needsLogin || status.state == TailscaleState.needsMachineAuth) {
        return; // waiting would not help: the user has to act
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }
}
