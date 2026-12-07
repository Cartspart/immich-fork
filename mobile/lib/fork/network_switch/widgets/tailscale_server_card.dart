import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_switch_logic.dart';
import 'package:immich_mobile/fork/network_switch/logic/tailscale_external.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_ui/immich_ui.dart';

/// Shown on the Tailscale page while connected: adds the server's Tailscale address to Networking > External network.
///
/// On first show it adds the address the app is logged in with, if that is a Tailscale address. Otherwise the person
/// types the server's Tailscale address here (checked before it is added).
class TailscaleServerCard extends ConsumerStatefulWidget {
  const TailscaleServerCard({super.key});

  @override
  ConsumerState<TailscaleServerCard> createState() => _TailscaleServerCardState();
}

class _TailscaleServerCardState extends ConsumerState<TailscaleServerCard> {
  final _controller = TextEditingController();
  bool _checking = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_autoAdd());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _autoAdd() async {
    final added = await TailscaleExternal.addCurrentServer(ref);
    if (added != null && mounted) {
      const SnackbarManager().show('Added $added to External network', SnackbarType.success);
    }
  }

  Future<void> _add() async {
    var text = _controller.text.trim();
    if (text.isEmpty) {
      return;
    }
    if (!text.contains('://')) {
      text = 'http://$text';
    }
    if (!ForkNetworkSwitch.isTailnetUrl(text)) {
      setState(() => _error = 'That is not a Tailscale address (100.x.x.x or a device name from your tailnet).');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final ok = await ref.read(authProvider.notifier).validateAuxilaryServerUrl(text);
    if (!mounted) {
      return;
    }
    if (!ok) {
      setState(() {
        _checking = false;
        _error = 'Immich did not answer at that address. Check the address and port (usually :2283) and that the server is online.';
      });
      return;
    }
    await TailscaleExternal.addFirst(ref, text);
    if (!mounted) {
      return;
    }
    setState(() => _checking = false);
    _controller.clear();
    const SnackbarManager().show(
      'Added to External network. Turn on Automatic URL switching in Networking to use it.',
      SnackbarType.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Server address on Tailscale', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            'Add your Immich server\'s Tailscale address so the app uses it whenever you are away from home. It is '
            'added to Networking > External network, at the top.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            enabled: !_checking,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              hintText: 'http://100.x.y.z:2283',
              errorText: _error,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => unawaited(_add()),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _checking ? null : () => unawaited(_add()),
            child: Text(_checking ? 'Checking...' : 'Check and add'),
          ),
        ],
      ),
    );
  }
}
