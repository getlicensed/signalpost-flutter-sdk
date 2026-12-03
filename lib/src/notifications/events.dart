import 'payload.dart';

class NotificationClickResult {
  const NotificationClickResult({this.actionId, this.url});

  /// The tapped button's id, or null when the notification body was tapped.
  final String? actionId;

  /// The button's `url`, else the notification's `signalpost_url`.
  final String? url;
}

class NotificationClickEvent {
  const NotificationClickEvent(this.notification, this.result);
  final SignalpostNotification notification;
  final NotificationClickResult result;
}

/// Given to will-display listeners while the app is in the foreground. Call [preventDefault] to
/// hold the notification back; call `notification.display()` later to show it anyway.
class NotificationWillDisplayEvent {
  NotificationWillDisplayEvent(
    SignalpostNotification notification,
    Future<void> Function() display,
  ) : notification = notification.withDisplay(display);

  final SignalpostNotification notification;
  bool _prevented = false;

  bool get prevented => _prevented;

  void preventDefault() => _prevented = true;
}
