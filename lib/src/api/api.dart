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

/// Network failure, timeout, 408, 429, 5xx, or a redirect, which is not followed. Worth retrying.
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

/// 401 with a `user_token_*` code (`user_token_missing`, `user_token_invalid`,
/// `user_token_expired`): the app's identity verification is on and refused the user token sent,
/// or the lack of one. Sending again with the same token will not help.
class ApiUserTokenRefused extends ApiResult {
  const ApiUserTokenRefused(this.code);
  final String code;
}

/// Any other 4xx. The request itself is bad and will never succeed.
class ApiRejected extends ApiResult {
  const ApiRejected(this.status, this.body);
  final int status;
  final String body;
}

/// The outcome of fetching in-app messages. Every failure falls back to the cached list.
sealed class InAppFetchResult {
  const InAppFetchResult();
}

class InAppFetched extends InAppFetchResult {
  const InAppFetched(this.data, {this.etag});
  final List<Object?> data;
  final String? etag;
}

/// 304: the cached list is current.
class InAppNotModified extends InAppFetchResult {
  const InAppNotModified();
}

class InAppFetchFailed extends InAppFetchResult {
  const InAppFetchFailed(this.reason);
  final String reason;
}

/// The server refused the user token. Like any failure, the cached list stays in use.
class InAppUserTokenRefused extends InAppFetchFailed {
  const InAppUserTokenRefused(this.code) : super('user token refused ($code)');
  final String code;
}

/// The device is not registered yet, so there is nothing to ask for. Fetch again once it is.
class InAppNoDevice extends InAppFetchResult {
  const InAppNoDevice();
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
  Future<ApiResult> registerDevice(
    Map<String, Object?> body, {
    String? userToken,
  }) => _send('PUT', '/v1/devices', body, userToken);

  /// `PATCH /v1/devices/{id}`: partial update. `tags` replaces the whole map.
  Future<ApiResult> updateDevice(
    String deviceId,
    Map<String, Object?> body, {
    String? userToken,
  }) => _send('PATCH', '/v1/devices/$deviceId', body, userToken);

  /// `POST /v1/events/opened`. The server ignores repeats for the same device and notification.
  Future<ApiResult> reportOpened({
    required String deviceId,
    required String notificationId,
    required DateTime openedAt,
    String? userToken,
  }) => _send('POST', '/v1/events/opened', {
    'device_id': deviceId,
    'notification_id': notificationId,
    'opened_at': openedAt.toUtc().toIso8601String(),
  }, userToken);

  /// `POST /v1/devices/{id}/sessions` (phase 1). A repeated `client_session_id` counts once.
  Future<ApiResult> startSession({
    required String deviceId,
    required String clientSessionId,
    int? previousSessionSeconds,
    String? userToken,
  }) => _send('POST', '/v1/devices/$deviceId/sessions', {
    'client_session_id': clientSessionId,
    'previous_session_seconds': ?previousSessionSeconds,
  }, userToken);

  /// `POST /v1/events/custom` (phase 1). The server attributes the event to a notification.
  Future<ApiResult> customEvent({
    required String deviceId,
    required String name,
    required DateTime occurredAt,
    double? value,
    String? userToken,
  }) => _send('POST', '/v1/events/custom', {
    'device_id': deviceId,
    'name': name,
    'value': ?value,
    'occurred_at': occurredAt.toUtc().toIso8601String(),
  }, userToken);

  /// `GET /v1/inapp/messages` (phase 3). With [etag], a 304 means the cached list is current.
  Future<InAppFetchResult> inAppMessages({
    required String deviceId,
    String? etag,
    String? userToken,
  }) async {
    final (res, failure) = await _request(
      'GET',
      '/v1/inapp/messages?device_id=${Uri.encodeQueryComponent(deviceId)}',
      null,
      userToken,
      headers: {'If-None-Match': ?etag},
    );
    if (res == null) return InAppFetchFailed(failure!.reason);
    if (res.statusCode == 304) return const InAppNotModified();
    final r = classify(res.statusCode, res.body, res.headers['retry-after']);
    if (r is ApiUserTokenRefused) return InAppUserTokenRefused(r.code);
    if (r is! ApiOk) return InAppFetchFailed('http ${res.statusCode}');
    final data = r.body['data'];
    if (data is! List) return const InAppFetchFailed('no data list');
    return InAppFetched(data, etag: res.headers['etag']);
  }

  /// `POST /v1/inapp/events` (phase 3). A repeat with the same key answers `recorded: false`.
  Future<ApiResult> inAppEvent({
    required String deviceId,
    required String messageId,
    required String type,
    required DateTime occurredAt,
    String? buttonId,
    String? userToken,
  }) => _send('POST', '/v1/inapp/events', {
    'message_id': messageId,
    'device_id': deviceId,
    'type': type,
    'button_id': ?buttonId,
    'occurred_at': occurredAt.toUtc().toIso8601String(),
  }, userToken);

  Future<ApiResult> _send(
    String method,
    String path,
    Map<String, Object?>? body,
    String? userToken,
  ) async {
    final (res, failure) = await _request(method, path, body, userToken);
    if (res == null) return failure!;
    return classify(res.statusCode, res.body, res.headers['retry-after']);
  }

  /// The response, or an [ApiRetry] for a timeout or network failure. [userToken], the logged-in
  /// user's identity verification token, goes in `Authorization-User`.
  Future<(http.Response?, ApiRetry?)> _request(
    String method,
    String path,
    Map<String, Object?>? body,
    String? userToken, {
    Map<String, String> headers = const {},
  }) async {
    // A redirect is not followed: the client key and the user token would go to wherever it points.
    final req = http.Request(method, Uri.parse('${_trimSlash(baseUrl)}$path'))
      ..followRedirects = false
      ..headers.addAll(headers)
      ..headers['Authorization'] = 'Bearer $clientKey'
      ..headers['Accept'] = 'application/json';
    if (userToken != null) {
      req.headers['Authorization-User'] = 'Bearer $userToken';
    }
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    try {
      final res = await http.Response.fromStream(
        await _client.send(req).timeout(timeout),
      );
      return (res, null);
    } on TimeoutException {
      return (null, const ApiRetry('timeout'));
    } on Exception catch (e) {
      return (null, ApiRetry('network: ${e.runtimeType}'));
    }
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
    if (status == 401) {
      final code = _problemCode(body);
      if (code != null && code.startsWith('user_token_')) {
        return ApiUserTokenRefused(code);
      }
    }
    if (status == 401 || status == 403) return ApiUnauthorized(status);
    if (status >= 300 && status < 400) {
      return ApiRetry(
        'http $status: redirects are not followed; set apiUrl to the final URL',
      );
    }
    if (status == 408 || status == 429 || status >= 500) {
      final secs = int.tryParse(retryAfter ?? '');
      return ApiRetry(
        'http $status',
        retryAfter: secs == null ? null : Duration(seconds: secs),
      );
    }
    return ApiRejected(status, body);
  }

  static String? _problemCode(String body) {
    try {
      return switch (jsonDecode(body)) {
        {'code': final String code} => code,
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  static String _trimSlash(String s) =>
      s.endsWith('/') ? s.substring(0, s.length - 1) : s;
}
