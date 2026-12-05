import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/photo_state/data/auto_exclude_setting.dart';
import 'package:immich_ui/immich_ui.dart';

/// Settings switch (Backup settings) for the trash monitor that excludes photos from backup automatically once they
/// vanish from the server's trash while still on this phone.
class AutoExcludeTile extends ConsumerWidget {
  const AutoExcludeTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(forkAutoExcludeProvider).valueOrNull ?? true;
    return Padding(
      padding: const EdgeInsets.only(left: 8.0),
      child: SettingListTile(
        title: 'Exclude photos removed from server trash',
        subtitle:
            'Watches the server trash. When a photo that is in a backed-up album here leaves the trash (emptied here or '
            'on another device), it is added to the do-not-back-up list so it is not uploaded again, and you get a '
            'notification. Turn off to leave those photos to back up again.',
        trailing: Switch(value: enabled, onChanged: (v) => ref.read(forkAutoExcludeProvider.notifier).set(v)),
      ),
    );
  }
}
