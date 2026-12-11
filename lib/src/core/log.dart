import 'package:flutter/foundation.dart';

import '../defines.dart';

export '../defines.dart' show SPLogLevel;

typedef LogSink = void Function(SPLogLevel level, String message);

class Log {
  Log({this.level = SPLogLevel.warn, LogSink? sink}) : _sink = sink ?? _print;

  SPLogLevel level;
  final LogSink _sink;

  static void _print(SPLogLevel level, String message) =>
      debugPrint('[Signalpost] ${level.name.toUpperCase()} $message');

  bool enabled(SPLogLevel l) => l != SPLogLevel.none && l.index <= level.index;

  void _emit(SPLogLevel l, String message) {
    if (enabled(l)) _sink(l, message);
  }

  void error(String m) => _emit(SPLogLevel.error, m);
  void warn(String m) => _emit(SPLogLevel.warn, m);
  void info(String m) => _emit(SPLogLevel.info, m);
  void debug(String m) => _emit(SPLogLevel.debug, m);
  void verbose(String m) => _emit(SPLogLevel.verbose, m);

  final _unsupported = <String>{};

  /// Warns the first time [member] is called that Signalpost does not support it.
  void unsupported(String member) {
    if (_unsupported.add(member)) {
      warn('$member does nothing: Signalpost does not support it');
    }
  }

  /// Formats a push token for a log line: the full token only at debug level, else a short suffix.
  String token(String? t) {
    if (t == null) return 'none';
    if (enabled(SPLogLevel.debug)) return t;
    return '…${t.length > 6 ? t.substring(t.length - 6) : ''}';
  }
}
