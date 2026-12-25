import 'package:flutter/material.dart';
import 'package:immich_mobile/fork/locked_albums/locked_album.actions.dart'; // FORK(locked-albums)
import 'package:immich_mobile/fork/locked_albums/locked_trash.actions.dart'; // FORK(locked-albums)
import 'package:immich_mobile/presentation/actions/action.widget.dart';
import 'package:immich_mobile/presentation/actions/asset_debug.action.dart';
import 'package:immich_mobile/presentation/actions/download.action.dart';
import 'package:immich_mobile/presentation/actions/lock.action.dart';
import 'package:immich_mobile/presentation/actions/share.action.dart';
import 'package:immich_mobile/presentation/widgets/bottom_sheet/base_bottom_sheet.widget.dart';

class LockedFolderBottomSheet extends StatelessWidget {
  const LockedFolderBottomSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return const BaseBottomSheet(
      initialChildSize: 0.25,
      maxChildSize: 0.4,
      shouldCloseOnMinExtent: false,
      actions: <ActionColumnButton>[
        .new(action: AssetDebugAction(source: .timeline)),
        .new(action: ShareAction(source: .timeline)),
        .new(action: LockedFavoriteAction(source: .timeline)), // FORK(locked-albums)
        .new(action: LockedAlbumAddAction(source: .timeline)), // FORK(locked-albums)
        .new(action: DownloadAction(source: .timeline)),
        .new(action: LockedTrashAction(source: .timeline)), // FORK(locked-albums): own trash instead of Delete
        .new(action: LockAction(source: .timeline)),
      ],
    );
  }
}
