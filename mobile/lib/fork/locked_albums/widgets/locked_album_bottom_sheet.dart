import 'package:flutter/material.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/fork/locked_albums/locked_album.actions.dart';
import 'package:immich_mobile/fork/locked_albums/locked_trash.actions.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/presentation/actions/action.widget.dart';
import 'package:immich_mobile/presentation/actions/asset_debug.action.dart';
import 'package:immich_mobile/presentation/actions/download.action.dart';
import 'package:immich_mobile/presentation/actions/lock.action.dart';
import 'package:immich_mobile/presentation/actions/share.action.dart';
import 'package:immich_mobile/presentation/widgets/bottom_sheet/base_bottom_sheet.widget.dart';

/// FORK(locked-albums): the selection bar inside a private album: the locked folder's actions plus "Remove from album".
class LockedAlbumBottomSheet extends StatelessWidget {
  final String albumId;

  const LockedAlbumBottomSheet({super.key, required this.albumId});

  @override
  Widget build(BuildContext context) {
    return BaseBottomSheet(
      initialChildSize: 0.25,
      maxChildSize: 0.4,
      shouldCloseOnMinExtent: false,
      actions: <ActionColumnButton>[
        const .new(action: AssetDebugAction(source: ActionSource.timeline)),
        const .new(action: ShareAction(source: ActionSource.timeline)),
        .new(action: LockedAlbumRemoveAction(source: ActionSource.timeline, albumId: albumId)),
        const .new(action: LockedFavoriteAction(source: ActionSource.timeline)),
        const .new(action: LockedAlbumAddAction(source: ActionSource.timeline)),
        const .new(action: DownloadAction(source: ActionSource.timeline)),
        const .new(action: LockedTrashAction(source: ActionSource.timeline)),
        const .new(action: LockAction(source: ActionSource.timeline)),
      ],
    );
  }
}
