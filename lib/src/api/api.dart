import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// The outcome of one HTTP call, classified for the operation queue.
sealed class ApiResult {
  const ApiResult();
}

class ApiOk extends ApiResult {
  const ApiOk(this.body);
  final Map<String, Object?> body;
}

/// 404: the device is gone, or the server predates this endpoint.
class ApiNotFound extends ApiResult {
  const ApiNotFound();
}

/// Network failure, timeout, 408, 429 or 5xx. Worth retrying.
class ApiRetry extends ApiResult {
  const ApiRetry(this.reason, {this.retryAfter});
  final String reason;
  final Duration? retryAfter;
}

/// 401 or 403: the client key is wrong or revoked. Retrying soon will not help.
class ApiUnauthorized extends ApiResult {
  const ApiUnauthorized(this.status);
  final int status;
}

/// Any other 4xx. The request itself is bad and will never succeed.
class ApiRejected extends ApiResult {
  const ApiRejected(this.status, this.body);
  final int status;
  final String body;
}

/// Every Signalpost endpoint the SDK calls lives in this file, so the phase 1 endpoints
/// (sessions, custom events) can be adjusted in one place.
class SignalpostApi {
  SignalpostApi({
    required this.baseUrl,
    required this.clientKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String clientKey;
  final Duration timeout;
  final http.Client _client;

  /// `PUT /v1/devices`: register or refresh a device, upserted by provider and token.
  Future<ApiResult> registerDevice(Map<String, Object?> body) =>
      _send('PUT', '/v1/devices', body);

  /// `PATCH /v1/devices/{id}`: partial update. `tags` replaces the whole map.
  Future<ApiResult> updateDevice(String deviceId, Map<String, Object?> body) =>
      _send('PATCH', '/v1/devices/$deviceId', body);

  /// `DELETE /v1/devices/{id}`.
  Future<ApiResult> deleteDevice(String deviceId) =>
      _send('DELETE', '/v1/devices/$deviceId', null);

  /// `POST /v1/events/opened`. The server ignores repeats for the same device and notification.
  Future<ApiResult> reportOpened({
    required String deviceId,
    required String notificationId,
    required DateTime openedAt,
  }) => _send('POST', '/v1/events/opened', {
    'device_id': deviceId,
    'notification_id': notificationId,
    'opened_at': openedAt.toUtc().toIso8601String(),
  });

  /// `POST /v1/devices/{id}/sessions` (phase 1). A repeated `client_session_id` counts once.
  Future<ApiResult> startSession({
    required String deviceId,
    required String clientSessionId,
    int? previousSessionSeconds,
  }) => _send('POST', '/v1/devices/$deviceId/sessions', {
    'client_session_id': clientSessionId,
    'previous_session_seconds': ?previousSessionSeconds,
  });

  /// `POST /v1/events/custom` (phase 1). The server attributes the event to a notification.
  Future<ApiResult> customEvent({
    required String deviceId,
    required String name,
    required DateTime occurredAt,
    double? value,
  }) => _send('POST', '/v1/events/custom', {
    'device_id': deviceId,
    'name': name,
    'value': ?value,
    'occurred_at': occurredAt.toUtc().toIso8601String(),
  });

  Future<ApiResult> _send(
    String method,
    String path,
    Map<String, Object?>? body,
  ) async {
    final req = http.Request(method, Uri.parse('${_trimSlash(baseUrl)}$path'))
      ..headers['Authorization'] = 'Bearer $clientKey'
      ..headers['Accept'] = 'application/json';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final http.Response res;
    try {
      res = await http.Response.fromStream(
        await _client.send(req).timeout(timeout),
      );
    } on TimeoutException {
      return const ApiRetry('timeout');
    } on Exception catch (e) {
      return ApiRetry('network: ${e.runtimeType}');
    }
    return classify(res.statusCode, res.body, res.headers['retry-after']);
  }

  static ApiResult classify(int status, String body, [String? retryAfter]) {
    if (status >= 200 && status < 300) {
      if (body.isEmpty) return const ApiOk({});
      try {
        final decoded = jsonDecode(body);
        return ApiOk(decoded is Map<String, Object?> ? decoded : const {});
      } on FormatException {
        return const ApiOk({});
      }
    }
    if (status == 404) return const ApiNotFound();
    if (status == 401 || status == 403) return ApiUnauthorized(status);
    if (status == 408 || status == 429 || status >= 500) {
      final secs = int.tryParse(retryAfter ?? '');
      return ApiRetry(
        'http $status',
        retryAfter: secs == null ? null : Duration(seconds: secs),
      );
    }
    return ApiRejected(status, body);
  }

  static String _trimSlash(String s) =>
      s.endsWith('/') ? s.substring(0, s.length - 1) : s;
}
