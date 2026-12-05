import 'dart:io';

import 'package:flutter/material.dart';
import 'package:immich_mobile/fork/diagnostics/fork_diagnostics.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Settings > Advanced: share or clear the on-device diagnostic log (see [ForkDiagnostics]).
class DiagnosticsTiles extends StatefulWidget {
  const DiagnosticsTiles({super.key});

  @override
  State<DiagnosticsTiles> createState() => _DiagnosticsTilesState();
}

class _DiagnosticsTilesState extends State<DiagnosticsTiles> {
  Future<void> _share() async {
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    final file = File('${(await getTemporaryDirectory()).path}/fork_diagnostics_${DateTime.now().millisecondsSinceEpoch}.txt');
    await file.writeAsString(await ForkDiagnostics.report());
    try {
      await Share.shareXFiles([XFile(file.path)], subject: 'Immich fork diagnostic log', sharePositionOrigin: origin);
    } finally {
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  Future<void> _clear() async {
    await ForkDiagnostics.clear();
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Diagnostic log cleared')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final crashed = ForkDiagnostics.previousRunEndedAbruptly;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        ListTile(
          leading: Icon(crashed ? Icons.report_problem_outlined : Icons.bug_report_outlined, color: crashed ? scheme.error : null),
          title: const Text('Share diagnostic log'),
          subtitle: Text(
            crashed
                ? 'The app closed unexpectedly last time. Share this log so the cause can be found. '
                    'It holds no photo, album, account or server details.'
                : 'Technical events and memory use for finding crashes. It holds no photo, album, account or server '
                    'details, and is only sent when you share it.',
          ),
          onTap: ForkDiagnostics.isReady ? _share : null,
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline_rounded),
          title: const Text('Clear diagnostic log'),
          onTap: ForkDiagnostics.isReady ? _clear : null,
        ),
      ],
    );
  }
}
