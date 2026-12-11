import 'dart:convert';

import '../defines.dart';
import '../signalpost.dart';

typedef OnNotificationPermissionChangeObserver = void Function(bool permission);

typedef OnNotificationWillDisplayListener =
    void Function(SPNotificationWillDisplayEvent event);

typedef OnNotificationClickListener =
    void Function(SPNotificationClickEvent event);

/// A push as the app sees it, the same on iOS and Android. Fields the push did not carry are null.
class SPNotification {
  SPNotification(Map<String, dynamic> json)
    : notificationId = json['notificationId'] as String? ?? '',
      templateId = json['templateId'] as String?,
      templateName = json['templateName'] as String?,
      sound = json['sound'] as String?,
      title = json['title'] as String?,
      body = json['body'] as String?,
      launchUrl = json['launchUrl'] as String?,
      additionalData = _mapOrNull(json['additionalData']),
      buttons = (json['buttons'] as List?)
          ?.map((b) => SPActionButton.fromJson(_mapOrNull(b) ?? const {}))
          .toList(),
      rawPayload = switch (json['rawPayload']) {
        final String s => _mapOrNull(jsonDecode(s)),
        final other => _mapOrNull(other),
      },
      attachments = _mapOrNull(json['attachments']),
      contentAvailable = json['contentAvailable'] as bool?,
      mutableContent = json['mutableContent'] as bool?,
      category = json['category'] as String?,
      badge = json['badge'] as int?,
      badgeIncrement = json['badgeIncrement'] as int?,
      subtitle = json['subtitle'] as String?,
      relevanceScore = (json['relevanceScore'] as num?)?.toDouble(),
      interruptionLevel = json['interruptionLevel'] as String?,
      groupedNotifications = (json['groupedNotifications'] as List?)
          ?.map((n) => SPNotification(_mapOrNull(n) ?? const {}))
          .toList(),
      androidNotificationId = json['androidNotificationId'] as int?,
      smallIcon = json['smallIcon'] as String?,
      largeIcon = json['largeIcon'] as String?,
      bigPicture = json['bigPicture'] as String?,
      smallIconAccentColor = json['smallIconAccentColor'] as String?,
      ledColor = json['ledColor'] as String?,
      lockScreenVisibility = json['lockScreenVisibility'] as int?,
      groupKey = json['groupKey'] as String?,
      groupMessage = json['groupMessage'] as String?,
      fromProjectNumber = json['fromProjectNumber'] as String?,
      collapseId = json['collapseId'] as String?,
      priority = json['priority'] as int?,
      backgroundImageLayout = switch (_mapOrNull(
        json['backgroundImageLayout'],
      )) {
        final Map<String, dynamic> m => SPAndroidBackgroundImageLayout(m),
        null => null,
      };

  /// Signalpost's notification id (`signalpost_notification_id`). Empty for a push from another
  /// sender, except in a will-display event, where it is a per-push id the SDK makes up.
  final String notificationId;

  /// Always null: Signalpost has no templates.
  final String? templateId;

  /// Always null: Signalpost has no templates.
  final String? templateName;
  final String? sound;
  final String? title;
  final String? body;

  /// `signalpost_url`, else the console's `deep_link` data key.
  final String? launchUrl;

  /// The push's custom `data` keys, without the SDK's reserved `signalpost_*` keys. Null when the
  /// push carried none.
  final Map<String, dynamic>? additionalData;

  /// The push's action buttons, or null when it has none.
  final List<SPActionButton>? buttons;

  /// The push as the native layer delivered it.
  final Map<String, dynamic>? rawPayload;

  /// Always null: Signalpost puts the image in [bigPicture] on both platforms.
  final Map<String, dynamic>? attachments;

  /// iOS: `aps.content-available` is 1.
  final bool? contentAvailable;

  /// iOS: `aps.mutable-content` is 1.
  final bool? mutableContent;

  /// iOS: `aps.category`.
  final String? category;

  /// iOS: `aps.badge`.
  final int? badge;

  /// iOS: `signalpost_badge_increment`.
  final int? badgeIncrement;

  /// iOS: the alert subtitle.
  final String? subtitle;

  /// Always null: Signalpost does not send a relevance score.
  final double? relevanceScore;

  /// Always null: Signalpost does not send an interruption level.
  final String? interruptionLevel;

  /// Always null: Signalpost does not bundle a group's notifications into one event.
  final List<SPNotification>? groupedNotifications;

  /// Android: the id the notification was shown with, for [SignalpostNotifications.removeNotification].
  final int? androidNotificationId;

  /// Android: `signalpost_icon`.
  final String? smallIcon;

  /// Android: `signalpost_large_icon`.
  final String? largeIcon;

  /// The image URL, on both platforms.
  final String? bigPicture;

  /// Android: `signalpost_color`.
  final String? smallIconAccentColor;

  /// Always null: Signalpost does not set an LED colour.
  final String? ledColor;

  /// Android: 1 public, 0 private, -1 secret.
  final int? lockScreenVisibility;

  /// `signalpost_group` on Android, `aps.thread-id` on iOS.
  final String? groupKey;

  /// Android: `signalpost_group_message`.
  final String? groupMessage;

  /// Always null.
  final String? fromProjectNumber;

  /// Android: the FCM collapse key.
  final String? collapseId;

  /// Always null.
  final int? priority;

  /// Always null: Signalpost has no background image layout.
  final SPAndroidBackgroundImageLayout? backgroundImageLayout;

  String jsonRepresentation() => prettyJson(rawPayload);

  @override
  String toString() => 'SPNotification($notificationId, "$title", "$body")';
}

/// What the user tapped: the body ([actionId] null) or a button.
class SPNotificationClickResult {
  SPNotificationClickResult(Map<String, dynamic> json)
    : actionId = json['action_id'] as String?,
      url = json['url'] as String?;

  /// The tapped button's id, or null when the notification body was tapped.
  final String? actionId;

  /// The tapped button's `url`, else the notification's [SPNotification.launchUrl].
  final String? url;

  String jsonRepresentation() =>
      prettyJson({'action_id': actionId, 'url': url});
}

/// An action button on a push.
class SPActionButton {
  SPActionButton({required this.id, required this.text, this.icon, this.url});

  SPActionButton.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      text = json['text'] as String,
      icon = json['icon'] as String?,
      url = json['url'] as String?;

  final String id;
  final String text;

  /// An Android drawable name or an iOS SF Symbol name.
  final String? icon;

  /// Signalpost only: the link the button carries, also given as [SPNotificationClickResult.url].
  final String? url;

  Map<String, dynamic> mapRepresentation() => {
    'id': id,
    'text': text,
    'icon': icon,
    'url': url,
  };

  String jsonRepresentation() => prettyJson(mapRepresentation());
}

/// Kept for source compatibility. Signalpost never sends a background image layout.
class SPAndroidBackgroundImageLayout {
  SPAndroidBackgroundImageLayout(Map<String, dynamic> json)
    : image = json['image'] as String?,
      titleTextColor = json['titleTextColor'] as String?,
      bodyTextColor = json['bodyTextColor'] as String?;

  final String? image;
  final String? titleTextColor;
  final String? bodyTextColor;

  String jsonRepresentation() => prettyJson({
    'image': image,
    'titleTextColor': titleTextColor,
    'bodyTextColor': bodyTextColor,
  });
}

extension SPDisplayNotification on SPNotification {
  /// Shows a foreground notification that a will-display listener held back with
  /// `preventDefault()`. Does nothing for any other notification.
  void display() =>
      Signalpost.Notifications.displayNotification(notificationId);
}

/// Given to will-display listeners while the app is in the foreground. Call [preventDefault]
/// during the listener to hold the notification back; call `notification.display()` later to show
/// it anyway.
class SPNotificationWillDisplayEvent {
  SPNotificationWillDisplayEvent(Map<String, dynamic> json)
    : notification = SPNotification(_mapOrNull(json['notification']) ?? {});

  final SPNotification notification;

  void preventDefault() =>
      Signalpost.Notifications.preventDefault(notification.notificationId);

  String jsonRepresentation() =>
      prettyJson({'notification': notification.rawPayload});
}

/// Given to click listeners when the user taps a notification or one of its buttons.
class SPNotificationClickEvent {
  SPNotificationClickEvent(Map<String, dynamic> json)
    : notification = SPNotification(_mapOrNull(json['notification']) ?? {}),
      result = SPNotificationClickResult(_mapOrNull(json['result']) ?? {});

  final SPNotification notification;
  final SPNotificationClickResult result;

  /// Does nothing: Signalpost never opens a push's URL itself, so there is no default to prevent.
  void preventDefault() {}

  String jsonRepresentation() => prettyJson({
    'notification': notification.rawPayload,
    'result': {'action_id': result.actionId, 'url': result.url},
  });
}

Map<String, dynamic>? _mapOrNull(Object? v) =>
    v is Map ? {for (final e in v.entries) e.key.toString(): e.value} : null;
