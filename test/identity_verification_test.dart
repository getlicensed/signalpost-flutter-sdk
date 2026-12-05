import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:signalpost_flutter/src/api/api.dart';
import 'package:signalpost_flutter/src/platform/platform.dart';

import 'inapp_support.dart';
import 'support.dart';

void settle(FakeAsync async) => async.elapse(const Duration(seconds: 2));

ClickEvent click() => ClickEvent({
  'format': 'fcm',
  'data': {
    'signalpost_notification_id': '6f1c1f3e-8f0e-4a43-9a2d-4c7f8b1d2e90',
  },
}, null);

/// A server whose app is in identity verification mode `required`, for one device. A token is
/// `jwt.<sub>.<n>`; tokens in [expired] are refused as expired.
class RequiredMode {
  RequiredMode(this.server) {
    server.override = _judge;
  }

  final FakeServer server;
  final expired = <String>{};

  /// The answer to [r] of a `required` server, for an override that wraps this one.
  http.Response? refuseFor(Recorded r) => _judge(r);

  /// The external id the server's device row is bound to.
  String? bound;
  final refusals = <String>[];

  http.Response? _judge(Recorded r) {
    final token = tokenOf(r);
    final body = r.body ?? const {};
    final device = r.path == '/v1/devices' || r.method == 'PATCH';
    final binds = device && body.containsKey('external_user_id');
    final String? needs = switch (r.path) {
      '/v1/events/opened' || '/v1/events/received' => null,
      _ when binds => body['external_user_id'] as String?,
      _ => bound,
    };
    if (token != null && expired.contains(token)) {
      return _refuse('user_token_expired');
    }
    if (token != null && needs != null && token.split('.')[1] != needs) {
      return _refuse('user_token_invalid');
    }
    if (token == null && needs != null) return _refuse('user_token_missing');
    if (binds) bound = body['external_user_id'] as String?;
    return null;
  }

  http.Response _refuse(String code) {
    refusals.add(code);
    return http.Response(
      jsonEncode({'title': 'Unauthorized', 'status': 401, 'code': code}),
      401,
      headers: {'content-type': 'application/problem+json'},
    );
  }
}

String? tokenOf(Recorded r) =>
    r.headers['Authorization-User']?.substring('Bearer '.length);

List<Recorded> customEvents(Harness h) =>
    h.server.requests.where((r) => r.path == '/v1/events/custom').toList();

/// A harness on a `required` server, with a listener that records each call.
(Harness, RequiredMode, List<String>) required({Harness? after}) {
  final h = after == null
      ? Harness()
      : Harness(store: after.store, server: after.server);
  final mode = RequiredMode(h.server);
  final invalidated = <String>[];
  h.engine.addUserTokenInvalidatedListener(invalidated.add);
  return (h, mode, invalidated);
}

void main() {
  test('classify tells a refused user token from a refused client key', () {
    for (final code in [
      'user_token_missing',
      'user_token_invalid',
      'user_token_expired',
    ]) {
      final r = SignalpostApi.classify(401, jsonEncode({'code': code}));
      expect(r, isA<ApiUserTokenRefused>().having((r) => r.code, 'code', code));
    }
    expect(
      SignalpostApi.classify(401, jsonEncode({'code': 'unauthorized'})),
      isA<ApiUnauthorized>(),
    );
    expect(SignalpostApi.classify(401, ''), isA<ApiUnauthorized>());
    expect(
      SignalpostApi.classify(403, jsonEncode({'code': 'user_token_invalid'})),
      isA<ApiUnauthorized>(),
    );
  });

  test(
    'redirects are not followed, so the client key and user token stay with the API; a 3xx is retried',
    () async {
      final followed = <bool>[];
      final api = SignalpostApi(
        baseUrl: 'https://push.test',
        clientKey: 'pk_test',
        client: MockClient((req) async {
          followed.add(req.followRedirects);
          return http.Response(
            '',
            302,
            headers: {'location': 'https://elsewhere.test/'},
          );
        }),
      );
      final r = await api.registerDevice({
        'token': 't',
      }, userToken: 'jwt.emp_1.1');
      await api.inAppMessages(deviceId: 'dev-1', userToken: 'jwt.emp_1.1');
      expect(followed, [false, false]);
      expect(r, isA<ApiRetry>());
    },
  );

  test(
    'the user token goes on every request while logged in with one, and never otherwise',
    () {
      fakeAsync((async) {
        final h = Harness()..init();
        settle(async);
        h.engine.login('emp_1');
        h.engine.addOutcome('no_token');
        settle(async);
        final anonymousAndTokenless = h.server.requests.length;

        h.engine.updateUserToken('jwt.emp_1.1');
        h.engine.addTags({'team': 'ops'});
        h.engine.addOutcome('with_token');
        h.platform.emit(click());
        settle(async);
        final loggedIn = h.server.requests.sublist(anonymousAndTokenless);

        h.engine.logout();
        h.engine.addOutcome('logged_out');
        settle(async);
        final loggedOut = h.server.requests.sublist(
          anonymousAndTokenless + loggedIn.length,
        );

        expect(
          h.server.requests.take(anonymousAndTokenless).map(tokenOf),
          everyElement(isNull),
        );
        expect(
          loggedIn.map((r) => r.path),
          unorderedEquals([
            '/v1/devices/dev-1',
            '/v1/events/custom',
            '/v1/events/opened',
          ]),
        );
        expect(loggedIn.map(tokenOf), everyElement('jwt.emp_1.1'));
        expect(
          loggedOut.map((r) => r.path),
          unorderedEquals(['/v1/devices/dev-1', '/v1/events/custom']),
        );
        expect(loggedOut.map(tokenOf), everyElement(isNull));
        expect(h.logs.where((l) => l.contains('jwt.')), isEmpty);
      });
    },
  );

  test('login with a token binds the device under required', () {
    fakeAsync((async) {
      final (h, mode, invalidated) = required();
      h.init();
      settle(async);
      h.engine.login('emp_1', userToken: 'jwt.emp_1.1');
      h.engine.addOutcome('signed_in');
      settle(async);
      expect(mode.refusals, isEmpty);
      expect(mode.bound, 'emp_1');
      expect(tokenOf(customEvents(h).single), 'jwt.emp_1.1');
      expect(invalidated, isEmpty);
      expect(h.server.paths, [
        'PUT /v1/devices',
        'POST /v1/devices/dev-1/sessions',
        'POST /v1/events/custom',
        'PATCH /v1/devices/dev-1',
      ]);
    });
  });

  test(
    'with no token the user waits; one listener call, and updateUserToken sends the held requests in order',
    () {
      fakeAsync((async) {
        final (h, mode, invalidated) = required();
        h.init();
        settle(async);
        h.engine.login('emp_1');
        settle(async);
        expect(mode.refusals, ['user_token_missing']);
        final atRefusal = h.server.requests.length;

        h.engine.addOutcome('a');
        h.engine.addTags({'team': 'ops'});
        h.engine.addOutcome('b');
        h.engine.onForeground();
        async.elapse(const Duration(minutes: 10));
        expect(h.server.requests.length, atRefusal);
        expect(invalidated, ['emp_1']);

        h.engine.updateUserToken('jwt.emp_1.1');
        settle(async);
        final released = h.server.requests.sublist(atRefusal);
        expect(released.map((r) => '${r.method} ${r.path}'), [
          'PATCH /v1/devices/dev-1',
          'POST /v1/events/custom',
          'POST /v1/events/custom',
        ]);
        expect(released.first.body!['external_user_id'], 'emp_1');
        expect(released.first.body!['tags'], {'team': 'ops'});
        expect(released.skip(1).map((r) => r.body!['name']), ['a', 'b']);
        expect(released.map(tokenOf), everyElement('jwt.emp_1.1'));
        expect(mode.refusals, ['user_token_missing']);
        expect(h.engine.queue.pending, isEmpty);
        expect(invalidated, ['emp_1']);
      });
    },
  );

  test(
    'a refused token passed back is tried once more; refused again, it waits for a different one',
    () {
      fakeAsync((async) {
        final (h, mode, invalidated) = required();
        h.init();
        h.engine.login('emp_1', userToken: 'jwt.emp_1.1');
        settle(async);
        mode.expired.add('jwt.emp_1.1');

        h.engine.addOutcome('a');
        h.engine.addOutcome('b');
        h.engine.addOutcome('c');
        settle(async);
        h.engine.onForeground();
        async.elapse(const Duration(minutes: 30));
        expect(customEvents(h).length, 1);

        h.engine.updateUserToken('jwt.emp_1.1');
        settle(async);
        expect(customEvents(h).length, 2);
        expect(tokenOf(customEvents(h).last), 'jwt.emp_1.1');
        h.engine.updateUserToken('jwt.emp_1.1');
        h.engine.login('emp_1', userToken: 'jwt.emp_1.1');
        async.elapse(const Duration(minutes: 30));

        expect(mode.refusals, ['user_token_expired', 'user_token_expired']);
        expect(invalidated, ['emp_1', 'emp_1']);
        expect(customEvents(h).length, 2);

        h.engine.updateUserToken('jwt.emp_1.2');
        settle(async);
        expect(customEvents(h).map((r) => r.body!['name']), [
          'a',
          'a',
          'a',
          'b',
          'c',
        ]);
        expect(
          customEvents(h).skip(2).map(tokenOf),
          everyElement('jwt.emp_1.2'),
        );
        expect(invalidated, ['emp_1', 'emp_1']);

        // A fixed server takes the passed-back token on its one more try.
        mode.expired.add('jwt.emp_1.2');
        h.engine.addOutcome('d');
        settle(async);
        mode.expired.remove('jwt.emp_1.2');
        h.engine.updateUserToken('jwt.emp_1.2');
        settle(async);
        expect(customEvents(h).map((r) => r.body!['name']).skip(5), ['d', 'd']);
        expect(h.engine.queue.pending, isEmpty);
        expect(h.server.requests.length, lessThan(20));
      });
    },
  );

  test(
    'a token that changes in every flight is resent at once three times, then after a backoff',
    () {
      fakeAsync((async) {
        final (h, mode, _) = required();
        h.init();
        h.engine.login('emp_1', userToken: 'jwt.emp_1.0');
        settle(async);
        final before = customEvents(h).length;
        var n = 0;
        mode.server.override = (r) {
          if (r.path != '/v1/events/custom') return null;
          mode.expired.add(tokenOf(r)!);
          // Set directly: updateUserToken would also kick the queue, which skips any backoff.
          h.engine.state.userToken = 'jwt.emp_1.${++n}';
          return mode.refuseFor(r);
        };
        h.engine.addOutcome('a');
        // The first backoff is at least 1 s.
        async.elapse(const Duration(milliseconds: 900));
        expect(customEvents(h).length - before, 4);
        async.elapse(const Duration(minutes: 5));
        expect(customEvents(h).length - before, inInclusiveRange(5, 20));
      });
    },
  );

  test(
    'logout releases the held requests: the device is unbound without a token, then they go out anonymously',
    () {
      fakeAsync((async) {
        final (h, mode, invalidated) = required();
        h.init();
        h.engine.login('emp_1', userToken: 'jwt.emp_1.1');
        settle(async);
        mode.expired.add('jwt.emp_1.1');
        h.engine.addOutcome('a');
        settle(async);
        final atRefusal = h.server.requests.length;

        h.engine.logout();
        settle(async);
        final after = h.server.requests.sublist(atRefusal);
        expect(after.map((r) => '${r.method} ${r.path}'), [
          'POST /v1/events/custom',
          'PATCH /v1/devices/dev-1',
          'POST /v1/events/custom',
        ]);
        expect(after.map(tokenOf), everyElement(isNull));
        expect(after[1].body!['external_user_id'], isNull);
        expect(after[1].body!.containsKey('external_user_id'), isTrue);
        expect(mode.refusals, ['user_token_expired', 'user_token_missing']);
        expect(mode.bound, isNull);
        expect(h.engine.queue.pending, isEmpty);
        expect(h.engine.state.userToken, isNull);
        expect(invalidated, ['emp_1']);
      });
    },
  );

  test(
    'switching user sends the held requests as the new user, without blaming the new token',
    () {
      fakeAsync((async) {
        final (h, mode, invalidated) = required();
        h.init();
        h.engine.login('emp_a', userToken: 'jwt.emp_a.1');
        settle(async);
        mode.expired.add('jwt.emp_a.1');
        h.engine.addOutcome('a');
        settle(async);

        h.engine.login('emp_b', userToken: 'jwt.emp_b.1');
        settle(async);
        expect(mode.bound, 'emp_b');
        expect(tokenOf(customEvents(h).last), 'jwt.emp_b.1');
        expect(h.engine.queue.pending, isEmpty);
        expect(invalidated, ['emp_a']);
      });
    },
  );

  test(
    'a refusal survives a restart: nothing is sent, the new listener hears once, and the token is kept',
    () {
      fakeAsync((async) {
        final (first, firstMode, _) = required();
        first.init();
        first.engine.login('emp_1', userToken: 'jwt.emp_1.1');
        settle(async);
        firstMode.expired.add('jwt.emp_1.1');
        first.engine.addOutcome('a');
        settle(async);
        expect(firstMode.refusals, ['user_token_expired']);
        final atRestart = first.server.requests.length;

        final (second, secondMode, invalidated) = required(after: first);
        secondMode
          ..bound = 'emp_1'
          ..expired.add('jwt.emp_1.1');
        second.init();
        async.elapse(const Duration(minutes: 10));
        expect(second.server.requests.length, atRestart);
        expect(invalidated, ['emp_1']);

        second.engine.updateUserToken('jwt.emp_1.2');
        settle(async);
        expect(second.engine.queue.pending, isEmpty);
        expect(customEvents(second).last.body!['name'], 'a');
        expect(tokenOf(customEvents(second).last), 'jwt.emp_1.2');

        final (third, thirdMode, _) = required(after: second);
        thirdMode.bound = 'emp_1';
        third.init();
        third.engine.addOutcome('b');
        settle(async);
        expect(thirdMode.refusals, isEmpty);
        expect(tokenOf(customEvents(third).last), 'jwt.emp_1.2');
      });
    },
  );

  test(
    'a refused in-app fetch keeps the cache, tells the listener once, and asks again after the update',
    () {
      fakeAsync((async) {
        final (first, _, _) = required();
        first.server.inAppMessages = [
          messageJson(
            id: 'rep',
            frequency: {
              'type': 'repeat',
              'max_shows': 9,
              'min_interval_minutes': 0,
            },
          ),
        ];
        first.init();
        first.engine.login('emp_1', userToken: 'jwt.emp_1.1');
        settle(async);
        expect(tokenOf(first.server.inAppFetches.last), 'jwt.emp_1.1');

        final (h, mode, invalidated) = required(after: first);
        mode
          ..bound = 'emp_1'
          ..expired.add('jwt.emp_1.1');
        final surface = FakeSurface();
        h.engine.inApp.surface = surface;
        final fetchesBefore = h.server.inAppFetches.length;
        h.init();
        settle(async);
        expect(h.server.inAppFetches.length, fetchesBefore + 1);
        expect(surface.shown, ['rep']);
        expect(invalidated, ['emp_1']);

        h.engine.onBackground();
        h.now = h.now.add(const Duration(minutes: 5));
        h.engine.onForeground();
        settle(async);
        expect(h.server.inAppFetches.length, fetchesBefore + 1);

        h.engine.updateUserToken('jwt.emp_1.2');
        settle(async);
        h.engine.onBackground();
        h.now = h.now.add(const Duration(minutes: 5));
        h.engine.onForeground();
        settle(async);
        expect(h.server.inAppFetches.length, fetchesBefore + 2);
        expect(tokenOf(h.server.inAppFetches.last), 'jwt.emp_1.2');
        final impressions = h.server.requests.where(
          (r) => r.path == '/v1/inapp/events',
        );
        expect(impressions, isNotEmpty);
        expect(impressions.map(tokenOf), everyElement('jwt.emp_1.2'));
        expect(invalidated, ['emp_1']);
      });
    },
  );
}
