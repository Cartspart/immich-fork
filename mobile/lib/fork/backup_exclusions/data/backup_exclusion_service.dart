import 'dart:async';
import 'dart:math' show Random;

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_sql.dart';
import 'package:immich_mobile/fork/backup_exclusions/data/backup_exclusion_store.dart';
import 'package:immich_mobile/fork/backup_exclusions/logic/exclusion_logic.dart';
import 'package:immich_mobile/fork/backup_exclusions/model/backup_exclusion_models.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/repositories/album_api_repository.dart';
import 'package:logging/logging.dart';
// ignore: import_rule_openapi
import 'package:openapi/api.dart' show AlbumResponseDto;

final backupExclusionServiceProvider = Provider((ref) => BackupExclusionService(ref));

/// The checksums on the list, for badges in the UI. Refreshed whenever the list changes.
final forkExcludedChecksumsProvider = FutureProvider<Set<String>>(
  (ref) async => (await ref.read(backupExclusionServiceProvider).load()).checksums,
);

/// Owns the "do not back up" list.
///
/// The list is kept locally (and read by the backup queries straight from the local database, so deciding what to
/// upload costs no network at all). A copy is mirrored to a hidden server album's description so the list survives
/// the app data being wiped. Network use: one request per install to read that copy, and one request after each
/// change (batched), never during normal backups.
class BackupExclusionService {
  final Ref _ref;
  final Logger _log = Logger('BackupExclusionService');

  Timer? _mirrorTimer;
  Future<bool>? _initializing;
  Future<void>? _mirroring;

  BackupExclusionService(this._ref) {
    _ref.onDispose(() => _mirrorTimer?.cancel());
  }

  BackupExclusionStore get _store => BackupExclusionStore(_ref.read(driftProvider));

  Future<ExclusionState> load() => _store.load();

  /// Reads the server copy once per install (merging it into the local list) and retries a pending mirror write.
  /// Returns false if that could not be done (backups stay paused until it can, so a reinstall can never upload
  /// photos that were excluded before).
  Future<bool> ensureInitialized() {
    return _initializing ??= _initialize().whenComplete(() => _initializing = null);
  }

  Future<bool> _initialize() async {
    var state = await _store.load();
    if (state.deviceId == null) {
      // First run of this version. An install that already had a list made every entry in it itself (the list could
      // only grow here), so those entries become this install's; a fresh install has none yet.
      final id = _newDeviceId();
      state = state.copyWith(
        deviceId: id,
        entries: [for (final e in state.entries) e.device.isEmpty && state.initialized ? e.withDevice(id) : e],
        dirty: state.dirty || (state.initialized && state.entries.isNotEmpty),
      );
      await _store.save(state);
    }
    if (state.initialized) {
      if (state.dirty) {
        unawaited(_mirror());
      }
      return true;
    }
    try {
      final found = await _findServerAlbum();
      final serverEntries = found == null ? <ExclusionEntry>[] : decodeServerDescription(found.description);
      final merged = mergeEntries(state.entries, serverEntries);
      await _store.save(
        state.copyWith(
          initialized: true,
          albumId: found?.id,
          entries: merged,
          // If this phone knows entries the server copy lacks, or the album is missing, write it back.
          dirty: state.dirty || merged.length != serverEntries.length,
        ),
      );
      if (merged.length != serverEntries.length) {
        _scheduleMirror();
      }
      return true;
    } catch (error, stack) {
      _log.warning('Could not read the exclusion list from the server; backups wait until it can', error, stack);
      return false;
    }
  }

  Future<AlbumResponseDto?> _findServerAlbum() async {
    final List<AlbumResponseDto> albums = (await _ref.read(apiServiceProvider).albumsApi.getAllAlbums()) ?? [];
    for (final album in albums) {
      if (album.albumName == kExclusionAlbumName) {
        return album;
      }
    }
    return null;
  }

  static String _newDeviceId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random.secure().nextInt(1 << 31).toRadixString(36)}';

  Future<void> add(Iterable<ExclusionEntry> entries) async {
    final state = await _store.load();
    final id = state.deviceId ?? _newDeviceId();
    final merged = mergeEntries(state.entries, [for (final e in entries) e.device.isEmpty ? e.withDevice(id) : e]);
    await _store.save(state.copyWith(deviceId: id, entries: merged, dirty: true));
    _ref.invalidate(forkExcludedChecksumsProvider);
    _scheduleMirror();
  }

  Future<void> remove(Set<String> checksums) async {
    if (checksums.isEmpty) {
      return;
    }
    final state = await _store.load();
    // Nothing on the list: no write and, above all, no network request.
    if (!state.entries.any((e) => checksums.contains(e.checksum))) {
      return;
    }
    await _store.save(state.copyWith(entries: withoutChecksums(state.entries, checksums), dirty: true));
    _ref.invalidate(forkExcludedChecksumsProvider);
    _scheduleMirror();
  }

  /// Drops entries whose photo is no longer on the phone. Returns how many were removed.
  Future<int> pruneMissing() async {
    final state = await _store.load();
    if (state.entries.isEmpty) {
      return 0;
    }
    final sql = BackupExclusionSql(_ref.read(driftProvider));
    final counts = await sql.deviceCounts();
    final present = await sql.presentChecksums(state.checksums);
    final stale = staleEntries(
      state.entries,
      deviceId: state.deviceId,
      presentChecksums: present,
      unhashedCount: counts.unhashed,
      localAssetCount: counts.total,
    );
    if (stale.isEmpty) {
      return 0;
    }
    await remove({for (final e in stale) e.checksum});
    return stale.length;
  }

  void _scheduleMirror() {
    _mirrorTimer?.cancel();
    _mirrorTimer = Timer(const Duration(seconds: 3), () => unawaited(_mirror()));
  }

  Future<void> _mirror() {
    return _mirroring ??= _doMirror().whenComplete(() => _mirroring = null);
  }

  Future<void> _doMirror() async {
    try {
      final state = await _store.load();
      if (!state.dirty || !state.initialized) {
        return;
      }
      final user = _ref.read(currentUserProvider);
      if (user == null) {
        return;
      }
      final api = _ref.read(albumApiRepositoryProvider);
      final description = encodeServerDescription(state.entries);
      var albumId = state.albumId;
      if (albumId == null) {
        final created = await api.createDriftAlbum(kExclusionAlbumName, user, assetIds: const [], description: description);
        albumId = created.id;
      } else {
        await api.updateAlbum(albumId, user, description: description);
      }
      // Entries may have changed while writing: only clear the flag if nothing new arrived.
      final latest = await _store.load();
      final unchanged = latest.entries.length == state.entries.length && latest.checksums.containsAll(state.checksums);
      await _store.save(latest.copyWith(albumId: albumId, dirty: !unchanged));
      if (!unchanged) {
        _scheduleMirror();
      }
    } catch (error, stack) {
      // Stays marked as pending and is retried the next time the app starts a backup or the list changes.
      _log.warning('Could not write the exclusion list to the server', error, stack);
    }
  }
}
