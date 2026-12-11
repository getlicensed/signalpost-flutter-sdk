import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signalpost_flutter/src/core/log.dart';
import 'package:signalpost_flutter/src/core/operations.dart';
import 'package:signalpost_flutter/src/core/queue.dart';
import 'package:signalpost_flutter/src/core/storage.dart';

import 'support.dart';

ReportOpen open(String id) =>
    ReportOpen(notificationId: id, openedAt: DateTime.utc(2026));

String label(Operation op) => switch (op) {
  ReportOpen(:final notificationId) => 'open:$notificationId',
  SyncDevice() => 'sync',
  _ => op.toJson()['op'] as String,
};

void main() {
  late MemoryStore store;
  late List<String> ran;
  late List<StepResult> script;

  OperationQueue build() => OperationQueue(
    store: store,
    log: Log(level: SPLogLevel.none),
    random: MaxRandom(),
    run: (op) async {
      ran.add(label(op));
      return script.isEmpty ? const StepDone() : script.removeAt(0);
    },
  );

  setUp(() {
    store = MemoryStore();
    ran = [];
    script = [];
  });

  test('runs operations in the order they were enqueued', () {
    fakeAsync((async) {
      final q = build()..enabled = true;
      for (final id in ['a', 'b', 'c']) {
        q.enqueue(open(id));
      }
      async.elapse(const Duration(seconds: 1));
      expect(ran, ['open:a', 'open:b', 'open:c']);
      expect(q.pending, isEmpty);
    });
  });

  test(
    'a failing head holds back the operations behind it until it succeeds',
    () {
      fakeAsync((async) {
        script = [const StepRetry('offline'), const StepRetry('offline')];
        final q = build()..enabled = true;
        q.enqueue(open('a'));
        q.enqueue(open('b'));
        async.elapse(const Duration(seconds: 1));
        expect(ran, ['open:a']);
        async.elapse(const Duration(minutes: 1));
        expect(ran, ['open:a', 'open:a', 'open:a', 'open:b']);
      });
    },
  );

  test(
    'persists pending operations and restores them in order in a new queue',
    () {
      fakeAsync((async) {
        final first = build();
        first.enqueue(open('a'));
        first.enqueue(const SyncDevice());
        first.enqueue(open('b'));
        async.flushMicrotasks();
        expect(ran, isEmpty, reason: 'disabled queue must not run');

        final second = build();
        second.load();
        async.flushMicrotasks();
        expect(second.pending.map(label), ['open:a', 'sync', 'open:b']);
        second.enabled = true;
        async.elapse(const Duration(seconds: 1));
        expect(ran, ['open:a', 'sync', 'open:b']);
      });
    },
  );

  test('a completed operation is removed from storage', () {
    fakeAsync((async) {
      final q = build()..enabled = true;
      q.enqueue(open('a'));
      async.elapse(const Duration(seconds: 1));
      final restored = build()..load();
      async.flushMicrotasks();
      expect(restored.pending, isEmpty);
    });
  });

  test('backs off exponentially from 2 s up to the 5 minute cap', () {
    final q = build();
    expect(
      [for (var a = 1; a <= 10; a++) q.backoffFor(a).inSeconds],
      [2, 4, 8, 16, 32, 64, 128, 256, 300, 300],
    );
  });

  test('waits for the backoff before retrying, and honours Retry-After', () {
    fakeAsync((async) {
      script = [
        const StepRetry('503'),
        const StepRetry('429', after: Duration(seconds: 40)),
      ];
      final q = build()..enabled = true;
      q.enqueue(open('a'));
      async.elapse(const Duration(milliseconds: 301));
      expect(ran.length, 1);
      async.elapse(const Duration(milliseconds: 1990));
      expect(ran.length, 1, reason: 'first retry waits 2 s');
      async.elapse(const Duration(milliseconds: 20));
      expect(ran.length, 2);
      async.elapse(const Duration(seconds: 39));
      expect(
        ran.length,
        2,
        reason: 'Retry-After of 40 s wins over the backoff',
      );
      async.elapse(const Duration(seconds: 2));
      expect(ran.length, 3);
    });
  });

  test('consecutive device syncs coalesce into one', () {
    fakeAsync((async) {
      final q = build()..enabled = true;
      for (var i = 0; i < 5; i++) {
        q.enqueue(const SyncDevice());
      }
      expect(q.pending.length, 1);
      async.elapse(const Duration(seconds: 1));
      expect(ran, ['sync']);
    });
  });

  test(
    'a sync does not coalesce across another operation, which keeps order',
    () {
      fakeAsync((async) {
        final q = build();
        q.enqueue(const SyncDevice());
        q.enqueue(open('a'));
        q.enqueue(const SyncDevice());
        q.enqueue(const SyncDevice());
        expect(q.pending.map(label), ['sync', 'open:a', 'sync']);
      });
    },
  );

  test('a blocked head waits for kick', () {
    fakeAsync((async) {
      script = [const StepBlocked('no token')];
      final q = build()..enabled = true;
      q.enqueue(open('a'));
      async.elapse(const Duration(hours: 1));
      expect(ran, ['open:a']);
      q.kick();
      async.elapse(Duration.zero);
      expect(ran, ['open:a', 'open:a']);
    });
  });

  test('dropped operations are removed and the next one runs', () {
    fakeAsync((async) {
      script = [const StepDrop('422')];
      final q = build()..enabled = true;
      q.enqueue(open('a'));
      q.enqueue(open('b'));
      async.elapse(const Duration(seconds: 1));
      expect(ran, ['open:a', 'open:b']);
      expect(q.pending, isEmpty);
    });
  });
}
