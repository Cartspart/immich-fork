import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/tailscale/logic/route_rule.dart';
import 'package:immich_mobile/fork/tailscale/logic/tailscale_routing.dart';
import 'package:immich_mobile/fork/tailscale/model/tailscale_models.dart';
import 'package:immich_mobile/fork/tailscale/providers/tailscale_controller.dart';

void main() {
  // The same cases the Go tests use (mobile/fork_tailscale/testdata): the two rules must agree.
  test('route rule matches the shared cases', () {
    final cases = jsonDecode(File('fork_tailscale/testdata/routing_cases.json').readAsStringSync()) as List<dynamic>;
    expect(cases, isNotEmpty);
    for (final c in cases) {
      final map = c as Map<String, dynamic>;
      expect(forkTailnetHost(map['host'] as String), map['allow'] as bool, reason: 'host "${map['host']}"');
    }
  });

  group('status parsing', () {
    test('running node', () {
      final s = TailscaleStatus.fromJson(
        '{"enabled":true,"hostname":"phone","verbose":false,'
        '"node":{"state":"running","ip":"100.64.0.2","tailnet":"me@example.com","health":["a warning"]}}',
      );
      expect(s.state, TailscaleState.running);
      expect(s.ip, '100.64.0.2');
      expect(s.health, ['a warning']);
      expect(s.enabled, isTrue);
    });

    test('needs login carries the link', () {
      final s = TailscaleStatus.fromJson('{"enabled":true,"node":{"state":"needs_login","loginUrl":"https://login.tailscale.com/a/x"}}');
      expect(s.state, TailscaleState.needsLogin);
      expect(s.loginUrl, startsWith('https://login.tailscale.com/'));
    });

    test('a start error wins over the node state', () {
      final s = TailscaleStatus.fromJson('{"enabled":true,"startError":"UnsatisfiedLinkError","node":{"state":"stopped"}}');
      expect(s.state, TailscaleState.error);
      expect(s.error, 'UnsatisfiedLinkError');
    });

    test('garbage becomes unavailable, never an exception', () {
      expect(TailscaleStatus.fromJson('not json').unavailable, isTrue);
      expect(TailscaleStatus.fromJson('{"unavailable":"X"}').unavailable, isTrue);
    });
  });

  group('http routing', () {
    tearDown(() => ForkTailscaleRouting.debugSet(enabled: false));

    test('off: nothing is touched', () {
      ForkTailscaleRouting.debugSet(enabled: false);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('http://100.64.0.1:2283/')), isNull);
    });

    test('on: tailnet hosts use the proxy, everything else is left alone', () {
      const proxy = TailscaleProxy('127.0.0.1', 4321, 'fork', 'secret');
      ForkTailscaleRouting.debugSet(enabled: true, proxy: proxy);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('http://homeserver:2283/')), 'PROXY fork:secret@127.0.0.1:4321');
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('wss://homeserver.tail1234.ts.net/api/socket.io/')), proxy.directive);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('https://photos.example.com/')), isNull);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('http://192.168.1.5/')), isNull);
    });

    test('on but the proxy is not up yet: tailnet hosts fail closed', () {
      ForkTailscaleRouting.debugSet(enabled: true);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('http://homeserver/')), ForkTailscaleRouting.unreachable);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('https://example.com/')), isNull);
    });

    test('state unknown (native side missing): addresses only a tailnet can have fail closed', () {
      ForkTailscaleRouting.debugSet(enabled: false, unknown: true);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('http://100.64.0.1:2283/')), ForkTailscaleRouting.unreachable);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('https://box.tail1234.ts.net/')), ForkTailscaleRouting.unreachable);
      // a short name may be a device at home, and public hosts are never ours
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('http://homeserver/')), isNull);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('https://example.com/')), isNull);
      expect(ForkTailscaleRouting.proxyFor(Uri.parse('http://192.168.1.5/')), isNull);
    });

    test('forkTailnetHostCertain leaves short names out', () {
      expect(forkTailnetHostCertain('100.64.0.1'), isTrue);
      expect(forkTailnetHostCertain('box.tail1234.ts.net'), isTrue);
      expect(forkTailnetHostCertain('fd7a:115c:a1e0::1'), isTrue);
      expect(forkTailnetHostCertain('homeserver'), isFalse);
      expect(forkTailnetHostCertain('example.com'), isFalse);
    });

    test('the proxy password never shows up in toString', () {
      expect(const TailscaleProxy('127.0.0.1', 1, 'fork', 'topsecret').toString(), isNot(contains('topsecret')));
    });
  });

  group('log scrubbing', () {
    test('removes tailnet names, tailscale addresses and this device and tailnet names', () {
      const raw = 'peer box.tail1234.ts.net at 100.64.0.9 and fd7a:115c:a1e0::5 from pixel in family.example';
      final out = TailscaleController.scrubLog(raw, names: ['pixel', 'family.example']);
      for (final secret in ['tail1234', 'ts.net', '100.64', 'fd7a', 'pixel', 'family']) {
        expect(out, isNot(contains(secret)), reason: secret);
      }
    });

    test('short or empty names are ignored rather than blanking every word', () {
      final out = TailscaleController.scrubLog('to be or not', names: ['', 'to']);
      expect(out, 'to be or not');
    });
  });
}
