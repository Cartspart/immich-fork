import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/network_switch/logic/endpoint_kind.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_announcer.dart';

void main() {
  test('endpoint identity ignores scheme default ports, /api and case', () {
    expect(endpointIdentity('http://Box.ts.net:2283/api'), 'box.ts.net:2283');
    expect(endpointIdentity('100.64.0.5:2283'), '100.64.0.5:2283');
    expect(endpointIdentity('https://photos.example.com'), 'photos.example.com:443');
    expect(endpointIdentity(''), isNull);
    expect(endpointIdentity(null), isNull);
  });

  test('sameEndpoint', () {
    expect(sameEndpoint('http://192.168.1.10:2283/api', 'http://192.168.1.10:2283'), isTrue);
    expect(sameEndpoint('http://192.168.1.10:2283', 'http://192.168.1.11:2283'), isFalse);
    expect(sameEndpoint(null, null), isFalse);
  });

  test('classifies local, tailscale and remote addresses', () {
    const local = 'http://192.168.1.10:2283';
    expect(classifyEndpoint('http://192.168.1.10:2283/api', localEndpoint: local), EndpointKind.local);
    expect(classifyEndpoint('http://100.64.0.5:2283/api', localEndpoint: local), EndpointKind.tailscale);
    expect(classifyEndpoint('https://photos.example.com/api', localEndpoint: local), EndpointKind.remote);
    expect(classifyEndpoint('https://photos.example.com/api'), EndpointKind.remote);
  });

  test('switch messages', () {
    expect(switchMessage(EndpointKind.local), contains('local'));
    expect(switchMessage(EndpointKind.tailscale), contains('Tailscale'));
    expect(switchMessage(EndpointKind.remote), contains('remote'));
  });

  test('announcement: using on first choice, switched on change, silent when unchanged', () {
    expect(announcement(null, EndpointKind.tailscale), 'Using Tailscale');
    expect(announcement(null, EndpointKind.local), 'Using local network');
    expect(announcement(null, EndpointKind.remote), 'Using remote network');
    expect(announcement(EndpointKind.local, EndpointKind.local), isNull);
    expect(announcement(EndpointKind.local, EndpointKind.tailscale), 'Switched to Tailscale');
    expect(announcement(EndpointKind.tailscale, EndpointKind.local), contains('local'));
  });

  group('NetworkAnnouncer', () {
    setUp(NetworkAnnouncer.reset);

    test('a message that arrives before anyone listens is delivered on register', () {
      NetworkAnnouncer.announce('http://100.64.0.5:2283/api');
      final got = <String>[];
      NetworkAnnouncer.register(got.add);
      expect(got, ['Using Tailscale']);
    });

    test('says "Using" once, "Switched" on a change, and nothing when unchanged', () {
      final got = <String>[];
      NetworkAnnouncer.register(got.add);
      const local = 'http://192.168.1.10:2283';
      NetworkAnnouncer.announce('http://192.168.1.10:2283/api', localEndpoint: local);
      NetworkAnnouncer.announce('http://192.168.1.10:2283/api', localEndpoint: local);
      NetworkAnnouncer.announce('http://100.64.0.5:2283/api', localEndpoint: local);
      expect(got, ['Using local network', 'Switched to Tailscale']);
    });
  });

  test('withEndpointFirst puts a new address first and keeps an existing one in place', () {
    expect(withEndpointFirst(['https://a.example.com'], 'http://100.64.0.5:2283'), [
      'http://100.64.0.5:2283',
      'https://a.example.com',
    ]);
    final existing = ['https://a.example.com', 'http://100.64.0.5:2283'];
    expect(identical(withEndpointFirst(existing, 'http://100.64.0.5:2283/api'), existing), isTrue);
  });
}
