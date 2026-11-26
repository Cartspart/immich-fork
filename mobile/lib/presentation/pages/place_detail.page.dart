import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart'; // FORK(timeline-view)
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_services.dart'; // FORK(timeline-view)
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/widgets/common/mesmerizing_sliver_app_bar.dart';

@RoutePage()
class PlaceDetailPage extends StatelessWidget {
  final String place;

  const PlaceDetailPage({super.key, required this.place});

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        timelineServiceProvider.overrideWith((ref) {
          final timelineService = createTimelineViewService(ref, TimelineViewSurface.place, (repo, by) => repo.place(place, by)); // FORK(timeline-view)
          ref.onDispose(timelineService.dispose);
          return timelineService;
        }),
      ],
      child: Timeline(appBar: MesmerizingSliverAppBar(title: place, viewSurface: TimelineViewSurface.place)),
    );
  }
}
