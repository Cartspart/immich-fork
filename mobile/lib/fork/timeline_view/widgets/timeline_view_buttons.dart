import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_prefs.provider.dart';
import 'package:immich_mobile/widgets/common/immich_sliver_app_bar.dart';

// Strings are intentionally plain English constants, not entries in the app's i18n files: keeping the fork out of the
// translation JSON (and its generated code) is what keeps it patch-friendly. See fork/docs/ for how to localize them.
const Map<TimelineGrouping, String> _groupingLabels = {
  TimelineGrouping.none: 'No grouping',
  TimelineGrouping.day: 'Day',
  TimelineGrouping.week: 'Week',
  TimelineGrouping.month: 'Month',
  TimelineGrouping.year: 'Year',
};

const Map<TimelineSortField, String> _sortLabels = {
  TimelineSortField.taken: 'Date taken (newest first)',
  TimelineSortField.takenOldest: 'Date taken (oldest first)',
  TimelineSortField.modified: 'Date modified (newest first)',
  TimelineSortField.modifiedOldest: 'Date modified (oldest first)',
  TimelineSortField.added: 'Date added to Immich (newest first)',
  TimelineSortField.addedOldest: 'Date added to Immich (oldest first)',
  TimelineSortField.size: 'File size (largest first)',
  TimelineSortField.sizeSmallest: 'File size (smallest first)',
  TimelineSortField.trashed: 'Date trashed (newest first)',
  TimelineSortField.trashedOldest: 'Date trashed (oldest first)',
};

// The order the sort choices are listed in (pairs of newest/oldest).
const List<TimelineSortField> _sortOrder = [
  TimelineSortField.taken,
  TimelineSortField.takenOldest,
  TimelineSortField.modified,
  TimelineSortField.modifiedOldest,
  TimelineSortField.added,
  TimelineSortField.addedOldest,
  TimelineSortField.size,
  TimelineSortField.sizeSmallest,
  TimelineSortField.trashed,
  TimelineSortField.trashedOldest,
];

/// App bar for the photos tab: upstream's default bar plus the two view buttons.
///
/// The flags mirror the defaults of `Timeline.appBar`, which is what the photos tab used before the fork.
Widget timelineViewMainAppBar() => const ImmichSliverAppBar(
  floating: true,
  pinned: false,
  snap: false,
  actions: [TimelineViewButtons.main()],
);

/// The "group by" and "sort by" buttons shown in a screen's app bar.
class TimelineViewButtons extends ConsumerStatefulWidget {
  final TimelineViewSurface surface;

  /// Album screens draw their action icons white-with-shadow over the cover image and fade to the theme color on
  /// scroll. Set to follow that behaviour; otherwise the icons use the theme's primary color like the photos tab.
  final bool followAlbumAppBarStyle;

  const TimelineViewButtons({super.key, required this.surface, this.followAlbumAppBarStyle = false});

  const TimelineViewButtons.main({super.key}) : surface = TimelineViewSurface.main, followAlbumAppBarStyle = false;

  const TimelineViewButtons.albumAppBar({super.key}) : surface = TimelineViewSurface.album, followAlbumAppBarStyle = true;

  @override
  ConsumerState<TimelineViewButtons> createState() => _TimelineViewButtonsState();

  // Same math as the album kebab menu, so the icons fade in lockstep with the other album actions.
  static double _scrollProgress(FlexibleSpaceBarSettings? settings) {
    if (settings == null) {
      return 1.0;
    }
    final deltaExtent = settings.maxExtent - settings.minExtent;
    if (deltaExtent <= 0.0) {
      return 1.0;
    }
    return (1.0 - (settings.currentExtent - settings.minExtent) / deltaExtent).clamp(0.0, 1.0);
  }

}

class _TimelineViewButtonsState extends ConsumerState<TimelineViewButtons> {
  TimelineViewSurface get surface => widget.surface;

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(
      timelineViewPrefsProvider.select(
        (value) => (value.valueOrNull ?? TimelineViewPrefsState.defaults).forSurface(surface),
      ),
    );
    final notifier = ref.read(timelineViewPrefsProvider.notifier);

    Color? iconColor = context.primaryColor;
    List<Shadow>? iconShadows;
    if (widget.followAlbumAppBarStyle) {
      final progress = TimelineViewButtons._scrollProgress(
        context.dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>(),
      );
      iconColor = Color.lerp(Colors.white, context.primaryColor, progress);
      iconShadows = [
        if (progress < 0.95)
          Shadow(offset: const Offset(0, 2), blurRadius: 5, color: Colors.black.withValues(alpha: 0.5))
        else
          const Shadow(offset: Offset(0, 2), blurRadius: 0, color: Colors.transparent),
      ];
    }

    void openSheet(Widget Function(BuildContext) builder) {
      showModalBottomSheet<void>(context: context, builder: builder);
    }

    final entries = <_MenuEntry>[
      if (surface.allowedSorts.length > 1)
        _MenuEntry(
          Icons.sort_rounded,
          'Sort',
          () => openSheet(
            (_) => _ChoiceSheet<TimelineSortField>(
              title: 'Sort by',
              values: _sortOrder.where(surface.allowedSorts.contains).toList(),
              current: prefs.sort,
              label: (f) => _sortLabels[f]!,
              onPick: (f) => notifier.setSort(surface, f),
            ),
          ),
        ),
      if (surface.hasFilter)
        _MenuEntry(
          Icons.filter_alt_outlined,
          prefs.filter != TimelineFilter.defaults ? 'Filter (on)' : 'Filter',
          () => openSheet((_) => _FilterSheet(surface: surface)),
        ),
      _MenuEntry(
        Icons.calendar_view_month_outlined,
        'Group',
        () => openSheet(
          (_) => _ChoiceSheet<TimelineGrouping>(
            title: prefs.sort.isSize ? 'Group by (off while sorting by size)' : 'Group by',
            values: TimelineGrouping.values,
            current: prefs.grouping,
            label: (g) => _groupingLabels[g]!,
            enabled: !prefs.sort.isSize,
            onPick: (g) => notifier.setGrouping(surface, g),
          ),
        ),
      ),
    ];

    // One button instead of three, so the app bar keeps its room (and the logo its size).
    return _ViewMenuButton(
      icon: Icon(Icons.tune_rounded, color: iconColor, shadows: iconShadows),
      entries: entries,
    );
  }
}

class _MenuEntry {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _MenuEntry(this.icon, this.label, this.onTap);
}

/// The View button and its drop-down menu.
///
/// The button is an ordinary [IconButton] that toggles the menu, so pressing it while the menu is open closes it with
/// the same animation, and it can be tapped as fast as you like (the animation just reverses from where it is).
///
/// While the menu is open a transparent layer above the screen watches (never blocks) touches: the menu closes when a
/// touch drags past the scroll slop (start scrolling the gallery) or when a touch completes anywhere outside the menu.
/// Touches that start on the button itself are left to the button, which is what makes the toggle work.
class _ViewMenuButton extends StatefulWidget {
  final Widget icon;
  final List<_MenuEntry> entries;

  const _ViewMenuButton({required this.icon, required this.entries});

  @override
  State<_ViewMenuButton> createState() => _ViewMenuButtonState();
}

class _ViewMenuButtonState extends State<_ViewMenuButton> with SingleTickerProviderStateMixin {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final GlobalKey _buttonKey = GlobalKey();
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    reverseDuration: const Duration(milliseconds: 120),
  )..addStatusListener(_onStatus);

  // The one pointer being watched for a "full press outside", and where it went down.
  int? _watchedPointer;
  Offset _watchedStart = Offset.zero;

  bool get _isOpen => _animation.status == AnimationStatus.forward || _animation.status == AnimationStatus.completed;

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _portal.isShowing) {
      _portal.hide();
    }
  }

  void _toggle() => _isOpen ? _close() : _open();

  void _open() {
    if (!_portal.isShowing) {
      _portal.show();
    }
    _animation.forward();
  }

  void _close() {
    _watchedPointer = null;
    _animation.reverse();
  }

  bool _onButton(Offset globalPosition) {
    final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    return box != null && box.hasSize && (box.localToGlobal(Offset.zero) & box.size).contains(globalPosition);
  }

  void _pointerDown(PointerDownEvent event) {
    // Only an outside touch that starts while the menu is open counts; the button handles its own.
    _watchedPointer = _isOpen && !_onButton(event.position) ? event.pointer : null;
    _watchedStart = event.position;
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer == _watchedPointer && (event.position - _watchedStart).distance > kTouchSlop) {
      _close();
    }
  }

  void _pointerUp(PointerUpEvent event) {
    if (event.pointer == _watchedPointer) {
      _close();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal.targetsRootOverlay(
      controller: _portal,
      overlayChildBuilder: _buildMenu,
      child: CompositedTransformTarget(
        link: _link,
        child: IconButton(
          key: _buttonKey,
          tooltip: 'View options',
          icon: widget.icon,
          onPressed: _toggle,
        ),
      ),
    );
  }

  Widget _buildMenu(BuildContext context) {
    final theme = Theme.of(context);
    final curved = CurvedAnimation(parent: _animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);

    return Stack(
      children: [
        // Translucent: it sees every touch and lets it carry on to the screen below.
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _pointerDown,
            onPointerMove: _pointerMove,
            onPointerUp: _pointerUp,
            onPointerCancel: (_) => _watchedPointer = null,
          ),
        ),
        CompositedTransformFollower(
          link: _link,
          showWhenUnlinked: false,
          targetAnchor: Alignment.bottomRight,
          followerAnchor: Alignment.topRight,
          child: Align(
            alignment: Alignment.topRight,
            child: FadeTransition(
              opacity: curved,
              // Grows from (and shrinks back into) the button's corner, like a normal popup menu.
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.85, end: 1).animate(curved),
                alignment: Alignment.topRight,
                child: Material(
                  elevation: 4,
                  color: theme.colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: IntrinsicWidth(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final e in widget.entries)
                          InkWell(
                            onTap: () {
                              _close();
                              e.onTap();
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                              child: Row(
                                children: [
                                  Icon(e.icon, size: 22),
                                  const SizedBox(width: 14),
                                  Text(e.label, style: theme.textTheme.bodyLarge),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A single-choice list in a bottom sheet. Picking an option applies it and closes the sheet.
class _ChoiceSheet<T> extends StatelessWidget {
  final String title;
  final List<T> values;
  final T current;
  final String Function(T) label;
  final bool enabled;
  final void Function(T) onPick;

  const _ChoiceSheet({
    required this.title,
    required this.values,
    required this.current,
    required this.label,
    required this.onPick,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            for (final value in values)
              ListTile(
                enabled: enabled,
                title: Text(label(value)),
                trailing: value == current ? const Icon(Icons.check_rounded) : null,
                onTap: () {
                  onPick(value);
                  Navigator.of(context).pop();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// Check boxes for the kinds of photos to show. Changes apply immediately.
class _FilterSheet extends ConsumerWidget {
  final TimelineViewSurface surface;

  const _FilterSheet({required this.surface});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(
      timelineViewPrefsProvider.select(
        (value) => (value.valueOrNull ?? TimelineViewPrefsState.defaults).forSurface(surface).filter,
      ),
    );
    final notifier = ref.read(timelineViewPrefsProvider.notifier);

    Widget option(String title, String subtitle, bool value, TimelineFilter Function(bool) change) => CheckboxListTile(
      value: value,
      title: Text(title),
      subtitle: Text(subtitle),
      onChanged: (v) => notifier.setFilter(surface, change(v ?? false)),
    );

    final List<Widget> options;
    if (surface == TimelineViewSurface.lockedFolder) {
      options = [
        option('Videos only', 'Hide photos, show only videos', filter.videosOnly, (v) => filter.copyWith(videosOnly: v)),
      ];
    } else if (surface.isDeviceScreen) {
      options = [
        option('Synced', 'Also on the server', filter.synced, (v) => filter.copyWith(synced: v)),
        option(
          'Device only',
          'Not on the server: waiting to be backed up, or excluded',
          filter.deviceOnly,
          (v) => filter.copyWith(deviceOnly: v),
        ),
      ];
    } else {
      options = [
        option('Synced', 'On the server and on this phone', filter.synced, (v) => filter.copyWith(synced: v)),
        option('Server only', 'On the server, not on this phone', filter.serverOnly, (v) => filter.copyWith(serverOnly: v)),
        if (surface == TimelineViewSurface.main)
          option(
            'Device only',
            'On this phone, not on the server: waiting to be backed up, or excluded',
            filter.deviceOnly,
            (v) => filter.copyWith(deviceOnly: v),
          ),
        option('In trash', 'Deleted on the server, shown with a trash icon', filter.trashed, (v) => filter.copyWith(trashed: v)),
      ];
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                surface == TimelineViewSurface.lockedFolder ? 'Show' : 'Show photos that are',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            ...options,
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: OutlinedButton(
                onPressed: filter == TimelineFilter.defaults ? null : () => notifier.setFilter(surface, TimelineFilter.defaults),
                child: const Text('Reset to default'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
