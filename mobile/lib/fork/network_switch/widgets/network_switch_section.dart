import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_watcher.dart';

/// Extra options under "Automatic URL switching" (Settings > Networking).
class NetworkSwitchSection extends ConsumerWidget {
  final bool enabled;

  const NetworkSwitchSection({super.key, required this.enabled});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(networkSwitchPrefsProvider);
    final notifier = ref.read(networkSwitchPrefsProvider.notifier);
    return Column(
      children: [
        SwitchListTile(
          value: prefs.liveSwitch,
          onChanged: enabled ? (v) => notifier.save(prefs.copyWith(liveSwitch: v)) : null,
          title: const Text('Switch when the network changes'),
          subtitle: const Text(
            'While the app is open, move between the local address and your external / Tailscale address as soon as '
            'you join or leave your home network.',
          ),
        ),
        SwitchListTile(
          value: prefs.detectByReachability,
          onChanged: enabled ? (v) => notifier.save(prefs.copyWith(detectByReachability: v)) : null,
          title: const Text('Detect home by reachability'),
          subtitle: const Text(
            'Use the local address whenever it answers, on any network. Needs no location permission or Wi-Fi name. '
            'Another network that uses the same address would also match, so leave this off if that is possible.',
          ),
        ),
      ],
    );
  }
}
