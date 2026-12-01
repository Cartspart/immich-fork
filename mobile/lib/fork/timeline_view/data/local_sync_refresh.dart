import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:stream_transform/stream_transform.dart';

/// Makes a device-photo timeline notice that photos became backed up while it is open.
///
/// ## Problem
/// A device photo's cloud icon comes from joining it to a server asset with the same checksum. Upstream's timeline only
/// reloads its assets when the *bucket counts* change, and uploading a photo changes no counts, so the cloud icon stayed
/// crossed out until the screen was closed and reopened.
///
/// ## Fix
/// Watch how many device photos currently match a server asset. When that number changes (an upload finished and its
/// checksum or server record arrived, or a photo was deleted on the server), re-emit the latest buckets. The timeline
/// service reacts to every bucket emission by reloading its loaded assets in place, which re-runs the join.
///
/// Cost: one small indexed count query, debounced, so bulk syncs do not make it run continuously.
TimelineQuery refreshOnBackupChanges(TimelineQuery base, Drift db) => (
  assetSource: base.assetSource,
  bucketSource: () => mergeRefreshSignal(base.bucketSource(), _watchBackedUpCount(db)),
  origin: base.origin,
);

Stream<int> _watchBackedUpCount(Drift db) {
  return db
      .customSelect(
        'SELECT COUNT(*) AS c FROM local_asset_entity l '
        'INNER JOIN remote_asset_entity r ON r.checksum = l.checksum AND r.deleted_at IS NULL',
        readsFrom: {db.localAssetEntity, db.remoteAssetEntity},
      )
      .watchSingle()
      .map((row) => row.read<int>('c'))
      .debounce(const Duration(milliseconds: 600), leading: true, trailing: true)
      .distinct();
}

/// [buckets] as is, plus a repeat of its latest value whenever [signal] changes (the first value of [signal] is only
/// the starting point and is ignored).
@visibleForTesting
Stream<List<Bucket>> mergeRefreshSignal(Stream<List<Bucket>> buckets, Stream<int> signal) {
  late final StreamController<List<Bucket>> controller;
  StreamSubscription<List<Bucket>>? bucketSubscription;
  StreamSubscription<int>? signalSubscription;
  List<Bucket>? latest;

  controller = StreamController<List<Bucket>>(
    onListen: () {
      bucketSubscription = buckets.listen(
        (value) {
          latest = value;
          controller.add(value);
        },
        onError: controller.addError,
        onDone: controller.close,
      );
      signalSubscription = signal.skip(1).listen((_) {
        final current = latest;
        if (current != null) {
          // A new list instance, so listeners that compare by identity treat it as a change.
          controller.add(List<Bucket>.of(current));
        }
      }, onError: (_) {});
    },
    onCancel: () async {
      await signalSubscription?.cancel();
      await bucketSubscription?.cancel();
    },
  );
  return controller.stream;
}
