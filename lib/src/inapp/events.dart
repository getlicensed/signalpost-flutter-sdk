import 'model.dart';

/// A tap on a button or the image of an in-app message.
class InAppMessageClickEvent {
  const InAppMessageClickEvent(this.message, this.clickId, this.action);

  final InAppMessage message;

  /// The button id, or `image` for a tap on the image.
  final String clickId;
  final InAppAction action;

  /// The link the action carries: the page for a url action, the link for a deep link, else null.
  String? get url => switch (action) {
    UrlAction(:final url) => url.toString(),
    DeepLinkAction(:final url) => url,
    _ => null,
  };
}

/// Callbacks around a message's time on screen. Pass only the ones you need.
class InAppLifecycleListener {
  const InAppLifecycleListener({
    this.onWillDisplay,
    this.onDidDisplay,
    this.onWillDismiss,
    this.onDidDismiss,
  });

  final void Function(InAppMessage message)? onWillDisplay;
  final void Function(InAppMessage message)? onDidDisplay;
  final void Function(InAppMessage message)? onWillDismiss;
  final void Function(InAppMessage message)? onDidDismiss;
}
