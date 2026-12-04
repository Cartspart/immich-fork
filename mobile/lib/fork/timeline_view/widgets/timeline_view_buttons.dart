import 'dart:math' show max;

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
  final GlobalKey _buttonKey = GlobalKey();

  // A touch that lands on this button while the menu is open closes the menu (see _showViewMenu); the tap that follows
  // must not open it again.
  DateTime _ignoreOpenUntil = DateTime.fromMillisecondsSinceEpoch(0);

  TimelineViewSurface get surface => widget.surface;

  @override
  Widget build(BuildContext context) {
    final followAlbumAppBarStyle = widget.followAlbumAppBarStyle;
    final prefs = ref.watch(
      timelineViewPrefsProvider.select(
        (value) => (value.valueOrNull ?? TimelineViewPrefsState.defaults).forSurface(surface),
      ),
    );
    final notifier = ref.read(timelineViewPrefsProvider.notifier);

    Color? iconColor = context.primaryColor;
    List<Shadow>? iconShadows;
    if (followAlbumAppBarStyle) {
      final progress = TimelineViewButtons._scrollProgress(context.dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>());
      iconColor = Color.lerp(Colors.white, context.primaryColor, progress);
      iconShadows = [
        if (progress < 0.95)
          Shadow(offset: const Offset(0, 2), blurRadius: 5, color: Colors.black.withValues(alpha: 0.5))
        else
          const Shadow(offset: Offset(0, 2), blurRadius: 0, color: Colors.transparent),
      ];
    }

    final hasSort = surface.allowedSorts.length > 1;
    final filterActive = prefs.filter != TimelineFilter.defaults;

    void openSheet(Widget Function(BuildContext) builder) {
      showModalBottomSheet<void>(context: context, builder: builder);
    }

    final entries = <_MenuEntry>[
      if (hasSort)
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
          filterActive ? 'Filter (on)' : 'Filter',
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
    return IconButton(
      key: _buttonKey,
      tooltip: 'View options',
      icon: Icon(Icons.tune_rounded, color: iconColor, shadows: iconShadows),
      onPressed: () {
        if (DateTime.now().isBefore(_ignoreOpenUntil)) {
          return;
        }
        _showViewMenu(
          context,
          _buttonKey,
          entries,
          onTouchOnAnchor: () => _ignoreOpenUntil = DateTime.now().add(const Duration(milliseconds: 600)),
        );
      },
    );
  }
}

class _MenuEntry {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _MenuEntry(this.icon, this.label, this.onTap);
}

/// A small menu under [anchorKey] that closes the moment a finger touches anywhere else (not when it is lifted, as a
/// normal popup does), while that touch still goes through to what is underneath, so starting to scroll the photos
/// dismisses it and scrolls at once.
void _showViewMenu(
  BuildContext context,
  GlobalKey anchorKey,
  List<_MenuEntry> entries, {
  required VoidCallback onTouchOnAnchor,
}) {
  final box = anchorKey.currentContext?.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(context, rootOverlay: true);
  final overlayBox = overlay.context.findRenderObject() as RenderBox?;
  if (box == null || overlayBox == null) {
    return;
  }
  final anchor = box.localToGlobal(Offset.zero, ancestor: overlayBox) & box.size;
  final theme = Theme.of(context);

  late final OverlayEntry entry;
  var closed = false;
  void close() {
    if (!closed) {
      closed = true;
      entry.remove();
    }
  }

  entry = OverlayEntry(
    builder: (_) => Stack(
      children: [
        // Translucent: it sees the touch, then lets it carry on to the screen below.
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (event) {
              // Touching the View button itself closes the menu and nothing more (no re-open on release).
              if (anchor.contains(overlayBox.globalToLocal(event.position))) {
                onTouchOnAnchor();
              }
              close();
            },
          ),
        ),
        Positioned(
          top: anchor.bottom,
          right: max(8.0, overlayBox.size.width - anchor.right),
          child: Listener(
            behavior: HitTestBehavior.opaque,
            // Fades and grows from the button's corner, like a normal popup menu.
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              builder: (context, t, child) => Opacity(
                opacity: t,
                child: Transform.scale(scale: 0.85 + 0.15 * t, alignment: Alignment.topRight, child: child),
              ),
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
                    for (final e in entries)
                      InkWell(
                        onTap: () {
                          close();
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
      ],
    ),
  );
  overlay.insert(entry);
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
    if (surface.isDeviceScreen) {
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
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('Show photos that are', style: TextStyle(fontWeight: FontWeight.w600)),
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
