import 'dart:async';
import 'dart:convert';

import '../api/api.dart';
import '../core/log.dart';
import '../core/operations.dart';
import '../core/storage.dart';
import 'events.dart';
import 'model.dart';
import 'rules.dart';

/// Where messages appear. The Flutter overlay is the real one; tests use a fake. Pure Dart, so the
/// controller and its tests run without Flutter.
abstract interface class InAppSurface {
  /// Puts [message] on screen. Completes true once it is visible, false when it cannot be shown
  /// now (no overlay yet). [onClick] and [onDismiss] fire at most once between them.
  Future<bool> show(
    InAppMessage message, {
    required void Function(String clickId, InAppAction action) onClick,
    required void Function() onDismiss,
  });

  /// Takes the message off screen and completes when it is gone.
  Future<void> hide();

  /// Whether the message it last showed is still on screen. False once the app replaced what the
  /// message sat on, such as its root navigator, without the message closing.
  bool get isShowing;
}

/// Used until a real surface is attached; shows nothing.
class NoSurface implements InAppSurface {
  const NoSurface();
  @override
  Future<bool> show(
    InAppMessage message, {
    required void Function(String, InAppAction) onClick,
    required void Function() onDismiss,
  }) async => false;
  @override
  Future<void> hide() async {}
  @override
  bool get isShowing => false;
}

/// Opens [url] in an in-app browser view when [inApp], else hands it to the system (the browser,
/// or the app that owns a deep link's scheme). Completes false when nothing could open it.
typedef OpenUrl = Future<bool> Function(String url, {required bool inApp});

typedef InAppFetch = Future<InAppFetchResult> Function(String? etag);

/// In-app messages on this device: the cached list, the trigger map, local frequency, and which
/// message is on screen. The engine calls the `on...` hooks; everything server-bound goes through
/// [enqueue].
class InAppController {
  InAppController({
    required this.store,
    required this.log,
    required this.clock,
    required this.fetch,
    required this.enqueue,
    required this.setTags,
    required this.requestPermission,
    required this.fireEvent,
    required this.openUrl,
    this.surface = const NoSurface(),
  });

  static const cacheKey = 'signalpost.inapp_cache';

  /// How often a session retries showing its app_open message after the surface could not show it,
  /// and how long it waits between tries.
  static const appOpenRetries = 3;
  static const appOpenRetryDelay = Duration(seconds: 2);
  static const storageKeys = [cacheKey, ShowLedger.storageKey];

  final KeyValueStore store;
  final Log log;
  final DateTime Function() clock;
  final InAppFetch fetch;
  final Future<void> Function(Operation op) enqueue;
  final Future<void> Function(Map<String, String?> tags) setTags;
  final Future<void> Function() requestPermission;
  final Future<void> Function(String name) fireEvent;
  final OpenUrl openUrl;
  InAppSurface surface;

  final clickListeners = <OnClickInAppMessageListener>[];
  final willDisplayListeners = <OnWillDisplayInAppMessageListener>[];
  final didDisplayListeners = <OnDidDisplayInAppMessageListener>[];
  final willDismissListeners = <OnWillDismissInAppMessageListener>[];
  final didDismissListeners = <OnDidDismissInAppMessageListener>[];

  final ledger = ShowLedger();
  final Map<String, Object> _triggers = {};
  List<InAppMessage> _messages = const [];
  String? _etag;

  bool _paused = false;
  bool _foreground = false;
  DateTime? _sessionStart;
  bool _awaitingDevice = false;
  final List<Timer> _timers = [];

  InAppMessage? _showing;

  /// True while [_showing] is being put on screen, before the surface says whether it could.
  bool _presenting = false;

  /// Set when the surface could not show the session's app_open message; cleared once one shows or
  /// none is due. Retried on a timer and on the next foreground, [_appOpenTriesLeft] times.
  bool _appOpenPending = false;
  int _appOpenTriesLeft = 0;
  Timer? _appOpenRetry;

  /// Set by the first click or dismissal, so a double tap runs one action.
  bool _settled = false;
  bool _deferredAppOpen = false;
  final Set<String> _deferredEvents = {};

  List<InAppMessage> get messages => List.unmodifiable(_messages);
  Map<String, Object> get triggers => Map.unmodifiable(_triggers);
  InAppMessage? get showing => _showing;

  Future<void> load() async {
    final cached = await store.read(cacheKey);
    if (cached != null) {
      try {
        final j = (jsonDecode(cached) as Map).cast<String, Object?>();
        _messages = InAppMessage.parseAll(j['data'] as List, onSkip: log.warn);
        _etag = j['etag'] as String?;
      } on Object catch (e) {
        log.warn('Discarding an unreadable in-app cache: $e');
      }
    }
    final shows = await store.read(ShowLedger.storageKey);
    if (shows == null) return;
    try {
      ledger.restore(shows);
    } on Object catch (e) {
      log.warn('Discarding unreadable in-app show counts: $e');
    }
  }

  // Public API.

  bool get paused => _paused;

  set paused(bool value) {
    if (_paused == value) return;
    _paused = value;
    if (!value) _evaluate();
  }

  void addTrigger(String key, Object value) => addTriggers({key: value});

  void addTriggers(Map<String, Object> values) {
    final valid = <String, Object>{};
    for (final MapEntry(:key, :value) in values.entries) {
      if (key.isEmpty || key.length > 64) {
        log.error('Trigger key "$key" must be 1 to 64 characters; ignored');
      } else if (value is! String && value is! num && value is! bool) {
        log.error('Trigger "$key" must be a String, num or bool; ignored');
      } else {
        valid[key] = value;
      }
    }
    if (valid.isEmpty) return;
    _triggers.addAll(valid);
    _evaluate();
  }

  void removeTrigger(String key) => removeTriggers([key]);

  void removeTriggers(Iterable<String> keys) {
    final before = _triggers.length;
    _triggers.removeWhere((k, _) => keys.contains(k));
    if (_triggers.length != before) _evaluate();
  }

  void clearTriggers() => removeTriggers(List.of(_triggers.keys));

  // Engine hooks.

  /// A session started: fetch, then run the one evaluation where app_open holds.
  Future<void> onSessionStart() async {
    _foreground = true;
    _sessionStart = clock();
    _appOpenPending = false;
    _appOpenTriesLeft = appOpenRetries;
    _appOpenRetry?.cancel();
    await _fetchThenEvaluate();
  }

  /// The device got its first server id. Finishes a session start that had nothing to fetch with.
  Future<void> onDeviceRegistered() async {
    if (!_awaitingDevice) return;
    await _fetchThenEvaluate();
  }

  /// Back in the foreground within the same session.
  void onForeground() {
    if (_foreground) return;
    _foreground = true;
    _scheduleTimers();
    _evaluate(appOpen: _appOpenPending);
  }

  void onBackground() {
    _foreground = false;
    _cancelTimers();
    _appOpenRetry?.cancel();
  }

  /// A custom event fired on this device.
  void onEvent(String name) => _evaluate(events: {name});

  void dispose() {
    _cancelTimers();
    _appOpenRetry?.cancel();
  }

  Future<void> _fetchThenEvaluate() async {
    _awaitingDevice = false;
    final r = await fetch(_etag);
    switch (r) {
      case InAppFetched(:final data, :final etag):
        _messages = InAppMessage.parseAll(data, onSkip: log.warn);
        _etag = etag;
        try {
          await store.write(cacheKey, jsonEncode({'etag': etag, 'data': data}));
        } on Object catch (e) {
          log.error('In-app cache not saved: $e');
        }
      case InAppNotModified():
        break;
      case InAppFetchFailed(:final reason):
        log.info('In-app messages not fetched ($reason); using the cache');
      case InAppNoDevice():
        if (_messages.isEmpty) {
          _awaitingDevice = true;
          return;
        }
    }
    _scheduleTimers();
    _evaluate(appOpen: true);
  }

  Duration get _elapsed {
    final start = _sessionStart;
    return start == null ? Duration.zero : clock().difference(start);
  }

  /// One wake-up per session_time threshold still ahead.
  void _scheduleTimers() {
    _cancelTimers();
    if (!_foreground || _sessionStart == null) return;
    final elapsed = _elapsed;
    final thresholds = {
      for (final m in _messages)
        for (final t in m.triggers)
          if (t is SessionTimeTrigger && t.after > elapsed) t.after,
    };
    for (final at in thresholds) {
      _timers.add(Timer(at - elapsed, _evaluate));
    }
  }

  void _cancelTimers() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }

  void _evaluate({bool appOpen = false, Set<String> events = const {}}) {
    final shown = _showing;
    if (shown != null && !_presenting && !_settled && !surface.isShowing) {
      log.warn(
        'In-app message ${shown.id} left the screen without closing; '
        'treating it as gone',
      );
      _showing = null;
      _notify(
        didDismissListeners,
        SPInAppMessageDidDismissEvent(_event(shown)),
      );
      appOpen |= _deferredAppOpen;
      events = {...events, ..._deferredEvents};
      _deferredAppOpen = false;
      _deferredEvents.clear();
    }
    if (_showing != null) {
      _deferredAppOpen |= appOpen;
      _deferredEvents.addAll(events);
      return;
    }
    if (_paused || !_foreground || _sessionStart == null) return;
    final now = clock();
    final m = chooseMessage(
      _messages,
      TriggerContext(
        triggers: _triggers,
        sessionElapsed: _elapsed,
        appOpen: appOpen,
        events: events,
      ),
      ledger,
      now,
    );
    if (appOpen && m == null) _appOpenPending = false;
    if (m != null) unawaited(_display(m, appOpen: appOpen));
  }

  Future<void> _display(InAppMessage m, {required bool appOpen}) async {
    _showing = m;
    _settled = false;
    _presenting = true;
    _notify(willDisplayListeners, SPInAppMessageWillDisplayEvent(_event(m)));
    var shown = false;
    try {
      shown = await surface.show(
        m,
        onClick: (id, action) => unawaited(_onClick(m, id, action)),
        onDismiss: () {
          if (_showing != m || _settled) return;
          _settled = true;
          unawaited(_close(m, dismissed: true));
        },
      );
    } on Object catch (e) {
      log.error('In-app message ${m.id} failed to show: $e');
    }
    _presenting = false;
    if (!shown) {
      log.info('In-app message ${m.id} could not be shown now');
      _notShown(appOpen: appOpen);
      return;
    }
    if (appOpen) _appOpenPending = false;
    final at = clock();
    ledger.record(m.id, at);
    try {
      await store.write(ShowLedger.storageKey, ledger.encode());
    } on Object catch (e) {
      log.error('In-app show counts not saved: $e');
    }
    await _record(
      InAppEvent(
        messageId: m.id,
        type: InAppEventType.impression,
        occurredAt: at,
      ),
    );
    _notify(didDisplayListeners, SPInAppMessageDidDisplayEvent(_event(m)));
  }

  /// After the surface could not show a message. An app_open check, including one that waited
  /// behind it, is retried a few times this session. Events that waited behind it are dropped: an
  /// event trigger is about the moment the event fired, and that has passed.
  void _notShown({required bool appOpen}) {
    _showing = null;
    final retry = appOpen || _deferredAppOpen;
    if (_deferredEvents.isNotEmpty) {
      log.info('Dropping in-app events $_deferredEvents that waited for it');
    }
    _deferredAppOpen = false;
    _deferredEvents.clear();
    if (!retry) return;
    if (_appOpenTriesLeft <= 0) {
      _appOpenPending = false;
      log.warn('Gave up showing the app_open in-app message this session');
      return;
    }
    _appOpenTriesLeft--;
    _appOpenPending = true;
    _appOpenRetry?.cancel();
    _appOpenRetry = Timer(appOpenRetryDelay, () {
      if (_appOpenPending) _evaluate(appOpen: true);
    });
  }

  /// Queues an event for the server. A failure is logged, never thrown, so a full disk cannot
  /// leave a message stuck on screen or skip the lifecycle callbacks.
  Future<void> _record(InAppEvent event) async {
    try {
      await enqueue(event);
    } on Object catch (e) {
      log.error('In-app ${event.type.name} not queued: $e');
    }
  }

  Future<void> _onClick(InAppMessage m, String id, InAppAction action) async {
    if (_showing != m || _settled) return;
    _settled = true;
    await _record(
      InAppEvent(
        messageId: m.id,
        type: InAppEventType.click,
        buttonId: id,
        occurredAt: clock(),
      ),
    );
    final event = SPInAppMessageClickEvent({
      ..._event(m),
      'result': {
        'action_id': id,
        'url': switch (action) {
          UrlAction(:final url) => url.toString(),
          DeepLinkAction(:final url) => url,
          _ => null,
        },
        'closing_message': true,
      },
    });
    for (final l in List.of(clickListeners)) {
      _call('in-app click listener', () => l(event));
    }
    try {
      await _run(action);
    } on Object catch (e) {
      log.error('In-app action ${action.runtimeType} failed: $e');
    }
    await _close(m, dismissed: false);
  }

  Future<void> _run(InAppAction action) async {
    switch (action) {
      case CloseAction():
        break;
      case UrlAction(:final url, :final external):
        await _open(url.toString(), inApp: !external);
      case DeepLinkAction(:final url):
        // Like a push tap: the app's click listener routes the link. With no listener, the system
        // gets it, which opens this app (or another) when it owns the scheme.
        if (clickListeners.isEmpty && Uri.tryParse(url)?.hasScheme == true) {
          await _open(url, inApp: false);
        }
      case TagsAction(:final tags):
        await setTags(tags);
      case PushPermissionAction():
        await requestPermission();
      case EventAction(:final event):
        await fireEvent(event);
    }
  }

  /// Every link the controller opens passes here, so a denied scheme never reaches the system.
  Future<void> _open(String url, {required bool inApp}) async {
    if (isDeniedLink(url)) {
      log.error('Refused to open $url: its scheme is not allowed');
      return;
    }
    if (!await openUrl(url, inApp: inApp)) log.warn('Could not open $url');
  }

  /// [dismissed] is true when the user closed the message without a click (close button, scrim,
  /// swipe, back); only that records a `dismiss` event.
  Future<void> _close(InAppMessage m, {required bool dismissed}) async {
    if (_showing != m) return;
    if (dismissed) {
      await _record(
        InAppEvent(
          messageId: m.id,
          type: InAppEventType.dismiss,
          occurredAt: clock(),
        ),
      );
    }
    _notify(willDismissListeners, SPInAppMessageWillDismissEvent(_event(m)));
    try {
      await surface.hide();
    } on Object catch (e) {
      log.error('In-app message ${m.id} failed to hide: $e');
    }
    _showing = null;
    _notify(didDismissListeners, SPInAppMessageDidDismissEvent(_event(m)));
    final appOpen = _deferredAppOpen;
    final events = Set.of(_deferredEvents);
    _deferredAppOpen = false;
    _deferredEvents.clear();
    _evaluate(appOpen: appOpen, events: events);
  }

  static Map<String, dynamic> _event(InAppMessage m) => {
    'message': {'message_id': m.id},
  };

  void _notify<E>(List<void Function(E)> listeners, E event) {
    for (final l in List.of(listeners)) {
      _call('in-app lifecycle listener', () => l(event));
    }
  }

  void _call(String name, void Function() call) {
    try {
      call();
    } on Object catch (e) {
      log.error('$name threw: $e');
    }
  }
}
