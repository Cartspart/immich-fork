import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/fork/album_sorter/model/album_sorter_models.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';

/// Persists [AlbumSorterPrefs] (grid size, per-order resume points, ...).
class AlbumSorterStore extends ForkSettingsStore<AlbumSorterPrefs> {
  static const String settingsKey = 'fork.album_sorter.prefs';

  AlbumSorterStore(Drift db)
    : super.json(
        db,
        settingsKey,
        fromJson: AlbumSorterPrefs.fromJson,
        toJson: (prefs) => prefs.toJson(),
        fallback: const AlbumSorterPrefs(),
      );
}
