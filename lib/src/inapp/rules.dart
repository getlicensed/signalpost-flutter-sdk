import 'dart:convert';

import 'model.dart';

/// What is true on the device at one evaluation.
class TriggerContext {
  const TriggerContext({
    required this.triggers,
    required this.sessionElapsed,
    this.appOpen = false,
    this.events = const {},
  });

  /// The trigger map the app set with `addTrigger`.
  final Map<String, Object> triggers;
  final Duration sessionElapsed;

  /// True only for the evaluation that runs at session start.
  final bool appOpen;

  /// Custom events that caused this evaluation. Usually empty or one; more when events fired while
  /// another message was on screen and waited for it to close.
  final Set<String> events;
}

bool triggersHold(InAppMessage m, TriggerContext ctx) =>
    m.triggers.every((t) => triggerHolds(t, ctx));

bool triggerHolds(InAppTrigger t, TriggerContext ctx) => switch (t) {
  AppOpenTrigger() => ctx.appOpen,
  SessionTimeTrigger(:final after) => ctx.sessionElapsed >= after,
  EventTrigger(:final event) => ctx.events.contains(event),
  KeyTrigger(:final key, :final operator, :final value) => _compare(
    operator,
    ctx.triggers[key],
    value,
  ),
};

bool _compare(TriggerOperator op, Object? device, Object? message) {
  switch (op) {
    case TriggerOperator.exists:
      return device != null;
    case TriggerOperator.equals:
      return device != null && _equal(device, message);
    case TriggerOperator.notEquals:
      return device == null || !_equal(device, message);
    case TriggerOperator.greaterThan || TriggerOperator.lessThan:
      final d = _number(device);
      if (d == null || message is! num) return false;
      return op == TriggerOperator.greaterThan ? d > message : d < message;
  }
}

bool _equal(Object device, Object? message) {
  if (message == null) return false;
  final d = _number(device);
  if (message is num && d != null) return d == message;
  return _text(device) == _text(message);
}

num? _number(Object? v) => switch (v) {
  final num n => n,
  final String s => num.tryParse(s.trim()),
  _ => null,
};

/// Whole doubles print without ".0", so a device value of 5.0 equals the string "5".
String _text(Object v) => v is double && v == v.truncateToDouble() && v.isFinite
    ? v.toInt().toString()
    : v.toString();

/// Shows per message on this device, persisted so caps hold across restarts.
class ShowLedger {
  static const storageKey = 'signalpost.inapp_shows';

  final Map<String, ({int shows, DateTime lastShownAt})> _shows = {};

  bool allows(InAppMessage m, DateTime now) {
    final seen = _shows[m.id];
    if (seen == null) return true;
    if (seen.shows >= m.frequency.maxShows) return false;
    // A last show in the future means the clock went back; waiting for it could take days.
    if (seen.lastShownAt.isAfter(now)) return true;
    return now.difference(seen.lastShownAt) >= m.frequency.minInterval;
  }

  /// Counts a show. Called at impression, when the message is on screen.
  void record(String messageId, DateTime at) {
    final seen = _shows[messageId];
    _shows[messageId] = (shows: (seen?.shows ?? 0) + 1, lastShownAt: at);
  }

  int showsOf(String messageId) => _shows[messageId]?.shows ?? 0;

  String encode() => jsonEncode({
    for (final MapEntry(:key, :value) in _shows.entries)
      key: {
        'shows': value.shows,
        'last_shown_at': value.lastShownAt.toUtc().toIso8601String(),
      },
  });

  void restore(String raw) {
    final j = (jsonDecode(raw) as Map).cast<String, Object?>();
    for (final MapEntry(:key, :value) in j.entries) {
      final v = (value as Map).cast<String, Object?>();
      _shows[key] = (
        shows: v['shows'] as int,
        lastShownAt: DateTime.parse(v['last_shown_at'] as String),
      );
    }
  }
}

/// The message to show now, or null: among messages whose triggers hold and whose frequency allows
/// a show, the highest priority, then the newest, then the larger id.
InAppMessage? chooseMessage(
  Iterable<InAppMessage> messages,
  TriggerContext ctx,
  ShowLedger ledger,
  DateTime now,
) {
  InAppMessage? best;
  for (final m in messages) {
    if (!triggersHold(m, ctx) || !ledger.allows(m, now)) continue;
    if (best == null || _outranks(m, best)) best = m;
  }
  return best;
}

bool _outranks(InAppMessage a, InAppMessage b) {
  if (a.priority != b.priority) return a.priority > b.priority;
  if (a.createdAt != b.createdAt) return a.createdAt.isAfter(b.createdAt);
  return a.id.compareTo(b.id) > 0;
}
