import '../defines.dart';

typedef OnClickInAppMessageListener =
    void Function(SPInAppMessageClickEvent event);

typedef OnWillDisplayInAppMessageListener =
    void Function(SPInAppMessageWillDisplayEvent event);

typedef OnDidDisplayInAppMessageListener =
    void Function(SPInAppMessageDidDisplayEvent event);

typedef OnWillDismissInAppMessageListener =
    void Function(SPInAppMessageWillDismissEvent event);

typedef OnDidDismissInAppMessageListener =
    void Function(SPInAppMessageDidDismissEvent event);

/// The in-app message an event is about.
class SPInAppMessage {
  SPInAppMessage(Map<String, dynamic> json)
    : messageId = json['message_id'] as String?;

  final String? messageId;

  Map<String, dynamic> _json() => {'message_id': messageId};

  String jsonRepresentation() => prettyJson(_json());
}

/// What the user tapped on an in-app message.
class SPInAppMessageClickResult {
  SPInAppMessageClickResult(Map<String, dynamic> json)
    : actionId = json['action_id'] as String?,
      url = json['url'] as String?,
      closingMessage = json['closing_message'] as bool? ?? false;

  /// The button id, or `image` for a tap on the image.
  final String? actionId;

  /// The page for a url action, the link for a deep link, else null.
  final String? url;

  /// Whether the tap closes the message. Always true: every Signalpost click closes it.
  final bool closingMessage;

  Map<String, dynamic> _json() => {
    'action_id': actionId,
    'url': url,
    'closing_message': closingMessage,
  };

  String jsonRepresentation() => prettyJson(_json());
}

/// A tap on a button or the image of an in-app message. The SDK runs the action too; route
/// [SPInAppMessageClickResult.url] here for a deep link.
class SPInAppMessageClickEvent {
  SPInAppMessageClickEvent(Map<String, dynamic> json)
    : message = SPInAppMessage(_map(json['message'])),
      result = SPInAppMessageClickResult(_map(json['result']));

  final SPInAppMessage message;
  final SPInAppMessageClickResult result;

  String jsonRepresentation() =>
      prettyJson({'message': message._json(), 'result': result._json()});
}

class SPInAppMessageWillDisplayEvent {
  SPInAppMessageWillDisplayEvent(Map<String, dynamic> json)
    : message = SPInAppMessage(_map(json['message']));

  final SPInAppMessage message;

  String jsonRepresentation() => prettyJson({'message': message._json()});
}

class SPInAppMessageDidDisplayEvent {
  SPInAppMessageDidDisplayEvent(Map<String, dynamic> json)
    : message = SPInAppMessage(_map(json['message']));

  final SPInAppMessage message;

  String jsonRepresentation() => prettyJson({'message': message._json()});
}

class SPInAppMessageWillDismissEvent {
  SPInAppMessageWillDismissEvent(Map<String, dynamic> json)
    : message = SPInAppMessage(_map(json['message']));

  final SPInAppMessage message;

  String jsonRepresentation() => prettyJson({'message': message._json()});
}

class SPInAppMessageDidDismissEvent {
  SPInAppMessageDidDismissEvent(Map<String, dynamic> json)
    : message = SPInAppMessage(_map(json['message']));

  final SPInAppMessage message;

  String jsonRepresentation() => prettyJson({'message': message._json()});
}

Map<String, dynamic> _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const {};
