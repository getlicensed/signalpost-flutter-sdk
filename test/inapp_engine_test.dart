import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:signalpost_flutter/src/core/storage.dart';

import 'inapp_support.dart';
import 'support.dart';

void settle(FakeAsync async) => async.elapse(const Duration(seconds: 2));

final repeating = messageJson(
  id: 'rep',
  frequency: {'type': 'repeat', 'max_shows': 9, 'min_interval_minutes': 0},
);

Harness harness({
  KeyValueStore? store,
  http.Response? Function(Recorded)? override,
}) {
  final h = Harness(store: store)
    ..server.inAppMessages = [repeating]
    ..server.override = override;
  return h;
}

FakeSurface surfaceOf(Harness h) {
  final s = FakeSurface();
  h.engine.inApp.surface = s;
  return s;
}

List<Recorded> inAppPosts(Harness h) =>
    h.server.requests.where((r) => r.path == '/v1/inapp/events').toList();

void main() {
  test(
    'the first run fetches once the device is registered and shows the message',
    () {
      fakeAsync((async) {
        final h = harness();
        final surface = surfaceOf(h);
        h.init();
        settle(async);
        expect(h.server.inAppFetches.single.path, '/v1/inapp/messages');
        expect(h.server.inAppFetches.single.headers['If-None-Match'], isNull);
        expect(surface.shown, ['rep']);
        expect(inAppPosts(h).single.body, {
          'message_id': 'rep',
          'device_id': 'dev-1',
          'type': 'impression',
          'occurred_at': '2026-12-01T09:00:00.000Z',
        });
      });
    },
  );

  test('a restart sends the cached ETag, and a 304 shows from the cache', () {
    fakeAsync((async) {
      final first = harness();
      surfaceOf(first);
      first.init();
      settle(async);
      final etag = first.server.inAppEtag;

      final second = harness(store: first.store);
      final surface = surfaceOf(second);
      second.init();
      settle(async);
      final fetch = second.server.inAppFetches.single;
      expect(fetch.headers['If-None-Match'], etag);
      expect(surface.shown, ['rep']);
    });
  });

  for (final (what, fail) in <(String, http.Response Function())>[
    ('a network error', () => throw http.ClientException('offline')),
    ('a 503', () => http.Response('down', 503)),
    ('a 404 from a server without the route', () => http.Response('', 404)),
  ]) {
    test('after $what the cached list is kept and still shows', () {
      fakeAsync((async) {
        final first = harness();
        surfaceOf(first);
        first.init();
        settle(async);

        for (var restart = 0; restart < 2; restart++) {
          final failing = harness(
            store: first.store,
            override: (r) => r.method == 'GET' ? fail() : null,
          );
          final surface = surfaceOf(failing);
          failing.init();
          settle(async);
          expect(failing.server.inAppFetches, hasLength(1));
          expect(surface.shown, ['rep'], reason: 'restart $restart');
        }
      });
    });
  }

  test('a changed list replaces the cache and its ETag', () {
    fakeAsync((async) {
      final first = harness();
      surfaceOf(first);
      first.init();
      settle(async);

      final changed = harness(store: first.store)
        ..server.inAppMessages = [
          messageJson(
            id: 'new',
            triggers: [
              {'kind': 'event', 'event': 'never'},
            ],
          ),
        ];
      final surface = surfaceOf(changed);
      changed.init();
      settle(async);
      expect(surface.shown, isEmpty, reason: 'rep is gone from the list');

      final third = harness(store: first.store)
        ..server.inAppMessages = changed.server.inAppMessages;
      surfaceOf(third);
      third.init();
      settle(async);
      expect(
        third.server.inAppFetches.single.headers['If-None-Match'],
        changed.server.inAppEtag,
      );
    });
  });

  test(
    'a retried impression keeps its occurred_at, so the server counts it once',
    () {
      fakeAsync((async) {
        var failures = 2;
        final h = harness(
          override: (r) => r.path == '/v1/inapp/events' && failures-- > 0
              ? http.Response('busy', 503)
              : null,
        );
        surfaceOf(h);
        h.init();
        settle(async);
        final shownAt = h.now;
        h.now = h.now.add(const Duration(minutes: 3));
        async.elapse(const Duration(minutes: 1));
        final posts = inAppPosts(h);
        expect(posts, hasLength(3));
        expect(posts.map((r) => r.body!['occurred_at']).toSet(), {
          shownAt.toIso8601String(),
        });
      });
    },
  );

  test(
    'an impression queued when the app is killed is sent after restart with the same occurred_at',
    () {
      fakeAsync((async) {
        final killed = harness(
          override: (r) =>
              r.path == '/v1/inapp/events' ? http.Response('busy', 503) : null,
        );
        surfaceOf(killed);
        killed.init();
        settle(async);
        final shownAt = killed.now;
        killed.engine.dispose();

        final restarted = harness(store: killed.store)
          ..server.inAppMessages = []
          ..now = shownAt.add(const Duration(hours: 1));
        restarted.init();
        settle(async);
        expect(
          inAppPosts(restarted).single.body!['occurred_at'],
          shownAt.toIso8601String(),
        );
      });
    },
  );

  test(
    'an in-app event persisted by a killed app is sent with its original occurred_at',
    () {
      fakeAsync((async) {
        final h = harness()..server.inAppMessages = [];
        h.store.write(
          'signalpost.queue',
          '[{"op":"inapp_event","message_id":"m9","type":"click","button_id":"buy",'
              '"at":"2026-11-30T08:00:00.123Z"}]',
        );
        h.init();
        settle(async);
        expect(inAppPosts(h).single.body, {
          'message_id': 'm9',
          'device_id': 'dev-1',
          'type': 'click',
          'button_id': 'buy',
          'occurred_at': '2026-11-30T08:00:00.123Z',
        });
      });
    },
  );

  test('a 4xx answer drops the event instead of retrying it forever', () {
    fakeAsync((async) {
      final h = harness(
        override: (r) => r.path == '/v1/inapp/events'
            ? http.Response('{"title":"unknown message"}', 422)
            : null,
      );
      surfaceOf(h);
      h.init();
      settle(async);
      async.elapse(const Duration(minutes: 10));
      expect(inAppPosts(h), hasLength(1));
      expect(h.engine.queue.pending, isEmpty);
    });
  });

  test('without consent nothing is fetched and nothing is sent', () {
    fakeAsync((async) {
      final h = harness();
      final surface = surfaceOf(h);
      h.engine.setConsentRequired(true);
      h.init();
      settle(async);
      expect(h.server.requests, isEmpty);
      expect(surface.shown, isEmpty);
    });
  });
}
