import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/app/settings.drift.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_service.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_sql.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/utils/error_handler.dart';

/// What "delete" does to a photo that is both on the server and on this phone.
enum DualDeleteMode {
  /// Server trash and phone trash (what upstream does).
  both,

  /// Server trash only; the phone copy stays and, if its album is backed up, is excluded from backup.
  serverOnly,

  /// Phone only; the server copy stays.
  deviceOnly,
}

/// Remembers the last choice for photos that are on both, as one row in the `settings` table.
class SmartDeleteStore {
  static const String settingsKey = 'fork.smart_delete.dual_mode';

  final Drift _db;

  const SmartDeleteStore(this._db);

  Future<DualDeleteMode> load() async {
    try {
      final row = await (_db.select(_db.settingsEntity)..where((t) => t.key.equals(settingsKey))).getSingleOrNull();
      return DualDeleteMode.values.firstWhere((m) => m.name == row?.value, orElse: () => DualDeleteMode.both);
    } catch (_) {
      return DualDeleteMode.both;
    }
  }

  Future<void> save(DualDeleteMode mode) {
    return _db
        .into(_db.settingsEntity)
        .insertOnConflictUpdate(
          SettingsEntityCompanion.insert(key: settingsKey, value: Value(mode.name), updatedAt: Value(DateTime.now())),
        );
  }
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
      if (asset.ownerId != authUserId) {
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

  Future<void> run(DualDeleteMode mode) => _run(context, ref, source, selection, mode, cleanupLocal);

  return ActionItem(
    icon: Icons.delete_outline,
    iconWidget: _DeleteIcon(server: selection.hasServer, device: selection.hasDevice),
    label: label,
    onAction: () async => run(await SmartDeleteStore(ref.read(driftProvider)).load()),
    onSecondaryAction: selection.both.isEmpty
        ? null
        : () async {
            final store = SmartDeleteStore(ref.read(driftProvider));
            final chosen = await showModalBottomSheet<DualDeleteMode>(
              context: context,
              builder: (_) => _ModeSheet(current: DualDeleteMode.both, loadCurrent: store.load),
            );
            if (chosen == null) {
              return;
            }
            await store.save(chosen);
            await run(chosen);
          },
  );
}

Future<void> _run(
  BuildContext context,
  WidgetRef ref,
  ActionSource source,
  SmartSelection selection,
  DualDeleteMode mode,
  Future<int> Function(BuildContext, WidgetRef, List<String>, {bool isLocalOnly}) cleanupLocal,
) async {
  final assetService = ref.read(assetServiceProvider);
  final toast = ref.read(toastServiceProvider);
  final exclusions = ref.read(backupExclusionServiceProvider);

  final trashServer = [...selection.serverIds, if (mode != DualDeleteMode.deviceOnly) ...selection.both.map((b) => b.remoteId)];
  final deleteLocal = [
    ...selection.deviceOnly.map((d) => d.localId),
    if (mode != DualDeleteMode.serverOnly) ...selection.both.map((b) => b.localId),
  ];
  final deletedChecksums = <String>{
    for (final d in selection.deviceOnly)
      if (d.checksum != null) d.checksum!,
    if (mode != DualDeleteMode.serverOnly)
      for (final b in selection.both)
        if (b.checksum != null) b.checksum!,
  };

  List<ExclusionEntry> added = const [];
  try {
    // 1. The phone copies first (like upstream): if you decline Android's prompt, nothing else happens.
    var deviceCount = 0;
    if (deleteLocal.isNotEmpty) {
      deviceCount = await cleanupLocal(context, ref, deleteLocal, isLocalOnly: selection.deviceOnly.isNotEmpty);
      if (deviceCount <= 0) {
        return;
      }
      // A photo that is gone from the phone has no business on the "do not back up" list.
      await exclusions.remove(deletedChecksums);
    }

    // 2. Server only while the phone copy stays: keep it from coming back through backup.
    if (mode == DualDeleteMode.serverOnly && selection.both.isNotEmpty) {
      final info = await BackupExclusionSql(ref.read(driftProvider)).syncedInfo(selection.both.map((b) => b.localId));
      added = [for (final i in info) ExclusionEntry(checksum: i.checksum, addedAt: DateTime.now(), album: i.album)];
      if (added.isNotEmpty) {
        await exclusions.add(added);
      }
    }

    // 3. The server.
    if (trashServer.isNotEmpty) {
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
    toast.success(
      message,
      toast: trashServer.isEmpty ? null : ToastOption(onUndo: () => assetService.restoreTrash(trashServer)),
    );
    ref.read(clearSelectionProvider(source))();
  } catch (error, stack) {
    if (added.isNotEmpty) {
      try {
        await exclusions.remove({for (final e in added) e.checksum});
      } catch (_) {}
    }
    handleError(error, stack: stack, description: "Failed to delete assets");
  }
}

/// A trash can with a small cloud (server) and/or phone (device) in the corner.
class _DeleteIcon extends StatelessWidget {
  final bool server;
  final bool device;

  const _DeleteIcon({required this.server, required this.device});

  @override
  Widget build(BuildContext context) {
    final size = IconTheme.of(context).size ?? 24;
    Widget badge(IconData icon) => Container(
      width: size * 0.55,
      height: size * 0.55,
      decoration: const BoxDecoration(color: Colors.black87, shape: BoxShape.circle),
      child: Icon(icon, size: size * 0.38, color: Colors.white),
    );
    return SizedBox(
      width: size * 1.3,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Icon(Icons.delete_outline, size: size),
          if (server) Positioned(right: -size * 0.05, bottom: -size * 0.1, child: badge(Icons.cloud)),
          if (device) Positioned(left: -size * 0.05, bottom: -size * 0.1, child: badge(Icons.smartphone)),
        ],
      ),
    );
  }
}

class _ModeSheet extends StatefulWidget {
  final DualDeleteMode current;
  final Future<DualDeleteMode> Function() loadCurrent;

  const _ModeSheet({required this.current, required this.loadCurrent});

  @override
  State<_ModeSheet> createState() => _ModeSheetState();
}

class _ModeSheetState extends State<_ModeSheet> {
  late DualDeleteMode _current = widget.current;

  @override
  void initState() {
    super.initState();
    unawaited(widget.loadCurrent().then((m) {
      if (mounted) {
        setState(() => _current = m);
      }
    }));
  }

  @override
  Widget build(BuildContext context) {
    Widget option(DualDeleteMode mode, IconData icon, String title, String subtitle) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: _current == mode ? const Icon(Icons.check_rounded) : null,
      onTap: () => Navigator.of(context).pop(mode),
    );
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('Delete photos that are on the server and this phone', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          option(DualDeleteMode.both, Icons.delete_sweep_outlined, 'From server and device', 'Both copies go to their trash'),
          option(
            DualDeleteMode.serverOnly,
            Icons.cloud_off_outlined,
            'From server only',
            'Keeps the phone copy and stops it from being backed up again',
          ),
          option(DualDeleteMode.deviceOnly, Icons.phonelink_erase_outlined, 'From device only', 'Keeps the copy on the server'),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
