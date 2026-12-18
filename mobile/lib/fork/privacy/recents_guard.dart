import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// FORK(recents-guard): while this widget is on screen (the locked folder), the app's picture in the task switcher is
/// hidden. Screenshots are still allowed.
///  - Android 13+: the system is told not to take the recents picture at all.
///  - Older Android: a plain grey cover is put over everything (above every page) the moment the app stops being active.
class RecentsGuard extends StatefulWidget {
  final Widget child;

  const RecentsGuard({super.key, required this.child});

  @override
  State<RecentsGuard> createState() => _RecentsGuardState();
}

class _RecentsGuardState extends State<RecentsGuard> with WidgetsBindingObserver {
  static const _channel = MethodChannel('fork.privacy/recents');

  OverlayEntry? _cover;
  OverlayState? _overlay;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tell(true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _removeCover();
    _tell(false);
    super.dispose();
  }

  void _tell(bool hide) {
    unawaited(_channel.invokeMethod<bool>('hideInRecents', {'hide': hide}).catchError((_) => false));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      _removeCover();
    } else {
      _addCover();
    }
  }

  void _addCover() {
    if (_cover != null) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _overlay = overlay;
    _cover = OverlayEntry(
      builder: (_) => const Positioned.fill(
        child: ColoredBox(
          color: Color(0xFF3A3A3C),
          child: Center(child: Icon(Icons.lock_outline_rounded, size: 56, color: Colors.white54)),
        ),
      ),
    );
    overlay.insert(_cover!);
  }

  void _removeCover() {
    _cover?.remove();
    _cover = null;
    _overlay = null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
