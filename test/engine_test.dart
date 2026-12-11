import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:signalpost_flutter/signalpost_flutter.dart';
import 'package:signalpost_flutter/src/core/storage.dart';
import 'package:signalpost_flutter/src/platform/platform.dart';

import 'support.dart';

const nid = '6f1c1f3e-8f0e-4a43-9a2d-4c7f8b1d2e90';

ClickEvent click({String? id = nid, String? action}) => ClickEvent({
  'format': 'fcm',
  'data': {'signalpost_notification_id': ?id, 'signalpost_url': 'hrms://x'},
}, action);

void settle(FakeAsync async) => async.elapse(const Duration(seconds: 2));

void main() {
  test('registers on first run with every device field', () {
    fakeAsync((async) {
      final h = Harness();
      h.platform.info = const DeviceInfo(
        platform: 'android',
        provider: 'fcm',
        permission: PermissionStatus.granted,
        token: 'fcm-token-0123456789-0123456789-0123456789',
        osVersion: '15',
        deviceModel: 'Google Pixel 8',
        appVersion: '3.4.1',
        language: 'en-GB',
        timezone: 'Europe/London',
        country: 'GB',
      );
      h.init();
      settle(async);
      expect(h.server.paths.first, 'PUT /v1/devices');
      expect(h.server.requests.first.body, {
        'provider': 'fcm',
        'platform': 'android',
        'token': 'fcm-token-0123456789-0123456789-0123456789',
        'tags': <String, Object?>{},
        'locale': 'en-GB',
        'language': 'en-GB',
        'timezone': 'Europe/London',
        'country': 'GB',
        'app_version': '3.4.1',
        'os_version': '15',
        'device_model': 'Google Pixel 8',
        'sdk_version': '0.5.0',
        'notification_permission': 'granted',
        'push_enabled': true,
      });
      expect(h.engine.subscription.id, 'dev-1');
    });
  });

  test(
    'a later run sends nothing for an unchanged device and a PATCH when a field changed',
    () {
      fakeAsync((async) {
        final first = Harness()..init();
        settle(async);

        final same = Harness(store: first.store)..init();
        settle(async);
        expect(
          same.server.paths.where(
            (p) => p.contains('/v1/devices/dev-1') && p.startsWith('PATCH'),
          ),
          isEmpty,
        );
        expect(same.server.paths.where((p) => p.startsWith('PUT')), isEmpty);

        final upgraded = Harness(store: first.store);
        upgraded.platform.info = const DeviceInfo(
          platform: 'android',
          provider: 'fcm',
          permission: PermissionStatus.granted,
          token: 'fcm-token-0123456789-0123456789-0123456789',
          appVersion: '3.5.0',
        );
        upgraded.init();
        settle(async);
        final patch = upgraded.server.requests.firstWhere(
          (r) => r.method == 'PATCH',
        );
        expect(patch.path, '/v1/devices/dev-1');
        expect(patch.body!['app_version'], '3.5.0');
      });
    },
  );

  test('rapid tag changes become one update carrying the whole tag map', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.server.requests.clear();
      for (var i = 0; i < 10; i++) {
        h.engine.addTags({'k$i': i});
      }
      h.engine.removeTags(['k0']);
      settle(async);
      final patches = h.server.requests
          .where((r) => r.method == 'PATCH')
          .toList();
      expect(patches.length, 1);
      expect(patches.single.body!['tags'], {
        for (var i = 1; i < 10; i++) 'k$i': '$i',
      });
      expect(h.engine.tags.length, 9);
    });
  });

  test('invalid tags are rejected locally so they cannot poison the sync', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.server.requests.clear();
      h.engine.addTags({'Bad Key': 'x', 'ok': 'y'});
      settle(async);
      expect(h.server.requests.single.body!['tags'], {'ok': 'y'});
    });
  });

  test('login and logout set and clear the external id', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.engine.login('emp_1042');
      settle(async);
      expect(h.server.requests.last.body!['external_user_id'], 'emp_1042');
      expect(h.engine.externalId, 'emp_1042');
      h.engine.logout();
      settle(async);
      expect(h.server.requests.last.method, 'PATCH');
      expect(
        h.server.requests.last.body!.containsKey('external_user_id'),
        isTrue,
      );
      expect(h.server.requests.last.body!['external_user_id'], isNull);
      expect(h.engine.externalId, isNull);
    });
  });

  test('calls made before initialize run after it', () {
    fakeAsync((async) {
      final h = Harness();
      h.engine.login('emp_7');
      h.engine.addTags({'role': 'manager'});
      settle(async);
      expect(h.server.requests, isEmpty);
      h.init();
      settle(async);
      final put = h.server.requests.first;
      expect(put.method, 'PUT');
      expect(put.body!['external_user_id'], 'emp_7');
      expect(put.body!['tags'], {'role': 'manager'});
    });
  });

  test('with consent required and not given, nothing is sent', () {
    fakeAsync((async) {
      final h = Harness();
      h.engine.setConsentRequired(true);
      h.init();
      async.flushMicrotasks();
      h.engine.login('emp_1');
      h.engine.addTags({'a': 'b'});
      h.engine.addOutcome('payslip_viewed');
      h.platform.emit(click());
      async.elapse(const Duration(hours: 1));
      expect(h.server.requests, isEmpty);

      h.engine.setConsentGiven(true);
      settle(async);
      expect(h.server.paths.first, 'PUT /v1/devices');
      expect(
        h.server.paths,
        containsAll(['POST /v1/events/opened', 'POST /v1/events/custom']),
      );
    });
  });

  test('revoking consent stops sending again', () {
    fakeAsync((async) {
      final h = Harness();
      h.engine.setConsentRequired(true);
      h.engine.setConsentGiven(true);
      h.init();
      settle(async);
      final sent = h.server.requests.length;
      h.engine.setConsentGiven(false);
      h.engine.addOutcome('x');
      async.elapse(const Duration(hours: 1));
      expect(h.server.requests.length, sent);
    });
  });

  const target = ReceiptTarget(
    apiUrl: 'https://push.test',
    clientKey: 'pk_test',
    deviceId: 'dev-1',
  );

  test('native receipt posting gets the device once it is registered', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.engine.login('emp_1');
      settle(async);
      expect(h.platform.receiptTargets, [target]);

      final again = Harness(store: h.store)..init();
      async.flushMicrotasks();
      expect(
        again.platform.receiptTargets,
        [target],
        reason: 'a restart hands native the stored device before any request',
      );
    });
  });

  test('native receipt posting follows consent', () {
    fakeAsync((async) {
      final h = Harness();
      h.engine.setConsentRequired(true);
      h.init();
      async.elapse(const Duration(hours: 1));
      expect(h.platform.receiptTargets, isEmpty);

      h.engine.setConsentGiven(true);
      settle(async);
      expect(h.platform.receiptTargets, [target]);

      h.engine.setConsentGiven(false);
      settle(async);
      expect(h.platform.receiptTargets, [target, null]);
    });
  });

  test('a click posts one open per notification, even across restarts', () {
    fakeAsync((async) {
      final h = Harness()..init();
      final clicks = <SPNotificationClickEvent>[];
      h.engine.addClickListener(clicks.add);
      settle(async);
      h.platform.emit(click());
      h.platform.emit(click());
      settle(async);
      expect(clicks.length, 2);
      final opens = h.server.requests
          .where((r) => r.path == '/v1/events/opened')
          .toList();
      expect(opens.length, 1);
      expect(opens.single.body!['notification_id'], nid);
      expect(opens.single.body!['device_id'], 'dev-1');

      final again = Harness(store: h.store)..init();
      settle(async);
      again.platform.emit(click());
      settle(async);
      expect(again.server.paths.where((p) => p.endsWith('/opened')), isEmpty);
    });
  });

  test(
    'clicks on pushes from other senders reach listeners but post no open',
    () {
      fakeAsync((async) {
        final h = Harness()..init();
        final clicks = <SPNotificationClickEvent>[];
        h.engine.addClickListener(clicks.add);
        settle(async);
        h.platform.emit(click(id: null));
        settle(async);
        expect(clicks.length, 1);
        expect(h.server.paths.where((p) => p.endsWith('/opened')), isEmpty);
      });
    },
  );

  test(
    'a click before any listener is held and given to the first listener',
    () {
      fakeAsync((async) {
        final h = Harness()..init();
        settle(async);
        h.platform.emit(click(action: 'later'));
        settle(async);
        final clicks = <SPNotificationClickEvent>[];
        h.engine.addClickListener(clicks.add);
        expect(clicks.single.result.actionId, 'later');
        expect(clicks.single.result.url, 'hrms://x');
      });
    },
  );

  test(
    'a device without a push token registers at once and sends its token later on the same id',
    () {
      fakeAsync((async) {
        final h = Harness();
        h.platform.info = const DeviceInfo(
          platform: 'ios',
          provider: 'apns',
          permission: PermissionStatus.notDetermined,
        );
        h.init();
        settle(async);
        expect(h.server.paths.first, 'PUT /v1/devices');
        final register = h.server.requests.first.body!;
        expect(register['provider'], 'apns');
        expect(register.containsKey('token'), isFalse);
        expect(h.engine.subscription.id, 'dev-1');
        expect(h.engine.subscription.optedIn, isFalse);
        expect(
          h.server.inAppFetches,
          isNotEmpty,
          reason: 'in-app messages are fetched without a token',
        );
        h.platform.emit(click());
        settle(async);
        expect(h.server.paths.last, 'POST /v1/events/opened');
        const token =
            'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';
        h.platform.emit(const TokenEvent(token));
        settle(async);
        expect(h.server.paths.last, 'PATCH /v1/devices/dev-1');
        expect(h.server.requests.last.body!['token'], token);
        expect(h.server.deviceCounter, 1);
      });
    },
  );

  test(
    'an event restored ahead of any device sync registers the device itself',
    () {
      fakeAsync((async) {
        final h = Harness();
        h.store.write(
          'signalpost.queue',
          '[{"op":"event","name":"left_over","value":null,"at":"2026-11-30T09:00:00.000Z"}]',
        );
        h.init();
        settle(async);
        expect(h.server.paths.take(2), [
          'PUT /v1/devices',
          'POST /v1/events/custom',
        ]);
      });
    },
  );

  test(
    'works offline: retries with backoff and flushes in order when back online',
    () {
      fakeAsync((async) {
        final h = Harness();
        var online = false;
        h.server.override = (r) =>
            online ? null : throw http.ClientException('offline');
        h.init();
        h.engine.addOutcome('a');
        h.engine.addOutcome('b');
        async.elapse(const Duration(minutes: 1));
        expect(h.server.requests.every((r) => r.path == '/v1/devices'), isTrue);
        online = true;
        async.elapse(const Duration(minutes: 5));
        final ok = h.server.paths
            .skipWhile((p) => p == 'PUT /v1/devices')
            .toList();
        expect(
          h.server.requests
              .where((r) => r.path == '/v1/events/custom')
              .map((r) => r.body!['name']),
          ['a', 'b'],
        );
        expect(ok.first, 'POST /v1/devices/dev-1/sessions');
      });
    },
  );

  test(
    'a server without the phase 1 endpoints answers 404 and the SDK keeps working',
    () {
      fakeAsync((async) {
        final h = Harness();
        h.server.override = (r) =>
            r.path.endsWith('/sessions') || r.path.endsWith('/custom')
            ? http.Response('', 404)
            : null;
        h.init();
        h.engine.addOutcome('payslip_viewed');
        h.engine.addTags({'a': 'b'});
        settle(async);
        expect(h.server.requests.first.body!['tags'], {'a': 'b'});
        expect(h.server.paths, [
          'PUT /v1/devices',
          'POST /v1/devices/dev-1/sessions',
          'POST /v1/events/custom',
        ]);
        expect(h.engine.queue.pending, isEmpty);
      });
    },
  );

  test('a device deleted on the server is registered again', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.server.override = (r) =>
          r.method == 'PATCH' ? http.Response('', 404) : null;
      h.engine.login('emp_1');
      settle(async);
      expect(h.server.paths.sublist(h.server.paths.length - 2), [
        'PATCH /v1/devices/dev-1',
        'PUT /v1/devices',
      ]);
      expect(h.engine.subscription.id, 'dev-2');
    });
  });

  test('sessions start on launch and after 30 s or more in the background', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      List<Map<String, Object?>?> sessions() => [
        for (final r in h.server.requests)
          if (r.path.endsWith('/sessions')) r.body,
      ];
      expect(sessions().length, 1);
      expect(
        sessions().single!.containsKey('previous_session_seconds'),
        isFalse,
      );

      h.now = h.now.add(const Duration(seconds: 100));
      h.engine.onBackground();
      h.now = h.now.add(const Duration(seconds: 29));
      h.engine.onForeground();
      settle(async);
      expect(sessions().length, 1, reason: '29 s away continues the session');

      h.now = h.now.add(const Duration(seconds: 50));
      h.engine.onBackground();
      h.now = h.now.add(const Duration(seconds: 30));
      h.engine.onForeground();
      settle(async);
      expect(sessions().length, 2);
      expect(sessions().last!['previous_session_seconds'], 150);
      expect(
        sessions().last!['client_session_id'],
        isNot(sessions().first!['client_session_id']),
      );
    });
  });

  test('a unique outcome is sent once per 24 hour window', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      int sent() =>
          h.server.requests.where((r) => r.path == '/v1/events/custom').length;
      h.engine.addUniqueOutcome('onboarding_done');
      h.engine.addUniqueOutcome('onboarding_done');
      settle(async);
      expect(sent(), 1);
      h.now = h.now.add(const Duration(hours: 23));
      h.engine.addUniqueOutcome('onboarding_done');
      settle(async);
      expect(sent(), 1);
      h.now = h.now.add(const Duration(hours: 2));
      h.engine.addUniqueOutcome('onboarding_done');
      settle(async);
      expect(sent(), 2);
    });
  });

  test('outcomes with a value send it', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.engine.addOutcome('purchase', value: 12.5);
      h.engine.addOutcome('Bad Name');
      settle(async);
      final events = h.server.requests
          .where((r) => r.path == '/v1/events/custom')
          .toList();
      expect(events.single.body!['name'], 'purchase');
      expect(events.single.body!['value'], 12.5);
    });
  });

  test('observers fire on change only, with previous and current state', () {
    fakeAsync((async) {
      final h = Harness();
      h.platform.info = const DeviceInfo(
        platform: 'android',
        provider: 'fcm',
        permission: PermissionStatus.notDetermined,
      );
      h.platform.permission = PermissionStatus.notDetermined;
      final perms = <bool>[];
      final subs = <SPPushSubscriptionChangedState>[];
      final users = <SPUserChangedState>[];
      h.engine.permissionObservers.add(perms.add);
      h.engine.subscriptionObservers.add(subs.add);
      h.engine.userObservers.add(users.add);
      h.init();
      settle(async);
      expect(subs.single.previous.id, isNull);
      expect(subs.single.current.id, 'dev-1', reason: 'registered tokenless');
      expect(subs.single.current.token, isNull);

      subs.clear();
      h.platform.emit(
        const TokenEvent('fcm-token-0123456789-0123456789-0123456789'),
      );
      settle(async);
      expect(subs.first.previous.token, isNull);
      expect(subs.first.current.token, isNotNull);
      expect(subs.last.current.id, 'dev-1');
      expect(subs.last.current.optedIn, isFalse);

      subs.clear();
      h.platform.emit(const PermissionEvent(PermissionStatus.granted));
      h.platform.emit(const PermissionEvent(PermissionStatus.granted));
      settle(async);
      expect(perms, [true]);
      expect(subs.single.previous.optedIn, isFalse);
      expect(subs.single.current.optedIn, isTrue);

      users.clear();
      h.engine.login('emp_1');
      h.engine.login('emp_1');
      settle(async);
      expect(users.map((u) => u.current.externalId), ['emp_1']);
    });
  });

  test('opt out and opt in flip push_enabled on the same device', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.engine.optOut();
      settle(async);
      expect(h.server.paths.last, 'PATCH /v1/devices/dev-1');
      expect(h.server.requests.last.body!['push_enabled'], isFalse);
      expect(h.engine.subscription.optedIn, isFalse);
      expect(h.engine.subscription.id, 'dev-1');

      h.engine.optIn();
      settle(async);
      expect(h.server.paths.last, 'PATCH /v1/devices/dev-1');
      expect(h.server.requests.last.body!['push_enabled'], isTrue);
      expect(h.engine.subscription.optedIn, isTrue);
      expect(h.engine.subscription.id, 'dev-1');
      expect(
        h.server.paths.where(
          (p) => p.startsWith('DELETE') || p.startsWith('PUT'),
        ),
        ['PUT /v1/devices'],
        reason: 'the device is registered once and never deleted',
      );
    });
  });

  test('an opted-out device still reports opens', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.engine.optOut();
      settle(async);
      h.platform.emit(click());
      settle(async);
      expect(h.server.paths.last, 'POST /v1/events/opened');
      expect(h.server.requests.last.body!['device_id'], 'dev-1');
    });
  });

  test(
    'a device opted out by 0.1.0 drops its queued delete and registers with push_enabled false',
    () {
      fakeAsync((async) {
        final store = MemoryStore();
        store.values['signalpost.app_id'] = 'hrms';
        store.values['signalpost.device'] = jsonEncode({
          'device_id': null,
          'token': 'fcm-token-0123456789-0123456789-0123456789',
          'opted_out': true,
          'permission': 'granted',
        });
        store.values['signalpost.queue'] = jsonEncode([
          {'op': 'delete_device'},
        ]);
        final h = Harness(store: store)..init();
        settle(async);
        expect(h.server.paths.where((p) => p.startsWith('DELETE')), isEmpty);
        final register = h.server.requests.firstWhere((r) => r.method == 'PUT');
        expect(register.body!['push_enabled'], isFalse);
        expect(h.engine.subscription.id, 'dev-1');
        expect(h.engine.subscription.optedIn, isFalse);
      });
    },
  );

  test(
    'a foreground listener can hold a notification back and show it later',
    () {
      fakeAsync((async) {
        final h = Harness()..init();
        Signalpost.engine = h.engine;
        addTearDown(() => Signalpost.engine = null);
        settle(async);
        SPNotificationWillDisplayEvent? seen;
        h.engine.foregroundListeners.add((e) {
          seen = e;
          e.preventDefault();
        });
        h.platform.emit(
          ForegroundEvent('h1', {
            'format': 'fcm',
            'data': {'signalpost_notification_id': nid},
          }),
        );
        settle(async);
        expect(h.platform.foregroundAnswers, {'h1': false});
        seen!.notification.display();
        async.flushMicrotasks();
        expect(h.platform.calls, contains('display:h1'));
      });
    },
  );

  test('without a foreground listener the notification is shown', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.platform.emit(const ForegroundEvent('h2', {'format': 'fcm'}));
      settle(async);
      expect(h.platform.foregroundAnswers, {'h2': true});
    });
  });

  test('a throwing listener or platform call never reaches the app', () {
    fakeAsync((async) {
      final h = Harness()..init();
      settle(async);
      h.engine.addClickListener((_) => throw StateError('app bug'));
      h.platform.emit(click());
      settle(async);
      expect(h.logs.any((l) => l.contains('click listener threw')), isTrue);
      expect(h.server.paths, contains('POST /v1/events/opened'));
    });
  });

  test('the push token is not logged at info level', () {
    fakeAsync((async) {
      final h = Harness();
      h.engine.log.level = SPLogLevel.info;
      h.platform.info = const DeviceInfo(
        platform: 'android',
        provider: 'fcm',
        permission: PermissionStatus.granted,
      );
      h.init();
      async.flushMicrotasks();
      h.platform.emit(
        const TokenEvent('secret-token-0123456789-0123456789-abcdef'),
      );
      settle(async);
      expect(h.logs.any((l) => l.contains('Push token received')), isTrue);
      expect(h.logs.any((l) => l.contains('secret-token')), isFalse);
    });
  });

  test('a server key is refused', () {
    fakeAsync((async) {
      final h = Harness();
      h.engine.initialize(
        appId: 'hrms',
        clientKey: 'sk_live_x',
        apiUrl: 'https://push.test',
      );
      settle(async);
      expect(h.engine.initialized, isFalse);
      expect(h.server.requests, isEmpty);
    });
  });
}
