/// One unit of work for the server, persisted in the queue until it succeeds or is dropped.
sealed class Operation {
  const Operation();

  Map<String, Object?> toJson();

  /// Null for an operation this version no longer has, such as `delete_device` from 0.1.0; the
  /// queue drops it.
  static Operation? fromJson(Map<String, Object?> j) => switch (j['op']) {
    'sync_device' => const SyncDevice(),
    'open' => ReportOpen(
      notificationId: j['notification_id'] as String,
      openedAt: DateTime.parse(j['at'] as String),
    ),
    'session' => StartSession(
      clientSessionId: j['client_session_id'] as String,
      previousSessionSeconds: j['previous_session_seconds'] as int?,
    ),
    'event' => TrackEvent(
      name: j['name'] as String,
      value: (j['value'] as num?)?.toDouble(),
      occurredAt: DateTime.parse(j['at'] as String),
    ),
    'inapp_event' => InAppEvent(
      messageId: j['message_id'] as String,
      type: InAppEventType.values.byName(j['type'] as String),
      buttonId: j['button_id'] as String?,
      occurredAt: DateTime.parse(j['at'] as String),
    ),
    _ => null,
  };
}

/// Brings the server's device row in line with the local device state, read when the operation runs.
/// Login, logout, tags, language, token and permission changes all become this one operation, so
/// rapid changes coalesce into a single request.
class SyncDevice extends Operation {
  const SyncDevice();
  @override
  Map<String, Object?> toJson() => {'op': 'sync_device'};
}

class ReportOpen extends Operation {
  const ReportOpen({required this.notificationId, required this.openedAt});
  final String notificationId;
  final DateTime openedAt;
  @override
  Map<String, Object?> toJson() => {
    'op': 'open',
    'notification_id': notificationId,
    'at': openedAt.toUtc().toIso8601String(),
  };
}

class StartSession extends Operation {
  const StartSession({
    required this.clientSessionId,
    this.previousSessionSeconds,
  });
  final String clientSessionId;
  final int? previousSessionSeconds;
  @override
  Map<String, Object?> toJson() => {
    'op': 'session',
    'client_session_id': clientSessionId,
    'previous_session_seconds': previousSessionSeconds,
  };
}

class TrackEvent extends Operation {
  const TrackEvent({required this.name, required this.occurredAt, this.value});
  final String name;
  final double? value;
  final DateTime occurredAt;
  @override
  Map<String, Object?> toJson() => {
    'op': 'event',
    'name': name,
    'value': value,
    'at': occurredAt.toUtc().toIso8601String(),
  };
}

enum InAppEventType { impression, click, dismiss }

/// An impression, click or dismissal of an in-app message. [occurredAt] is fixed when the event
/// happens and sent unchanged on every retry: the server's idempotency key is
/// (message, device, type, button, occurred_at), so a retried event counts once.
class InAppEvent extends Operation {
  InAppEvent({
    required this.messageId,
    required this.type,
    required DateTime occurredAt,
    this.buttonId,
  }) : occurredAt = DateTime.fromMillisecondsSinceEpoch(
         occurredAt.millisecondsSinceEpoch,
         isUtc: true,
       );

  final String messageId;
  final InAppEventType type;

  /// The button id, or `image`, for a click; null otherwise.
  final String? buttonId;

  /// Whole milliseconds in UTC, so the persisted copy is exactly what is sent.
  final DateTime occurredAt;

  @override
  Map<String, Object?> toJson() => {
    'op': 'inapp_event',
    'message_id': messageId,
    'type': type.name,
    'button_id': buttonId,
    'at': occurredAt.toIso8601String(),
  };
}
