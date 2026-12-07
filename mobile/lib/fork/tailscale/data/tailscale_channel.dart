import 'package:flutter/services.dart';
import 'package:immich_mobile/fork/tailscale/model/tailscale_models.dart';

/// The Dart end of the native channel (Kotlin: TailscaleChannel). Every method is safe to call when the native side is
/// missing (the background isolate has no channel, and a build without the library): it then reports "unavailable".
class TailscaleChannel {
  static const MethodChannel _channel = MethodChannel('fork.tailscale/control');

  static Future<TailscaleStatus> status() async {
    try {
      final raw = await _channel.invokeMethod<String>('getStatus');
      return raw == null ? TailscaleStatus.unavailableStatus : TailscaleStatus.fromJson(raw);
    } on MissingPluginException {
      return TailscaleStatus.unavailableStatus;
    } on PlatformException {
      return TailscaleStatus.unavailableStatus;
    }
  }

  static Future<void> setEnabled(bool enabled) => _channel.invokeMethod<void>('setEnabled', {'enabled': enabled});

  static Future<void> setHostname(String hostname) => _channel.invokeMethod<void>('setHostname', {'hostname': hostname});

  static Future<void> setVerbose(bool verbose) => _channel.invokeMethod<void>('setVerbose', {'verbose': verbose});

  /// Switches Tailscale on and starts it. [authKey] (optional) signs in without a browser; it is passed on once and not
  /// kept anywhere.
  static Future<void> signIn({String? authKey}) => _channel.invokeMethod<void>('signIn', {'authKey': authKey});

  /// Removes this device from the tailnet and deletes its saved identity. Throws [PlatformException] on failure.
  static Future<void> signOut() => _channel.invokeMethod<void>('signOut');

  /// Deletes the saved identity on this phone only.
  static Future<void> resetIdentity() => _channel.invokeMethod<void>('resetIdentity');

  static Future<String> verboseLog() async => (await _channel.invokeMethod<String>('getVerboseLog')) ?? '';

  /// The on/off flag and, when the node's proxy is up, how to reach it. Null when the native side is missing.
  static Future<({bool enabled, TailscaleProxy? proxy})?> proxy() async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('getProxy');
      if (map == null) {
        return null;
      }
      final host = map['host'];
      final port = map['port'];
      final user = map['user'];
      final password = map['password'];
      final proxy = (host is String && port is int && user is String && password is String)
          ? TailscaleProxy(host, port, user, password)
          : null;
      return (enabled: map['enabled'] == true, proxy: proxy);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
