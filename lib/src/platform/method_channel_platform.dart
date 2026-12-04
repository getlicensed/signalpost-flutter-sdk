import 'package:flutter/services.dart';

import 'platform.dart';

/// Talks to the Swift and Kotlin plugins over the channels described in CHANNEL.md.
class MethodChannelPlatform implements SignalpostPlatform {
  MethodChannelPlatform({
    MethodChannel methods = const MethodChannel('signalpost_flutter'),
    EventChannel events = const EventChannel('signalpost_flutter/events'),
  }) : _methods = methods,
       _events = events;

  final MethodChannel _methods;
  final EventChannel _events;

  @override
  late final Stream<NativeEvent> events = _events
      .receiveBroadcastStream()
      .map((e) => decodeEvent(e as Map<Object?, Object?>))
      .where((e) => e != null)
      .cast<NativeEvent>();

  /// Decodes one event map; unknown types are ignored so newer native code cannot break older Dart.
  static NativeEvent? decodeEvent(Map<Object?, Object?> e) {
    Map<Object?, Object?> payload() =>
        (e['payload'] as Map<Object?, Object?>?) ?? const {};
    return switch (e['type']) {
      'token' when e['token'] is String => TokenEvent(e['token'] as String),
      'permission' => PermissionEvent(PermissionStatus.parse(e['permission'])),
      'foreground' when e['handle'] is String => ForegroundEvent(
        e['handle'] as String,
        payload(),
      ),
      'received' => ReceivedEvent(payload()),
      'click' => ClickEvent(payload(), e['actionId'] as String?),
      _ => null,
    };
  }

  @override
  Future<DeviceInfo> initialize() async {
    final m = await _methods.invokeMapMethod<Object?, Object?>('initialize');
    return DeviceInfo.fromMap(m ?? const {});
  }

  @override
  Future<PermissionStatus> getPermission() async => PermissionStatus.parse(
    await _methods.invokeMethod<String>('getPermission'),
  );

  @override
  Future<PermissionStatus> requestPermission({
    required bool provisional,
    required bool fallbackToSettings,
  }) async => PermissionStatus.parse(
    await _methods.invokeMethod<String>('requestPermission', {
      'provisional': provisional,
      'fallbackToSettings': fallbackToSettings,
    }),
  );

  @override
  Future<bool> canRequestPermission() async =>
      await _methods.invokeMethod<bool>('canRequestPermission') ?? false;

  @override
  Future<void> completeForegroundDisplay(
    String handle, {
    required bool display,
  }) => _methods.invokeMethod<void>('completeForegroundDisplay', {
    'handle': handle,
    'display': display,
  });

  @override
  Future<void> displayNotification(String handle) =>
      _methods.invokeMethod<void>('displayNotification', {'handle': handle});

  @override
  Future<void> clearAll() => _methods.invokeMethod<void>('clearAll');

  @override
  Future<void> removeNotification(int id) =>
      _methods.invokeMethod<void>('removeNotification', {'id': id});

  @override
  Future<void> removeGroupedNotifications(String group) => _methods
      .invokeMethod<void>('removeGroupedNotifications', {'group': group});

  @override
  Future<void> setReceiptTarget(ReceiptTarget? target) =>
      _methods.invokeMethod<void>('setReceiptTarget', target?.toMap());

  @override
  Future<bool> openUrl(String url, {required bool inApp}) async =>
      await _methods.invokeMethod<bool>('openUrl', {
        'url': url,
        'inApp': inApp,
      }) ??
      false;
}
