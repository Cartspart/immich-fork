import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';
import 'package:immich_mobile/fork/timeline_view/model/timeline_view_models.dart';

/// Persists [TimelineViewPrefsState] (group / sort / filter per screen).
class TimelineViewPrefsStore extends ForkSettingsStore<TimelineViewPrefsState> {
  static const String settingsKey = 'fork.timeline_view.prefs';

  TimelineViewPrefsStore(Drift db)
    : super.json(
        db,
        settingsKey,
        fromJson: TimelineViewPrefsState.fromJson,
        toJson: (state) => state.toJson(),
        fallback: TimelineViewPrefsState.defaults,
      );
}
