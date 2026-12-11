import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signalpost_flutter/src/api/api.dart';
import 'package:signalpost_flutter/src/core/log.dart';
import 'package:signalpost_flutter/src/core/operations.dart';
import 'package:signalpost_flutter/src/core/storage.dart';
import 'package:signalpost_flutter/src/inapp/controller.dart';
import 'package:signalpost_flutter/src/inapp/model.dart';

import 'inapp_support.dart';

/// One device's in-app controller with every collaborator faked.
class Rig {
  Rig({KeyValueStore? store}) : store = store ?? MemoryStore();

  final KeyValueStore store;
  final surface = FakeSurface();
  DateTime now = DateTime.utc(2026, 12, 4, 9);
  List<Map<String, Object?>> served = [];
  final ops = <InAppEvent>[];

  /// Thrown by enqueue when set.
  Object? enqueueError;
  final calls = <String>[];
  final lifecycle = <String>[];

  late final InAppController controller =
      InAppController(
          store: store,
          log: Log(level: SPLogLevel.none),
          clock: () => now,
          fetch: (etag) async => InAppFetched(served),
          enqueue: (op) async {
            if (enqueueError case final e?) throw e;
            ops.add(op as InAppEvent);
          },
          setTags: (tags) async => calls.add('tags $tags'),
          requestPermission: () async => calls.add('permission'),
          fireEvent: (name) async {
            calls.add('event $name');
            controller.onEvent(name);
          },
          openUrl: (url, {required inApp}) async {
            calls.add('${inApp ? 'app' : 'system'} $url');
            return true;
          },
          surface: surface,
        )
        ..willDisplayListeners.add(
          (e) => lifecycle.add('willDisplay ${e.message.messageId}'),
        )
        ..didDisplayListeners.add(
          (e) => lifecycle.add('didDisplay ${e.message.messageId}'),
        )
        ..willDismissListeners.add(
          (e) => lifecycle.add('willDismiss ${e.message.messageId}'),
        )
        ..didDismissListeners.add(
          (e) => lifecycle.add('didDismiss ${e.message.messageId}'),
        );

  List<String> get events => [
    for (final e in ops) [e.type.name, e.messageId, ?e.buttonId].join(' '),
  ];

  Future<void> startSession() async {
    await controller.onSessionStart();
    await idle();
  }
}

Map<String, Object?> button(String id, Map<String, Object?> action) => {
  'id': id,
  'text': id,
  'action': action,
};

const level = {
  'kind': 'trigger',
  'key': 'level',
  'operator': 'greater_than',
  'value': 5,
};

void main() {
  test(
    'at session start the highest priority app_open message shows and its impression is queued',
    () async {
      final r = Rig()
        ..served = [
          messageJson(id: 'low', priority: 1),
          messageJson(id: 'high', priority: 9),
        ];
      await r.startSession();
      expect(r.surface.shown, ['high']);
      expect(r.events, ['impression high']);
      expect(r.ops.single.occurredAt, r.now);
      expect(r.lifecycle, ['willDisplay high', 'didDisplay high']);
    },
  );

  test(
    'app_open holds only at session start, not on a later trigger change',
    () async {
      final r = Rig()
        ..served = [
          messageJson(
            id: 'open',
            triggers: [
              {'kind': 'app_open'},
              level,
            ],
          ),
        ];
      await r.startSession();
      r.controller.addTrigger('level', 9);
      await idle();
      expect(r.surface.shown, isEmpty);
    },
  );

  test(
    'a message whose trigger is set later shows when the trigger changes',
    () async {
      final r = Rig()
        ..served = [
          messageJson(id: 'lvl', triggers: [level]),
        ];
      await r.startSession();
      expect(r.surface.shown, isEmpty);
      r.controller.addTrigger('level', 5);
      await idle();
      expect(r.surface.shown, isEmpty);
      r.controller.addTriggers({'level': '6'});
      await idle();
      expect(r.surface.shown, ['lvl']);
    },
  );

  test('a removed or cleared trigger no longer holds', () async {
    final r = Rig()
      ..served = [
        messageJson(
          id: 'both',
          triggers: [
            level,
            {'kind': 'event', 'event': 'go'},
          ],
        ),
      ];
    await r.startSession();
    r.controller.addTrigger('level', 9);
    r.controller.removeTrigger('level');
    r.controller.onEvent('go');
    await idle();
    r.controller.addTriggers({'level': 9, 'plan': 'pro'});
    r.controller.clearTriggers();
    r.controller.onEvent('go');
    await idle();
    expect(r.controller.triggers, isEmpty);
    expect(r.surface.shown, isEmpty);
  });

  test(
    'only one message shows at a time; one triggered meanwhile shows after dismissal',
    () async {
      final r = Rig()
        ..served = [
          messageJson(id: 'first', priority: 5),
          messageJson(
            id: 'second',
            triggers: [
              {'kind': 'event', 'event': 'checkout_done'},
            ],
          ),
        ];
      await r.startSession();
      r.controller.onEvent('checkout_done');
      await idle();
      expect(r.surface.shown, ['first']);
      r.surface.dismiss();
      await idle();
      expect(r.surface.shown, ['first', 'second']);
      expect(r.events, [
        'impression first',
        'dismiss first',
        'impression second',
      ]);
    },
  );

  test(
    'a once message does not show again in a later session, even after a restart',
    () async {
      final first = Rig()..served = [messageJson(id: 'once')];
      await first.startSession();
      first.surface.dismiss();
      await idle();
      await first.startSession();
      expect(first.surface.shown, ['once']);

      final restarted = Rig(store: first.store)..served = first.served;
      await restarted.controller.load();
      await restarted.startSession();
      expect(restarted.surface.shown, isEmpty);
    },
  );

  test(
    'a repeat message waits min_interval and stops after max_shows',
    () async {
      final r = Rig()
        ..served = [
          messageJson(
            id: 'rep',
            frequency: {
              'type': 'repeat',
              'max_shows': 2,
              'min_interval_minutes': 10,
            },
          ),
        ];
      Future<void> session() async {
        await r.startSession();
        if (r.surface.current != null) r.surface.dismiss();
        await idle();
      }

      await session();
      r.now = r.now.add(const Duration(minutes: 9));
      await session();
      expect(r.surface.shown, ['rep'], reason: 'inside the interval');
      r.now = r.now.add(const Duration(minutes: 1));
      await session();
      expect(r.surface.shown, ['rep', 'rep']);
      r.now = r.now.add(const Duration(days: 1));
      await session();
      expect(r.surface.shown, ['rep', 'rep'], reason: 'max_shows reached');
    },
  );

  test(
    'a message that could not be put on screen is not counted as shown',
    () async {
      final r = Rig()..served = [messageJson(id: 'm')];
      r.surface.available = false;
      await r.startSession();
      expect(r.ops, isEmpty);
      r.surface.available = true;
      await r.startSession();
      expect(r.surface.shown, ['m']);
    },
  );

  group('display lifecycle', () {
    test(
      'a message that left the screen without closing frees the slot for the next one',
      () async {
        final r = Rig()
          ..served = [
            messageJson(id: 'open'),
            messageJson(id: 'lvl', triggers: [level]),
          ];
        await r.startSession();
        expect(r.surface.shown, ['open']);
        r.surface.lose();
        r.controller.addTrigger('level', 9);
        await idle();
        expect(r.surface.shown, ['open', 'lvl']);
        expect(r.events, ['impression open', 'impression lvl']);
        expect(r.lifecycle, [
          'willDisplay open',
          'didDisplay open',
          'didDismiss open',
          'willDisplay lvl',
          'didDisplay lvl',
        ]);
      },
    );

    test('an app_open message the surface could not show is retried', () {
      fakeAsync((async) {
        final r = Rig()..served = [messageJson(id: 'open')];
        r.surface.available = false;
        r.controller.onSessionStart();
        async.flushMicrotasks();
        expect(r.surface.shown, isEmpty);
        r.surface.available = true;
        async.elapse(InAppController.appOpenRetryDelay);
        expect(r.surface.shown, ['open']);
        expect(r.events, ['impression open']);
      });
    });

    test('the app_open retry stops after a few tries', () {
      fakeAsync((async) {
        final r = Rig()..served = [messageJson(id: 'open')];
        r.surface.available = false;
        r.controller.onSessionStart();
        async.elapse(const Duration(minutes: 1));
        expect(r.surface.attempts, 1 + InAppController.appOpenRetries);
        r.surface.available = true;
        async.elapse(const Duration(minutes: 1));
        expect(r.surface.shown, isEmpty);
      });
    });

    test(
      'an app_open message the surface could not show waits for the next foreground',
      () {
        fakeAsync((async) {
          final r = Rig()..served = [messageJson(id: 'open')];
          r.surface.available = false;
          r.controller.onSessionStart();
          async.flushMicrotasks();
          r.controller.onBackground();
          async.elapse(const Duration(minutes: 1));
          expect(r.surface.attempts, 1);
          r.surface.available = true;
          r.controller.onForeground();
          async.flushMicrotasks();
          expect(r.surface.shown, ['open']);
        });
      },
    );

    test(
      'events that waited behind a message that failed to show do not fire later',
      () {
        fakeAsync((async) {
          final r = Rig()
            ..served = [
              messageJson(id: 'open', priority: 5),
              messageJson(
                id: 'go',
                triggers: [
                  {'kind': 'event', 'event': 'go'},
                ],
              ),
            ];
          final gate = r.surface.gate = Completer<bool>();
          r.controller.onSessionStart();
          async.flushMicrotasks();
          r.controller.onEvent('go');
          gate.complete(false);
          async.flushMicrotasks();
          r.surface.gate = null;
          async.elapse(InAppController.appOpenRetryDelay);
          expect(r.surface.shown, ['open']);
          r.surface.dismiss();
          async.flushMicrotasks();
          expect(r.surface.shown, ['open']);
        });
      },
    );

    test(
      'an event while a message is being put on screen waits for it to close',
      () async {
        final r = Rig()
          ..served = [
            messageJson(id: 'open', priority: 5),
            messageJson(
              id: 'go',
              triggers: [
                {'kind': 'event', 'event': 'go'},
              ],
            ),
          ];
        final gate = r.surface.gate = Completer<bool>();
        final started = r.startSession();
        await idle();
        r.controller.onEvent('go');
        await idle();
        expect(r.surface.attempts, 1);
        gate.complete(true);
        await started;
        expect(r.surface.shown, ['open']);
        r.surface.gate = null;
        r.surface.dismiss();
        await idle();
        await idle();
        expect(r.surface.shown, ['open', 'go']);
      },
    );

    test(
      'a message still closing is not mistaken for one that left the screen',
      () async {
        final r = Rig()
          ..served = [
            messageJson(id: 'open'),
            messageJson(id: 'lvl', triggers: [level]),
          ];
        await r.startSession();
        final closing = r.surface.hideGate = Completer<void>();
        r.surface.dismiss();
        await idle();
        r.controller.addTrigger('level', 9);
        await idle();
        expect(r.surface.shown, ['open']);
        closing.complete();
        await idle();
        await idle();
        expect(r.surface.shown, ['open', 'lvl']);
        expect(r.lifecycle.where((e) => e == 'didDismiss open'), hasLength(1));
      },
    );

    test(
      'a failed store write or enqueue after a show keeps the message and its callbacks',
      () async {
        final r = Rig(store: FailingStore())
          ..served = [messageJson(id: 'open')]
          ..enqueueError = StateError('queue full');
        await r.startSession();
        expect(r.surface.shown, ['open']);
        expect(r.lifecycle, ['willDisplay open', 'didDisplay open']);
        expect(r.controller.ledger.showsOf('open'), 1);
        r.surface.dismiss();
        await idle();
        expect(r.surface.current, isNull);
        expect(r.lifecycle.skip(2), ['willDismiss open', 'didDismiss open']);
      },
    );
  });

  test(
    'session_time shows the message once its seconds have passed in the foreground',
    () {
      fakeAsync((async) {
        final start = DateTime.utc(2026, 12, 4, 9);
        final r = Rig()
          ..served = [
            messageJson(
              id: 'timed',
              triggers: [
                {'kind': 'session_time', 'seconds': 30},
              ],
            ),
          ];
        r.controller.onSessionStart();
        async.flushMicrotasks();
        r.now = start.add(const Duration(seconds: 29));
        async.elapse(const Duration(seconds: 29));
        expect(r.surface.shown, isEmpty);
        r.now = start.add(const Duration(seconds: 30));
        async.elapse(const Duration(seconds: 1));
        expect(r.surface.shown, ['timed']);
      });
    },
  );

  test('session_time does not fire while the app is in the background', () {
    fakeAsync((async) {
      final start = DateTime.utc(2026, 12, 4, 9);
      final r = Rig()
        ..served = [
          messageJson(
            id: 'timed',
            triggers: [
              {'kind': 'session_time', 'seconds': 30},
            ],
          ),
        ];
      r.controller.onSessionStart();
      async.flushMicrotasks();
      r.controller.onBackground();
      r.now = start.add(const Duration(seconds: 40));
      async.elapse(const Duration(seconds: 40));
      expect(r.surface.shown, isEmpty);
      r.controller.onForeground();
      async.flushMicrotasks();
      expect(r.surface.shown, ['timed']);
    });
  });

  test(
    'paused holds messages back; resuming shows one whose triggers hold',
    () async {
      final r = Rig()
        ..served = [
          messageJson(id: 'lvl', triggers: [level]),
        ];
      r.controller.paused = true;
      await r.startSession();
      r.controller.addTrigger('level', 6);
      await idle();
      expect(r.surface.shown, isEmpty);
      r.controller.paused = false;
      await idle();
      expect(r.surface.shown, ['lvl']);
    },
  );

  group('clicks', () {
    Future<Rig> showing(
      List<Map<String, Object?>> buttons, {
      Map<String, Object?>? image,
      List<Map<String, Object?>> extra = const [],
    }) async {
      final r = Rig()
        ..served = [
          messageJson(id: 'm', priority: 9, buttons: buttons, image: image),
          ...extra,
        ];
      await r.startSession();
      return r;
    }

    test(
      'a click is queued with its button id, reaches listeners, runs the action and closes',
      () async {
        final r = await showing([
          button('buy', {
            'type': 'url',
            'url': 'https://example.com/buy',
            'open_in': 'app',
          }),
        ]);
        final clicks = <String>[];
        r.controller.clickListeners.add(
          (e) => clicks.add(
            '${e.result.actionId} ${e.result.url} ${e.result.closingMessage}',
          ),
        );
        r.now = r.now.add(const Duration(seconds: 3));
        r.surface.tapButton('buy');
        await idle();
        expect(r.events, ['impression m', 'click m buy']);
        expect(r.ops.last.occurredAt, r.now);
        expect(clicks, ['buy https://example.com/buy true']);
        expect(r.calls, ['app https://example.com/buy']);
        expect(r.surface.current, isNull);
        expect(r.lifecycle.skip(2), ['willDismiss m', 'didDismiss m']);
      },
    );

    test('a url with open_in browser goes to the system', () async {
      final r = await showing([
        button('b', {
          'type': 'url',
          'url': 'https://example.com',
          'open_in': 'browser',
        }),
      ]);
      r.surface.tapButton('b');
      await idle();
      expect(r.calls, ['system https://example.com']);
    });

    test('a tap on the image records the click id image', () async {
      final r = await showing(
        const [],
        image: {
          'url': 'https://cdn.example.com/a.png',
          'action': {'type': 'close'},
        },
      );
      r.surface.tapImage();
      await idle();
      expect(r.events, ['impression m', 'click m image']);
    });

    test(
      'a deep link goes to the click listener, or to the system when there is none',
      () async {
        final link = button('go', {
          'type': 'deep_link',
          'url': 'hrms://leave/88',
        });
        final unclaimed = await showing([link]);
        unclaimed.surface.tapButton('go');
        await idle();
        expect(unclaimed.calls, ['system hrms://leave/88']);

        final claimed = await showing([link]);
        final routed = <String?>[];
        claimed.controller.clickListeners.add((e) => routed.add(e.result.url));
        claimed.surface.tapButton('go');
        await idle();
        expect(routed, ['hrms://leave/88']);
        expect(claimed.calls, isEmpty);
      },
    );

    test('a denied link never reaches openUrl, even past the parser', () async {
      final r = await showing([
        button('go', {'type': 'deep_link', 'url': 'hrms://leave/88'}),
      ]);
      r.surface.click('go', const DeepLinkAction('JavaScript:alert(1)'));
      await idle();
      expect(r.calls, isEmpty);
      expect(r.surface.current, isNull);
    });

    test(
      'tags, push permission and custom event actions call the SDK',
      () async {
        for (final (action, want) in <(Map<String, Object?>, String)>[
          (
            {
              'type': 'tags',
              'tags': {'vip': 'yes', 'trial': null},
            },
            'tags {vip: yes, trial: null}',
          ),
          ({'type': 'push_permission'}, 'permission'),
          ({'type': 'event', 'event': 'promo_seen'}, 'event promo_seen'),
        ]) {
          final r = await showing([button('b', action)]);
          r.surface.tapButton('b');
          await idle();
          expect(r.calls, [want]);
        }
      },
    );

    test(
      'an event action can trigger the next message once this one closes',
      () async {
        final r = await showing(
          [
            button('b', {'type': 'event', 'event': 'promo_seen'}),
          ],
          extra: [
            messageJson(
              id: 'next',
              triggers: [
                {'kind': 'event', 'event': 'promo_seen'},
              ],
            ),
          ],
        );
        r.surface.tapButton('b');
        await idle();
        expect(r.surface.shown, ['m', 'next']);
      },
    );

    test(
      'a click records no dismiss, and a double tap runs one action',
      () async {
        final r = await showing([
          button('b', {'type': 'push_permission'}),
        ]);
        r.surface.tapButton('b');
        r.surface.tapButton('b');
        r.surface.dismiss();
        await idle();
        expect(r.events, ['impression m', 'click m b']);
        expect(r.calls, ['permission']);
      },
    );

    test('a throwing click listener does not stop the action', () async {
      final r = await showing([
        button('b', {'type': 'push_permission'}),
      ]);
      r.controller.clickListeners.add((_) => throw StateError('app bug'));
      r.surface.tapButton('b');
      await idle();
      expect(r.calls, ['permission']);
      expect(r.surface.current, isNull);
    });
  });
}
