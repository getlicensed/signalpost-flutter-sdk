import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'log.dart';
import 'operations.dart';
import 'storage.dart';

/// What happened when the queue ran its head operation.
sealed class StepResult {
  const StepResult();
}

/// Finished (or nothing to do). Remove it and run the next.
class StepDone extends StepResult {
  const StepDone();
}

/// Will never succeed. Remove it, log why, and run the next.
class StepDrop extends StepResult {
  const StepDrop(this.reason);
  final String reason;
}

/// Failed for now. Keep it at the head and try again after a backoff.
class StepRetry extends StepResult {
  const StepRetry(this.reason, {this.after});
  final String reason;
  final Duration? after;
}

/// Cannot run yet (not initialized, no device id). Keep it and wait for [OperationQueue.kick].
class StepBlocked extends StepResult {
  const StepBlocked(this.reason);
  final String reason;
}

typedef StepRunner = Future<StepResult> Function(Operation op);

/// A persistent FIFO of server operations.
///
/// Operations run one at a time, in order. A failed head blocks the ones behind it, so an open is
/// never reported for a device the server has not registered yet. Consecutive [SyncDevice]
/// operations coalesce, because each one sends the latest device state when it runs.
class OperationQueue {
  OperationQueue({
    required KeyValueStore store,
    required StepRunner run,
    required Log log,
    Random? random,
    this.debounce = const Duration(milliseconds: 300),
    this.baseBackoff = const Duration(seconds: 2),
    this.maxBackoff = const Duration(minutes: 5),
    this.capacity = 500,
  }) : _store = store,
       _run = run,
       _log = log,
       _random = random ?? Random();

  static const storageKey = 'signalpost.queue';

  final KeyValueStore _store;
  final StepRunner _run;
  final Log _log;
  final Random _random;
  final Duration debounce;
  final Duration baseBackoff;
  final Duration maxBackoff;
  final int capacity;

  final List<Operation> _pending = [];
  Operation? _inFlight;
  bool _enabled = false;
  bool _flushing = false;
  int _attempt = 0;
  Timer? _timer;

  List<Operation> get pending => List.unmodifiable(_pending);

  /// Loads operations persisted by an earlier run, ahead of anything enqueued since.
  Future<void> load() async {
    final raw = await _store.read(storageKey);
    if (raw == null) return;
    try {
      final restored = [
        for (final j in jsonDecode(raw) as List)
          ?Operation.fromJson((j as Map).cast()),
      ];
      _pending.insertAll(0, restored);
    } on Object catch (e) {
      _log.warn('Discarding an unreadable operation queue: $e');
    }
  }

  /// Turns sending on or off. Off holds every operation on the device (consent not given).
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (value) {
      _schedule(Duration.zero);
    } else {
      _timer?.cancel();
    }
  }

  bool get enabled => _enabled;

  Future<void> enqueue(Operation op) async {
    final coalesce =
        op is SyncDevice &&
        _pending.isNotEmpty &&
        _pending.last is SyncDevice &&
        !(_inFlight != null && _pending.length == 1);
    if (!coalesce) {
      _pending.add(op);
      _trim();
    }
    await _persist();
    _schedule(debounce);
  }

  /// Retries now, for example when a push token arrives or the app returns to the foreground.
  void kick() {
    _attempt = 0;
    _schedule(Duration.zero);
  }

  /// Runs operations until the queue is empty, blocked, or waiting on a backoff.
  Future<void> flush() async {
    if (_flushing || !_enabled) return;
    _flushing = true;
    try {
      while (_enabled && _pending.isNotEmpty) {
        final op = _inFlight = _pending.first;
        final StepResult result;
        try {
          result = await _run(op);
        } on Object catch (e) {
          _log.error('Operation ${op.toJson()['op']} threw: $e');
          _remove(op);
          continue;
        } finally {
          _inFlight = null;
        }
        switch (result) {
          case StepDone():
            _attempt = 0;
            _remove(op);
          case StepDrop(:final reason):
            _attempt = 0;
            _log.warn('Dropped ${op.toJson()['op']}: $reason');
            _remove(op);
          case StepRetry(:final reason, :final after):
            _attempt++;
            final wait = after ?? backoffFor(_attempt);
            _log.info(
              'Retrying ${op.toJson()['op']} in ${wait.inSeconds}s: $reason',
            );
            _schedule(wait);
            return;
          case StepBlocked(:final reason):
            _log.debug('Waiting: $reason');
            return;
        }
        await _persist();
      }
    } finally {
      _flushing = false;
    }
  }

  /// Exponential backoff with jitter: base * 2^(attempt-1), capped, scaled by 0.5 to 1.0.
  Duration backoffFor(int attempt) {
    final exp = baseBackoff * pow(2, min(attempt - 1, 20)).toInt();
    final capped = exp > maxBackoff ? maxBackoff : exp;
    return capped * (0.5 + _random.nextDouble() / 2);
  }

  void dispose() => _timer?.cancel();

  void _remove(Operation op) => _pending.remove(op);

  /// Keeps the newest operations when the device has been offline for a long time.
  void _trim() {
    while (_pending.length > capacity) {
      final dropped = _pending.removeAt(0);
      _log.warn('Queue full, dropped oldest ${dropped.toJson()['op']}');
    }
  }

  Future<void> _persist() => _store.write(
    storageKey,
    jsonEncode([for (final op in _pending) op.toJson()]),
  );

  void _schedule(Duration delay) {
    if (!_enabled) return;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(flush()));
  }
}
