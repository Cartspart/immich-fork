import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_watcher.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_switch_logic.dart';
import 'package:immich_mobile/fork/network_switch/model/network_switch_prefs.dart';

void main() {
  test('prefs default to live switching on, reachability off', () {
    const p = NetworkSwitchPrefs();
    expect(p.liveSwitch, isTrue);
    expect(p.detectByReachability, isFalse);
  });

  test('prefs survive a json round trip and bad json falls back to defaults', () {
    const p = NetworkSwitchPrefs(liveSwitch: false, detectByReachability: true);
    expect(NetworkSwitchPrefs.fromJson(p.toJson()), p);
    expect(NetworkSwitchPrefs.fromJson('garbage'), const NetworkSwitchPrefs());
  });

  test('tailnet urls are recognised', () {
    expect(ForkNetworkSwitch.isTailnetUrl('http://100.64.1.2:2283'), isTrue);
    expect(ForkNetworkSwitch.isTailnetUrl('homeserver:2283'), isTrue);
    expect(ForkNetworkSwitch.isTailnetUrl('https://box.tail1234.ts.net'), isTrue);
    expect(ForkNetworkSwitch.isTailnetUrl('https://photos.example.com'), isFalse);
    expect(ForkNetworkSwitch.isTailnetUrl('http://192.168.1.10:2283'), isFalse);
  });

  test('waitForTailscale returns at once when no address is on the tailnet', () async {
    final watch = Stopwatch()..start();
    await ForkNetworkSwitch.waitForTailscale(['https://photos.example.com']);
    expect(watch.elapsedMilliseconds, lessThan(500));
  });

  test('local probe-anywhere is off by default', () async {
    expect(await ForkNetworkSwitch.probeLocalAnywhere(hasLocalEndpoint: true), isFalse);
  });

  test('connectivity signature ignores order and tells networks apart', () {
    expect(
      connectivitySignature([ConnectivityResult.wifi, ConnectivityResult.vpn]),
      connectivitySignature([ConnectivityResult.vpn, ConnectivityResult.wifi]),
    );
    expect(connectivitySignature([ConnectivityResult.wifi]), isNot(connectivitySignature([ConnectivityResult.mobile])));
  });
}
