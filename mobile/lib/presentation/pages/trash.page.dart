import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/fork/backup_exclusions/widgets/empty_trash_dialog.dart'; // FORK(backup-exclusions)
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart'; // FORK(timeline-view)
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_services.dart'; // FORK(timeline-view)
import 'package:immich_mobile/fork/timeline_view/widgets/timeline_view_buttons.dart'; // FORK(timeline-view)
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/action_buttons/base_action_button.widget.dart';
import 'package:immich_mobile/presentation/widgets/bottom_sheet/trash_bottom_sheet.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/action.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/server_info.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/widgets/common/confirm_dialog.dart';
import 'package:immich_mobile/widgets/common/immich_toast.dart';

@RoutePage()
class TrashPage extends StatelessWidget {
  /// FORK(trash-toast): the day (as in the photo's date taken) of the photo just trashed, set when this page is opened
  /// from the "Moved to trash" message, so the grid scrolls to it.
  final DateTime? focusDate;

  const TrashPage({super.key, this.focusDate});

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        timelineServiceProvider.overrideWith((ref) {
          final user = ref.watch(currentUserProvider);
          if (user == null) {
            throw Exception('User must be logged in to access trash');
          }

          final timelineService = createTimelineViewService(ref, TimelineViewSurface.trash, (repo, by) => repo.trash(user.id, by)); // FORK(timeline-view)
          ref.onDispose(timelineService.dispose);
          return timelineService;
        }),
      ],
      child: Timeline(
        initialScrollDate: focusDate, // FORK(trash-toast)
        appBar: SliverAppBar(
          title: Text(context.t.trash),
          floating: true,
          snap: true,
          pinned: true,
          centerTitle: true,
          elevation: 0,
          actions: const [TimelineViewButtons(surface: TimelineViewSurface.trash), _TrashKebabMenu()], // FORK(timeline-view)
        ),
        topSliverWidgetHeight: 24,
        topSliverWidget: Consumer(
          builder: (context, ref, child) {
            final trashDays = ref.watch(serverInfoProvider.select((v) => v.serverConfig.trashDays));

            return SliverPadding(
              padding: const EdgeInsets.all(16.0),
              sliver: SliverToBoxAdapter(child: Text(context.t.trash_page_info(days: trashDays))),
            );
          },
        ),
        bottomSheet: const TrashBottomBar(),
      ),
    );
  }
}

class _TrashKebabMenu extends ConsumerWidget {
  const _TrashKebabMenu();

  Future<void> _confirmAndRun(
    BuildContext context,
    WidgetRef ref, {
    required String title,
    required String content,
    required Future<ActionResult> Function(String userId) action,
    required String Function(int count) successMsg,
  }) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmDialog(
        title: title,
        content: content,
        onOk: () async {
          final user = ref.read(currentUserProvider);
          if (user == null) {
            return;
          }
          final result = await action(user.id);
          if (!context.mounted) {
            return;
          }
          ImmichToast.show(
            context: context,
            msg: result.success ? successMsg(result.count) : context.t.scaffold_body_error_occurred,
            toastType: result.success ? ToastType.success : ToastType.error,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MenuAnchor(
      consumeOutsideTap: true,
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(context.themeData.scaffoldBackgroundColor),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.grey),
        elevation: const WidgetStatePropertyAll(4),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
      ),
      menuChildren: [
        BaseActionButton(
          label: context.t.empty_trash,
          iconData: Icons.delete_forever_outlined,
          onPressed: () async {
            // FORK(backup-exclusions): offers "Exclude from backup" when trashed photos are still in synced phone albums
            if (await showEmptyTrashWithExclusion(context, ref) || !context.mounted) {
              return;
            }
            await _confirmAndRun(
              context,
              ref,
              title: context.t.empty_trash,
              content: context.t.empty_trash_confirmation,
              action: ref.read(actionProvider.notifier).emptyTrash,
              successMsg: (count) => context.t.assets_permanently_deleted_count(count: count),
            );
          },
          menuItem: true,
        ),
        BaseActionButton(
          label: context.t.restore_all,
          iconData: Icons.restore_outlined,
          onPressed: () => _confirmAndRun(
            context,
            ref,
            title: context.t.restore_all,
            content: context.t.assets_restore_confirmation,
            action: ref.read(actionProvider.notifier).restoreAllTrash,
            successMsg: (count) => context.t.assets_restored_count(count: count),
          ),
          menuItem: true,
        ),
      ],
      builder: (context, controller, child) {
        return IconButton(
          icon: const Icon(Icons.more_vert_rounded),
          onPressed: () => controller.isOpen ? controller.close() : controller.open(),
        );
      },
    );
  }
}
