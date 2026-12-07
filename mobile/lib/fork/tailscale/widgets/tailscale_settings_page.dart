import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/network_switch/widgets/tailscale_server_card.dart'; // FORK(network-switch)
import 'package:immich_mobile/fork/tailscale/model/tailscale_models.dart';
import 'package:immich_mobile/fork/tailscale/providers/tailscale_controller.dart';
import 'package:url_launcher/url_launcher.dart';

/// Settings > Networking > Tailscale: reach the home server through Tailscale without another app.
class TailscaleSettingsPage extends ConsumerStatefulWidget {
  const TailscaleSettingsPage({super.key});

  @override
  ConsumerState<TailscaleSettingsPage> createState() => _TailscaleSettingsPageState();
}

class _TailscaleSettingsPageState extends ConsumerState<TailscaleSettingsPage> {
  final _authKey = TextEditingController();
  final _hostname = TextEditingController();
  bool _hostnameSeeded = false;
  bool _showKey = false;

  @override
  void dispose() {
    _authKey.clear(); // the key is only ever held while the field exists
    _authKey.dispose();
    _hostname.dispose();
    super.dispose();
  }

  /// Opens the sign-in page. Only a Tailscale address is opened: the link comes from the node, and a page that opens
  /// whatever it is handed could be pointed anywhere.
  Future<void> _openLogin(String url) async {
    final uri = Uri.tryParse(url);
    final ok = uri != null && uri.scheme == 'https' && (uri.host == 'tailscale.com' || uri.host.endsWith('.tailscale.com'));
    if (!ok) {
      _snack('Unexpected sign-in address. Nothing was opened.');
      return;
    }
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _snack('Could not open a browser.');
    }
  }

  Future<void> _useAuthKey() async {
    final key = _authKey.text.trim();
    if (key.isEmpty) {
      return;
    }
    await ref.read(tailscaleControllerProvider.notifier).signIn(authKey: key);
    _authKey.clear(); // not kept
    setState(() => _showKey = false);
  }

  Future<void> _confirm(String title, String body, String action, Future<void> Function() run) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    );
    if (yes == true) {
      await run();
    }
  }

  Future<void> _copyLog(String log) async {
    await Clipboard.setData(ClipboardData(text: log.isEmpty ? 'No log yet.' : log));
    _snack('Copied (addresses and names removed).');
  }

  void _snack(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(tailscaleControllerProvider);
    final status = view.status;
    final notifier = ref.read(tailscaleControllerProvider.notifier);
    final theme = Theme.of(context);

    if (!_hostnameSeeded && !status.unavailable) {
      _hostname.text = status.hostname;
      _hostnameSeeded = true;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Tailscale')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 48),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(
              'Reach your home server through your Tailscale network without another app and without using '
              "Android's VPN, so it works next to a VPN you already run. Only connections to Tailscale addresses go "
              'through it; everything else is untouched.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (status.unavailable)
            const ListTile(
              leading: Icon(Icons.error_outline),
              title: Text('Not available in this build'),
              subtitle: Text('The Tailscale library could not be loaded.'),
            )
          else ...[
            _StatusCard(status: status),
            if (status.enabled && status.state == TailscaleState.running) const TailscaleServerCard(), // FORK(network-switch)
            SwitchListTile(
              title: const Text('Connect through Tailscale'),
              subtitle: const Text('Use your tailnet for the server address'),
              value: status.enabled,
              onChanged: view.busy ? null : (on) => unawaited(notifier.setEnabled(on)),
            ),
            if (status.enabled && status.state == TailscaleState.needsLogin) ..._signIn(status),
            if (status.enabled && status.state == TailscaleState.needsMachineAuth)
              const ListTile(
                leading: Icon(Icons.hourglass_top_rounded),
                title: Text('Waiting for approval'),
                subtitle: Text('Approve this device in the Tailscale admin console (Machines), then come back.'),
              ),
            if (view.message != null)
              ListTile(
                leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
                title: Text(view.message!),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: notifier.clearMessage),
              ),
            const Divider(),
            const ListTile(
              title: Text('Server address'),
              subtitle: Text(
                'In the login screen, use your server\'s Tailscale address, for example http://100.101.102.103:2283 or '
                'http://homeserver:2283 (its MagicDNS name). Other addresses keep using the normal network.',
              ),
              leading: Icon(Icons.dns_outlined),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                controller: _hostname,
                decoration: const InputDecoration(
                  labelText: 'Device name',
                  helperText: 'Shown in the Tailscale admin console. Applies the next time Tailscale starts.',
                  border: OutlineInputBorder(),
                ),
                textInputAction: TextInputAction.done,
                onSubmitted: (v) => unawaited(notifier.setHostname(v)),
              ),
            ),
            const Divider(),
            const _PrivacyNotes(),
            const Divider(),
            if (status.enabled || status.state != TailscaleState.stopped) ...[
              ListTile(
                leading: const Icon(Icons.logout_rounded),
                title: const Text('Sign out'),
                subtitle: const Text('Removes this phone from your tailnet and deletes its saved identity.'),
                enabled: !view.busy && status.state == TailscaleState.running,
                onTap: () => unawaited(
                  _confirm(
                    'Sign out of Tailscale?',
                    'This phone is removed from your tailnet. You will need to sign in again to reach your server.',
                    'Sign out',
                    notifier.signOut,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('Forget this device here'),
                subtitle: const Text(
                  'Deletes the saved identity on this phone only (use it if sign-out is not possible). '
                  'The device stays listed in the Tailscale admin console until you remove it there.',
                ),
                enabled: !view.busy,
                onTap: () => unawaited(
                  _confirm(
                    'Forget this device?',
                    'The saved Tailscale identity on this phone is deleted. You will need to sign in again.',
                    'Forget',
                    notifier.resetIdentity,
                  ),
                ),
              ),
            ],
            const Divider(),
            SwitchListTile(
              title: const Text('Keep a network log'),
              subtitle: const Text('For troubleshooting. Kept in memory only (never saved), cleared when the app closes.'),
              value: status.verbose,
              onChanged: (v) => unawaited(notifier.setVerbose(v)),
            ),
            if (status.verbose)
              ExpansionTile(
                leading: const Icon(Icons.article_outlined),
                title: const Text('Show network log'),
                subtitle: const Text('Addresses and device names are removed.'),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: [
                  SelectableText(
                    view.log.isEmpty ? 'No log yet.' : view.log,
                    style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => unawaited(_copyLog(view.log)),
                      icon: const Icon(Icons.copy_rounded),
                      label: const Text('Copy'),
                    ),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }

  List<Widget> _signIn(TailscaleStatus status) {
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FilledButton.icon(
              onPressed: status.loginUrl == null ? null : () => unawaited(_openLogin(status.loginUrl!)),
              icon: const Icon(Icons.login_rounded),
              label: Text(status.loginUrl == null ? 'Getting a sign-in link...' : 'Sign in with Tailscale'),
            ),
            const SizedBox(height: 8),
            Text(
              'Tailscale accounts sign in with Google, Microsoft, GitHub or Apple, not with a password, so this opens '
              "Tailscale's own sign-in page in your browser. Come back here when it says you are connected.",
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      ExpansionTile(
        title: const Text('Use an auth key instead'),
        subtitle: const Text('For a key made in the Tailscale admin console'),
        initiallyExpanded: _showKey,
        onExpansionChanged: (v) => _showKey = v,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          TextField(
            controller: _authKey,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            decoration: const InputDecoration(labelText: 'Auth key', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(onPressed: () => unawaited(_useAuthKey()), child: const Text('Connect')),
          ),
          Text(
            'The key is used once to register this phone and is not saved. Prefer a one-off key that expires, and '
            'revoke it in the admin console afterwards.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ];
  }
}

class _StatusCard extends StatelessWidget {
  final TailscaleStatus status;

  const _StatusCard({required this.status});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, color, title) = switch (status.state) {
      TailscaleState.running => (Icons.check_circle_rounded, Colors.green, 'Connected'),
      TailscaleState.starting => (Icons.sync_rounded, scheme.primary, 'Connecting...'),
      TailscaleState.needsLogin => (Icons.person_outline_rounded, scheme.primary, 'Sign-in needed'),
      TailscaleState.needsMachineAuth => (Icons.hourglass_top_rounded, scheme.primary, 'Waiting for approval'),
      TailscaleState.error => (Icons.error_rounded, scheme.error, 'Problem'),
      TailscaleState.stopped => (Icons.power_settings_new_rounded, scheme.outline, status.enabled ? 'Starting...' : 'Off'),
    };
    final details = [
      if (status.state == TailscaleState.running && status.ip != null) 'This phone: ${status.ip}',
      if (status.state == TailscaleState.running && status.tailnet != null) 'Tailnet: ${status.tailnet}',
      if (status.error != null) status.error!,
      ...status.health,
    ];
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(title),
        subtitle: details.isEmpty ? null : Text(details.join('\n')),
        isThreeLine: details.length > 1,
      ),
    );
  }
}

class _PrivacyNotes extends StatelessWidget {
  const _PrivacyNotes();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    Widget line(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [const Text('•  '), Expanded(child: Text(text, style: style))],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Privacy and security', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          line("This phone's Tailscale keys are encrypted with a key held by Android's secure storage, and are not included in backups."),
          line('No logs or diagnostics are sent to Tailscale. Only what the connection needs goes to Tailscale\'s servers.'),
          line('Only your own devices can be reached: names are matched against your tailnet\'s device list, never looked up on the internet.'),
          line("Other apps on this phone can't use the connection: it is protected by a random password that changes every time it starts."),
        ],
      ),
    );
  }
}
