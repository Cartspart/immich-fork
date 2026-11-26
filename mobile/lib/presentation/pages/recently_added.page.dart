import 'package:auto_route/auto_route.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart'; // FORK(timeline-view)
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_services.dart'; // FORK(timeline-view)
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/widgets/common/mesmerizing_sliver_app_bar.dart';

@RoutePage()
class RecentlyAddedPage extends StatelessWidget {
  const RecentlyAddedPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        timelineServiceProvider.overrideWith((ref) {
          final user = ref.watch(currentUserProvider);
          if (user == null) {
            throw Exception('User must be logged in to access recently taken');
          }

          final timelineService = createTimelineViewService(ref, TimelineViewSurface.recentlyAdded, (repo, by) => repo.recentlyAdded(user.id, by)); // FORK(timeline-view)
          ref.onDispose(timelineService.dispose);
          return timelineService;
        }),
      ],
      child: Timeline(appBar: MesmerizingSliverAppBar(title: context.t.recently_added, viewSurface: TimelineViewSurface.recentlyAdded)),
    );
  }
}
