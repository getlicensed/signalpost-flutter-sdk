import 'package:flutter/foundation.dart';

/// How much the SDK prints. Push tokens are printed only at [debug] and [verbose].
enum LogLevel { none, fatal, error, warn, info, debug, verbose }

typedef LogSink = void Function(LogLevel level, String message);

class Log {
  Log({this.level = LogLevel.warn, LogSink? sink}) : _sink = sink ?? _print;

  LogLevel level;
  final LogSink _sink;

  static void _print(LogLevel level, String message) =>
      debugPrint('[Signalpost] ${level.name.toUpperCase()} $message');

  bool enabled(LogLevel l) => l != LogLevel.none && l.index <= level.index;

  void _emit(LogLevel l, String message) {
    if (enabled(l)) _sink(l, message);
  }

  void error(String m) => _emit(LogLevel.error, m);
  void warn(String m) => _emit(LogLevel.warn, m);
  void info(String m) => _emit(LogLevel.info, m);
  void debug(String m) => _emit(LogLevel.debug, m);
  void verbose(String m) => _emit(LogLevel.verbose, m);

  /// Formats a push token for a log line: the full token only at debug level, else a short suffix.
  String token(String? t) {
    if (t == null) return 'none';
    if (enabled(LogLevel.debug)) return t;
    return '…${t.length > 6 ? t.substring(t.length - 6) : ''}';
  }
}
