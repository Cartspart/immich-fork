import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';
import 'package:immich_mobile/fork/network_switch/model/network_switch_prefs.dart';

/// Persists [NetworkSwitchPrefs].
class NetworkSwitchPrefsStore extends ForkSettingsStore<NetworkSwitchPrefs> {
  static const String settingsKey = 'fork.network_switch.prefs';

  NetworkSwitchPrefsStore(Drift db)
    : super.json(
        db,
        settingsKey,
        fromJson: NetworkSwitchPrefs.fromJson,
        toJson: (prefs) => prefs.toJson(),
        fallback: const NetworkSwitchPrefs(),
      );
}
