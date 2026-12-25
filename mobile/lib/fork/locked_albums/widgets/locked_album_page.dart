import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/locked_albums/data/checksum_filtered_query.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_album_service.dart';
import 'package:immich_mobile/fork/locked_albums/logic/locked_album_logic.dart';
import 'package:immich_mobile/fork/locked_albums/widgets/locked_album_bottom_sheet.dart';
import 'package:immich_mobile/fork/locked_albums/widgets/locked_albums_page.dart';
import 'package:immich_mobile/fork/privacy/recents_guard.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_services.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/widgets/common/mesmerizing_sliver_app_bar.dart';

/// FORK(locked-albums): the photos of one private album, with the same grouping and sorting buttons as everywhere else.
class LockedAlbumPage extends ConsumerWidget {
  final String albumId;

  const LockedAlbumPage({super.key, required this.albumId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(lockedAlbumsProvider).valueOrNull;
    final album = view?.byId(albumId);
    final label = lockedAlbumLabel(albumId, view?.names ?? const {});
    if (view != null && album == null) {
      // Deleted (here or from another phone).
      return const RecentsGuard(child: Scaffold(body: Center(child: Text('This album no longer exists.'))));
    }
    final checksums = ref.watch(lockedAlbumChecksumsProvider(albumId));
    return RecentsGuard(
      child: ProviderScope(
        overrides: [
          timelineServiceProvider.overrideWith((ref) {
            final user = ref.watch(currentUserProvider);
            if (user == null) {
              throw Exception('User must be logged in to access locked folder');
            }
            final members = ref.watch(lockedAlbumChecksumsProvider(albumId));
            final service = createTimelineViewService(
              ref,
              TimelineViewSurface.lockedAlbum,
              (repo, by) => checksumFilteredQuery(repo.locked(user.id, by), members),
            );
            ref.onDispose(service.dispose);
            return service;
          }),
        ],
        child: checksums.isEmpty
            ? Scaffold(
                appBar: AppBar(title: Text(label), actions: [_menuButton(context, ref, label)]),
                body: const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'This album is empty.\nOpen the locked folder, select photos and choose "Add to private album".',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              )
            : Timeline(
                appBar: MesmerizingSliverAppBar(
                  title: label,
                  viewSurface: TimelineViewSurface.lockedAlbum,
                  extraActions: [_menuButton(context, ref, label)],
                ),
                bottomSheet: LockedAlbumBottomSheet(albumId: albumId),
              ),
      ),
    );
  }

  Widget _menuButton(BuildContext context, WidgetRef ref, String label) => PopupMenuButton<String>(
    icon: const Icon(Icons.more_vert_rounded),
    onSelected: (choice) async {
      final deleted = await renameOrDeleteAlbum(context, ref, albumId, label, choice);
      if (deleted && context.mounted) {
        unawaited(Navigator.of(context).maybePop());
      }
    },
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'rename', child: Text('Rename')),
      PopupMenuItem(value: 'delete', child: Text('Delete album')),
    ],
  );
}
