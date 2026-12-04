import 'package:flutter_test/flutter_test.dart';
import 'package:signalpost_flutter/src/inapp/model.dart';
import 'package:signalpost_flutter/src/inapp/rules.dart';

import 'inapp_support.dart';

TriggerContext ctx({
  Map<String, Object> triggers = const {},
  Duration elapsed = Duration.zero,
  bool appOpen = false,
  Set<String> events = const {},
}) => TriggerContext(
  triggers: triggers,
  sessionElapsed: elapsed,
  appOpen: appOpen,
  events: events,
);

bool holds(Map<String, Object?> trigger, TriggerContext c) =>
    triggerHolds(InAppTrigger.parse(trigger), c);

Map<String, Object?> key(String op, [Object? value]) => {
  'kind': 'trigger',
  'key': 'level',
  'operator': op,
  'value': ?value,
};

void main() {
  final now = DateTime.utc(2026, 12, 4, 9);

  group('trigger evaluation', () {
    test('equals compares numbers numerically, else as strings', () {
      final cases = <(Object?, Object, bool)>[
        (5, 5, true),
        (5, 5.0, true),
        (5, '5', true),
        (5, ' 5 ', true),
        (5, '5.0', true),
        (5, 6, false),
        ('pro', 'pro', true),
        ('pro', 'Pro', false),
        ('5', 5, true),
        ('5', 5.0, true),
        ('true', true, true),
      ];
      for (final (message, device, want) in cases) {
        expect(
          holds(key('equals', message), ctx(triggers: {'level': device})),
          want,
          reason: 'message $message equals device $device',
        );
      }
      expect(holds(key('equals', 5), ctx()), isFalse, reason: 'absent key');
    });

    test(
      'not_equals is the opposite of equals and holds for an absent key',
      () {
        expect(
          holds(key('not_equals', 5), ctx(triggers: {'level': 6})),
          isTrue,
        );
        expect(
          holds(key('not_equals', 5), ctx(triggers: {'level': '5'})),
          isFalse,
        );
        expect(holds(key('not_equals', 'pro'), ctx()), isTrue);
      },
    );

    test('greater_than and less_than need a numeric device value', () {
      final cases = <(String, Object, bool)>[
        ('greater_than', 6, true),
        ('greater_than', 5, false),
        ('greater_than', '7', true),
        ('greater_than', 'seven', false),
        ('greater_than', true, false),
        ('less_than', 4.5, true),
        ('less_than', 5, false),
        ('less_than', '-1', true),
      ];
      for (final (op, device, want) in cases) {
        expect(
          holds(key(op, 5), ctx(triggers: {'level': device})),
          want,
          reason: '$device $op 5',
        );
      }
      expect(holds(key('greater_than', 5), ctx()), isFalse);
    });

    test('exists holds when the key is set, whatever its value', () {
      expect(holds(key('exists'), ctx(triggers: {'level': 0})), isTrue);
      expect(holds(key('exists'), ctx(triggers: {'other': 1})), isFalse);
    });

    test('app_open holds only in the session start evaluation', () {
      expect(holds({'kind': 'app_open'}, ctx(appOpen: true)), isTrue);
      expect(holds({'kind': 'app_open'}, ctx()), isFalse);
    });

    test('session_time holds once its seconds have passed', () {
      final t = {'kind': 'session_time', 'seconds': 30};
      expect(holds(t, ctx(elapsed: const Duration(seconds: 29))), isFalse);
      expect(holds(t, ctx(elapsed: const Duration(seconds: 30))), isTrue);
    });

    test('event holds only in the evaluation caused by that event', () {
      final t = {'kind': 'event', 'event': 'checkout_done'};
      expect(holds(t, ctx(events: {'checkout_done'})), isTrue);
      expect(holds(t, ctx(events: {'cart_opened'})), isFalse);
      expect(holds(t, ctx()), isFalse);
    });

    test('a message needs every one of its triggers to hold', () {
      final m = message(
        triggers: [
          {'kind': 'app_open'},
          key('greater_than', 5),
        ],
      );
      expect(triggersHold(m, ctx(appOpen: true)), isFalse);
      expect(triggersHold(m, ctx(triggers: {'level': 6})), isFalse);
      expect(
        triggersHold(m, ctx(appOpen: true, triggers: {'level': 6})),
        isTrue,
      );
    });
  });

  group('frequency', () {
    test('a once message is allowed until its first show', () {
      final m = message(frequency: {'type': 'once'});
      final ledger = ShowLedger();
      expect(ledger.allows(m, now), isTrue);
      ledger.record(m.id, now);
      expect(ledger.allows(m, now.add(const Duration(days: 365))), isFalse);
    });

    test('a repeat message waits the interval and stops at max_shows', () {
      final m = message(
        frequency: {
          'type': 'repeat',
          'max_shows': 3,
          'min_interval_minutes': 10,
        },
      );
      final ledger = ShowLedger()..record(m.id, now);
      expect(ledger.allows(m, now.add(const Duration(minutes: 9))), isFalse);
      expect(ledger.allows(m, now.add(const Duration(minutes: 10))), isTrue);
      ledger
        ..record(m.id, now.add(const Duration(minutes: 10)))
        ..record(m.id, now.add(const Duration(minutes: 20)));
      expect(ledger.allows(m, now.add(const Duration(days: 1))), isFalse);
    });

    test(
      'a last show in the future, after the clock went back, allows a show',
      () {
        final m = message(
          frequency: {
            'type': 'repeat',
            'max_shows': 3,
            'min_interval_minutes': 60,
          },
        );
        final ledger = ShowLedger()
          ..record(m.id, now.add(const Duration(days: 2)));
        expect(ledger.allows(m, now), isTrue);
        ledger.record(m.id, now);
        expect(ledger.allows(m, now.add(const Duration(minutes: 59))), isFalse);
      },
    );

    test('the show count survives a restart', () {
      final m = message(frequency: {'type': 'once'});
      final first = ShowLedger()..record(m.id, now);
      final second = ShowLedger()..restore(first.encode());
      expect(second.allows(m, now.add(const Duration(days: 1))), isFalse);
      expect(second.showsOf(m.id), 1);
    });
  });

  group('choosing', () {
    final always = [key('exists')];
    final c = ctx(triggers: {'level': 1});

    test('the highest priority wins, then the newest, then the larger id', () {
      final low = message(
        id: 'z',
        priority: 1,
        createdAt: '2026-12-03T00:00:00Z',
        triggers: always,
      );
      final highOld = message(
        id: 'b',
        priority: 5,
        createdAt: '2026-12-01T00:00:00Z',
        triggers: always,
      );
      final highNew = message(
        id: 'c',
        priority: 5,
        createdAt: '2026-12-02T00:00:00Z',
        triggers: always,
      );
      final highNewTwin = message(
        id: 'd',
        priority: 5,
        createdAt: '2026-12-02T00:00:00Z',
        triggers: always,
      );
      expect(chooseMessage([low, highOld], c, ShowLedger(), now)!.id, 'b');
      expect(chooseMessage([highOld, highNew], c, ShowLedger(), now)!.id, 'c');
      expect(
        chooseMessage([highNewTwin, highNew, low], c, ShowLedger(), now)!.id,
        'd',
      );
    });

    test('skips messages whose triggers fail or whose cap is reached', () {
      final top = message(id: 'top', priority: 9, triggers: always);
      final gated = message(
        id: 'gated',
        priority: 8,
        triggers: [key('greater_than', 5)],
      );
      final next = message(id: 'next', priority: 1, triggers: always);
      final ledger = ShowLedger()..record('top', now);
      expect(chooseMessage([top, gated, next], c, ledger, now)!.id, 'next');
      expect(chooseMessage([top, gated], c, ledger, now), isNull);
    });
  });

  group('parsing', () {
    test('reads the contract example', () {
      final m = InAppMessage.parse(contractExample);
      expect(m.layout, InAppLayout.modal);
      expect(m.priority, 10);
      expect(m.title, 'Big news');
      expect((m.image!.action! as UrlAction).external, isTrue);
      expect(m.buttons.map((b) => b.id), ['buy', 'later']);
      expect((m.buttons.first.action as DeepLinkAction).url, 'hrms://shop');
      expect(m.style.buttonColor, 0xFF3651D4);
      expect(m.triggers.length, 6);
      expect(m.frequency.maxShows, 1);
    });

    test('skips a message it cannot show and keeps the rest', () {
      final skipped = <String>[];
      final list = InAppMessage.parseAll([
        {...contractExample, 'id': 'odd', 'layout': 'carousel'},
        contractExample,
      ], onSkip: skipped.add);
      expect(list.map((m) => m.id), [contractExample['id']]);
      expect(skipped.single, contains('odd'));
    });

    test(
      'skips a deep link with a scheme that runs code or reads local data',
      () {
        Map<String, Object?> withLink(String url) => {
          ...contractExample,
          'content': {
            'title': 't',
            'buttons': [
              {
                'id': 'go',
                'text': 'Go',
                'action': {'type': 'deep_link', 'url': url},
              },
            ],
          },
        };
        for (final url in [
          'javascript:alert(1)',
          'JavaScript:alert(1)',
          ' javascript:alert(1)',
          'data:text/html,<b>x</b>',
          'file:///etc/hosts',
          'content://contacts/people',
          'intent://scan/#Intent;scheme=zxing;end',
          'vbscript:msgbox',
          'blob:https://example.com/1',
          'about:blank',
          'chrome://settings',
        ]) {
          final skipped = <String>[];
          expect(
            InAppMessage.parseAll([withLink(url)], onSkip: skipped.add),
            isEmpty,
            reason: url,
          );
          expect(skipped.single, contains('scheme not allowed'), reason: url);
        }
        for (final url in [
          'hrms://leave/88',
          '/leave/88',
          'https://example.com',
        ]) {
          expect(
            InAppMessage.parseAll([withLink(url)]),
            hasLength(1),
            reason: url,
          );
        }
      },
    );

    test('skips an image that is not https, as the server requires', () {
      final http = {
        ...contractExample,
        'content': {
          'title': 't',
          'image': {'url': 'http://cdn.example.com/a.png'},
        },
      };
      expect(InAppMessage.parseAll([http]), isEmpty);
    });

    test('dark mode swaps only the default colours', () {
      expect(
        InAppStyle.standard.forBrightness(dark: true).backgroundColor,
        InAppStyle.standardDark.backgroundColor,
      );
      final branded = InAppStyle.parse({'background_color': '#FFCC00'});
      expect(branded.forBrightness(dark: true).backgroundColor, 0xFFFFCC00);
    });
  });
}
