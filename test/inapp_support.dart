import 'dart:async';

import 'package:signalpost_flutter/src/core/storage.dart';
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
    {
      'kind': 'trigger',
      'key': 'country',
      'operator': 'not_equals',
      'value': 'FR',
    },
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
  bool available = true;

  /// How many times the controller asked to show a message, shown or not.
  int attempts = 0;

  /// When set, show waits for it, so a test can act while a message is being put on screen.
  Completer<bool>? gate;
  InAppMessage? current;
  void Function(String, InAppAction)? _onClick;
  void Function()? _onDismiss;

  @override
  Future<bool> show(
    InAppMessage message, {
    required void Function(String clickId, InAppAction action) onClick,
    required void Function() onDismiss,
  }) async {
    attempts++;
    final g = gate;
    if (g != null && !await g.future) return false;
    if (!available) return false;
    current = message;
    shown.add(message.id);
    _onClick = onClick;
    _onDismiss = onDismiss;
    return true;
  }

  /// When set, hide takes the message off screen at once but completes only with it, like a
  /// closing animation.
  Completer<void>? hideGate;

  @override
  Future<void> hide() async {
    current = null;
    await hideGate?.future;
  }

  @override
  bool get isShowing => current != null;

  /// The app replaced what the message sat on: it is gone without a dismissal.
  void lose() => current = null;

  void tapButton(String id) {
    final b = current!.buttons.firstWhere((b) => b.id == id);
    _onClick!(b.id, b.action);
  }

  void tapImage() => _onClick!(imageClickId, current!.image!.action!);

  /// A click with an action the message does not hold, as a buggy or tampered surface might send.
  void click(String id, InAppAction action) => _onClick!(id, action);

  void dismiss() => _onDismiss!();
}

/// Lets a test wait for scheduled work without a fake clock.
Future<void> idle() => Future<void>.delayed(Duration.zero);

/// A store whose writes fail, like a full disk.
class FailingStore extends MemoryStore {
  @override
  Future<void> write(String key, String value) async =>
      throw StateError('disk full');
}
