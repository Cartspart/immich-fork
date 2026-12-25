import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_trash_service.dart';
import 'package:immich_mobile/fork/locked_albums/locked_trash.actions.dart';
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart';
import 'package:immich_mobile/fork/privacy/recents_guard.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_services.dart';
import 'package:immich_mobile/presentation/actions/action.widget.dart';
import 'package:immich_mobile/presentation/actions/asset_debug.action.dart';
import 'package:immich_mobile/presentation/actions/restore.action.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/widgets/common/mesmerizing_sliver_app_bar.dart';

/// FORK(locked-albums): the locked folder's own trash. Photos stay 30 days, can be restored into their old private
/// albums, or deleted for good.
class LockedTrashPage extends ConsumerWidget {
  const LockedTrashPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trashed = ref.watch(lockedTrashedProvider).valueOrNull ?? const [];
    return RecentsGuard(
      child: ProviderScope(
        overrides: [
          timelineServiceProvider.overrideWith((ref) {
            final user = ref.watch(currentUserProvider);
            if (user == null) {
              throw Exception('User must be logged in to access locked folder');
            }
            final service = createTimelineViewService(
              ref,
              TimelineViewSurface.lockedTrash,
              (repo, by) => repo.lockedTrash(user.id, by),
            );
            ref.onDispose(service.dispose);
            return service;
          }),
        ],
        child: trashed.isEmpty
            ? Scaffold(
                appBar: AppBar(title: const Text('Trash')),
                body: const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('The locked trash is empty.', textAlign: TextAlign.center),
                  ),
                ),
              )
            : Timeline(
                appBar: MesmerizingSliverAppBar(
                  title: 'Trash',
                  viewSurface: TimelineViewSurface.lockedTrash,
                  extraActions: [
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert_rounded),
                      onSelected: (choice) => unawaited(_all(context, ref, choice)),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'restore', child: Text('Restore all')),
                        PopupMenuItem(value: 'empty', child: Text('Empty trash')),
                      ],
                    ),
                  ],
                ),
                topSliverWidget: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Text(
                    'Photos here are deleted for good after $kLockedTrashDays days. Restoring puts them back in their private albums.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                topSliverWidgetHeight: 44,
                bottomSheet: const _LockedTrashBar(),
              ),
      ),
    );
  }

  Future<void> _all(BuildContext context, WidgetRef ref, String choice) async {
    final assets = ref.read(lockedTrashedProvider).valueOrNull ?? const [];
    if (assets.isEmpty) {
      return;
    }
    if (choice == 'restore') {
      await restoreLocked(ref, assets);
      return;
    }
    if (await confirmDeleteForever(context, assets.length)) {
      await deleteLockedForever(ref, assets);
    }
  }
}

class _LockedTrashBar extends StatelessWidget {
  const _LockedTrashBar();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        color: context.themeData.canvasColor,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: const SafeArea(
          top: false,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: <ActionColumnButton>[
              .new(action: AssetDebugAction(source: .timeline)),
              .new(action: LockedDeleteForeverAction(source: .timeline)),
              .new(action: RestoreAction(source: .timeline)),
            ],
          ),
        ),
      ),
    );
  }
}
