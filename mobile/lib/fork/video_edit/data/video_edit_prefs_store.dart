import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';

/// Remembers the last answer of the "trash the original?" popup. Default: keep the original.
class VideoEditPrefsStore extends ForkSettingsStore<bool> {
  static const String settingsKey = 'fork.video_edit.trash_original';

  VideoEditPrefsStore(Drift db)
    : super.raw(
        db,
        settingsKey,
        decode: (raw) => raw == 'true',
        encode: (value) => value.toString(),
        fallback: false,
      );
}
