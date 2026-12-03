import 'dart:convert';

/// Decides when a new session starts. A session starts on launch and whenever the app returns to
/// the foreground after at least [threshold] in the background.
class SessionTracker {
  SessionTracker({this.threshold = const Duration(seconds: 30)});

  static const storageKey = 'signalpost.session';

  final Duration threshold;
  DateTime? _foregroundSince;
  DateTime? _backgroundSince;

  /// Foreground time of the current session before the latest foreground stretch.
  Duration _earlier = Duration.zero;

  /// Length of the session that ended before this process started, if known.
  int? _carriedSeconds;

  /// Returns a [NewSession] when this foreground starts a session, or null when the session continues.
  NewSession? onForeground(DateTime now) {
    if (_foregroundSince != null) return null;
    final bg = _backgroundSince;
    _foregroundSince = now;
    _backgroundSince = null;
    if (bg != null && now.difference(bg) < threshold) return null;
    final previous = bg == null ? _carriedSeconds : _earlier.inSeconds;
    _carriedSeconds = null;
    _earlier = Duration.zero;
    return NewSession(previous);
  }

  void onBackground(DateTime now) {
    final fg = _foregroundSince;
    if (fg == null) return;
    _earlier += now.difference(fg);
    _foregroundSince = null;
    _backgroundSince = now;
  }

  /// What survives a process restart: the current session's length so far.
  String encode() => jsonEncode({'seconds': _earlier.inSeconds});

  void restore(String raw) {
    final j = jsonDecode(raw) as Map;
    _carriedSeconds = j['seconds'] as int?;
  }
}

class NewSession {
  const NewSession(this.previousSessionSeconds);

  /// Length of the session that just ended, or null when unknown (first launch).
  final int? previousSessionSeconds;
}

/// Remembers which unique outcomes were sent inside the attribution window.
class UniqueOutcomes {
  UniqueOutcomes({this.window = const Duration(hours: 24)});

  static const storageKey = 'signalpost.unique_outcomes';

  final Duration window;
  final Map<String, DateTime> _sent = {};

  /// Records [name] and returns true when it was not sent within the window.
  bool claim(String name, DateTime now) {
    _sent.removeWhere((_, at) => now.difference(at) >= window);
    if (_sent.containsKey(name)) return false;
    _sent[name] = now;
    return true;
  }

  String encode() => jsonEncode({
    for (final e in _sent.entries) e.key: e.value.toUtc().toIso8601String(),
  });

  void restore(String raw) {
    final j = (jsonDecode(raw) as Map).cast<String, String>();
    _sent.addAll(j.map((k, v) => MapEntry(k, DateTime.parse(v))));
  }
}

/// Notification ids already reported as opened, newest last, bounded so it cannot grow forever.
class OpenedNotifications {
  OpenedNotifications({this.capacity = 200});

  static const storageKey = 'signalpost.opened';

  final int capacity;
  final List<String> _ids = [];

  /// Returns true the first time [id] is seen.
  bool claim(String id) {
    if (_ids.contains(id)) return false;
    _ids.add(id);
    if (_ids.length > capacity) _ids.removeAt(0);
    return true;
  }

  String encode() => jsonEncode(_ids);

  void restore(String raw) =>
      _ids.addAll((jsonDecode(raw) as List).cast<String>());
}
