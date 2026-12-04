import 'package:auto_route/auto_route.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/fork/device_albums/data/recents_timeline_query.dart'; // FORK(device-albums)
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart'; // FORK(timeline-view)
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_services.dart'; // FORK(timeline-view)
import 'package:immich_mobile/presentation/widgets/bottom_sheet/local_album_bottom_sheet.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/widgets/common/mesmerizing_sliver_app_bar.dart';

@RoutePage()
class LocalTimelinePage extends StatelessWidget {
  final LocalAlbum album;

  const LocalTimelinePage({super.key, required this.album});

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        timelineServiceProvider.overrideWith((ref) {
          // FORK(device-albums): the virtual "Recents" album shows every device photo; real albums are unchanged.
          final isRecents = album.id == recentsAlbumId;
          final timelineService = createTimelineViewService(
            ref,
            isRecents ? TimelineViewSurface.recents : TimelineViewSurface.localAlbum,
            (repo, by) => isRecents ? RecentsTimelineQuery(repo.attachedDatabase).query : repo.localAlbum(album.id, by),
            // FORK(photo-state): date modified and the synced / device-only filter are answered by the fork's SQL
            sqlSorted: (queries, sort) => queries.device(isRecents ? null : album.id, sort),
            filteredSql: (queries, sort, filter) => queries.device(isRecents ? null : album.id, sort, filter: filter),
          ); // FORK(timeline-view)
          ref.onDispose(timelineService.dispose);
          return timelineService;
        }),
      ],
      child: Timeline(
        appBar: MesmerizingSliverAppBar(
          title: album.name,
          viewSurface: album.id == recentsAlbumId ? TimelineViewSurface.recents : TimelineViewSurface.localAlbum, // FORK(device-albums)
        ),
        bottomSheet: const LocalAlbumBottomSheet(),
        showStorageIndicator: true,
      ),
    );
  }
}
