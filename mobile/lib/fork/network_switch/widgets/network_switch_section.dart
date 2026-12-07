import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_watcher.dart';

/// Extra options under "Automatic URL switching" (Settings > Networking), and a plain-language explanation of every
/// option on that screen.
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
            'Re-check the address as soon as you join or leave a network while the app is open, and show a short '
            'message when it switches.',
          ),
        ),
        SwitchListTile(
          value: prefs.detectByReachability,
          onChanged: enabled ? (v) => notifier.save(prefs.copyWith(detectByReachability: v)) : null,
          title: const Text('Detect home by reachability'),
          subtitle: const Text(
            'Use the local address whenever the server answers there, instead of matching the Wi-Fi name.',
          ),
        ),
        const _HelpCard(),
      ],
    );
  }
}

class _HelpCard extends StatelessWidget {
  const _HelpCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = theme.textTheme.titleSmall;
    final body = theme.textTheme.bodyMedium;

    Widget item(String title, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: heading),
          const SizedBox(height: 2),
          Text(text, style: body),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ExpansionTile(
        leading: const Icon(Icons.help_outline_rounded),
        title: const Text('What do these settings do?'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          item(
            'The idea',
            'Your server can be reached at different addresses depending on where you are: a local address at home '
            '(fast, never leaves your network) and an external or Tailscale address everywhere else. These settings '
            'let the app pick the right one for you.',
          ),
          item(
            'Automatic URL switching',
            'The main switch. On: each time you open the app or come back to it, it chooses between the local address '
            'and the external addresses below. Off: it always uses the one you logged in with, and everything else on '
            'this screen is ignored.',
          ),
          item(
            'Switch when the network changes',
            'Without this, the choice is only made when you open the app. With it, the app also re-checks while it is '
            'open, a few seconds after your network changes (for example when you leave home Wi-Fi), and shows a short '
            'message such as "Switched to Tailscale".',
          ),
          item(
            'Detect home by reachability',
            'By default the app knows you are home when you are on the Wi-Fi name saved below (this needs the '
            'location permission, because Android hides Wi-Fi names without it). With this on, the app instead tries '
            'the local address on any network and treats you as home if the server answers there. No Wi-Fi name or '
            'permission is needed. Leave it off if another network you use could have the same local address as '
            'your home network, because that network would also look like home.',
          ),
          item(
            'Local network',
            'The Wi-Fi name of your home network and the server\'s address on it, for example '
            'http://192.168.1.10:2283. Used when you are home.',
          ),
          item(
            'External network',
            'Addresses to use when you are not home. The app tries them from top to bottom and uses the first that '
            'answers. Drag to reorder, swipe to delete. Put your Tailscale address (marked "Tailscale") first so away '
            'from home it is used before any public address.',
          ),
          item(
            'Tailscale',
            'Tailscale makes a private connection between your phone and your server without opening your server to '
            'the internet. Turn it on and sign in under Tailscale on this screen, and your server\'s Tailscale address '
            'is added to External network for you.',
          ),
        ],
      ),
    );
  }
}
