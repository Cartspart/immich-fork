import 'package:flutter/material.dart';
import 'package:immich_mobile/fork/tailscale/widgets/tailscale_settings_page.dart';

/// Settings > Networking: opens the Tailscale page.
class TailscaleTile extends StatelessWidget {
  const TailscaleTile({super.key});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.vpn_lock_rounded),
      title: const Text('Tailscale'),
      subtitle: const Text('Reach your home server remotely without another app'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TailscaleSettingsPage())),
    );
  }
}
