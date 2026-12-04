import 'dart:async';

/// Notification permission as the operating system reports it.
enum PermissionStatus {
  granted,
  denied,
  provisional,
  notDetermined;

  /// Whether visible notifications can be shown.
  bool get allowsDisplay => this == granted || this == provisional;

  String get wire => switch (this) {
    granted => 'granted',
    denied => 'denied',
    provisional => 'provisional',
    notDetermined => 'not_determined',
  };

  static PermissionStatus parse(Object? value) => switch (value) {
    'granted' => granted,
    'denied' => denied,
    'provisional' => provisional,
    _ => notDetermined,
  };
}

/// Facts about this install that the native layer reports once at start.
class DeviceInfo {
  const DeviceInfo({
    required this.platform,
    required this.provider,
    required this.permission,
    this.osVersion,
    this.deviceModel,
    this.appVersion,
    this.language,
    this.timezone,
    this.country,
    this.token,
    this.legacyId,
  });

  factory DeviceInfo.fromMap(Map<Object?, Object?> m) => DeviceInfo(
    platform: m['platform'] as String? ?? 'android',
    provider: m['provider'] as String? ?? 'fcm',
    permission: PermissionStatus.parse(m['permission']),
    osVersion: m['osVersion'] as String?,
    deviceModel: m['deviceModel'] as String?,
    appVersion: m['appVersion'] as String?,
    language: m['language'] as String?,
    timezone: m['timezone'] as String?,
    country: m['country'] as String?,
    token: m['token'] as String?,
    legacyId: m['legacyId'] as String?,
  );

  final String platform;
  final String provider;
  final PermissionStatus permission;
  final String? osVersion;
  final String? deviceModel;
  final String? appVersion;
  final String? language;
  final String? timezone;
  final String? country;
  final String? token;

  /// The push subscription id a previous push SDK left on this install, when native code could read
  /// it. The first registration sends it so the server can join the device imported under it.
  final String? legacyId;
}

/// Where native code posts `POST /v1/events/received` for each push, without Dart.
class ReceiptTarget {
  const ReceiptTarget({
    required this.apiUrl,
    required this.clientKey,
    required this.deviceId,
  });

  final String apiUrl;
  final String clientKey;
  final String deviceId;

  Map<String, String> toMap() => {
    'apiUrl': apiUrl,
    'clientKey': clientKey,
    'deviceId': deviceId,
  };

  @override
  bool operator ==(Object other) =>
      other is ReceiptTarget &&
      other.apiUrl == apiUrl &&
      other.clientKey == clientKey &&
      other.deviceId == deviceId;

  @override
  int get hashCode => Object.hash(apiUrl, clientKey, deviceId);
}

/// An event the native layer sends to Dart. See CHANNEL.md.
sealed class NativeEvent {
  const NativeEvent();
}

class TokenEvent extends NativeEvent {
  const TokenEvent(this.token);
  final String token;
}

class PermissionEvent extends NativeEvent {
  const PermissionEvent(this.permission);
  final PermissionStatus permission;
}

class ForegroundEvent extends NativeEvent {
  const ForegroundEvent(this.handle, this.payload);
  final String handle;
  final Map<Object?, Object?> payload;
}

class ReceivedEvent extends NativeEvent {
  const ReceivedEvent(this.payload);
  final Map<Object?, Object?> payload;
}

class ClickEvent extends NativeEvent {
  const ClickEvent(this.payload, this.actionId);
  final Map<Object?, Object?> payload;
  final String? actionId;
}

/// The native side of the SDK. [MethodChannelPlatform] is the real one; tests use a fake.
abstract interface class SignalpostPlatform {
  Stream<NativeEvent> get events;
  Future<DeviceInfo> initialize();
  Future<PermissionStatus> getPermission();
  Future<PermissionStatus> requestPermission({
    required bool provisional,
    required bool fallbackToSettings,
  });
  Future<bool> canRequestPermission();
  Future<void> completeForegroundDisplay(
    String handle, {
    required bool display,
  });
  Future<void> displayNotification(String handle);
  Future<void> clearAll();
  Future<void> removeNotification(int id);
  Future<void> removeGroupedNotifications(String group);

  /// Opens [url]: an http(s) page in an in-app browser view when [inApp], else whatever the system
  /// opens it with (the browser, or the app that owns a deep link's scheme). False when nothing can.
  Future<bool> openUrl(String url, {required bool inApp});

  /// Stores [target] for native receipt posting; null stops it.
  Future<void> setReceiptTarget(ReceiptTarget? target);
}
