import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/network_switch/data/network_switch_prefs_store.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_announcer.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_switch_logic.dart';
import 'package:immich_mobile/fork/network_switch/model/network_switch_prefs.dart';
import 'package:immich_mobile/providers/app_life_cycle.provider.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/server_info.provider.dart';
import 'package:immich_mobile/providers/websocket.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/utils/url_helper.dart';
import 'package:immich_mobile/widgets/common/immich_toast.dart';
import 'package:logging/logging.dart';

/// A stable text form of a connectivity state, used to tell real changes from repeated reports.
String connectivitySignature(List<ConnectivityResult> results) => (results.map((r) => r.name).toList()..sort()).join(',');

/// The saved [NetworkSwitchPrefs], kept in step with [ForkNetworkSwitch] (which the upstream auth service reads).
class NetworkSwitchPrefsNotifier extends Notifier<NetworkSwitchPrefs> {
  NetworkSwitchPrefsStore get _store => NetworkSwitchPrefsStore(ref.read(driftProvider));

  @override
  NetworkSwitchPrefs build() {
    ForkNetworkSwitch.configure(_store.load);
    unawaited(ForkNetworkSwitch.prefs().then((loaded) => state = loaded));
    return ForkNetworkSwitch.current;
  }

  Future<void> save(NetworkSwitchPrefs prefs) async {
    state = prefs;
    ForkNetworkSwitch.update(prefs);
    await _store.save(prefs);
  }
}

final networkSwitchPrefsProvider = NotifierProvider<NetworkSwitchPrefsNotifier, NetworkSwitchPrefs>(
  NetworkSwitchPrefsNotifier.new,
);

/// Re-runs the endpoint choice when the phone's network changes while the app is open (home Wi-Fi <-> mobile data <->
/// other Wi-Fi), so the app moves between the local address and the Tailscale/external one without a restart.
///
/// Created once, when the app lifecycle provider is (hook in `appStateProvider`). Ignores changes while the app is in
/// the background (the resume handler re-checks on return) and while logged out.
class NetworkWatcher {
  static const Duration debounce = Duration(seconds: 3);
  static final Logger _log = Logger('NetworkWatcher');

  final Ref _ref;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Timer? _timer;
  String? _lastSignature;
  bool _running = false;
  bool _again = false;

  NetworkWatcher(this._ref) {
    _ref.read(networkSwitchPrefsProvider); // loads the saved prefs
    NetworkAnnouncer.register(_toast);
    _subscription = Connectivity().onConnectivityChanged.listen(_onChange, onError: (_) {});
    // The stream only reports changes, so the starting state has to be read separately. Without it the first real
    // change (e.g. home Wi-Fi -> mobile data) would be mistaken for the starting state and ignored.
    unawaited(
      Connectivity()
          .checkConnectivity()
          .then((results) => _lastSignature ??= connectivitySignature(results))
          .catchError((_) => ''),
    );
    _ref.onDispose(dispose);
  }

  void _onChange(List<ConnectivityResult> results) {
    final signature = connectivitySignature(results);
    if (signature == _lastSignature) {
      return;
    }
    _lastSignature = signature;
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(_check()));
  }

  Future<void> _check() async {
    if (_running) {
      _again = true; // another change arrived mid-check: look once more afterwards
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _switchOnce();
      } while (_again);
    } catch (error, stackTrace) {
      _log.warning('Network switch failed', error, stackTrace);
    } finally {
      _running = false;
    }
  }

  Future<void> _switchOnce() async {
    final prefs = await ForkNetworkSwitch.prefs();
    final state = _ref.read(appStateProvider);
    final foreground = state == AppLifeCycleEnum.resumed || state == AppLifeCycleEnum.active;
    if (!prefs.liveSwitch || !foreground) {
      return;
    }
    if (!_ref.read(authProvider).isAuthenticated || !_ref.read(appConfigProvider).network.autoEndpointSwitching) {
      return;
    }

    final before = getServerUrl();
    await _ref.read(authProvider.notifier).setOpenApiServiceEndpoint();
    final after = getServerUrl();
    if (after == null || after == before) {
      return;
    }
    _log.info('Server address changed after a network change');
    // an open socket still points at the old address
    _ref.read(websocketProvider.notifier).disconnect();
    await _ref.read(serverInfoProvider.notifier).getServerVersion();
    _ref.read(websocketProvider.notifier).connect();
  }

  Timer? _toastTimer;

  /// Shows [message] with Immich's own toast (small rounded pill above the bottom bar). At app start the choice is made
  /// while the splash screen is still up, so the toast waits (up to about 20 s) until the person is logged in and the
  /// main screen is showing. A newer message replaces one that is still waiting.
  void _toast(String message) {
    _toastTimer?.cancel();
    var tries = 0;
    _toastTimer = Timer.periodic(const Duration(milliseconds: 500), (timer) {
      tries++;
      final context = _ref.read(appRouterProvider).navigatorKey.currentState?.overlay?.context;
      final ready = context != null && context.mounted && _ref.read(authProvider).isAuthenticated;
      if (ready && tries >= 2) {
        timer.cancel();
        ImmichToast.show(context: context, msg: message, durationInSecond: 2);
      } else if (tries >= 40) {
        timer.cancel();
      }
    });
  }

  void dispose() {
    _timer?.cancel();
    _toastTimer?.cancel();
    unawaited(_subscription?.cancel());
  }
}

final networkWatcherProvider = Provider<NetworkWatcher>((ref) => NetworkWatcher(ref));
