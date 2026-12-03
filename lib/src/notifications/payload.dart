import 'dart:convert';

/// Data keys the SDK reads and removes from [SignalpostNotification.additionalData]. See PAYLOAD.md.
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
  };
}

class NotificationButton {
  const NotificationButton({
    required this.id,
    required this.text,
    this.icon,
    this.url,
  });

  final String id;
  final String text;

  /// An Android drawable name or an iOS SF Symbol name.
  final String? icon;
  final String? url;

  @override
  String toString() =>
      'NotificationButton($id, $text${url == null ? '' : ', $url'})';
}

/// A push as the app sees it, the same on iOS and Android.
class SignalpostNotification {
  const SignalpostNotification({
    required this.rawPayload,
    this.notificationId,
    this.title,
    this.subtitle,
    this.body,
    this.imageUrl,
    this.launchUrl,
    this.buttons = const [],
    this.collapseId,
    this.group,
    this.category,
    this.badge,
    this.sound,
    this.additionalData = const {},
    this.androidNotificationId,
    Future<void> Function()? onDisplay,
  }) : _onDisplay = onDisplay;

  /// Signalpost's notification id, or null for a push from another sender.
  final String? notificationId;
  final String? title;
  final String? subtitle;
  final String? body;
  final String? imageUrl;
  final String? launchUrl;
  final List<NotificationButton> buttons;
  final String? collapseId;
  final String? group;
  final String? category;
  final int? badge;
  final String? sound;

  /// Your own `data` keys, without the SDK's reserved keys.
  final Map<String, Object?> additionalData;
  final int? androidNotificationId;
  final Map<Object?, Object?> rawPayload;
  final Future<void> Function()? _onDisplay;

  /// Shows a foreground notification after a will-display listener called `preventDefault()`.
  /// Does nothing for notifications that did not come from a will-display event.
  Future<void> display() => _onDisplay?.call() ?? Future.value();

  /// A copy whose [display] runs [onDisplay].
  SignalpostNotification withDisplay(Future<void> Function() onDisplay) =>
      SignalpostNotification(
        rawPayload: rawPayload,
        notificationId: notificationId,
        title: title,
        subtitle: subtitle,
        body: body,
        imageUrl: imageUrl,
        launchUrl: launchUrl,
        buttons: buttons,
        collapseId: collapseId,
        group: group,
        category: category,
        badge: badge,
        sound: sound,
        additionalData: additionalData,
        androidNotificationId: androidNotificationId,
        onDisplay: onDisplay,
      );

  @override
  String toString() =>
      'SignalpostNotification($notificationId, "$title", "$body")';
}

/// Parses a native payload map (CHANNEL.md `Payload`) into a [SignalpostNotification].
SignalpostNotification parsePayload(Map<Object?, Object?> payload) =>
    switch (payload['format']) {
      'apns' => _parseApns(payload),
      _ => _parseFcm(payload),
    };

SignalpostNotification _parseApns(Map<Object?, Object?> payload) {
  final userInfo = _stringKeyed(payload['userInfo']);
  final aps = _stringKeyed(userInfo['aps']);
  final alert = aps['alert'];
  final alertMap = _stringKeyed(alert);
  final extra = Map.of(userInfo)
    ..remove('aps')
    ..remove('image_url')
    ..removeWhere((k, _) => ReservedKeys.all.contains(k));
  return SignalpostNotification(
    rawPayload: payload,
    notificationId: _string(userInfo[ReservedKeys.notificationId]),
    title: _string(alertMap['title']),
    subtitle: _string(alertMap['subtitle']),
    body: alert is String ? alert : _string(alertMap['body']),
    imageUrl: _string(userInfo['image_url']),
    launchUrl:
        _string(userInfo[ReservedKeys.url]) ??
        _string(userInfo[ReservedKeys.consoleDeepLink]),
    buttons: parseButtons(userInfo[ReservedKeys.buttons]),
    group: _string(aps['thread-id']),
    category: _string(aps['category']),
    badge: aps['badge'] is num ? (aps['badge'] as num).toInt() : null,
    sound: _string(aps['sound']),
    additionalData: extra,
  );
}

SignalpostNotification _parseFcm(Map<Object?, Object?> payload) {
  final data = _stringKeyed(payload['data']);
  final n = _stringKeyed(payload['notification']);
  final extra = Map.of(data)
    ..removeWhere((k, _) => ReservedKeys.all.contains(k));
  return SignalpostNotification(
    rawPayload: payload,
    notificationId: _string(data[ReservedKeys.notificationId]),
    title: _string(n['title']) ?? _string(data[ReservedKeys.title]),
    body: _string(n['body']) ?? _string(data[ReservedKeys.body]),
    imageUrl: _string(n['image']) ?? _string(data[ReservedKeys.image]),
    launchUrl:
        _string(data[ReservedKeys.url]) ??
        _string(data[ReservedKeys.consoleDeepLink]),
    buttons: parseButtons(data[ReservedKeys.buttons]),
    collapseId: _string(payload['collapseKey']),
    group: _string(data[ReservedKeys.group]),
    sound: _string(n['sound']) ?? _string(data[ReservedKeys.sound]),
    additionalData: extra,
    androidNotificationId: payload['androidNotificationId'] is num
        ? (payload['androidNotificationId'] as num).toInt()
        : null,
  );
}

/// Reads `signalpost_buttons`, given as a JSON string (FCM data is string-only) or a decoded list.
/// Malformed entries are skipped; at most three buttons are kept.
List<NotificationButton> parseButtons(Object? raw) {
  Object? decoded = raw;
  if (raw is String) {
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
  }
  if (decoded is! List) return const [];
  final out = <NotificationButton>[];
  for (final item in decoded) {
    final m = _stringKeyed(item);
    final id = _string(m['id']);
    final text = _string(m['text']);
    if (id == null || text == null) continue;
    out.add(
      NotificationButton(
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
