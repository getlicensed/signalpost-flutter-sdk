import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signalpost_flutter/signalpost_flutter.dart';
import 'package:signalpost_flutter/src/platform/platform.dart';

import 'support.dart';

const nid = '6f1c1f3e-8f0e-4a43-9a2d-4c7f8b1d2e90';

void settle(FakeAsync async) => async.elapse(const Duration(seconds: 2));

/// A harness whose engine backs the static [Signalpost] API for the test.
Harness facade({FakePlatform? platform}) {
  final h = Harness(platform: platform);
  Signalpost.engine = h.engine;
  addTearDown(() => Signalpost.engine = null);
  return h;
}

void main() {
  test(
    'the push subscription observer gets previous and current, and id is the device id',
    () {
      fakeAsync((async) {
        final h = facade(
          platform: FakePlatform(
            info: const DeviceInfo(
              platform: 'android',
              provider: 'fcm',
              permission: PermissionStatus.granted,
            ),
          ),
        );
        final changes = <SPPushSubscriptionChangedState>[];
        Signalpost.User.pushSubscription.addObserver(changes.add);
        expect(Signalpost.User.pushSubscription.id, isNull);

        h.init();
        settle(async);
        expect(Signalpost.User.pushSubscription.id, 'dev-1');
        expect(changes.last.previous.id, isNull);
        expect(changes.last.current.id, 'dev-1');
        expect(changes.last.current.optedIn, isFalse, reason: 'no token yet');

        changes.clear();
        h.platform.emit(const TokenEvent('fcm-token-abcdef-0123456789'));
        settle(async);
        expect(changes.first.previous.token, isNull);
        expect(changes.first.previous.optedIn, isFalse);
        expect(changes.first.current.token, 'fcm-token-abcdef-0123456789');
        expect(changes.first.current.optedIn, isTrue);
        expect(changes.first.current.id, 'dev-1');
        expect(Signalpost.User.pushSubscription.optedIn, isTrue);

        changes.clear();
        Signalpost.User.pushSubscription.optOut();
        settle(async);
        expect(changes.single.previous.optedIn, isTrue);
        expect(changes.single.current.optedIn, isFalse);
      });
    },
  );

  test(
    'a click event carries the push data as additionalData on both platforms',
    () {
      fakeAsync((async) {
        final h = facade()..init();
        final clicks = <SPNotificationClickEvent>[];
        Signalpost.Notifications.addClickListener(clicks.add);
        settle(async);
        const custom = {'type': 'request', 'id': '42'};
        h.platform.emit(
          const ClickEvent({
            'format': 'fcm',
            'data': {
              'signalpost_notification_id': nid,
              'signalpost_url': 'crew://requests/42',
              ...custom,
            },
          }, null),
        );
        settle(async);
        h.platform.emit(
          const ClickEvent({
            'format': 'apns',
            'userInfo': {
              'aps': {
                'alert': {'title': 'Leave', 'body': 'Approved'},
              },
              'signalpost_notification_id': nid,
              ...custom,
            },
          }, null),
        );
        settle(async);
        expect(clicks.length, 2);
        for (final e in clicks) {
          expect(e.notification.additionalData, custom);
          expect(e.notification.notificationId, nid);
          expect(e.result.actionId, isNull);
        }
        expect(clicks.first.result.url, 'crew://requests/42');
        expect(clicks.last.notification.title, 'Leave');
        expect(clicks.last.notification.body, 'Approved');
      });
    },
  );

  test('every unsupported member does nothing and warns once', () {
    fakeAsync((async) {
      final h = facade()..init();
      settle(async);
      final requestsBefore = h.server.requests.length;
      final calls = <String, Future<Object?> Function()>{
        'Debug.setAlertLevel': () =>
            Signalpost.Debug.setAlertLevel(SPLogLevel.verbose),
        'User.addAlias': () => Signalpost.User.addAlias('crm', 'c-1'),
        'User.addAliases': () => Signalpost.User.addAliases({'crm': 'c-1'}),
        'User.removeAlias': () => Signalpost.User.removeAlias('crm'),
        'User.removeAliases': () => Signalpost.User.removeAliases(['crm']),
        'User.addEmail': () => Signalpost.User.addEmail('a@example.com'),
        'User.removeEmail': () => Signalpost.User.removeEmail('a@example.com'),
        'User.addSms': () => Signalpost.User.addSms('+447700900000'),
        'User.removeSms': () => Signalpost.User.removeSms('+447700900000'),
        'Location.requestPermission': () =>
            Signalpost.Location.requestPermission(),
        'Location.setShared': () => Signalpost.Location.setShared(true),
        'Location.isShared': () => Signalpost.Location.isShared(),
        'LiveActivities.enterLiveActivity': () =>
            Signalpost.LiveActivities.enterLiveActivity('a', 't'),
        'LiveActivities.exitLiveActivity': () =>
            // ignore: deprecated_member_use_from_same_package
            Signalpost.LiveActivities.exitLiveActivity('a'),
        'LiveActivities.setupDefault': () =>
            Signalpost.LiveActivities.setupDefault(),
        'LiveActivities.startDefault': () =>
            Signalpost.LiveActivities.startDefault('a', {}, {}),
        'LiveActivities.setPushToStartToken': () =>
            Signalpost.LiveActivities.setPushToStartToken('T', 't'),
        'LiveActivities.removePushToStartToken': () =>
            Signalpost.LiveActivities.removePushToStartToken('T'),
      };
      for (final call in [...calls.values, ...calls.values]) {
        call();
      }
      settle(async);
      for (final member in calls.keys) {
        expect(
          h.logs.where(
            (l) =>
                l ==
                'warn $member does nothing: Signalpost does not support it',
          ),
          hasLength(1),
          reason: member,
        );
      }
      expect(h.server.requests.length, requestsBefore);
      bool? shared;
      Signalpost.Location.isShared().then((v) => shared = v);
      async.flushMicrotasks();
      expect(shared, isFalse);
    });
  });

  test('trackEvent records the event and drops properties with a warning', () {
    fakeAsync((async) {
      final h = facade()..init();
      settle(async);
      Signalpost.User.trackEvent('payslip_viewed', {'month': '2026-11'});
      settle(async);
      final sent = h.server.requests.where(
        (r) => r.path == '/v1/events/custom',
      );
      expect(sent.single.body!['name'], 'payslip_viewed');
      expect(sent.single.body!.containsKey('properties'), isFalse);
      expect(
        h.logs,
        contains(
          'warn User.trackEvent properties does nothing: Signalpost does not support it',
        ),
      );
    });
  });

  test(
    'preventDefault from a will-display listener holds a notification back until display()',
    () {
      fakeAsync((async) {
        final h = facade()..init();
        settle(async);
        SPNotification? held;
        Signalpost.Notifications.addForegroundWillDisplayListener((e) {
          held = e.notification;
          e.preventDefault();
        });
        h.platform.emit(const ForegroundEvent('h1', {'format': 'fcm'}));
        settle(async);
        expect(h.platform.foregroundAnswers, {'h1': false});
        expect(
          held!.notificationId,
          'h1',
          reason: 'a push with no id uses the handle',
        );
        Signalpost.Notifications.preventDefault('h1');
        held!.display();
        held!.display();
        async.flushMicrotasks();
        expect(h.platform.calls.where((c) => c == 'display:h1'), hasLength(1));
      });
    },
  );
}
