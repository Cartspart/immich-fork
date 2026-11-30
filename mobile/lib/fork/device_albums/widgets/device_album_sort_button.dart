import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/fork/device_albums/model/device_album_sort.dart';
import 'package:immich_mobile/fork/device_albums/providers/device_albums.provider.dart';

/// Sort menu for the top right of the "On this device" screen.
class DeviceAlbumSortButton extends ConsumerWidget {
  const DeviceAlbumSortButton({super.key});

  static String labelFor(DeviceAlbumSort sort) => switch ((sort.field, sort.ascending)) {
    (DeviceAlbumSortField.name, true) => 'Name (A-Z)',
    (DeviceAlbumSortField.name, false) => 'Name (Z-A)',
    (DeviceAlbumSortField.size, false) => 'Size (largest first)',
    (DeviceAlbumSortField.size, true) => 'Size (smallest first)',
    (DeviceAlbumSortField.updated, false) => 'Updated (newest first)',
    (DeviceAlbumSortField.updated, true) => 'Updated (oldest first)',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(deviceAlbumSortProvider).valueOrNull ?? DeviceAlbumSort.defaults;

    return PopupMenuButton<DeviceAlbumSort>(
      tooltip: 'Sort albums',
      icon: Icon(Icons.sort_rounded, color: context.primaryColor),
      onSelected: ref.read(deviceAlbumSortProvider.notifier).setSort,
      itemBuilder: (context) => [
        const PopupMenuItem<DeviceAlbumSort>(enabled: false, child: Text('Sort albums by')),
        for (final option in DeviceAlbumSort.options)
          CheckedPopupMenuItem<DeviceAlbumSort>(value: option, checked: option == current, child: Text(labelFor(option))),
      ],
    );
  }
}
