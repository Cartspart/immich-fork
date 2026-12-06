import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/widgets.dart';
import 'package:immich_mobile/fork/diagnostics/redact.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A small on-device diagnostic log that survives crashes, for sending when the app closes unexpectedly.
///
/// ## What goes in
/// Only technical facts: when things happened, counts (position in the sorter, number of albums), the app's memory use,
/// the kinds of errors and where in the code they happened. Never photo, album, user or server names, addresses or ids:
/// callers pass fixed words and numbers, and anything free-form goes through [scrubMessage] / [scrubStack].
///
/// ## How it survives a crash
/// Every line is appended and flushed straight away, so the last lines before the app died are on disk. The log is two
/// files of at most [_maxBytes] each (the current and the previous one), under 0.5 MB in total, in the app's private
/// storage. Nothing is ever uploaded: the person chooses to share it (Settings > Advanced).
///
/// ## Detecting an abrupt end
/// The foreground/background state is stored in a tiny file. If the app starts and the last state was "foreground", it
/// died while in use (a crash, or Android reclaiming memory), which [previousRunEndedAbruptly] reports. Swiping the app
/// away from the recents screen happens while backgrounded, so it does not count.
abstract final class ForkDiagnostics {
  static const int _maxBytes = 200 * 1024;
  static const Duration _samplePeriod = Duration(seconds: 20);

  /// Test builds (`--dart-define=FORK_DIAG_STDOUT=true`, used by the emulator workflow) also print every line, so a test
  /// harness can read it from logcat without needing access to the app's private storage.
  static const bool _echo = bool.fromEnvironment('FORK_DIAG_STDOUT');

  static File? _log;
  static File? _previous;
  static File? _state;
  static int _size = 0;
  static Timer? _sampler;
  static final _Observer _observer = _Observer();

  /// The last run ended while the app was in use (see the class comment). Set by [init].
  static bool previousRunEndedAbruptly = false;

  static bool get isReady => _log != null;

  /// Opens the log. Never throws: if the storage is unavailable the log is simply off.
  static Future<void> init() async {
    try {
      final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'fork_diagnostics'));
      await dir.create(recursive: true);
      final log = File(p.join(dir.path, 'current.log'));
      _previous = File(p.join(dir.path, 'previous.log'));
      final state = _state = File(p.join(dir.path, 'state'));
      previousRunEndedAbruptly = state.existsSync() && state.readAsStringSync().trim() == 'foreground';
      _size = log.existsSync() ? log.lengthSync() : 0;
      _log = log;
      _setState('foreground');
      WidgetsBinding.instance.addObserver(_observer);
      event('app', 'start abruptEnd=$previousRunEndedAbruptly os=${Platform.operatingSystem} cpus=${Platform.numberOfProcessors}');
      memory('app');
    } catch (_) {
      _log = null;
    }
  }

  /// Adds one line. [tag] and [message] must be fixed words and numbers only (no names, ids or addresses).
  static void event(String tag, String message) {
    final log = _log;
    if (log == null) {
      return;
    }
    try {
      if (_size > _maxBytes) {
        _previous?.writeAsBytesSync(log.readAsBytesSync());
        log.writeAsStringSync('');
        _size = 0;
      }
      final line = '${DateTime.now().toUtc().toIso8601String()}|$tag|$message\n';
      log.writeAsStringSync(line, mode: FileMode.append, flush: true);
      _size += line.length;
      if (_echo) {
        debugPrint('FORKDIAG $line');
      }
    } catch (_) {
      // Diagnostics must never break the app.
    }
  }

  /// Logs the app's memory: resident size and what Flutter's image cache holds.
  static void memory(String tag) {
    if (!isReady) {
      return;
    }
    try {
      final cache = PaintingBinding.instance.imageCache;
      event(
        tag,
        'mem rss=${_mb(ProcessInfo.currentRss)}MB max=${_mb(ProcessInfo.maxRss)}MB '
        'imageCache=${_mb(cache.currentSizeBytes)}MB items=${cache.currentSize} live=${cache.liveImageCount}',
      );
    } catch (_) {}
  }

  /// Logs an error: its type, a scrubbed one-line message and a scrubbed stack.
  static void error(String source, Object error, StackTrace? stack) {
    event('error', '$source ${error.runtimeType}: ${scrubMessage(error.toString())}');
    final trace = scrubStack(stack);
    if (trace.isNotEmpty) {
      event('stack', trace.replaceAll('\n', ' <- '));
    }
  }

  /// Samples memory every few seconds while something heavy is open (the album sorter). Idempotent.
  static void startSampler(String tag) {
    _sampler?.cancel();
    _sampler = Timer.periodic(_samplePeriod, (_) => memory(tag));
  }

  static void stopSampler() {
    _sampler?.cancel();
    _sampler = null;
  }

  /// The whole log as text, oldest first, with a short header, for sharing.
  static Future<String> report() async {
    final buffer = StringBuffer()
      ..writeln('Immich fork diagnostic log (no photo, album, account or server details)')
      ..writeln('os=${Platform.operatingSystem} cpus=${Platform.numberOfProcessors} abruptEnd=$previousRunEndedAbruptly')
      ..writeln();
    for (final file in [_previous, _log]) {
      if (file != null && await file.exists()) {
        buffer.write(await file.readAsString());
      }
    }
    return buffer.toString();
  }

  static Future<void> clear() async {
    try {
      await _previous?.writeAsString('');
      await _log?.writeAsString('');
      _size = 0;
      previousRunEndedAbruptly = false;
    } catch (_) {}
  }

  static void _setState(String value) {
    try {
      _state?.writeAsStringSync(value, flush: true);
    } catch (_) {}
  }

  static String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(0);
}

class _Observer with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ForkDiagnostics.event('app', 'lifecycle ${state.name}');
    switch (state) {
      case AppLifecycleState.resumed:
        ForkDiagnostics._setState('foreground');
      case AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached:
        ForkDiagnostics.memory('app');
        ForkDiagnostics._setState('background');
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  void didHaveMemoryPressure() {
    ForkDiagnostics.event('app', 'memory-pressure');
    ForkDiagnostics.memory('app');
  }
}
