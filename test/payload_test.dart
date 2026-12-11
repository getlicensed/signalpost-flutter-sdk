import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:signalpost_flutter/src/notifications/payload.dart';

/// Payloads rendered by the server's real Go providers. The server repo's internal/provider/sdkfixture_test.go
/// writes the original; tool/sync_payload_fixture.sh copies it here. See PAYLOAD.md, "Keep the test fixture in sync".
final fixtures =
    (jsonDecode(File('test/fixtures/provider_payloads.json').readAsStringSync())
            as Map)
        .cast<String, Map<String, Object?>>();

const id = '6f1c1f3e-8f0e-4a43-9a2d-4c7f8b1d2e90';

Map<Object?, Object?> apns(String name) => {
  'format': 'apns',
  'userInfo': fixtures[name],
};

/// What the Android plugin forwards for an FCM HTTP v1 message, per CHANNEL.md.
Map<Object?, Object?> fcm(String name) {
  final m = fixtures[name]!;
  final android = (m['android'] as Map?) ?? {};
  final an = (android['notification'] as Map?) ?? {};
  final n = m['notification'] as Map?;
  return {
    'format': 'fcm',
    'data': m['data'],
    'notification': n == null
        ? null
        : {
            'title': n['title'],
            'body': n['body'],
            'image': n['image'],
            'channelId': an['channel_id'],
            'color': an['color'],
            'icon': an['icon'],
            'sound': an['sound'],
          },
    'collapseKey': android['collapse_key'],
    'androidNotificationId': 42,
  };
}

void main() {
  test('parses the APNs payload the Go provider renders', () {
    final n = parsePayload(apns('apns_visible'));
    expect(n.notificationId, id);
    expect(n.title, 'Payslip ready');
    expect(n.subtitle, 'November');
    expect(n.body, 'Tap to view');
    expect(n.bigPicture, 'https://cdn.example.com/p.png');
    expect(n.launchUrl, 'hrms://payslips/2026-11');
    expect(n.groupKey, 'payroll');
    expect(n.category, 'payslip');
    expect(n.badge, 3);
    expect(n.sound, 'default');
    expect(n.additionalData, {'payslip_id': '88'});
    expect(n.buttons!.map((b) => [b.id, b.text, b.url]), [
      ['open', 'Open', null],
      ['later', 'Later', 'hrms://later'],
    ]);
  });

  test('parses the FCM message the Go provider renders', () {
    final n = parsePayload(fcm('fcm_visible'));
    expect(n.notificationId, id);
    expect(n.title, 'Payslip ready');
    expect(n.subtitle, isNull);
    expect(n.body, 'Tap to view');
    expect(n.bigPicture, 'https://cdn.example.com/p.png');
    expect(n.launchUrl, 'hrms://payslips/2026-11');
    expect(n.collapseId, 'payslip');
    expect(n.groupKey, 'payroll');
    expect(n.sound, 'default');
    expect(n.androidNotificationId, 42);
    expect(n.additionalData, {'payslip_id': '88'});
    expect(n.buttons!.map((b) => b.id), ['open', 'later']);
  });

  test('silent pushes keep their data and have no text', () {
    for (final n in [
      parsePayload(apns('apns_silent')),
      parsePayload(fcm('fcm_silent')),
      parsePayload(fcm('fcm_sdk_silent')),
    ]) {
      expect(n.notificationId, id);
      expect(n.title, isNull);
      expect(n.body, isNull);
      expect(n.additionalData, {'sync': 'inbox'});
    }
  });

  test(
    'parses the data-only message the Go FCM provider renders in sdk mode',
    () {
      final n = parsePayload(fcm('fcm_sdk'));
      expect(n.rawPayload!['notification'], isNull);
      expect(n.notificationId, id);
      expect(
        [
          n.title,
          n.body,
          n.bigPicture,
          n.sound,
          n.groupKey,
          n.launchUrl,
          n.collapseId,
        ],
        [
          'Leave approved',
          'Your leave for 22 Dec is approved',
          'https://cdn.example.com/leave-wide.png',
          'approved',
          'leave',
          'hrms://leave/88',
          'leave-88',
        ],
      );
      expect(n.buttons!.map((b) => [b.id, b.text, b.icon, b.url]), [
        ['view', 'View', 'eye', 'hrms://leave/88/details'],
        ['dismiss', 'Dismiss', null, null],
      ]);
      expect(n.additionalData, {
        'leave_id': '88',
      }, reason: 'every signalpost_* display key is reserved');
    },
  );

  test('parses the badge increment push the Go APNs provider renders', () {
    final n = parsePayload(apns('apns_badge_increment'));
    expect(
      [n.notificationId, n.title, n.body],
      [id, 'Inbox', '2 new messages'],
    );
    expect(n.badge, isNull, reason: 'the push sets no absolute badge');
    expect(n.badgeIncrement, 2);
    expect(n.additionalData, {'k': 'v'});
  });

  test('a tap on a notification the system showed carries only data', () {
    final n = parsePayload({
      'format': 'fcm',
      'data': {'signalpost_notification_id': id, 'signalpost_url': 'hrms://x'},
      'notification': null,
    });
    expect(n.notificationId, id);
    expect(n.launchUrl, 'hrms://x');
  });

  test('an APNs alert given as a plain string is the body', () {
    final n = parsePayload({
      'format': 'apns',
      'userInfo': {
        'aps': {'alert': 'Hello'},
      },
    });
    expect(n.body, 'Hello');
    expect(
      n.notificationId,
      isEmpty,
      reason: 'pushes from other senders have no id',
    );
    expect(
      n.additionalData,
      isNull,
      reason: 'a push without custom keys has no additional data',
    );
  });

  test(
    'the console composer\'s deep_link is the launch URL when signalpost_url is absent',
    () {
      for (final format in ['apns', 'fcm']) {
        final keys = {'deep_link': 'hrms://from-console'};
        final n = parsePayload(
          format == 'apns'
              ? {'format': 'apns', 'userInfo': keys}
              : {'format': 'fcm', 'data': keys},
        );
        expect(n.launchUrl, 'hrms://from-console', reason: format);
        expect(
          n.additionalData,
          keys,
          reason: 'deep_link stays visible to the app',
        );
      }
    },
  );

  test('malformed buttons are skipped and at most three are kept', () {
    expect(parseButtons('not json'), isEmpty);
    expect(parseButtons('{"id":"a"}'), isEmpty);
    expect(
      parseButtons([
        {'id': 'a', 'text': 'A'},
        {'id': 'b'},
        {'id': 'c', 'text': 'C'},
        {'id': 'd', 'text': 'D'},
        {'id': 'e', 'text': 'E'},
      ]).map((b) => b.id),
      ['a', 'c', 'd'],
    );
  });

  test(
    'typed data in signalpost_data_json becomes additionalData with its types',
    () {
      const typed = {
        'type': 'leave',
        'id': 5,
        'urgent': true,
        'meta': {
          'a': [1, 2],
        },
      };
      final flattened = <String, Object?>{
        'type': 'leave',
        'id': '5',
        'urgent': 'true',
        'meta': '{"a":[1,2]}',
        'signalpost_data_json': jsonEncode(typed),
        'signalpost_notification_id': id,
      };
      for (final n in [
        parsePayload({'format': 'fcm', 'data': flattened}),
        parsePayload({'format': 'apns', 'userInfo': flattened}),
      ]) {
        expect(n.additionalData, typed);
        expect(n.additionalData!['id'], isA<int>());
      }
    },
  );

  test('malformed signalpost_data_json falls back to the plain data keys', () {
    final n = parsePayload({
      'format': 'fcm',
      'data': {'id': '5', 'signalpost_data_json': '{not json'},
    });
    expect(n.additionalData, {'id': '5'});
  });

  test(
    'the server\'s typed-data payloads decode to the original data object',
    () {
      const want = {
        'type': 'leave',
        'id': 5,
        'meta': {
          'a': [1, 2],
        },
      };
      for (final n in [
        parsePayload(apns('apns_data_json')),
        parsePayload(fcm('fcm_data_json')),
        parsePayload(fcm('fcm_sdk_data_json')),
      ]) {
        expect(n.additionalData, want);
      }
    },
  );
}
