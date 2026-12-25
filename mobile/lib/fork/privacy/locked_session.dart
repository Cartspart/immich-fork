import 'dart:async';

import 'package:logging/logging.dart';

// FORK(locked-albums): the locked folder's PIN session lives on the *server* (it stays unlocked for a few minutes), not in
// the app. Since the folder now stays open for 5 minutes while the app is in the background, the server session can
// outlive the app process. These helpers make sure it is always locked again when it should be.

final _log = Logger('LockedSession');

/// Whether the server's PIN session must be locked before the locked folder is entered the next time.
///
/// True at every app start (a killed or updated app must never find the folder open) and whenever a lock request failed.
bool lockedSessionNeedsLock = true;

/// Locks the server session ([lock] is `AuthNotifier.lockPinCode`). If that fails (offline), the next entry retries.
Future<void> lockLockedSession(Future<void> Function() lock) async {
  try {
    await lock();
    lockedSessionNeedsLock = false;
  } catch (error) {
    lockedSessionNeedsLock = true;
    _log.warning('Could not lock the PIN session, will retry before the next entry: $error');
  }
}
