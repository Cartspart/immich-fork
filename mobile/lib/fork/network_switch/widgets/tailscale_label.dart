import 'package:flutter/material.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_switch_logic.dart';

/// A small "Tailscale" tag above an address in the External network list when that address is a Tailscale one.
class TailscaleLabel extends StatelessWidget {
  final String url;

  const TailscaleLabel({super.key, required this.url});

  @override
  Widget build(BuildContext context) {
    if (!ForkNetworkSwitch.isTailnetUrl(url)) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: colors.primaryContainer, borderRadius: BorderRadius.circular(8)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.vpn_lock_rounded, size: 14, color: colors.onPrimaryContainer),
            const SizedBox(width: 4),
            Text('Tailscale', style: TextStyle(fontSize: 12, color: colors.onPrimaryContainer)),
          ],
        ),
      ),
    );
  }
}
