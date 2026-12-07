import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/fork/network_switch/logic/endpoint_kind.dart';
import 'package:immich_mobile/fork/network_switch/logic/network_switch_logic.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';

/// Keeps the server's Tailscale address in Settings > Networking > External network.
class TailscaleExternal {
  /// Puts [url] at the top of the external list (tried first when away from home). Returns false if it was there already.
  static Future<bool> addFirst(WidgetRef ref, String url) async {
    final current = ref.read(appConfigProvider).network.externalEndpointList;
    final next = withEndpointFirst(current, url);
    if (identical(next, current)) {
      return false;
    }
    await ref.read(settingsProvider).write(SettingsKey.networkExternalEndpointList, next);
    await ref.read(apiServiceProvider).updateHeaders();
    return true;
  }

  /// When the address the app is logged in with is a Tailscale address, adds it to the external list.
  /// Returns the address that was added, or null if nothing changed.
  static Future<String?> addCurrentServer(WidgetRef ref) async {
    final server = Store.tryGet(StoreKey.serverEndpoint);
    if (server == null || !ForkNetworkSwitch.isTailnetUrl(server)) {
      return null;
    }
    final base = server.endsWith('/api') ? server.substring(0, server.length - 4) : server;
    return await addFirst(ref, base) ? base : null;
  }
}
