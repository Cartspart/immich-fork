import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/fork/common/fork_settings_store.dart';
import 'package:immich_mobile/fork/photo_state/data/photo_state_service.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';

/// The "exclude photos removed from the server's trash automatically" switch (on by default).
class AutoExcludeStore extends ForkSettingsStore<bool> {
  static const String settingsKey = 'fork.photo_state.auto_exclude';

  AutoExcludeStore(Drift db)
    : super.raw(
        db,
        settingsKey,
        decode: (raw) => raw != 'false',
        encode: (enabled) => enabled.toString(),
        fallback: true,
      );
}

final forkAutoExcludeProvider = AsyncNotifierProvider<AutoExcludeNotifier, bool>(AutoExcludeNotifier.new);

class AutoExcludeNotifier extends AsyncNotifier<bool> {
  AutoExcludeStore get _store => AutoExcludeStore(ref.read(driftProvider));

  @override
  Future<bool> build() => _store.load();

  Future<void> set(bool enabled) async {
    state = AsyncData(enabled);
    await _store.save(enabled);
    // Turning it off clears the watch, turning it on starts watching what is in the trash now.
    await ref.read(photoStateServiceProvider).reconcile();
  }
}
