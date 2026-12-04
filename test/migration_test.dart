import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:signalpost_flutter/src/platform/platform.dart';

import 'support.dart';

void settle(FakeAsync async) => async.elapse(const Duration(seconds: 2));

const _token = 'fcm-token-0123456789-0123456789-0123456789';

DeviceInfo withLegacy(String? id) => DeviceInfo(
  platform: 'android',
  provider: 'fcm',
  permission: PermissionStatus.granted,
  token: _token,
  legacyId: id,
);

/// The server's answer when the registration joined an imported device.
http.Response? imported(Recorded r) => r.method == 'PUT' && r.path == '/v1/devices'
    ? http.Response(
        jsonEncode({
          'id': 'imported-1',
          'legacy_id': 'os-sub-1',
          'external_user_id': 'emp_7',
          'tags': {'dept': 'hr', 'plan': 'old'},
        }),
        200,
      )
    : null;

void main() {
  test('the first registration carries the previous subscription id', () {
    fakeAsync((async) {
      final h = Harness()..platform.info = withLegacy('os-sub-1');
      h.init();
      settle(async);
      expect(h.server.requests.first.body!['legacy_id'], 'os-sub-1');
    });
  });

  test('without a previous subscription id the registration has no legacy_id', () {
    fakeAsync((async) {
      final h = Harness()..platform.info = withLegacy(null);
      h.init();
      settle(async);
      expect(h.server.requests.first.body!.containsKey('legacy_id'), isFalse);
    });
  });

  test('the id is sent once: not on updates, restarts or a re-registration', () {
    fakeAsync((async) {
      final h = Harness()..platform.info = withLegacy('os-sub-1');
      h.init();
      settle(async);
      h.engine.login('emp_1');
      settle(async);
      final again = Harness(store: h.store)..platform.info = withLegacy('os-sub-1');
      again.server.override = (r) => r.method == 'PATCH' ? http.Response('', 404) : null;
      again.init();
      settle(async);
      again.engine.addTags({'a': 'b'});
      settle(async);
      final sent = [...h.server.requests, ...again.server.requests]
          .where((r) => r.body?.containsKey('legacy_id') ?? false)
          .toList();
      expect(sent.length, 1);
      expect(again.server.paths, contains('PUT /v1/devices'));
    });
  });

  test('a joined imported device keeps its external id and tags on the next update', () {
    fakeAsync((async) {
      final h = Harness()..platform.info = withLegacy('os-sub-1');
      h.server.override = imported;
      h.init();
      h.engine.addTags({'plan': 'pro'});
      settle(async);
      expect(h.engine.subscription.id, 'imported-1');
      h.server.override = null;
      h.engine.addTags({'seen': 'yes'});
      settle(async);
      final patch = h.server.requests.lastWhere((r) => r.method == 'PATCH');
      expect(patch.body!['external_user_id'], 'emp_7');
      expect(patch.body!['tags'], {'dept': 'hr', 'plan': 'pro', 'seen': 'yes'});
    });
  });

  test('an app that logged in before the join keeps its own external id', () {
    fakeAsync((async) {
      final h = Harness()..platform.info = withLegacy('os-sub-1');
      h.server.override = imported;
      h.init();
      h.engine.login('emp_99');
      settle(async);
      h.server.override = null;
      h.engine.addTags({'seen': 'yes'});
      settle(async);
      final patch = h.server.requests.lastWhere((r) => r.method == 'PATCH');
      expect(patch.body!['external_user_id'], 'emp_99');
    });
  });

  test('an opt-out the import brought stays opted out after the next update', () {
    fakeAsync((async) {
      final h = Harness()..platform.info = withLegacy('os-sub-1');
      h.server.override = (r) => r.method == 'PUT'
          ? http.Response(jsonEncode({'id': 'imported-1', 'legacy_id': 'os-sub-1', 'push_enabled': false, 'tags': {}}), 200)
          : null;
      h.init();
      settle(async);
      expect(h.engine.subscription.optedIn, isFalse);
      h.server.override = null;
      h.engine.addTags({'seen': 'yes'});
      settle(async);
      final patch = h.server.requests.lastWhere((r) => r.method == 'PATCH');
      expect(patch.body!['push_enabled'], isFalse);
    });
  });
}
