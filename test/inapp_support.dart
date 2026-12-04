import 'dart:async';

import 'package:signalpost_flutter/src/inapp/controller.dart';
import 'package:signalpost_flutter/src/inapp/model.dart';

/// The example message from the phase 3 server contract.
const Map<String, Object?> contractExample = {
  'id': '0192a1b2-0000-7000-8000-000000000001',
  'name': 'Spring sale',
  'priority': 10,
  'layout': 'modal',
  'content': {
    'image': {
      'url': 'https://cdn.example.com/a.png',
      'action': {
        'type': 'url',
        'url': 'https://example.com',
        'open_in': 'browser',
      },
    },
    'title': 'Big news',
    'body': 'Text',
    'buttons': [
      {
        'id': 'buy',
        'text': 'Buy now',
        'action': {'type': 'deep_link', 'url': 'hrms://shop'},
      },
      {
        'id': 'later',
        'text': 'Later',
        'action': {'type': 'close'},
      },
    ],
  },
  'style': {
    'background_color': '#FFFFFF',
    'text_color': '#1B2236',
    'button_color': '#3651D4',
    'button_text_color': '#FFFFFF',
    'corner_radius': 12,
    'close_button': true,
  },
  'triggers': [
    {'kind': 'app_open'},
    {'kind': 'session_time', 'seconds': 30},
    {'kind': 'trigger', 'key': 'level', 'operator': 'greater_than', 'value': 5},
    {'kind': 'trigger', 'key': 'plan', 'operator': 'equals', 'value': 'pro'},
    {'kind': 'trigger', 'key': 'beta', 'operator': 'exists'},
    {'kind': 'event', 'event': 'checkout_done'},
  ],
  'frequency': {'type': 'once'},
  'created_at': '2026-12-04T09:00:00Z',
  'updated_at': '2026-12-04T09:00:00Z',
};

/// A message as the server sends it, with only the fields a test cares about changed.
Map<String, Object?> messageJson({
  String id = 'm1',
  int priority = 0,
  String layout = 'modal',
  String createdAt = '2026-12-01T00:00:00Z',
  List<Map<String, Object?>> triggers = const [
    {'kind': 'app_open'},
  ],
  Map<String, Object?> frequency = const {'type': 'once'},
  List<Map<String, Object?>> buttons = const [],
  Map<String, Object?>? image,
}) => {
  'id': id,
  'name': 'Message $id',
  'priority': priority,
  'layout': layout,
  'content': {'title': 'Title $id', 'buttons': buttons, 'image': ?image},
  'style': const {},
  'triggers': triggers,
  'frequency': frequency,
  'created_at': createdAt,
  'updated_at': createdAt,
};

InAppMessage message({
  String id = 'm1',
  int priority = 0,
  String createdAt = '2026-12-01T00:00:00Z',
  List<Map<String, Object?>> triggers = const [
    {'kind': 'app_open'},
  ],
  Map<String, Object?> frequency = const {'type': 'once'},
}) => InAppMessage.parse(
  messageJson(
    id: id,
    priority: priority,
    createdAt: createdAt,
    triggers: triggers,
    frequency: frequency,
  ),
);

/// A surface that records what it shows and lets the test tap or dismiss.
class FakeSurface implements InAppSurface {
  final shown = <String>[];
  final opened = <String>[];
  bool available = true;
  InAppMessage? current;
  void Function(String, InAppAction)? _onClick;
  void Function()? _onDismiss;

  @override
  Future<bool> show(
    InAppMessage message, {
    required void Function(String clickId, InAppAction action) onClick,
    required void Function() onDismiss,
  }) async {
    if (!available) return false;
    current = message;
    shown.add(message.id);
    _onClick = onClick;
    _onDismiss = onDismiss;
    return true;
  }

  @override
  Future<void> hide() async => current = null;

  @override
  Future<bool> openUrl(Uri url, {required bool external}) async {
    opened.add('${external ? 'browser' : 'app'} $url');
    return true;
  }

  @override
  Future<bool> openLink(String link) async {
    opened.add('link $link');
    return true;
  }

  void tapButton(String id) {
    final b = current!.buttons.firstWhere((b) => b.id == id);
    _onClick!(b.id, b.action);
  }

  void tapImage() => _onClick!(imageClickId, current!.image!.action!);

  void dismiss() => _onDismiss!();
}

/// Lets a test wait for scheduled work without a fake clock.
Future<void> idle() => Future<void>.delayed(Duration.zero);
