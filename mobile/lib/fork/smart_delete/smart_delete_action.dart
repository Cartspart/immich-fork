import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';
import 'package:immich_mobile/fork/photo_state/data/photo_state_service.dart';
import 'package:immich_mobile/fork/smart_delete/trash_toast.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';
import 'package:immich_mobile/fork/timeline_view/providers/timeline_view_prefs.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/fork/photo_state/logic/photo_state_logic.dart';
import 'package:immich_mobile/fork/photo_state/model/photo_state_models.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/utils/error_handler.dart';
import 'package:immich_ui/immich_ui.dart' show ImmichIconSize;

/// Remembers the last choice for photos that are on both (stored as the mode's name).
class SmartDeleteStore extends ForkSettingsStore<DualDeleteMode> {
  static const String settingsKey = 'fork.smart_delete.dual_mode';

  SmartDeleteStore(Drift db)
    : super.raw(
        db,
        settingsKey,
        decode: (raw) => DualDeleteMode.values.firstWhere((m) => m.name == raw, orElse: () => DualDeleteMode.both),
        encode: (mode) => mode.name,
        fallback: DualDeleteMode.both,
      );
}

typedef _Both = ({String remoteId, String localId, String? checksum});

/// The selection split by where each photo lives.
class SmartSelection {
  /// Server-only photos (owned by the user).
  final List<String> serverIds;

  /// Phone-only photos: local id and checksum.
  final List<({String localId, String? checksum})> deviceOnly;

  /// Photos on both.
  final List<_Both> both;

  const SmartSelection({required this.serverIds, required this.deviceOnly, required this.both});

  bool get isEmpty => serverIds.isEmpty && deviceOnly.isEmpty && both.isEmpty;
  bool get hasServer => serverIds.isNotEmpty || both.isNotEmpty;
  bool get hasDevice => deviceOnly.isNotEmpty || both.isNotEmpty;
}

SmartSelection? _selectionOf(Iterable<BaseAsset> assets, String authUserId) {
  final serverIds = <String>[];
  final deviceOnly = <({String localId, String? checksum})>[];
  final both = <_Both>[];
  for (final asset in assets) {
    if (asset is RemoteAsset) {
      // Photos already in the server trash (shown when the timeline filter allows it) are not trashed again.
      if (asset.ownerId != authUserId || asset.isTrashed) {
        continue;
      }
      final localId = asset.localId;
      if (localId == null) {
        serverIds.add(asset.id);
      } else {
        both.add((remoteId: asset.id, localId: localId, checksum: asset.checksum));
      }
    } else if (asset.localId case final localId?) {
      deviceOnly.add((localId: localId, checksum: asset.checksum));
    }
  }
  final selection = SmartSelection(serverIds: serverIds, deviceOnly: deviceOnly, both: both);
  return selection.isEmpty ? null : selection;
}

/// The remembered choice, so the icon can show it. Invalidated whenever it is saved.
final _dualModeProvider = FutureProvider.autoDispose<DualDeleteMode>(
  (ref) => SmartDeleteStore(ref.read(driftProvider)).load(),
);

final _smartSelectionProvider = Provider.family.autoDispose<SmartSelection?, ActionSource>((ref, source) {
  final assets = ref.watch(assetsActionProvider(source));
  return _selectionOf(assets, ref.watch(authUserProvider).id);
}, dependencies: [assetsActionProvider]);

/// Delete that knows where a photo lives. The icon shows it (cloud: server only, phone: device only, both: both), a tap
/// uses the remembered choice for photos on both, and a long press lets you pick.
///
/// Called from upstream's `DeleteAction.create`; returns null when upstream's own behaviour should stay (permanent
/// deletes, i.e. photos already in the trash or the locked folder, or a server without trash).
ActionItem? forkSmartDeleteItem(
  BuildContext context,
  WidgetRef ref,
  ActionSource source, {
  required bool trash,
  required String label,
  required Future<int> Function(BuildContext, WidgetRef, List<String>, {bool isLocalOnly}) cleanupLocal,
}) {
  if (!trash) {
    return null;
  }
  final selection = ref.watch(_smartSelectionProvider(source));
  if (selection == null) {
    return null;
  }

  Future<void> run(DualDeleteMode mode) => _run(context, ref, source, selection, mode, cleanupLocal, focusAsset: ref.read(assetsActionProvider(source)).firstOrNull);

  // A single stacked photo (the viewer): a long press can delete the whole stack.
  final viewed = ref.watch(assetsActionProvider(source)).toList(growable: false);
  final stacked = viewed.length == 1 && viewed.first is RemoteAsset && (viewed.first as RemoteAsset).stackId != null
      ? viewed.first as RemoteAsset
      : null;

  // The icon shows what a tap will do: photos on both follow the remembered choice.
  final remembered = ref.watch(_dualModeProvider).valueOrNull ?? DualDeleteMode.both;
  final hasBoth = selection.both.isNotEmpty;
  final showServer = selection.serverIds.isNotEmpty || (hasBoth && remembered != DualDeleteMode.deviceOnly);
  final showDevice = selection.deviceOnly.isNotEmpty || (hasBoth && remembered != DualDeleteMode.serverOnly);

  return ActionItem(
    icon: Icons.delete_outline,
    iconWidget: _DeleteIcon(server: showServer, device: showDevice),
    label: label,
    onAction: () async => run(await SmartDeleteStore(ref.read(driftProvider)).load()),
    onSecondaryAction: (selection.both.isEmpty && stacked == null)
        ? null
        : () async {
            final store = SmartDeleteStore(ref.read(driftProvider));
            // For a stacked photo the sheet also offers deleting every photo of the stack.
            SmartSelection? wholeStack;
            var stackCount = 0;
            if (stacked != null) {
              try {
                final stack = await ref.read(assetServiceProvider).getStack(stacked);
                stackCount = stack.length;
                if (stack.length > 1) {
                  wholeStack = _selectionOf(stack, ref.read(authUserProvider).id);
                }
              } catch (_) {
                // Without the stack the sheet just offers the current photo.
              }
            }
            if (!context.mounted) {
              return;
            }
            final choice = await showModalBottomSheet<_DeleteChoice>(
              context: context,
              builder: (_) => _DeleteSheet(
                single: selection,
                stack: wholeStack,
                stackCount: stackCount,
                loadCurrent: store.load,
              ),
            );
            if (choice == null) {
              return;
            }
            final target = choice.wholeStack && wholeStack != null ? wholeStack : selection;
            if (target.both.isNotEmpty) {
              await store.save(choice.mode);
              ref.invalidate(_dualModeProvider);
            }
            await _run(context, ref, source, target, choice.mode, cleanupLocal, focusAsset: viewed.firstOrNull);
          },
  );
}

Future<void> _run(
  BuildContext context,
  WidgetRef ref,
  ActionSource source,
  SmartSelection selection,
  DualDeleteMode mode,
  Future<int> Function(BuildContext, WidgetRef, List<String>, {bool isLocalOnly}) cleanupLocal, {
  BaseAsset? focusAsset,
}) async {
  final router = ref.read(appRouterProvider);
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final trashSort = ref.read(timelineViewPrefsProvider).valueOrNull?.forSurface(TimelineViewSurface.trash).sort;
  final assetService = ref.read(assetServiceProvider);
  final toast = ref.read(toastServiceProvider);
  final photoState = ref.read(photoStateServiceProvider);

  final plan = planDelete(
    DeleteSelection(
      serverIds: selection.serverIds,
      deviceOnly: selection.deviceOnly,
      both: selection.both,
    ),
    mode,
  );
  final trashServer = plan.trashServerIds;

  // "Server only" is an explicit request about the server: those photos are trashed first, and declining Android's
  // prompt for a phone-only photo in the same selection does not cancel it. In every other mode the phone prompt comes
  // first, so declining it cancels everything (as upstream does).
  final serverFirst = mode == DualDeleteMode.serverOnly;

  try {
    var deviceCount = 0;
    if (serverFirst && trashServer.isNotEmpty) {
      await assetService.trash(trashServer);
    }

    if (plan.deleteLocalIds.isNotEmpty) {
      deviceCount = await cleanupLocal(context, ref, plan.deleteLocalIds, isLocalOnly: selection.deviceOnly.isNotEmpty);
      if (deviceCount > 0) {
        // A photo that left the phone cannot stay on the "do not back up" list.
        await photoState.onLeftPhone(plan.clearExclusionFor);
      } else if (!(serverFirst && trashServer.isNotEmpty)) {
        return;
      }
    }

    // Deleting never excludes a photo from backup: it waits in the trash, and only when it leaves the trash while
    // still on the phone does it get excluded (see PhotoStateService).
    if (!serverFirst && trashServer.isNotEmpty) {
      await assetService.trash(trashServer);
    }

    if (!context.mounted) {
      return;
    }
    final String message;
    if (trashServer.isNotEmpty) {
      message = context.t.trash_action_prompt(count: trashServer.length);
    } else {
      message = context.t.cleanup_deleted_assets(count: deviceCount);
    }
    Future<void> undo() async {
      await assetService.restoreTrash(trashServer);
      unawaited(photoState.reconcile());
    }

    // Tapping the message opens the trash at the photo just deleted; back returns to where you were.
    void openTrash() => unawaited(router.push(TrashRoute(focusDate: _trashFocusDate(focusAsset, trashSort))));
    final linkWord = context.t.trash;

    if (trashServer.isNotEmpty && source == ActionSource.viewer && overlay != null) {
      // In the viewer the usual snackbar would cover the thumbnails of a stack, so this one sits lower.
      TrashToast.show(
        overlay,
        message: message,
        linkWord: linkWord,
        undoLabel: context.t.undo,
        onOpenTrash: openTrash,
        onUndo: undo,
      );
    } else {
      toast.success(
        message,
        toast: trashServer.isEmpty ? null : ToastOption(onUndo: undo, onTap: openTrash, linkWord: linkWord),
      );
    }
    ref.read(clearSelectionProvider(source))();
  } catch (error, stack) {
    handleError(error, stack: stack, description: "Failed to delete assets");
  }
}

/// The day to scroll the trash to for [asset], which depends on how the trash is sorted: by date taken it sits on the
/// photo's own day, by date trashed or modified it is among today's. (By size there are no days: no scrolling.)
DateTime? _trashFocusDate(BaseAsset? asset, TimelineSortField? sort) {
  switch (sort?.field ?? TimelineSortField.taken) {
    case TimelineSortField.trashed || TimelineSortField.modified:
      return DateTime.now();
    case TimelineSortField.size:
      return null;
    default:
      return asset?.createdAt.toLocal();
  }
}

/// A trash can with a small cloud (server) and/or phone (device) in the corner. Same size and box as the other
/// action icons so it lines up with them.
class _DeleteIcon extends StatelessWidget {
  final bool server;
  final bool device;

  const _DeleteIcon({required this.server, required this.device});

  @override
  Widget build(BuildContext context) {
    const size = ImmichIconSize.md;
    Widget badge(IconData icon) => Container(
      width: size * 0.6,
      height: size * 0.6,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        shape: BoxShape.circle,
        border: Border.all(color: Theme.of(context).colorScheme.surface, width: 1),
      ),
      child: Icon(icon, size: size * 0.42, color: Theme.of(context).colorScheme.onSurface),
    );
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          const Icon(Icons.delete_outline, size: size),
          if (server) Positioned(right: -size * 0.2, bottom: -size * 0.15, child: badge(Icons.cloud)),
          if (device) Positioned(left: -size * 0.2, bottom: -size * 0.15, child: badge(Icons.smartphone)),
        ],
      ),
    );
  }
}

/// What the long-press sheet returns.
class _DeleteChoice {
  final bool wholeStack;
  final DualDeleteMode mode;

  const _DeleteChoice({required this.wholeStack, required this.mode});
}

/// Long-press sheet: for a stacked photo first whether to delete just this photo or the whole stack, then (for photos on
/// both the server and this phone) where to delete from.
class _DeleteSheet extends StatefulWidget {
  final SmartSelection single;
  final SmartSelection? stack;
  final int stackCount;
  final Future<DualDeleteMode> Function() loadCurrent;

  const _DeleteSheet({required this.single, required this.stack, required this.stackCount, required this.loadCurrent});

  @override
  State<_DeleteSheet> createState() => _DeleteSheetState();
}

class _DeleteSheetState extends State<_DeleteSheet> {
  DualDeleteMode _current = DualDeleteMode.both;
  bool _wholeStack = false;

  @override
  void initState() {
    super.initState();
    unawaited(widget.loadCurrent().then((m) {
      if (mounted) {
        setState(() => _current = m);
      }
    }));
  }

  SmartSelection get _active => _wholeStack && widget.stack != null ? widget.stack! : widget.single;

  int get _count => _active.serverIds.length + _active.deviceOnly.length + _active.both.length;

  @override
  Widget build(BuildContext context) {
    void choose(DualDeleteMode mode) => Navigator.of(context).pop(_DeleteChoice(wholeStack: _wholeStack, mode: mode));

    Widget option(DualDeleteMode mode, IconData icon, String title, String subtitle) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: _current == mode ? const Icon(Icons.check_rounded) : null,
      onTap: () => choose(mode),
    );
    final stackInfo = widget.stack;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (stackInfo != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  const ButtonSegment(value: false, label: Text('This photo')),
                  ButtonSegment(value: true, label: Text('Whole stack (${widget.stackCount})')),
                ],
                selected: {_wholeStack},
                onSelectionChanged: (v) => setState(() => _wholeStack = v.first),
              ),
            ),
          if (_active.both.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                _count == 1
                    ? 'Delete a photo that is on the server and this phone'
                    : 'Delete $_count photos; those on the server and this phone:',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            option(DualDeleteMode.both, Icons.delete_sweep_outlined, 'From server and device', 'Both copies go to their trash'),
            option(
              DualDeleteMode.serverOnly,
              Icons.cloud_off_outlined,
              'From server only',
              'Keeps the phone copy; it waits in the server trash',
            ),
            option(DualDeleteMode.deviceOnly, Icons.phonelink_erase_outlined, 'From device only', 'Keeps the copy on the server'),
          ] else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: FilledButton.icon(
                onPressed: () => choose(_current),
                icon: const Icon(Icons.delete_outline),
                label: Text(_count == 1 ? 'Move to trash' : 'Move $_count photos to trash'),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
