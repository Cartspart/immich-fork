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
  TimelineSortField.taken: 'Date taken',
  TimelineSortField.modified: 'Date modified',
  TimelineSortField.added: 'Date added to Immich',
  TimelineSortField.size: 'File size (largest first)',
};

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

    // Second step: the same group / sort lists as before, opened just under the View button.
    Future<void> showChoice<T>({
      required String title,
      required List<T> values,
      required T current,
      required String Function(T) label,
      required bool Function(T) enabled,
      required void Function(T) onPick,
    }) async {
      final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
      final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
      if (box == null || overlay == null || !context.mounted) {
        return;
      }
      final topLeft = box.localToGlobal(Offset(0, box.size.height), ancestor: overlay);
      final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay);
      final picked = await showMenu<T>(
        context: context,
        position: RelativeRect.fromRect(Rect.fromPoints(topLeft, bottomRight), Offset.zero & overlay.size),
        items: [
          PopupMenuItem<T>(enabled: false, child: Text(title)),
          for (final value in values)
            CheckedPopupMenuItem<T>(
              enabled: enabled(value),
              value: value,
              checked: value == current,
              child: Text(label(value)),
            ),
        ],
      );
      if (picked != null) {
        onPick(picked);
      }
    }

    // One button instead of three, so the app bar keeps its room (and the logo its size).
    return PopupMenuButton<_ViewOption>(
      key: _buttonKey,
      tooltip: 'View options',
      position: PopupMenuPosition.under,
      icon: Icon(Icons.tune_rounded, color: iconColor, shadows: iconShadows),
      onSelected: (option) {
        switch (option) {
          case _ViewOption.group:
            showChoice<TimelineGrouping>(
              title: prefs.sort == TimelineSortField.size ? 'Group by (off while sorting by size)' : 'Group by',
              values: TimelineGrouping.values,
              current: prefs.grouping,
              label: (g) => _groupingLabels[g]!,
              enabled: (_) => prefs.sort != TimelineSortField.size,
              onPick: (g) => notifier.setGrouping(surface, g),
            );
          case _ViewOption.sort:
            showChoice<TimelineSortField>(
              title: 'Sort by',
              values: TimelineSortField.values.where(surface.allowedSorts.contains).toList(),
              current: prefs.sort,
              label: (f) => _sortLabels[f]!,
              enabled: (_) => true,
              onPick: (f) => notifier.setSort(surface, f),
            );
          case _ViewOption.filter:
            showModalBottomSheet<void>(context: context, builder: (_) => _FilterSheet(surface: surface));
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem<_ViewOption>(
          value: _ViewOption.group,
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.calendar_view_month_outlined),
            title: Text('Group'),
          ),
        ),
        if (hasSort)
          const PopupMenuItem<_ViewOption>(
            value: _ViewOption.sort,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.sort_rounded),
              title: Text('Sort'),
            ),
          ),
        if (surface.hasFilter)
          PopupMenuItem<_ViewOption>(
            value: _ViewOption.filter,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.filter_alt_outlined),
              title: Text(filterActive ? 'Filter (on)' : 'Filter'),
            ),
          ),
      ],
    );
  }
}

enum _ViewOption { group, sort, filter }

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
