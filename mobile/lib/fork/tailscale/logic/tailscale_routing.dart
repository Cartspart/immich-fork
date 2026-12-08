import 'dart:async';
import 'dart:io';

import 'package:immich_mobile/fork/tailscale/data/tailscale_channel.dart';
import 'package:immich_mobile/fork/tailscale/logic/route_rule.dart';
import 'package:immich_mobile/fork/tailscale/model/tailscale_models.dart';

/// What Dart's own `HttpClient` (used by the websocket) needs to know to send a request through the node.
///
/// `findProxy` must answer at once, so the answer comes from a cached copy of the native state that is refreshed in the
/// background. Everything else in the app uses the native OkHttp client, which asks the native side directly.
class ForkTailscaleRouting {
  static bool _enabled = false;
  static TailscaleProxy? _proxy;
  static DateTime _fetched = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _refreshing = false;

  /// The native side could not be asked (for example an isolate without the platform channel). Whether Tailscale is on is
  /// then unknown, so addresses that can only be on a tailnet fail instead of being tried on the normal network.
  static bool _unknown = false;

  /// Fail closed: a tailnet host with no proxy available is sent to a port nothing listens on, so it fails, instead of
  /// going out over the normal network (where a short name would be looked up on the phone's DNS).
  static const String unreachable = 'PROXY 127.0.0.1:9';

  /// The proxy directive for [url], or null to leave the request on the normal route.
  static String? proxyFor(Uri url) {
    if (_unknown) {
      return forkTailnetHostCertain(url.host) ? unreachable : null;
    }
    if (!_enabled || !forkTailnetHost(url.host)) {
      return null;
    }
    if (DateTime.now().difference(_fetched) > const Duration(seconds: 3)) {
      unawaited(refresh()); // self-healing: pick up a proxy that came up after the answer was cached
    }
    return _proxy?.directive ?? unreachable;
  }

  /// Re-reads the native state. Safe to call often.
  static Future<void> refresh() async {
    if (_refreshing) {
      return;
    }
    _refreshing = true;
    try {
      final reply = await TailscaleChannel.proxy();
      _unknown = reply == null;
      _enabled = reply?.enabled ?? false;
      _proxy = reply?.proxy;
      _fetched = DateTime.now();
    } finally {
      _refreshing = false;
    }
  }

  /// Test seam.
  static void debugSet({required bool enabled, TailscaleProxy? proxy, bool unknown = false}) {
    _enabled = enabled;
    _proxy = proxy;
    _unknown = unknown;
    _fetched = DateTime.now();
  }
}

/// Routes tailnet hosts through the node for every `dart:io` HttpClient created in this isolate, and leaves everything
/// else to whatever was installed before (or Dart's default, which reads the HTTP_PROXY environment variables).
class ForkTailscaleHttpOverrides extends HttpOverrides {
  final HttpOverrides? _previous;

  ForkTailscaleHttpOverrides(this._previous);

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _previous?.createHttpClient(context) ?? super.createHttpClient(context);
  }

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) {
    return ForkTailscaleRouting.proxyFor(url) ??
        _previous?.findProxyFromEnvironment(url, environment) ??
        super.findProxyFromEnvironment(url, environment);
  }
}

/// Call once at start-up in every isolate that makes network requests (see Bootstrap.initDomain).
Future<void> installForkTailscale() async {
  HttpOverrides.global = ForkTailscaleHttpOverrides(HttpOverrides.current);
  await ForkTailscaleRouting.refresh();
}
