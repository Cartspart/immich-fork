import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_service.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_sql.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';
import 'package:immich_mobile/fork/photo_state/data/auto_exclude_setting.dart';
import 'package:immich_mobile/fork/photo_state/data/photo_state_sql.dart';
import 'package:immich_mobile/fork/photo_state/data/watch_store.dart';
import 'package:immich_mobile/fork/photo_state/logic/photo_state_logic.dart';
import 'package:immich_mobile/fork/photo_state/model/photo_state_models.dart';
import 'package:immich_mobile/providers/app_life_cycle.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:logging/logging.dart';

final photoStateServiceProvider = Provider((ref) => PhotoStateService(ref));

/// The one place that keeps the exclusion list consistent with the server, the server trash and the phone.
///
/// Rules (see FORK_CHANGES.md, "Photo state model"):
/// - a photo is excluded only when it is on the phone and deliberately not on the server;
/// - emptying the trash in the app excludes the photos still on the phone (chosen in the dialog);
/// - photos that vanish from the server trash some other way (web, another device, auto purge) are excluded
///   automatically and announced;
/// - an entry goes away when the photo reaches the server (upload, restore) or leaves the phone.
/// Everything here reads the local database; the only network use is the existing mirror of the exclusion list.
class PhotoStateService {
  final Ref _ref;
  final Logger _log = Logger('PhotoStateService');

  Future<void>? _running;
  bool _again = false;
  int _purging = 0;

  PhotoStateService(this._ref);

  BackupExclusionService get _exclusions => _ref.read(backupExclusionServiceProvider);

  /// Runs [body] (an in-app purge of the trash) with [reconcile] paused, then reconciles. [declined] are photos the
  /// user chose not to exclude: they are no longer watched, so the purge does not exclude them behind their back.
  Future<T> purging<T>(Set<String> declined, Future<T> Function() body) async {
    _purging++;
    try {
      if (declined.isNotEmpty) {
        final db = _ref.read(driftProvider);
        final state = await WatchStore(db).load();
        await WatchStore(db).save(
          state.copyWith(items: state.items.where((i) => !declined.contains(i.checksum)).toList()),
        );
      }
      return await body();
    } finally {
      _purging--;
      unawaited(reconcile());
    }
  }

  /// Phone copies were deleted (or the photo was uploaded): they cannot stay on the list.
  Future<void> onLeftPhone(Set<String> checksums) => _exclusions.remove(checksums);

  Future<void> onUploaded(String checksum) => _exclusions.remove({checksum});

  /// Brings the exclusion list and the trash watch up to date with the local database. Safe to call often.
  Future<void> reconcile({bool foreground = true}) async {
    if (_purging > 0) {
      return;
    }
    if (_running != null) {
      _again = true;
      return _running;
    }
    final run = _running = _reconcile(foreground).whenComplete(() => _running = null);
    await run;
    if (_again) {
      _again = false;
      await reconcile(foreground: foreground);
    }
  }

  Future<void> _reconcile(bool foreground) async {
    try {
      final user = _ref.read(currentUserProvider);
      if (user == null) {
        return;
      }
      final exclusionState = await _exclusions.load();
      if (!exclusionState.initialized) {
        return; // the list is not known yet on this install
      }
      final db = _ref.read(driftProvider);
      final sql = PhotoStateSql(db);
      final exclusionSql = BackupExclusionSql(db);

      // 1. Entries that are wrong now (uploaded/restored, or gone from the phone).
      if (exclusionState.entries.isNotEmpty) {
        final checksums = exclusionState.checksums;
        final server = await sql.serverPresence(user.id, checksums);
        final counts = await exclusionSql.deviceCounts();
        final present = await exclusionSql.presentChecksums(checksums);
        final drop = invalidExclusions(
          exclusionState.entries,
          liveOnServer: server.live,
          presentOnPhone: present,
          deviceId: exclusionState.deviceId,
          unhashedCount: counts.unhashed,
          localAssetCount: counts.total,
        );
        if (drop.isNotEmpty) {
          await _exclusions.remove(drop);
        }
      }

      // 2. The trash watch (a setting; while off nothing is watched, so turning it on starts from what is trashed then).
      final store = WatchStore(db);
      var watch = await store.load();
      if (!await AutoExcludeStore(db).load()) {
        if (watch.items.isNotEmpty || watch.pendingNotice > 0) {
          await store.save(WatchState(userId: user.id));
        }
        return;
      }
      if (watch.userId != user.id) {
        watch = WatchState(userId: user.id, pendingNotice: watch.userId == null ? watch.pendingNotice : 0);
      }
      final excluded = (await _exclusions.load()).checksums;
      final trashedNow = [
        for (final p in await exclusionSql.trashedWithSyncedCopy(user.id))
          WatchItem(checksum: p.checksum, name: p.name, album: p.album, since: DateTime.now()),
      ];
      final watchedChecksums = {for (final i in watch.items) i.checksum};
      final server = await sql.serverPresence(user.id, watchedChecksums);
      final onPhone = await sql.backedUpOnPhone(watchedChecksums);
      final trusted = await sql.remoteCount(user.id) > 0;
      final update = updateWatch(
        watch: watch.items,
        trashedNow: trashedNow,
        liveOnServer: server.live,
        trashedOnServer: server.trashed,
        backedUpOnPhone: onPhone,
        excluded: excluded,
        serverDataTrusted: trusted,
      );

      var notice = watch.pendingNotice;
      if (update.promote.isNotEmpty) {
        await _exclusions.add([
          for (final p in update.promote) ExclusionEntry(checksum: p.checksum, addedAt: DateTime.now(), album: p.album),
        ]);
        notice += update.promote.length;
        unawaited(_notify(update.promote.length));
      }
      await store.save(WatchState(userId: user.id, items: update.items, pendingNotice: notice));

      if (foreground && notice > 0) {
        await _announce(notice);
      }
    } catch (error, stack) {
      _log.warning('Reconcile failed', error, stack);
    }
  }

  /// Shows the in-app message for automatic exclusions that happened since it was last shown (only while the app is
  /// open; otherwise the count waits until the next launch).
  Future<void> _announce(int count) async {
    final state = _ref.read(appStateProvider);
    if (state != AppLifeCycleEnum.resumed && state != AppLifeCycleEnum.active) {
      return;
    }
    final db = _ref.read(driftProvider);
    final store = WatchStore(db);
    final latest = await store.load();
    await store.save(latest.copyWith(pendingNotice: 0));
    _ref.read(toastServiceProvider).success(_message(count), toast: const ToastOption(timeout: Duration(seconds: 8)));
  }

  static String _message(int count) =>
      '$count ${count == 1 ? 'photo was' : 'photos were'} excluded from backup because ${count == 1 ? 'it was' : 'they were'} '
      'removed from the server automatically or from another device.';

  Future<void> _notify(int count) async {
    try {
      await FlutterLocalNotificationsPlugin().show(
        7301,
        'Excluded from backup',
        _message(count),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'fork_backup_exclusions',
            'Backup exclusions',
            channelDescription: 'Tells you when photos are excluded from backup automatically',
          ),
          iOS: DarwinNotificationDetails(),
        ),
      );
    } catch (error, stack) {
      _log.warning('Could not show the notification', error, stack);
    }
  }
}
