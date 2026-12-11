import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:signalpost_flutter/src/api/api.dart';
import 'package:signalpost_flutter/src/core/engine.dart';
import 'package:signalpost_flutter/src/core/log.dart';
import 'package:signalpost_flutter/src/core/storage.dart';
import 'package:signalpost_flutter/src/platform/platform.dart';

/// Random whose nextDouble is always 1.0, so backoff jitter is fixed at its maximum.
class MaxRandom implements Random {
  @override
  double nextDouble() => 1.0;
  @override
  int nextInt(int max) => max - 1;
  @override
  bool nextBool() => true;
}

class FakePlatform implements SignalpostPlatform {
  FakePlatform({
    this.info = const DeviceInfo(
      platform: 'android',
      provider: 'fcm',
      permission: PermissionStatus.granted,
      token: _token,
    ),
  });

  static const _token = 'fcm-token-0123456789-0123456789-0123456789';

  DeviceInfo info;
  PermissionStatus permission = PermissionStatus.granted;
  final controller = StreamController<NativeEvent>.broadcast(sync: true);
  final calls = <String>[];
  final foregroundAnswers = <String, bool>{};
  final receiptTargets = <ReceiptTarget?>[];

  void emit(NativeEvent e) => controller.add(e);

  @override
  Stream<NativeEvent> get events => controller.stream;

  @override
  Future<DeviceInfo> initialize() async {
    calls.add('initialize');
    return info;
  }

  @override
  Future<PermissionStatus> getPermission() async => permission;

  @override
  Future<PermissionStatus> requestPermission({
    required bool provisional,
    required bool fallbackToSettings,
  }) async {
    calls.add('requestPermission');
    return permission;
  }

  @override
  Future<bool> canRequestPermission() async => true;

  @override
  Future<void> completeForegroundDisplay(
    String handle, {
    required bool display,
  }) async => foregroundAnswers[handle] = display;

  @override
  Future<void> displayNotification(String handle) async =>
      calls.add('display:$handle');

  @override
  Future<void> clearAll() async => calls.add('clearAll');

  @override
  Future<void> removeNotification(int id) async => calls.add('remove:$id');

  @override
  Future<void> removeGroupedNotifications(String group) async =>
      calls.add('removeGroup:$group');

  final openedUrls = <String>[];

  @override
  Future<bool> openUrl(String url, {required bool inApp}) async {
    openedUrls.add('${inApp ? 'app' : 'system'} $url');
    return true;
  }

  @override
  Future<void> setReceiptTarget(ReceiptTarget? target) async =>
      receiptTargets.add(target);
}

class Recorded {
  Recorded(this.method, this.path, this.body, {this.headers = const {}});
  final String method;
  final String path;
  final Map<String, Object?>? body;
  final Map<String, String> headers;

  @override
  String toString() => '$method $path';
}

/// A fake Signalpost server. [respond] can be replaced per test to simulate failures.
///
/// Past [maxRequests] it throws instead of answering, which the engine cannot take for a network
/// failure, and the test fails at teardown: a retry loop fails fast instead of hanging the test.
class FakeServer {
  FakeServer() {
    addTearDown(() {
      if (requests.length > maxRequests) {
        fail(
          'FakeServer got ${requests.length} requests, more than $maxRequests: a retry loop?',
        );
      }
    });
  }

  static const maxRequests = 200;
  final requests = <Recorded>[];
  int deviceCounter = 0;
  http.Response? Function(Recorded r)? override;

  /// What `GET /v1/inapp/messages` returns. Its ETag changes whenever the list does.
  List<Map<String, Object?>> inAppMessages = [];
  String get inAppEtag => '"${jsonEncode(inAppMessages).hashCode}"';

  late final client = MockClient((req) async {
    final body = req.body.isEmpty
        ? null
        : (jsonDecode(req.body) as Map).cast<String, Object?>();
    final r = Recorded(req.method, req.url.path, body, headers: req.headers);
    requests.add(r);
    if (requests.length > maxRequests) {
      throw StateError('FakeServer: more than $maxRequests requests');
    }
    final o = override?.call(r);
    if (o != null) return o;
    if (r.method == 'PUT' && r.path == '/v1/devices') {
      deviceCounter++;
      return http.Response(jsonEncode({'id': 'dev-$deviceCounter'}), 201);
    }
    if (r.method == 'GET' && r.path == '/v1/inapp/messages') {
      if (req.headers['If-None-Match'] == inAppEtag) {
        return http.Response('', 304);
      }
      return http.Response(
        jsonEncode({'data': inAppMessages}),
        200,
        headers: {'etag': inAppEtag},
      );
    }
    if (r.method == 'PATCH') {
      return http.Response(jsonEncode({'id': r.path.split('/').last}), 200);
    }
    return http.Response('', 204);
  });

  /// The operation queue's requests in order. The in-app message fetch runs beside the queue, so
  /// it is left out; see [inAppFetches].
  List<String> get paths => [
    for (final r in requests)
      if (!_isInAppFetch(r)) '${r.method} ${r.path}',
  ];

  List<Recorded> get inAppFetches => requests.where(_isInAppFetch).toList();

  static bool _isInAppFetch(Recorded r) =>
      r.method == 'GET' && r.path == '/v1/inapp/messages';
}

class Harness {
  Harness({KeyValueStore? store, FakePlatform? platform, FakeServer? server})
    : store = store ?? MemoryStore(),
      platform = platform ?? FakePlatform(),
      server = server ?? FakeServer();

  final KeyValueStore store;
  final FakePlatform platform;
  final FakeServer server;
  DateTime now = DateTime.utc(2026, 12, 1, 9);
  final logs = <String>[];

  late final engine = SignalpostEngine(
    platform: platform,
    store: store,
    log: Log(
      level: SPLogLevel.verbose,
      sink: (l, m) => logs.add('${l.name} $m'),
    ),
    apiFactory: (url, key) =>
        SignalpostApi(baseUrl: url, clientKey: key, client: server.client),
    clock: () => now,
    random: Random(7),
  );

  Future<void> init() => engine.initialize(
    appId: 'hrms',
    clientKey: 'pk_test',
    apiUrl: 'https://push.test',
  );
}
