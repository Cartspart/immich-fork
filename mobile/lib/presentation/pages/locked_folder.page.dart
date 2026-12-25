import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/fork/privacy/recents_guard.dart'; // FORK(recents-guard)
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart'; // FORK(locked-albums)
import 'package:immich_mobile/fork/privacy/locked_session.dart'; // FORK(locked-albums)
import 'package:immich_mobile/fork/locked_albums/widgets/locked_albums_page.dart'; // FORK(locked-albums)

@RoutePage()
class LockedFolderPage extends ConsumerStatefulWidget {
  const LockedFolderPage({super.key});

  @override
  ConsumerState<LockedFolderPage> createState() => _LockedFolderPageState();
}

class _LockedFolderPageState extends ConsumerState<LockedFolderPage> with WidgetsBindingObserver {
  bool _showOverlay = false;

  /// FORK(locked-albums): when the app went to the background. Coming back within 5 minutes keeps the folder open.
  DateTime? _leftAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) {
      return;
    }
    if (state == AppLifecycleState.paused) {
      // FORK(locked-albums): only note the time; the PIN is asked again after 5 minutes away (see resumed below)
      _leftAt ??= DateTime.now();
      setState(() => _showOverlay = true);
      return;
    }
    if (state == AppLifecycleState.resumed) {
      final leftAt = _leftAt;
      _leftAt = null;
      if (leftAt != null && lockedFolderTimedOut(leftAt, DateTime.now())) {
        unawaited(lockLockedSession(ref.read(authProvider.notifier).lockPinCode));
        unawaited(context.navigateTo(const TabShellRoute()));
        return;
      }
    }
    setState(() {
      _showOverlay = state != AppLifecycleState.resumed;
    });
  }

  @override
  Widget build(BuildContext context) {
    return RecentsGuard( // FORK(recents-guard): grey in the task switcher
      child: _showOverlay
          ? const SizedBox()
          : PopScope(
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) {
                  unawaited(lockLockedSession(ref.read(authProvider.notifier).lockPinCode));
                }
              },
              // FORK(locked-albums): opens on the album list (Recents, Unsorted, Trash, private albums)
              child: const LockedAlbumsPage(),
            ),
    );
  }
}
