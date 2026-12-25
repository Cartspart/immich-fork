import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart'; // FORK(timeline-view)
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_services.dart'; // FORK(timeline-view)
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/bottom_sheet/locked_folder_bottom_sheet.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/widgets/common/mesmerizing_sliver_app_bar.dart';
import 'package:immich_mobile/fork/privacy/recents_guard.dart'; // FORK(recents-guard)
import 'package:immich_mobile/fork/locked_albums/widgets/locked_albums_page.dart'; // FORK(locked-albums)

@RoutePage()
class LockedFolderPage extends ConsumerStatefulWidget {
  const LockedFolderPage({super.key});

  @override
  ConsumerState<LockedFolderPage> createState() => _LockedFolderPageState();
}

class _LockedFolderPageState extends ConsumerState<LockedFolderPage> with WidgetsBindingObserver {
  bool _showOverlay = false;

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
      unawaited(ref.read(authProvider.notifier).lockPinCode());
      unawaited(context.navigateTo(const TabShellRoute()));
      return;
    }
    setState(() {
      _showOverlay = state != AppLifecycleState.resumed;
    });
  }

  @override
  Widget build(BuildContext context) {
    return RecentsGuard( // FORK(recents-guard): grey in the task switcher
      child: ProviderScope(
      overrides: [
        timelineServiceProvider.overrideWith((ref) {
          final user = ref.watch(currentUserProvider);
          if (user == null) {
            throw Exception('User must be logged in to access locked folder');
          }

          final timelineService = createTimelineViewService(ref, TimelineViewSurface.lockedFolder, (repo, by) => repo.locked(user.id, by), sqlSorted: (queries, sort) => queries.locked(user.id, sort), filteredSql: (queries, sort, filter) => queries.locked(user.id, sort, filter: filter)); // FORK(timeline-view)
          ref.onDispose(timelineService.dispose);
          return timelineService;
        }),
      ],
      child: _showOverlay
          ? const SizedBox()
          : PopScope(
              onPopInvokedWithResult: (didPop, _) => didPop ? ref.read(authProvider.notifier).lockPinCode() : null,
              child: Timeline(
                appBar: MesmerizingSliverAppBar(
                  title: context.t.locked_folder,
                  viewSurface: TimelineViewSurface.lockedFolder,
                  // FORK(locked-albums): the private albums
                  extraActions: [
                    IconButton(
                      tooltip: 'Private albums',
                      icon: const Icon(Icons.photo_album_outlined),
                      onPressed: () => unawaited(
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LockedAlbumsPage())),
                      ),
                    ),
                  ],
                ),
                bottomSheet: const LockedFolderBottomSheet(),
              ),
            ),
    ),
    );
  }
}
