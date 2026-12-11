// Drives the SDK engine against a running Signalpost server that holds imported subscribers. Skipped
// unless SIGNALPOST_IT_URL and SIGNALPOST_IT_ADMIN_KEY are set; see TESTING.md, "Integration test".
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
  String contentType = 'application/json',
]) async {
  final req = http.Request(method, Uri.parse('$baseUrl$path'))
    ..headers.addAll({
      'Authorization': 'Bearer $key',
      'Content-Type': contentType,
    });
  if (body is String) {
    req.body = body;
  } else if (body != null) {
    req.body = jsonEncode(body);
  }
  final res = await http.Response.fromStream(await req.send());
  if (res.statusCode >= 300) {
    throw StateError('$method $path -> ${res.statusCode} ${res.body}');
  }
  return res.body.isEmpty ? {} : (jsonDecode(res.body) as Map).cast();
}

Future<void> until(String what, FutureOr<bool> Function() ok) async {
  for (var i = 0; i < 150; i++) {
    if (await ok()) return;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  fail('timed out waiting for $what');
}

String hexToken(Random r) =>
    List.generate(64, (_) => r.nextInt(16).toRadixString(16)).join();

void main() {
  final skip = baseUrl == null || adminKey == null
      ? 'set SIGNALPOST_IT_URL and SIGNALPOST_IT_ADMIN_KEY'
      : false;

  test(
    'an imported external id and tags survive every kind of join and the updates after it',
    () async {
      final r = Random();
      final appId = 'sdk-imp-${r.nextInt(1 << 30).toRadixString(36)}';
      await call('POST', '/v1/apps', adminKey!, {
        'id': appId,
        'name': 'SDK import integration',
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
      final tokA = hexToken(r), tokB = hexToken(r);
      final csv = [
        'legacy_id,platform,token,external_id,tags',
        'L-A,ios,$tokA,emp_a,"{""dept"":""hr""}"',
        'L-B,android,$tokB,emp_b,"{""site"":""leeds""}"',
      ].join('\n');
      final imp = await call(
        'POST',
        '/v1/apps/$appId/imports?format=generic&filename=generated.csv',
        adminKey!,
        '$csv\n',
        'text/csv',
      );
      final path = '/v1/apps/$appId/imports/${imp['id']}';
      await until(
        'dry run',
        () async => (await call('GET', path, adminKey!))['status'] == 'ready',
      );
      await call('POST', '$path/start', adminKey!);
      await until(
        'import',
        () async => (await call('GET', path, adminKey!))['status'] == 'done',
      );
      Future<Map<String, Object?>> device(String id) =>
          call('GET', '/v1/devices/$id', keys['server']!);
      Future<String> idOf(String user) async {
        final list = await call(
          'GET',
          '/v1/users/$user/devices',
          keys['server']!,
        );
        return ((list['data'] as List).single as Map)['id'] as String;
      }

      final importedA = await idOf('emp_a'), importedB = await idOf('emp_b');
      final logs = <String>[];
      SignalpostEngine engine(FakePlatform p) => SignalpostEngine(
        platform: p,
        store: MemoryStore(),
        log: Log(
          level: SPLogLevel.verbose,
          sink: (l, m) => logs.add('${l.name} $m'),
        ),
        apiFactory: (url, key) => SignalpostApi(baseUrl: url, clientKey: key),
      );

      // Case A: an iPhone registers before it has a token; the token, sent later by PATCH, is the
      // imported one.
      final pa = FakePlatform(
        info: const DeviceInfo(
          platform: 'ios',
          provider: 'apns',
          permission: PermissionStatus.notDetermined,
        ),
      );
      final a = engine(pa);
      await a.initialize(
        appId: appId,
        clientKey: keys['client']!,
        apiUrl: baseUrl!,
      );
      await until('tokenless registration', () => a.subscription.id != null);
      expect(a.subscription.id, isNot(importedA));
      pa.emit(TokenEvent(tokA));
      await until('join by PATCH', () => a.subscription.id == importedA);
      await a.setLanguage('fr');
      await a.addTags({'seen': 'yes'});
      await until('case A update', () async {
        final d = await device(importedA);
        return d['language'] == 'fr' && (d['tags'] as Map)['seen'] == 'yes';
      });
      var row = await device(importedA);
      expect(row['external_user_id'], 'emp_a');
      expect(row['tags'], {'dept': 'hr', 'seen': 'yes'});
      expect(row['no_sdk'], isFalse);
      await a.dispose();

      // Case B: an Android phone registers with the imported token and no old subscription id.
      final pb = FakePlatform(
        info: DeviceInfo(
          platform: 'android',
          provider: 'fcm',
          permission: PermissionStatus.granted,
          token: tokB,
        ),
      );
      final b = engine(pb);
      await b.initialize(
        appId: appId,
        clientKey: keys['client']!,
        apiUrl: baseUrl!,
      );
      await until('join by token', () => b.subscription.id == importedB);
      await b.addTags({'plan': 'pro'});
      await b.setLanguage('de');
      await until('case B update', () async {
        final d = await device(importedB);
        return d['language'] == 'de' && (d['tags'] as Map)['plan'] == 'pro';
      });
      row = await device(importedB);
      expect(row['external_user_id'], 'emp_b');
      expect(row['tags'], {'site': 'leeds', 'plan': 'pro'});
      await until('queue drained', () => b.queue.pending.isEmpty);
      expect(logs.where((l) => l.startsWith('error')), isEmpty);
      await b.dispose();
      stdout.writeln(
        'import integration: app $appId, devices $importedA $importedB',
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
