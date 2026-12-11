// Drives the SDK's HTTP layer against a running Signalpost server. Skipped unless
// SIGNALPOST_IT_URL and SIGNALPOST_IT_ADMIN_KEY are set; see TESTING.md, "Integration test".
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:signalpost_flutter/src/api/api.dart';
import 'package:signalpost_flutter/src/core/engine.dart';
import 'package:signalpost_flutter/src/core/log.dart';
import 'package:signalpost_flutter/src/core/storage.dart';
import 'package:signalpost_flutter/src/platform/platform.dart';

import 'support.dart';

final baseUrl = Platform.environment['SIGNALPOST_IT_URL'];
final adminKey = Platform.environment['SIGNALPOST_IT_ADMIN_KEY'];

Future<Map<String, Object?>> call(
  String method,
  String path,
  String key, [
  Object? body,
  Map<String, String> headers = const {},
]) async {
  final req = http.Request(method, Uri.parse('$baseUrl$path'))
    ..headers.addAll({
      'Authorization': 'Bearer $key',
      'Content-Type': 'application/json',
      ...headers,
    });
  if (body != null) req.body = jsonEncode(body);
  final res = await http.Response.fromStream(await req.send());
  if (res.statusCode >= 300) {
    throw StateError('$method $path -> ${res.statusCode} ${res.body}');
  }
  return res.body.isEmpty ? {} : (jsonDecode(res.body) as Map).cast();
}

Future<void> until(String what, FutureOr<bool> Function() ok) async {
  for (var i = 0; i < 100; i++) {
    if (await ok()) return;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  fail('timed out waiting for $what');
}

void main() {
  final skip = baseUrl == null || adminKey == null
      ? 'set SIGNALPOST_IT_URL and SIGNALPOST_IT_ADMIN_KEY'
      : false;

  test(
    'registers, updates, logs in, tags and reports an open against a real server',
    () async {
      final appId = 'sdk-it-${Random().nextInt(1 << 30).toRadixString(36)}';
      await call('POST', '/v1/apps', adminKey!, {
        'id': appId,
        'name': 'SDK integration',
      });
      final clientKey =
          (await call('POST', '/v1/apps/$appId/keys', adminKey!, {
                'kind': 'client',
                'name': 'sdk-it',
              }))['secret']
              as String;
      final serverKey =
          (await call('POST', '/v1/apps/$appId/keys', adminKey!, {
                'kind': 'server',
                'name': 'sdk-it',
              }))['secret']
              as String;

      final store = MemoryStore();
      const token = 'it-fcm-token-0123456789-0123456789-0123456789-xyz';
      DeviceInfo info(String appVersion) => DeviceInfo(
        platform: 'android',
        provider: 'fcm',
        permission: PermissionStatus.granted,
        token: token,
        osVersion: '15',
        deviceModel: 'Google Pixel 8',
        appVersion: appVersion,
        language: 'en-GB',
        timezone: 'Europe/London',
      );
      final logs = <String>[];
      SignalpostEngine engine(FakePlatform p) => SignalpostEngine(
        platform: p,
        store: store,
        log: Log(
          level: SPLogLevel.verbose,
          sink: (l, m) => logs.add('${l.name} $m'),
        ),
        apiFactory: (url, key) => SignalpostApi(baseUrl: url, clientKey: key),
      );
      Future<Map<String, Object?>> device(String id) =>
          call('GET', '/v1/devices/$id', serverKey);

      // First run registers.
      final p1 = FakePlatform(info: info('1.0.0'));
      final first = engine(p1);
      await first.initialize(
        appId: appId,
        clientKey: clientKey,
        apiUrl: baseUrl!,
      );
      await until('registration', () => first.subscription.id != null);
      final id = first.subscription.id!;
      var row = await device(id);
      expect(row['token_suffix'], token.substring(token.length - 8));
      expect(
        [
          row['platform'],
          row['provider'],
          row['app_version'],
          row['os_version'],
        ],
        ['android', 'fcm', '1.0.0', '15'],
      );
      expect(
        [row['device_model'], row['locale'], row['timezone']],
        ['Google Pixel 8', 'en-GB', 'Europe/London'],
      );
      await first.dispose();

      // A later run with a new app version updates the same device.
      final p2 = FakePlatform(info: info('1.1.0'));
      final sdk = engine(p2);
      await sdk.initialize(
        appId: appId,
        clientKey: clientKey,
        apiUrl: baseUrl!,
      );
      await until(
        'app version update',
        () async => (await device(id))['app_version'] == '1.1.0',
      );
      expect(sdk.subscription.id, id);

      await sdk.login('emp_it_1042');
      await sdk.addTags({'department': 'finance'});
      await sdk.addTags({'role': 'manager'});
      await until('login and tags', () async {
        final d = await device(id);
        return d['external_user_id'] == 'emp_it_1042' &&
            (d['tags'] as Map?)?.length == 2;
      });
      row = await device(id);
      expect(row['tags'], {'department': 'finance', 'role': 'manager'});
      final byUser = await call(
        'GET',
        '/v1/users/emp_it_1042/devices',
        serverKey,
      );
      expect((byUser['data'] as List).map((d) => (d as Map)['id']), [id]);

      await sdk.logout();
      await until(
        'logout',
        () async => (await device(id))['external_user_id'] == null,
      );
      await sdk.login('emp_it_1042');
      await until(
        'login again',
        () async => (await device(id))['external_user_id'] == 'emp_it_1042',
      );

      // Send to the device, then click it twice: one open.
      final sent = await call(
        'POST',
        '/v1/notifications',
        serverKey,
        {
          'target': {
            'device_ids': [id],
          },
          'title': 'Integration',
          'body': 'Hello',
          'url': 'hrms://it',
        },
        {'Idempotency-Key': 'sdk-it-$appId'},
      );
      final nid = sent['id'] as String;
      await until('delivery sent', () async {
        final n = await call('GET', '/v1/notifications/$nid', serverKey);
        return ((n['totals'] as Map)['sent'] as int) == 1;
      });
      for (var i = 0; i < 2; i++) {
        p2.emit(
          ClickEvent({
            'format': 'fcm',
            'data': {
              'signalpost_notification_id': nid,
              'signalpost_url': 'hrms://it',
            },
          }, null),
        );
      }
      await until('open recorded', () async {
        final n = await call('GET', '/v1/notifications/$nid', serverKey);
        return ((n['totals'] as Map)['opened'] as int) == 1;
      });
      final deliveries = await call(
        'GET',
        '/v1/notifications/$nid/deliveries',
        serverKey,
      );
      final d = (deliveries['data'] as List).single as Map;
      expect([d['device_id'], d['status']], [id, 'opened']);
      expect(d['opened_at'], isNotNull);

      // Outcomes and sessions use phase 1 endpoints; on an older server they answer 404 and are dropped.
      await sdk.addOutcome('payslip_viewed');
      await until('queue drained', () => sdk.queue.pending.isEmpty);
      expect(logs.where((l) => l.startsWith('error')), isEmpty);
      await sdk.dispose();
      stdout.writeln('integration: app $appId, device $id, notification $nid');
      stdout.writeln(logs.where((l) => l.contains('Dropped')).join('\n'));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'a device without a push token gets in-app messages, then its token on the same id',
    () async {
      final appId = 'sdk-it-${Random().nextInt(1 << 30).toRadixString(36)}';
      await call('POST', '/v1/apps', adminKey!, {
        'id': appId,
        'name': 'SDK integration, tokenless',
      });
      final keys = {
        for (final kind in ['client', 'server'])
          kind:
              (await call('POST', '/v1/apps/$appId/keys', adminKey!, {
                    'kind': kind,
                    'name': 'sdk-it',
                  }))['secret']
                  as String,
      };
      final ask = await call(
        'POST',
        '/v1/apps/$appId/inapp/messages',
        adminKey!,
        {
          'name': 'Ask for push',
          'status': 'active',
          'layout': 'modal',
          'content': {
            'title': 'Never miss a payslip',
            'buttons': [
              {
                'id': 'allow',
                'text': 'Turn on notifications',
                'action': {'type': 'push_permission'},
              },
            ],
          },
          'triggers': [
            {'kind': 'app_open'},
          ],
          'frequency': {'type': 'once'},
        },
      );
      final p = FakePlatform(
        info: const DeviceInfo(
          platform: 'ios',
          provider: 'apns',
          permission: PermissionStatus.notDetermined,
        ),
      );
      final logs = <String>[];
      final sdk = SignalpostEngine(
        platform: p,
        store: MemoryStore(),
        log: Log(
          level: SPLogLevel.verbose,
          sink: (l, m) => logs.add('${l.name} $m'),
        ),
        apiFactory: (url, key) => SignalpostApi(baseUrl: url, clientKey: key),
      );
      await sdk.initialize(
        appId: appId,
        clientKey: keys['client']!,
        apiUrl: baseUrl!,
      );
      await until('tokenless registration', () => sdk.subscription.id != null);
      final id = sdk.subscription.id!;
      Future<Map<String, Object?>> device() =>
          call('GET', '/v1/devices/$id', keys['server']!);
      var row = await device();
      expect(
        [row['active'], row['subscribed'], row.containsKey('token_suffix')],
        [false, false, false],
      );
      await until(
        'in-app fetch',
        () => sdk.inApp.messages.any((m) => m.id == ask['id']),
      );

      const token =
          'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';
      p.emit(const TokenEvent(token));
      await until(
        'token attached',
        () async => (await device())['active'] == true,
      );
      row = await device();
      expect(row['token_suffix'], token.substring(token.length - 8));
      expect(sdk.subscription.id, id);
      expect(logs.where((l) => l.startsWith('error')), isEmpty);
      await sdk.dispose();
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
