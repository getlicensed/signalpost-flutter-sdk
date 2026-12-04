/// In-app messages as `GET /v1/inapp/messages` returns them. Parsed once at the boundary; a message
/// this SDK version cannot read (an unknown layout, trigger or action) is skipped, not half-shown.
library;

enum InAppLayout {
  modal('modal'),
  fullScreen('full_screen'),
  topBanner('top_banner'),
  bottomBanner('bottom_banner');

  const InAppLayout(this.wire);
  final String wire;
}

/// What a tap on a button or the image does. Every action also closes the message.
sealed class InAppAction {
  const InAppAction();

  static InAppAction parse(Map<String, Object?> j) => switch (j['type']) {
    'close' => const CloseAction(),
    'url' => UrlAction(
      _uri(j['url']),
      external: switch (j['open_in']) {
        'app' => false,
        'browser' => true,
        final other => throw FormatException('open_in "$other"'),
      },
    ),
    'deep_link' => DeepLinkAction(_link(j['url'])),
    'tags' => TagsAction({
      for (final MapEntry(:key, :value) in (j['tags'] as Map).entries)
        key as String: value as String?,
    }),
    'push_permission' => const PushPermissionAction(),
    'event' => EventAction(_string(j['event'])),
    final other => throw FormatException('action type "$other"'),
  };
}

class CloseAction extends InAppAction {
  const CloseAction();
}

/// Opens an http or https page: in an in-app browser view, or in the browser when [external].
class UrlAction extends InAppAction {
  const UrlAction(this.url, {required this.external});
  final Uri url;
  final bool external;
}

/// An app link such as `hrms://leave/88` or a path such as `/leave/88`, given to click listeners.
class DeepLinkAction extends InAppAction {
  const DeepLinkAction(this.url);
  final String url;
}

/// Sets tags on this device. A null value removes the tag.
class TagsAction extends InAppAction {
  const TagsAction(this.tags);
  final Map<String, String?> tags;
}

class PushPermissionAction extends InAppAction {
  const PushPermissionAction();
}

/// Fires a custom event, which can in turn trigger other in-app messages.
class EventAction extends InAppAction {
  const EventAction(this.event);
  final String event;
}

class InAppImage {
  const InAppImage(this.url, this.action);
  final Uri url;

  /// Null when the image is not tappable.
  final InAppAction? action;
}

class InAppButton {
  const InAppButton(this.id, this.text, this.action);
  final String id;
  final String text;
  final InAppAction action;
}

/// The click id a tap on the image records. No button may use it.
const imageClickId = 'image';

/// Colours are 0xAARRGGBB, ready for Flutter's `Color`.
class InAppStyle {
  const InAppStyle({
    required this.backgroundColor,
    required this.textColor,
    required this.buttonColor,
    required this.buttonTextColor,
    required this.cornerRadius,
    required this.closeButton,
  });

  /// The server's defaults, used for keys a message leaves out.
  static const standard = InAppStyle(
    backgroundColor: 0xFFFFFFFF,
    textColor: 0xFF1B2236,
    buttonColor: 0xFF3651D4,
    buttonTextColor: 0xFFFFFFFF,
    cornerRadius: 12,
    closeButton: true,
  );

  /// The surface used instead of [standard]'s white card while the phone is in dark mode.
  static const standardDark = InAppStyle(
    backgroundColor: 0xFF1E2230,
    textColor: 0xFFE6E8F0,
    buttonColor: 0xFF6F86F0,
    buttonTextColor: 0xFF0E1220,
    cornerRadius: 12,
    closeButton: true,
  );

  final int backgroundColor;
  final int textColor;
  final int buttonColor;
  final int buttonTextColor;
  final double cornerRadius;
  final bool closeButton;

  /// Operator colours are a brand choice and are kept in dark mode. Only a message that kept the
  /// default colours switches to a dark surface, so an unstyled message does not glare at night.
  InAppStyle forBrightness({required bool dark}) {
    if (!dark || !_hasStandardColors) return this;
    return InAppStyle(
      backgroundColor: standardDark.backgroundColor,
      textColor: standardDark.textColor,
      buttonColor: standardDark.buttonColor,
      buttonTextColor: standardDark.buttonTextColor,
      cornerRadius: cornerRadius,
      closeButton: closeButton,
    );
  }

  bool get _hasStandardColors =>
      backgroundColor == standard.backgroundColor &&
      textColor == standard.textColor &&
      buttonColor == standard.buttonColor &&
      buttonTextColor == standard.buttonTextColor;

  static InAppStyle parse(Map<String, Object?>? j) {
    if (j == null) return standard;
    int color(String key, int fallback) {
      final v = j[key];
      if (v == null) return fallback;
      final hex = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(v as String);
      if (hex == null) throw FormatException('$key "$v"');
      return 0xFF000000 | int.parse(hex.group(1)!, radix: 16);
    }

    return InAppStyle(
      backgroundColor: color('background_color', standard.backgroundColor),
      textColor: color('text_color', standard.textColor),
      buttonColor: color('button_color', standard.buttonColor),
      buttonTextColor: color('button_text_color', standard.buttonTextColor),
      cornerRadius:
          (j['corner_radius'] as num?)?.toDouble() ?? standard.cornerRadius,
      closeButton: j['close_button'] as bool? ?? standard.closeButton,
    );
  }
}

enum TriggerOperator {
  equals('equals'),
  notEquals('not_equals'),
  greaterThan('greater_than'),
  lessThan('less_than'),
  exists('exists');

  const TriggerOperator(this.wire);
  final String wire;
}

/// One condition of a message. All of a message's triggers must hold for it to show.
sealed class InAppTrigger {
  const InAppTrigger();

  static InAppTrigger parse(Map<String, Object?> j) => switch (j['kind']) {
    'app_open' => const AppOpenTrigger(),
    'session_time' => SessionTimeTrigger(
      Duration(seconds: (j['seconds'] as num).toInt()),
    ),
    'trigger' => KeyTrigger(
      _string(j['key']),
      TriggerOperator.values.firstWhere(
        (o) => o.wire == j['operator'],
        orElse: () => throw FormatException('operator "${j['operator']}"'),
      ),
      switch (j['value']) {
        final num n => n,
        final String s => s,
        null => null,
        final other => throw FormatException('trigger value $other'),
      },
    ),
    'event' => EventTrigger(_string(j['event'])),
    final other => throw FormatException('trigger kind "$other"'),
  };
}

/// Holds only in the evaluation that runs at session start.
class AppOpenTrigger extends InAppTrigger {
  const AppOpenTrigger();
}

/// Holds once [after] has passed since the session started.
class SessionTimeTrigger extends InAppTrigger {
  const SessionTimeTrigger(this.after);
  final Duration after;
}

/// Compares the device-local trigger [key] with [value] (a String or a num; null for exists).
class KeyTrigger extends InAppTrigger {
  const KeyTrigger(this.key, this.operator, this.value);
  final String key;
  final TriggerOperator operator;
  final Object? value;
}

/// Holds only in the evaluation caused by the custom event [event] firing on this device.
class EventTrigger extends InAppTrigger {
  const EventTrigger(this.event);
  final String event;
}

/// How often this device may show a message. "Once" is a cap of one show.
class InAppFrequency {
  const InAppFrequency.once() : maxShows = 1, minInterval = Duration.zero;
  const InAppFrequency.repeat({
    required this.maxShows,
    required this.minInterval,
  });

  final int maxShows;
  final Duration minInterval;

  static InAppFrequency parse(Map<String, Object?> j) => switch (j['type']) {
    'once' => const InAppFrequency.once(),
    'repeat' => InAppFrequency.repeat(
      maxShows: (j['max_shows'] as num).toInt(),
      minInterval: Duration(
        minutes: (j['min_interval_minutes'] as num).toInt(),
      ),
    ),
    final other => throw FormatException('frequency type "$other"'),
  };
}

class InAppMessage {
  const InAppMessage({
    required this.id,
    required this.name,
    required this.priority,
    required this.layout,
    required this.title,
    required this.body,
    required this.image,
    required this.buttons,
    required this.style,
    required this.triggers,
    required this.frequency,
    required this.createdAt,
  });

  final String id;
  final String name;
  final int priority;
  final InAppLayout layout;
  final String? title;
  final String? body;
  final InAppImage? image;
  final List<InAppButton> buttons;
  final InAppStyle style;
  final List<InAppTrigger> triggers;
  final InAppFrequency frequency;
  final DateTime createdAt;

  /// Throws [FormatException] or a cast error for a message this SDK cannot show.
  static InAppMessage parse(Map<String, Object?> j) {
    final content = (j['content'] as Map).cast<String, Object?>();
    final image = (content['image'] as Map?)?.cast<String, Object?>();
    final imageAction = (image?['action'] as Map?)?.cast<String, Object?>();
    final layout = j['layout'];
    return InAppMessage(
      id: _string(j['id']),
      name: j['name'] as String? ?? '',
      priority: (j['priority'] as num?)?.toInt() ?? 0,
      layout: InAppLayout.values.firstWhere(
        (l) => l.wire == layout,
        orElse: () => throw FormatException('layout "$layout"'),
      ),
      title: _nonEmpty(content['title']),
      body: _nonEmpty(content['body']),
      image: image == null
          ? null
          : InAppImage(
              _httpsUri(image['url']),
              imageAction == null ? null : InAppAction.parse(imageAction),
            ),
      buttons: [
        for (final b in (content['buttons'] as List? ?? const []).take(3))
          InAppButton(
            _string((b as Map)['id']),
            _string(b['text']),
            InAppAction.parse((b['action'] as Map).cast()),
          ),
      ],
      style: InAppStyle.parse((j['style'] as Map?)?.cast()),
      triggers: [
        for (final t in j['triggers'] as List)
          InAppTrigger.parse((t as Map).cast()),
      ],
      frequency: InAppFrequency.parse((j['frequency'] as Map).cast()),
      createdAt: DateTime.parse(j['created_at'] as String),
    );
  }

  /// Parses each message on its own, so one unreadable message does not hide the rest.
  static List<InAppMessage> parseAll(
    List<Object?> data, {
    void Function(String reason)? onSkip,
  }) => [for (final raw in data) ?_tryParse(raw, onSkip)];

  static InAppMessage? _tryParse(
    Object? raw,
    void Function(String reason)? onSkip,
  ) {
    try {
      return parse((raw as Map).cast());
    } on Object catch (e) {
      final id = raw is Map ? raw['id'] : null;
      onSkip?.call('in-app message $id skipped: $e');
      return null;
    }
  }
}

String _string(Object? v) {
  if (v is String && v.isNotEmpty) return v;
  throw FormatException('expected a non-empty string, got $v');
}

String? _nonEmpty(Object? v) => v is String && v.isNotEmpty ? v : null;

Uri _uri(Object? v) {
  final u = Uri.parse(_string(v));
  if (u.scheme != 'http' && u.scheme != 'https') {
    throw FormatException('url must be http or https: $v');
  }
  return u;
}

Uri _httpsUri(Object? v) {
  final u = Uri.parse(_string(v));
  if (u.scheme != 'https') throw FormatException('url must be https: $v');
  return u;
}

String _link(Object? v) {
  final s = _string(v);
  if (isDeniedLink(s)) throw FormatException('link scheme not allowed: $v');
  return s;
}

/// Schemes that run code, read local data or reach browser internals when opened. The server
/// refuses the same list (`domain.DeniedLinkSchemes`); the SDK checks again in case it talks to an
/// older server.
const deniedLinkSchemes = {
  'javascript',
  'data',
  'file',
  'content',
  'intent',
  'vbscript',
  'blob',
  'about',
  'chrome',
};

/// True for a link this SDK must not open: unparseable, or with a scheme in [deniedLinkSchemes].
bool isDeniedLink(String url) {
  final u = Uri.tryParse(url);
  return u == null || deniedLinkSchemes.contains(u.scheme);
}
