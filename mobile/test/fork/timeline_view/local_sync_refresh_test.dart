import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/timeline_view/data/local_sync_refresh.dart';

void main() {
  test('repeats the latest buckets when the signal changes, ignoring the signal starting value', () async {
    final buckets = StreamController<List<Bucket>>();
    final signal = StreamController<int>();
    final seen = <List<Bucket>>[];
    final sub = mergeRefreshSignal(buckets.stream, signal.stream).listen(seen.add);

    signal.add(5); // starting value: ignored (and nothing to repeat yet)
    await pumpEventQueue();
    expect(seen, isEmpty);

    const first = [Bucket(assetCount: 2)];
    buckets.add(first);
    await pumpEventQueue();
    expect(seen, hasLength(1));

    signal.add(6); // an upload finished
    await pumpEventQueue();
    expect(seen, hasLength(2));
    expect(seen.last, first);
    expect(identical(seen.last, first), isFalse, reason: 'a new list instance, so identity-based listeners notice');

    const second = [Bucket(assetCount: 3)];
    buckets.add(second);
    signal.add(7);
    await pumpEventQueue();
    expect(seen.last, second);

    await sub.cancel();
    expect(buckets.hasListener, isFalse);
    expect(signal.hasListener, isFalse);
  });
}
