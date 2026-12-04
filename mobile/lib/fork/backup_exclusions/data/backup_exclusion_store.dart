import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';

/// Keeps the [ExclusionState] (the "do not back up" list and its server mirror bookkeeping).
class BackupExclusionStore extends ForkSettingsStore<ExclusionState> {
  static const String settingsKey = 'fork.backup_exclusions';

  BackupExclusionStore(Drift db)
    : super.json(
        db,
        settingsKey,
        fromJson: ExclusionState.fromJson,
        toJson: (state) => state.toJson(),
        fallback: const ExclusionState(),
      );
}
