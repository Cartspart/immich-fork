import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_service.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_sql.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';
import 'package:immich_mobile/fork/photo_state/data/photo_state_service.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';
import 'package:immich_mobile/providers/infrastructure/action.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/widgets/common/immich_toast.dart';

/// "Empty trash" with the extra "Exclude from backup" choice.
///
/// Returns false when no trashed photo is also in a backed-up phone album, so the caller shows upstream's own dialog.
Future<bool> showEmptyTrashWithExclusion(BuildContext context, WidgetRef ref) async {
  final user = ref.read(currentUserProvider);
  if (user == null) {
    return false;
  }
  final db = ref.read(driftProvider);
  final service = ref.read(backupExclusionServiceProvider);
  final already = (await service.load()).checksums;
  final photos = (await BackupExclusionSql(db).trashedWithSyncedCopy(user.id))
      .where((p) => !already.contains(p.checksum))
      .toList();
  if (photos.isEmpty || !context.mounted) {
    return false;
  }

  final thumbs = await BackupExclusionSql(db).localAssets(photos.map((p) => p.checksum));
  if (!context.mounted) {
    return true;
  }
  final exclude = await showDialog<bool?>(
    context: context,
    builder: (_) => _EmptyTrashDialog(photos: photos, thumbs: thumbs),
  );
  if (exclude == null) {
    return true; // cancelled
  }

  // The exclusion is saved first, so a purge can never be followed by a re-upload. Photos the user chose not to exclude
  // are taken off the trash watch so the purge does not exclude them anyway.
  if (exclude) {
    await service.add([
      for (final p in photos) ExclusionEntry(checksum: p.checksum, addedAt: DateTime.now(), album: p.album),
    ]);
  }
  final result = await ref.read(photoStateServiceProvider).purging(
    exclude ? <String>{} : {for (final p in photos) p.checksum},
    () => ref.read(actionProvider.notifier).emptyTrash(user.id),
  );
  if (context.mounted) {
    ImmichToast.show(
      context: context,
      msg: result.success
          ? context.t.assets_permanently_deleted_count(count: result.count)
          : context.t.scaffold_body_error_occurred,
      toastType: result.success ? ToastType.success : ToastType.error,
    );
  }
  return true;
}

class _EmptyTrashDialog extends StatefulWidget {
  final List<TrashedSyncedPhoto> photos;
  final Map<String, LocalAsset> thumbs;

  const _EmptyTrashDialog({required this.photos, required this.thumbs});

  @override
  State<_EmptyTrashDialog> createState() => _EmptyTrashDialogState();
}

class _EmptyTrashDialogState extends State<_EmptyTrashDialog> {
  bool _exclude = true;

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
      title: Text(context.t.empty_trash),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.t.empty_trash_confirmation),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Exclude from backup'),
              value: _exclude,
              onChanged: (v) => setState(() => _exclude = v),
            ),
            Text(
              '${photos.length} of these ${photos.length == 1 ? 'photo is' : 'photos are'} still on this phone in an album '
              'that is backed up. Once deleted from the server they would be uploaded again, unless they are excluded.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: scheme.outlineVariant),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: photos.length,
                    itemBuilder: (context, i) => ListTile(
                      dense: true,
                      leading: SizedBox(
                        width: 44,
                        height: 44,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: widget.thumbs[photos[i].checksum] == null
                              ? const ColoredBox(color: Colors.black12, child: Icon(Icons.image_outlined))
                              : Thumbnail.fromAsset(asset: widget.thumbs[photos[i].checksum]),
                        ),
                      ),
                      title: Text(photos[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(photos[i].album, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(null), child: Text(context.t.cancel)),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_exclude),
          child: Text(
            context.t.delete_permanently,
            style: TextStyle(color: scheme.error, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}
