import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/locked_albums/data/checksum_filtered_query.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_album_service.dart';
import 'package:immich_mobile/fork/locked_albums/data/locked_trash_service.dart';
import 'package:immich_mobile/fork/locked_albums/model/locked_album_models.dart';
import 'package:immich_mobile/fork/privacy/recents_guard.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_services.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/bottom_sheet/locked_folder_bottom_sheet.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/widgets/common/mesmerizing_sliver_app_bar.dart';

enum LockedAutoAlbum { recents, unsorted }

/// FORK(locked-albums): the "Recents" (every locked photo, like the old locked folder) and "Unsorted" (locked photos
/// that are in no private album) auto albums.
class LockedTimelinePage extends ConsumerWidget {
  final LockedAutoAlbum kind;

  const LockedTimelinePage({super.key, required this.kind});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recents = kind == LockedAutoAlbum.recents;
    final surface = recents ? TimelineViewSurface.lockedFolder : TimelineViewSurface.lockedUnsorted;
    return RecentsGuard(
      child: ProviderScope(
        overrides: [
          timelineServiceProvider.overrideWith((ref) {
            final user = ref.watch(currentUserProvider);
            if (user == null) {
              throw Exception('User must be logged in to access locked folder');
            }
            final service = recents
                ? createTimelineViewService(
                    ref,
                    surface,
                    (repo, by) => repo.locked(user.id, by),
                    sqlSorted: (queries, sort) => queries.locked(user.id, sort),
                    filteredSql: (queries, sort, filter) => queries.locked(user.id, sort, filter: filter),
                  )
                : () {
                    final albums = ref.watch(lockedAlbumsProvider.select((v) => v.valueOrNull?.albums)) ?? const [];
                    final all = {for (final a in albums) if (a.id != kLockedFavoritesId) ...a.checksums};
                    return createTimelineViewService(
                      ref,
                      surface,
                      (repo, by) => checksumFilteredQuery(repo.locked(user.id, by), all, invert: true),
                      sqlSorted: (queries, sort) =>
                          checksumFilteredQuery(queries.locked(user.id, sort), all, invert: true, keepOrder: true),
                    );
                  }();
            ref.onDispose(service.dispose);
            return service;
          }),
        ],
        child: Timeline(
          appBar: MesmerizingSliverAppBar(
            title: recents ? 'Recents' : 'Unsorted',
            viewSurface: surface,
          ),
          bottomSheet: const LockedFolderBottomSheet(),
        ),
      ),
    );
  }
}
