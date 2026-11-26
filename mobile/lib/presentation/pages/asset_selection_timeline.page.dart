import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart'; // FORK(timeline-view)
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_services.dart'; // FORK(timeline-view)
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/timeline/multiselect.provider.dart';

@RoutePage()
class AssetSelectionTimelinePage extends StatelessWidget {
  final Set<BaseAsset> lockedSelectionAssets;
  const AssetSelectionTimelinePage({super.key, this.lockedSelectionAssets = const {}});

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        multiSelectProvider.overrideWith(
          () => MultiSelectNotifier(
            MultiSelectState(selectedAssets: {}, lockedSelectionAssets: lockedSelectionAssets, forceEnable: true),
          ),
        ),
        timelineServiceProvider.overrideWith((ref) {
          final timelineUsers = ref.watch(timelineUsersProvider).valueOrNull ?? [];
          final timelineService = createTimelineViewService(ref, TimelineViewSurface.picker, (repo, by) => repo.main(timelineUsers, by), sqlSorted: (queries, sort) => queries.main(timelineUsers, sort)); // FORK(timeline-view)
          ref.onDispose(timelineService.dispose);
          return timelineService;
        }),
      ],
      child: const Timeline(showStorageIndicator: true),
    );
  }
}
