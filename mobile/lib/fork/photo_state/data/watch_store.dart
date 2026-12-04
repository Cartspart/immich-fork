import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';
import 'package:immich_mobile/fork/photo_state/model/photo_state_models.dart';

/// Keeps the [WatchState] (trashed photos being watched, pending notice). Local only, never sent to the server.
class WatchStore extends ForkSettingsStore<WatchState> {
  static const String settingsKey = 'fork.photo_state.watch';

  WatchStore(Drift db)
    : super.json(
        db,
        settingsKey,
        fromJson: WatchState.fromJson,
        toJson: (state) => state.toJson(),
        fallback: const WatchState(),
      );
}
