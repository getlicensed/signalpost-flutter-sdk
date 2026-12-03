import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:signalpost_flutter/src/notifications/payload.dart';

/// Payloads rendered by the Go providers (internal/provider/apns.Payload and fcm.Rendered).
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
    expect(n.imageUrl, 'https://cdn.example.com/p.png');
    expect(n.launchUrl, 'hrms://payslips/2026-11');
    expect(n.group, 'payroll');
    expect(n.category, 'payslip');
    expect(n.badge, 3);
    expect(n.sound, 'default');
    expect(n.additionalData, {'payslip_id': '88'});
    expect(n.buttons.map((b) => [b.id, b.text, b.url]), [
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
    expect(n.imageUrl, 'https://cdn.example.com/p.png');
    expect(n.launchUrl, 'hrms://payslips/2026-11');
    expect(n.collapseId, 'payslip');
    expect(n.group, 'payroll');
    expect(n.sound, 'default');
    expect(n.androidNotificationId, 42);
    expect(n.additionalData, {'payslip_id': '88'});
    expect(n.buttons.map((b) => b.id), ['open', 'later']);
  });

  test('silent pushes keep their data and have no text', () {
    for (final n in [
      parsePayload(apns('apns_silent')),
      parsePayload(fcm('fcm_silent')),
    ]) {
      expect(n.notificationId, id);
      expect(n.title, isNull);
      expect(n.body, isNull);
      expect(n.additionalData, {'sync': 'inbox'});
    }
  });

  test('an Android data-only push reads every signalpost_* key', () {
    final n = parsePayload({
      'format': 'fcm',
      'data': {
        'signalpost_notification_id': id,
        'signalpost_title': 'Leave approved',
        'signalpost_body': 'Enjoy',
        'signalpost_image': 'https://cdn.example.com/x.png',
        'signalpost_channel': 'hr',
        'signalpost_color': '#1F6FEB',
        'signalpost_icon': 'ic_stat_leave',
        'signalpost_large_icon': 'https://cdn.example.com/avatar.png',
        'signalpost_sound': 'chime',
        'signalpost_visibility': 'private',
        'signalpost_group': 'leave',
        'signalpost_group_message': r'$[notif_count] leave updates',
        'signalpost_url': 'hrms://leave/88',
        'signalpost_buttons':
            '[{"id":"view","text":"View","icon":"ic_view","url":"hrms://leave/88/view"}]',
        'k': 'v',
      },
      'collapseKey': null,
    });
    expect(
      [n.title, n.body, n.imageUrl, n.sound, n.group, n.launchUrl],
      [
        'Leave approved',
        'Enjoy',
        'https://cdn.example.com/x.png',
        'chime',
        'leave',
        'hrms://leave/88',
      ],
    );
    expect(n.buttons.map((b) => [b.id, b.text, b.icon, b.url]), [
      ['view', 'View', 'ic_view', 'hrms://leave/88/view'],
    ]);
    expect(n.additionalData, {
      'k': 'v',
    }, reason: 'every signalpost_* display key is reserved');
  });

  test('an iOS badge increment stays out of additionalData', () {
    final n = parsePayload({
      'format': 'apns',
      'userInfo': {
        'aps': {
          'alert': {'body': 'b'},
          'mutable-content': 1,
        },
        'signalpost_badge_increment': 2,
        'signalpost_notification_id': id,
        'k': 'v',
      },
    });
    expect(n.additionalData, {'k': 'v'});
    expect(n.badge, isNull, reason: 'the push sets no absolute badge');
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
      isNull,
      reason: 'pushes from other senders have no id',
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
}
