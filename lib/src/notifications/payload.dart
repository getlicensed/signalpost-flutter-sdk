import 'dart:convert';

import 'notification.dart';

/// Data keys the SDK reads and removes from [SPNotification.additionalData]. See PAYLOAD.md.
abstract final class ReservedKeys {
  static const notificationId = 'signalpost_notification_id';
  static const url = 'signalpost_url';

  /// The console composer's "Deep link" field. Read when `signalpost_url` is absent; not removed.
  static const consoleDeepLink = 'deep_link';
  static const buttons = 'signalpost_buttons';
  static const group = 'signalpost_group';
  static const title = 'signalpost_title';
  static const body = 'signalpost_body';
  static const image = 'signalpost_image';
  static const channel = 'signalpost_channel';
  static const color = 'signalpost_color';
  static const icon = 'signalpost_icon';
  static const largeIcon = 'signalpost_large_icon';
  static const sound = 'signalpost_sound';
  static const visibility = 'signalpost_visibility';
  static const groupMessage = 'signalpost_group_message';

  /// iOS badge increment, applied by the Notification Service Extension.
  static const badgeIncrement = 'signalpost_badge_increment';

  /// The sender's `data` object as JSON, sent when it holds non-string values that FCM's string-only
  /// data would otherwise flatten. When present it becomes [SPNotification.additionalData] as is.
  static const dataJson = 'signalpost_data_json';

  static const all = {
    notificationId,
    url,
    buttons,
    group,
    title,
    body,
    image,
    channel,
    color,
    icon,
    largeIcon,
    sound,
    visibility,
    groupMessage,
    badgeIncrement,
    dataJson,
  };
}

/// Parses a native payload map (CHANNEL.md `Payload`) into an [SPNotification].
SPNotification parsePayload(Map<Object?, Object?> payload) =>
    SPNotification(notificationJson(payload));

/// The [SPNotification] constructor's map for a native payload map (CHANNEL.md `Payload`).
Map<String, dynamic> notificationJson(Map<Object?, Object?> payload) =>
    switch (payload['format']) {
      'apns' => _apnsJson(payload),
      _ => _fcmJson(payload),
    };

Map<String, dynamic> _apnsJson(Map<Object?, Object?> payload) {
  final userInfo = _stringKeyed(payload['userInfo']);
  final aps = _stringKeyed(userInfo['aps']);
  final alert = aps['alert'];
  final alertMap = _stringKeyed(alert);
  final extra = Map.of(userInfo)
    ..remove('aps')
    ..remove('image_url')
    ..removeWhere((k, _) => ReservedKeys.all.contains(k));
  return {
    'rawPayload': _jsonSafe(payload),
    'notificationId': _string(userInfo[ReservedKeys.notificationId]),
    'title': _string(alertMap['title']),
    'subtitle': _string(alertMap['subtitle']),
    'body': alert is String ? alert : _string(alertMap['body']),
    'bigPicture': _string(userInfo['image_url']),
    'launchUrl':
        _string(userInfo[ReservedKeys.url]) ??
        _string(userInfo[ReservedKeys.consoleDeepLink]),
    'buttons': _buttonsJson(userInfo[ReservedKeys.buttons]),
    'groupKey': _string(aps['thread-id']),
    'category': _string(aps['category']),
    'badge': _int(aps['badge']),
    'badgeIncrement': _int(userInfo[ReservedKeys.badgeIncrement]),
    'contentAvailable': aps['content-available'] == 1 ? true : null,
    'mutableContent': aps['mutable-content'] == 1 ? true : null,
    'sound': _string(aps['sound']),
    'additionalData': _additionalData(userInfo[ReservedKeys.dataJson], extra),
  };
}

Map<String, dynamic> _fcmJson(Map<Object?, Object?> payload) {
  final data = _stringKeyed(payload['data']);
  final n = _stringKeyed(payload['notification']);
  final extra = Map.of(data)
    ..removeWhere((k, _) => ReservedKeys.all.contains(k));
  return {
    'rawPayload': _jsonSafe(payload),
    'notificationId': _string(data[ReservedKeys.notificationId]),
    'title': _string(n['title']) ?? _string(data[ReservedKeys.title]),
    'body': _string(n['body']) ?? _string(data[ReservedKeys.body]),
    'bigPicture': _string(n['image']) ?? _string(data[ReservedKeys.image]),
    'launchUrl':
        _string(data[ReservedKeys.url]) ??
        _string(data[ReservedKeys.consoleDeepLink]),
    'buttons': _buttonsJson(data[ReservedKeys.buttons]),
    'collapseId': _string(payload['collapseKey']),
    'groupKey': _string(data[ReservedKeys.group]),
    'groupMessage': _string(data[ReservedKeys.groupMessage]),
    'smallIcon': _string(data[ReservedKeys.icon]),
    'largeIcon': _string(data[ReservedKeys.largeIcon]),
    'smallIconAccentColor': _string(data[ReservedKeys.color]),
    'lockScreenVisibility': switch (data[ReservedKeys.visibility]) {
      'public' => 1,
      'private' => 0,
      'secret' => -1,
      _ => null,
    },
    'sound': _string(n['sound']) ?? _string(data[ReservedKeys.sound]),
    'additionalData': _additionalData(data[ReservedKeys.dataJson], extra),
    'androidNotificationId': _int(payload['androidNotificationId']),
  };
}

List<Map<String, dynamic>>? _buttonsJson(Object? raw) {
  final buttons = parseButtons(raw);
  return buttons.isEmpty
      ? null
      : [for (final b in buttons) b.mapRepresentation()];
}

/// The typed `signalpost_data_json` object when the sender included one, else the plain data keys.
Object? _additionalData(Object? dataJson, Map<String, Object?> extra) {
  if (dataJson is String) {
    try {
      final decoded = jsonDecode(dataJson);
      if (decoded is Map) return _jsonSafe(decoded);
    } on FormatException {
      // Fall back to the flattened keys below.
    }
  }
  return extra.isEmpty ? null : _jsonSafe(extra);
}

/// Reads `signalpost_buttons`, given as a JSON string (FCM data is string-only) or a decoded list.
/// Malformed entries are skipped; at most three buttons are kept.
List<SPActionButton> parseButtons(Object? raw) {
  Object? decoded = raw;
  if (raw is String) {
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
  }
  if (decoded is! List) return const [];
  final out = <SPActionButton>[];
  for (final item in decoded) {
    final m = _stringKeyed(item);
    final id = _string(m['id']);
    final text = _string(m['text']);
    if (id == null || text == null) continue;
    out.add(
      SPActionButton(
        id: id,
        text: text,
        icon: _string(m['icon']),
        url: _string(m['url']),
      ),
    );
    if (out.length == 3) break;
  }
  return out;
}

Map<String, Object?> _stringKeyed(Object? v) => v is Map
    ? {for (final e in v.entries) e.key.toString(): e.value}
    : const {};

String? _string(Object? v) => v is String && v.isNotEmpty ? v : null;

int? _int(Object? v) => switch (v) {
  final num n => n.toInt(),
  final String s => int.tryParse(s),
  _ => null,
};

/// A copy with string keys all the way down, as `jsonEncode` and `Map<String, dynamic>` need.
Object? _jsonSafe(Object? v) => switch (v) {
  final Map m => <String, dynamic>{
    for (final e in m.entries) e.key.toString(): _jsonSafe(e.value),
  },
  final List l => [for (final x in l) _jsonSafe(x)],
  _ => v,
};
