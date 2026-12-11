import 'dart:async';
import 'dart:math';

import '../api/api.dart';
import '../inapp/controller.dart';
import '../notifications/notification.dart';
import '../notifications/payload.dart';
import '../platform/platform.dart';
import 'log.dart';
import 'operations.dart';
import 'queue.dart';
import 'state.dart';
import 'storage.dart';
import 'tracking.dart';

const sdkVersion = '0.5.0';

typedef ApiFactory = SignalpostApi Function(String apiUrl, String clientKey);
typedef Clock = DateTime Function();

final _tagKey = RegExp(r'^[a-z][a-z0-9_]{0,63}$');
final _outcomeName = RegExp(r'^[a-z0-9_.-]{1,64}$');

/// The SDK's state and behaviour, free of static globals so tests can build one per case.
/// [Signalpost] is a thin static facade over a single engine.
class SignalpostEngine {
  SignalpostEngine({
    required this.platform,
    required this.store,
    required this.log,
    ApiFactory? apiFactory,
    Clock? clock,
    Random? random,
    Duration queueDebounce = const Duration(milliseconds: 300),
  }) : _apiFactory = apiFactory ?? _defaultApi,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure() {
    queue = OperationQueue(
      store: store,
      run: _runStep,
      log: log,
      random: _random,
      debounce: queueDebounce,
    );
    inApp = InAppController(
      store: store,
      log: log,
      clock: _clock,
      fetch: _fetchInApp,
      enqueue: queue.enqueue,
      setTags: _setInAppTags,
      requestPermission: () => requestPermission(fallbackToSettings: true),
      fireEvent: addOutcome,
      openUrl: (url, {required inApp}) async =>
          await _guard('openUrl', () => platform.openUrl(url, inApp: inApp)) ??
          false,
    );
  }

  static SignalpostApi _defaultApi(String url, String key) =>
      SignalpostApi(baseUrl: url, clientKey: key);

  final SignalpostPlatform platform;
  final KeyValueStore store;
  final Log log;
  final ApiFactory _apiFactory;
  final Clock _clock;
  final Random _random;
  late final OperationQueue queue;
  late final InAppController inApp;

  SignalpostApi? _api;
  DeviceState state = DeviceState();
  final sessions = SessionTracker();
  final uniqueOutcomes = UniqueOutcomes();
  final opened = OpenedNotifications();

  bool _initialized = false;
  bool get initialized => _initialized;
  Future<void>? _initializing;
  final List<Future<void> Function()> _beforeInit = [];
  StreamSubscription<NativeEvent>? _events;

  bool _consentRequired = false;
  bool _consentGiven = false;

  final permissionObservers = <void Function(bool granted)>[];
  final subscriptionObservers = <OnPushSubscriptionChangeObserver>[];
  final userObservers = <OnUserChangeObserver>[];
  final clickListeners = <OnNotificationClickListener>[];
  final foregroundListeners = <OnNotificationWillDisplayListener>[];
  final receivedListeners = <void Function(SPNotification)>[];
  final userTokenInvalidatedListeners = <void Function(String externalId)>[];
  final List<SPNotificationClickEvent> _unclaimedClicks = [];

  // Consent.

  void setConsentRequired(bool required) {
    _consentRequired = required;
    _applyConsent();
  }

  void setConsentGiven(bool given) {
    _consentGiven = given;
    unawaited(_guard('consentGiven', () => store.write(_consentKey, '$given')));
    _applyConsent();
  }

  static const _consentKey = 'signalpost.consent_given';

  bool get _mayContactServer => !_consentRequired || _consentGiven;

  void _applyConsent() {
    queue.enabled = _initialized && _mayContactServer;
    _publishReceiptTarget();
  }

  ReceiptTarget? _receiptTarget;

  /// Native code posts a received receipt for each push to this target. It exists only while the
  /// SDK may contact the server and the device is registered.
  void _publishReceiptTarget() {
    final api = _api;
    final id = state.deviceId;
    final target =
        _initialized && _mayContactServer && api != null && id != null
        ? ReceiptTarget(
            apiUrl: api.baseUrl,
            clientKey: api.clientKey,
            deviceId: id,
          )
        : null;
    if (target == _receiptTarget) return;
    _receiptTarget = target;
    unawaited(
      _guard('setReceiptTarget', () => platform.setReceiptTarget(target)),
    );
  }

  // Lifecycle.

  Future<void> initialize({
    required String appId,
    required String clientKey,
    required String apiUrl,
  }) {
    if (!clientKey.startsWith('pk_')) {
      log.error(
        'initialize needs a client key (pk_...). Never ship a server or admin key in an app.',
      );
      return Future.value();
    }
    return _initializing ??= _guard('initialize', () async {
      _api = _apiFactory(apiUrl, clientKey);
      await _restore(appId);
      await queue.load();
      _events = platform.events.listen(
        _onNativeEvent,
        onError: (Object e) {
          log.error('Native event stream failed: $e');
        },
      );
      final previous = _subscriptionSnapshot();
      state.applyInfo(await platform.initialize());
      await _saveState();
      _initialized = true;
      log.info('Initialized for app $appId (SDK $sdkVersion)');
      _applyConsent();
      await queue.enqueue(const SyncDevice());
      _notifySubscription(previous);
      onForeground();
      for (final call in List.of(_beforeInit)) {
        await _guard('queued call', call);
      }
      _beforeInit.clear();
      // A refusal from an earlier run: this run's listeners have not heard of it yet.
      if (_waitingForUserToken) _notifyUserTokenInvalidated();
    });
  }

  Future<void> _restore(String appId) async {
    final savedApp = await store.read('signalpost.app_id');
    if (savedApp != null && savedApp != appId) {
      log.info(
        'App id changed from $savedApp to $appId; starting with a fresh device',
      );
      for (final key in [
        DeviceState.storageKey,
        OperationQueue.storageKey,
        SessionTracker.storageKey,
        UniqueOutcomes.storageKey,
        OpenedNotifications.storageKey,
        ...InAppController.storageKeys,
      ]) {
        await store.delete(key);
      }
    }
    await store.write('signalpost.app_id', appId);
    final raw = await store.read(DeviceState.storageKey);
    if (raw != null) state = DeviceState.decode(raw);
    final session = await store.read(SessionTracker.storageKey);
    if (session != null) sessions.restore(session);
    final unique = await store.read(UniqueOutcomes.storageKey);
    if (unique != null) uniqueOutcomes.restore(unique);
    final seen = await store.read(OpenedNotifications.storageKey);
    if (seen != null) opened.restore(seen);
    await inApp.load();
    if (!_consentGiven) _consentGiven = await store.read(_consentKey) == 'true';
  }

  void onForeground() {
    if (!_initialized) return;
    final started = sessions.onForeground(_clock());
    unawaited(
      _guard('session', () async {
        if (started != null) {
          final prev = started.previousSessionSeconds;
          await queue.enqueue(
            StartSession(
              clientSessionId: _uuid(),
              previousSessionSeconds: prev == null ? null : min(prev, 86400),
            ),
          );
        }
        await store.write(SessionTracker.storageKey, sessions.encode());
        await _refreshPermission();
      }),
    );
    if (started != null) {
      unawaited(_guard('in-app session', inApp.onSessionStart));
    } else {
      inApp.onForeground();
    }
    queue.kick();
  }

  void onBackground() {
    if (!_initialized) return;
    sessions.onBackground(_clock());
    inApp.onBackground();
    unawaited(
      _guard(
        'session',
        () => store.write(SessionTracker.storageKey, sessions.encode()),
      ),
    );
  }

  Future<void> dispose() async {
    await _events?.cancel();
    queue.dispose();
    inApp.dispose();
  }

  // User.

  Future<void> login(String externalId, {String? userToken}) =>
      _whenReady('login', () async {
        if (externalId.isEmpty || externalId.length > 128) {
          log.error('login: external id must be 1 to 128 characters');
          return;
        }
        final token = userToken == null || userToken.isNotEmpty
            ? userToken
            : null;
        if (token == null && userToken != null) {
          log.error('login: the user token is empty; ignored');
        }
        if (state.externalId == externalId) {
          if (token != null) await _storeUserToken(token);
          return;
        }
        state.setUser(externalId, token: token);
        state.logoutPending = false;
        if (token != null) _logUserTokenSet(token);
        await _deviceChanged();
        _notifyUser();
      });

  /// Requests held for a refused token are released by a logout too: the logout sync unbinds the
  /// device without a token, and the held requests then go out for the anonymous device. Dropping
  /// them would lose sessions, outcomes and in-app counts the server accepts anonymously.
  Future<void> logout() => _whenReady('logout', () async {
    if (state.externalId == null) return;
    state.setUser(null);
    state.logoutPending = true;
    await _deviceChanged();
    _notifyUser();
  });

  String? get externalId => state.externalId;

  Future<void> updateUserToken(String token) =>
      _whenReady('updateUserToken', () async {
        if (state.externalId == null) {
          log.warn('updateUserToken called while logged out; ignored');
          return;
        }
        if (token.isEmpty) {
          log.error('updateUserToken: the token is empty; ignored');
          return;
        }
        await _storeUserToken(token);
      });

  void addUserTokenInvalidatedListener(void Function(String) listener) {
    userTokenInvalidatedListeners.add(listener);
    final user = state.externalId;
    if (_initialized && _waitingForUserToken && user != null) {
      _call('user token listener', () => listener(user));
    }
  }

  /// A token equal to the refused one is tried once more: the server side may have changed since
  /// (a new key, a corrected clock). Refused again, it waits for a different token.
  Future<void> _storeUserToken(String token) async {
    if (token == state.userToken) {
      if (!state.userTokenRefused) return;
      if (state.userTokenRetried) {
        log.warn(
          'The server refused this user token again; waiting for a different one',
        );
        return;
      }
      state.userTokenRetried = true;
      log.info('Trying the refused user token once more');
    } else {
      state.userToken = token;
      state.userTokenRetried = false;
      _logUserTokenSet(token);
    }
    state.userTokenRefused = false;
    await _saveState();
    queue.kick();
  }

  void _logUserTokenSet(String token) =>
      log.info('User token set (${token.length} characters)');

  /// A logged-in user whose token the server refused. Their requests wait in the queue.
  bool get _waitingForUserToken =>
      state.externalId != null && state.userTokenRefused;

  /// Who a request goes out as: the user, and the token to send for them. No token is sent while
  /// logged out or once the server refused it.
  _Credentials get _credentials => (
    user: state.externalId,
    token: state.externalId != null && !state.userTokenRefused
        ? state.userToken
        : null,
  );

  /// The server refused [sent] with a `user_token_*` [code]. Marks the token refused and tells the
  /// listeners, once per refused token, unless the user or token changed while the request was out:
  /// then it is sent again at once, up to [_maxInFlightResends] times in a row, then after a backoff.
  Future<StepResult> _userTokenRefused(_Credentials sent, String code) async {
    final user = sent.user;
    if (user == null) {
      return StepDrop('the server wants a user token ($code) while logged out');
    }
    if (state.userTokenRefused) {
      return const StepBlocked('waiting for updateUserToken');
    }
    // Not refused, so _credentials sends the current token: a different one went out before a change.
    if (user != state.externalId || sent.token != state.userToken) {
      if (_inFlightResends++ < _maxInFlightResends) {
        return const StepRetry(
          'the user or token changed in flight; sending again',
          after: Duration.zero,
        );
      }
      return const StepRetry(
        'the user or token keeps changing in flight; backing off',
      );
    }
    state.userTokenRefused = true;
    await _saveState();
    log.warn('The server refused the user token ($code)');
    _notifyUserTokenInvalidated();
    return const StepBlocked('waiting for updateUserToken');
  }

  static const _maxInFlightResends = 3;

  /// Immediate resends after in-flight user or token changes since the last step that did not retry.
  int _inFlightResends = 0;

  void _notifyUserTokenInvalidated() {
    final user = state.externalId!;
    for (final l in List.of(userTokenInvalidatedListeners)) {
      _call('user token listener', () => l(user));
    }
  }

  Future<void> addTags(Map<String, Object> tags) => _whenReady(
    'addTags',
    () async {
      final valid = <String, String>{};
      for (final MapEntry(:key, :value) in tags.entries) {
        final v = value.toString();
        if (!_tagKey.hasMatch(key)) {
          log.error('Tag key "$key" must match ${_tagKey.pattern}; ignored');
        } else if (v.length > 256) {
          log.error('Tag "$key" value is longer than 256 characters; ignored');
        } else {
          valid[key] = v;
        }
      }
      final merged = {...state.tags, ...valid};
      if (merged.length > 50) {
        log.error(
          'A device can have at most 50 tags; ignored ${valid.keys.toList()}',
        );
        return;
      }
      if (_sameMap(merged, state.tags)) return;
      state.tags = merged;
      await _deviceChanged();
    },
  );

  Future<void> removeTags(Iterable<String> keys) =>
      _whenReady('removeTags', () async {
        final next = Map.of(state.tags)
          ..removeWhere((k, _) => keys.contains(k));
        if (next.length == state.tags.length) return;
        state.tags = next;
        await _deviceChanged();
      });

  Map<String, String> get tags => Map.unmodifiable(state.tags);

  Future<void> setLanguage(String language) =>
      _whenReady('setLanguage', () async {
        if (state.languageOverride == language) return;
        state.languageOverride = language;
        await _deviceChanged();
      });

  // Push subscription.

  SPPushSubscriptionState get subscription =>
      SPPushSubscriptionState(_subscriptionSnapshot());

  Future<void> optIn() => _whenReady('optIn', () async {
    final previous = _subscriptionSnapshot();
    if (!state.permission.allowsDisplay) {
      await requestPermission(fallbackToSettings: true);
    }
    if (state.optedOut) {
      state.optedOut = false;
      await _deviceChanged();
    }
    _notifySubscription(previous);
  });

  Future<void> optOut() => _whenReady('optOut', () async {
    if (state.optedOut) return;
    final previous = _subscriptionSnapshot();
    state.optedOut = true;
    await _deviceChanged();
    _notifySubscription(previous);
  });

  // Notifications.

  bool get permission => state.permission.allowsDisplay;

  PermissionStatus get permissionStatus => state.permission;

  Future<bool> requestPermission({
    bool fallbackToSettings = false,
    bool provisional = false,
  }) async {
    if (!_initialized) {
      log.warn('requestPermission called before initialize; ignored');
      return false;
    }
    return await _guard('requestPermission', () async {
          final status = await platform.requestPermission(
            provisional: provisional,
            fallbackToSettings: fallbackToSettings,
          );
          await _setPermission(status);
          return status.allowsDisplay;
        }) ??
        false;
  }

  Future<bool> canRequestPermission() async {
    if (!_initialized) return false;
    return await _guard(
          'canRequestPermission',
          platform.canRequestPermission,
        ) ??
        false;
  }

  Future<void> clearAll() => _native('clearAll', platform.clearAll);

  Future<void> removeNotification(int id) =>
      _native('removeNotification', () => platform.removeNotification(id));

  Future<void> removeGroupedNotifications(String group) => _native(
    'removeGroupedNotifications',
    () => platform.removeGroupedNotifications(group),
  );

  void addClickListener(OnNotificationClickListener listener) {
    clickListeners.add(listener);
    if (clickListeners.length == 1 && _unclaimedClicks.isNotEmpty) {
      final waiting = List.of(_unclaimedClicks);
      _unclaimedClicks.clear();
      waiting.forEach(_dispatchClick);
    }
  }

  // Outcomes.

  Future<void> addOutcome(String name, {double? value}) =>
      _whenReady('addOutcome', () async {
        if (!_outcomeName.hasMatch(name)) {
          log.error(
            'Outcome name "$name" must match ${_outcomeName.pattern}; ignored',
          );
          return;
        }
        await queue.enqueue(
          TrackEvent(name: name, value: value, occurredAt: _clock()),
        );
        inApp.onEvent(name);
      });

  Future<void> addUniqueOutcome(String name) =>
      _whenReady('addUniqueOutcome', () async {
        if (!_outcomeName.hasMatch(name)) {
          log.error(
            'Outcome name "$name" must match ${_outcomeName.pattern}; ignored',
          );
          return;
        }
        inApp.onEvent(name);
        if (!uniqueOutcomes.claim(name, _clock())) {
          log.debug(
            'Unique outcome $name already sent in this attribution window',
          );
          return;
        }
        await store.write(UniqueOutcomes.storageKey, uniqueOutcomes.encode());
        await queue.enqueue(TrackEvent(name: name, occurredAt: _clock()));
      });

  // Native events.

  void _onNativeEvent(NativeEvent e) {
    unawaited(
      _guard('native event', () async {
        switch (e) {
          case TokenEvent(:final token):
            if (token == state.token) return;
            final previous = _subscriptionSnapshot();
            state.token = token;
            log.info('Push token received: ${log.token(token)}');
            await _deviceChanged();
            _notifySubscription(previous);
            queue.kick();
          case PermissionEvent(:final permission):
            await _setPermission(permission);
          case ForegroundEvent(:final handle, :final payload):
            await _onForeground(handle, notificationJson(payload));
          case ReceivedEvent(:final payload):
            final n = parsePayload(payload);
            for (final l in List.of(receivedListeners)) {
              _call('received listener', () => l(n));
            }
          case ClickEvent(:final payload, :final actionId):
            await _onClick(notificationJson(payload), actionId);
        }
      }),
    );
  }

  /// The id of the will-display event being dispatched, and whether a listener held it back.
  String? _displaying;
  bool _displayPrevented = false;

  /// Native handles of foreground notifications a listener held back, by notification id.
  final _held = <String, String>{};

  Future<void> _onForeground(String handle, Map<String, dynamic> json) async {
    final id = json['notificationId'] as String? ?? handle;
    final event = SPNotificationWillDisplayEvent({
      'notification': {...json, 'notificationId': id},
    });
    _displaying = id;
    _displayPrevented = false;
    for (final l in List.of(foregroundListeners)) {
      _call('foreground listener', () => l(event));
    }
    final prevented = _displayPrevented;
    _displaying = null;
    if (prevented) _held[id] = handle;
    await platform.completeForegroundDisplay(handle, display: !prevented);
  }

  /// Holds back the foreground notification [notificationId]. Works only from a will-display
  /// listener, while the SDK waits for its answer.
  void preventDefault(String notificationId) {
    if (notificationId == _displaying) _displayPrevented = true;
  }

  /// Shows a foreground notification that [preventDefault] held back.
  Future<void> displayNotification(String notificationId) async {
    final handle = _held.remove(notificationId);
    if (handle == null) return;
    await _native('display', () => platform.displayNotification(handle));
  }

  Future<void> _onClick(Map<String, dynamic> json, String? actionId) async {
    final n = SPNotification(json);
    final id = n.notificationId;
    if (id.isNotEmpty && opened.claim(id)) {
      await store.write(OpenedNotifications.storageKey, opened.encode());
      await queue.enqueue(ReportOpen(notificationId: id, openedAt: _clock()));
    }
    final button = n.buttons?.where((b) => b.id == actionId).firstOrNull;
    final event = SPNotificationClickEvent({
      'notification': json,
      'result': {'action_id': actionId, 'url': button?.url ?? n.launchUrl},
    });
    if (clickListeners.isEmpty) {
      _unclaimedClicks.add(event);
    } else {
      _dispatchClick(event);
    }
  }

  void _dispatchClick(SPNotificationClickEvent event) {
    for (final l in List.of(clickListeners)) {
      _call('click listener', () => l(event));
    }
  }

  // Queue steps. Each server call happens here and only here.

  Future<StepResult> _runStep(Operation op) async {
    final r = await _step(op);
    if (r is! StepRetry) _inFlightResends = 0;
    return r;
  }

  Future<StepResult> _step(Operation op) async {
    final api = _api;
    if (api == null) return const StepBlocked('not initialized');
    switch (op) {
      case SyncDevice():
        return _syncDevice(api);
      case ReportOpen(:final notificationId, :final openedAt):
        final (id, wait) = await _ensureDevice(api);
        if (wait != null) return wait;
        final sent = _credentials;
        final r = await api.reportOpened(
          deviceId: id,
          notificationId: notificationId,
          openedAt: openedAt,
          userToken: sent.token,
        );
        // Opens need no user token, so a refused one is dropped from the open, not the open itself.
        if (r is ApiUserTokenRefused && sent.token != null) {
          await _userTokenRefused(sent, r.code);
          return const StepRetry(
            'user token refused; sending the open without it',
            after: Duration.zero,
          );
        }
        return _eventResult(r, 'open');
      case StartSession(:final clientSessionId, :final previousSessionSeconds):
        return _userEvent(
          api,
          'sessions',
          (id, token) => api.startSession(
            deviceId: id,
            clientSessionId: clientSessionId,
            previousSessionSeconds: previousSessionSeconds,
            userToken: token,
          ),
        );
      case TrackEvent(:final name, :final value, :final occurredAt):
        return _userEvent(
          api,
          'custom events',
          (id, token) => api.customEvent(
            deviceId: id,
            name: name,
            value: value,
            occurredAt: occurredAt,
            userToken: token,
          ),
        );
      case InAppEvent(
        :final messageId,
        :final type,
        :final buttonId,
        :final occurredAt,
      ):
        return _userEvent(
          api,
          'in-app events',
          (id, token) => api.inAppEvent(
            deviceId: id,
            messageId: messageId,
            type: type.name,
            buttonId: buttonId,
            occurredAt: occurredAt,
            userToken: token,
          ),
        );
    }
  }

  /// A request the server judges against the device's user. It waits while that user's token is
  /// refused. A refusal while the server's device row is still bound to someone else (a login,
  /// switch or logout queued behind this request) syncs the current user first and sends again.
  Future<StepResult> _userEvent(
    SignalpostApi api,
    String what,
    Future<ApiResult> Function(String deviceId, String? userToken) send,
  ) async {
    if (_waitingForUserToken) {
      return const StepBlocked('waiting for updateUserToken');
    }
    final (id, wait) = await _ensureDevice(api);
    if (wait != null) return wait;
    final sent = _credentials;
    final r = await send(id, sent.token);
    if (r is! ApiUserTokenRefused) return _eventResult(r, what);
    if (!state.userSynced) {
      final synced = await _syncDevice(api);
      if (synced is! StepDone) return synced;
      return const StepRetry(
        'synced the current user; sending again',
        after: Duration.zero,
      );
    }
    return _userTokenRefused(sent, r.code);
  }

  /// Events need a device id. Registers first when there is none, so an event never waits on a
  /// sync that sits behind it in the queue.
  Future<(String, StepResult?)> _ensureDevice(SignalpostApi api) async {
    if (state.deviceId == null) {
      final r = await _syncDevice(api);
      if (r is! StepDone) return ('', r);
    }
    final id = state.deviceId;
    if (id == null) return ('', const StepBlocked('no device registered yet'));
    return (id, null);
  }

  /// Registers without a token when there is none yet (iOS before permission), so in-app messages
  /// work from the first launch; the token goes up later on the same device id. The server keeps
  /// such a device inactive, so it gets no push until then.
  Future<StepResult> _syncDevice(SignalpostApi api) async {
    final body = state.body(sdkVersion);
    final id = state.deviceId;
    if (id != null && _sameJson(state.synced, body)) return const StepDone();
    if (_waitingForUserToken) {
      return const StepBlocked('waiting for updateUserToken');
    }
    final previous = _subscriptionSnapshot();
    final sent = _credentials;
    var registered = id == null;
    var r = registered
        ? await api.registerDevice({
            ...body,
            ...state.registration(),
          }, userToken: sent.token)
        : await api.updateDevice(id, body, userToken: sent.token);
    if (r is ApiNotFound && id != null) {
      log.info('Device $id is gone on the server; registering again');
      registered = true;
      r = await api.registerDevice({
        ...body,
        ...state.registration(),
      }, userToken: sent.token);
    }
    if (r is ApiUserTokenRefused) return _userTokenRefused(sent, r.code);
    if (r is! ApiOk) return _failure(r);
    final newId = r.body['id'] as String?;
    if (newId != null) state.deviceId = newId;
    if (registered) state.legacyClaimed = true;
    // The server joined this install to an imported device, on registration or when a PATCH brought
    // the token of one.
    if (r.body['joined_import'] == true) state.adoptImported(r.body);
    if (body.containsKey('external_user_id') &&
        body['external_user_id'] == null &&
        state.externalId == null) {
      state.logoutPending = false;
    }
    state.synced = state.body(sdkVersion);
    await _saveState();
    _publishReceiptTarget();
    _notifySubscription(previous);
    if (newId != id) {
      _notifyUser();
      unawaited(_guard('in-app fetch', inApp.onDeviceRegistered));
    }
    return const StepDone();
  }

  StepResult _eventResult(ApiResult r, String what) => switch (r) {
    ApiOk() => const StepDone(),
    ApiNotFound() => StepDrop('server does not support $what (404)'),
    _ => _failure(r),
  };

  StepResult _failure(ApiResult r) => switch (r) {
    ApiOk() => const StepDone(),
    ApiRetry(:final reason, :final retryAfter) => StepRetry(
      reason,
      after: retryAfter,
    ),
    ApiUnauthorized(:final status) => StepRetry(
      'client key rejected ($status); check the key in initialize',
      after: queue.maxBackoff,
    ),
    ApiUserTokenRefused(:final code) => StepRetry(
      'user token refused ($code) on a request sent without one',
      after: queue.maxBackoff,
    ),
    ApiRejected(:final status, :final body) => StepDrop(
      'server rejected it ($status): $body',
    ),
    ApiNotFound() => const StepDrop('not found (404)'),
  };

  // In-app messages.

  Future<InAppFetchResult> _fetchInApp(String? etag) async {
    final api = _api;
    if (api == null || !_mayContactServer) {
      return const InAppFetchFailed('not initialized or no consent');
    }
    final id = state.deviceId;
    if (id == null) return const InAppNoDevice();
    if (_waitingForUserToken) {
      return const InAppFetchFailed('waiting for updateUserToken');
    }
    final sent = _credentials;
    final r = await api.inAppMessages(
      deviceId: id,
      etag: etag,
      userToken: sent.token,
    );
    // While the device row is still bound to the previous user the refusal says nothing about this
    // user's token; the next fetch, after the sync, asks again.
    if (r is InAppUserTokenRefused && state.userSynced) {
      await _userTokenRefused(sent, r.code);
    }
    return r;
  }

  Future<void> _setInAppTags(Map<String, String?> tags) async {
    final set = {
      for (final MapEntry(:key, :value) in tags.entries) key: ?value,
    };
    final removed = [
      for (final MapEntry(:key, :value) in tags.entries)
        if (value == null) key,
    ];
    if (set.isNotEmpty) await addTags(set);
    if (removed.isNotEmpty) await removeTags(removed);
  }

  // Helpers.

  Future<void> _deviceChanged() async {
    await _saveState();
    await queue.enqueue(const SyncDevice());
  }

  Future<void> _setPermission(PermissionStatus status) async {
    if (status == state.permission) return;
    final previous = _subscriptionSnapshot();
    final wasGranted = state.permission.allowsDisplay;
    state.permission = status;
    await _deviceChanged();
    if (wasGranted != status.allowsDisplay) {
      for (final o in List.of(permissionObservers)) {
        _call('permission observer', () => o(status.allowsDisplay));
      }
    }
    _notifySubscription(previous);
  }

  Future<void> _refreshPermission() async {
    await _setPermission(await platform.getPermission());
  }

  Map<String, dynamic> _subscriptionSnapshot() => {
    'id': state.deviceId,
    'token': state.token,
    'optedIn': state.optedIn,
  };

  void _notifySubscription(Map<String, dynamic> previous) {
    final current = _subscriptionSnapshot();
    if (_sameJson(current, previous)) return;
    final change = SPPushSubscriptionChangedState({
      'previous': previous,
      'current': current,
    });
    for (final o in List.of(subscriptionObservers)) {
      _call('subscription observer', () => o(change));
    }
  }

  Map<String, dynamic>? _lastUser;

  void _notifyUser() {
    final current = {
      'signalpostId': state.deviceId,
      'externalId': state.externalId,
    };
    if (_sameJson(current, _lastUser)) return;
    _lastUser = current;
    final change = SPUserChangedState({'current': current});
    for (final o in List.of(userObservers)) {
      _call('user observer', () => o(change));
    }
  }

  Future<void> _saveState() =>
      store.write(DeviceState.storageKey, state.encode());

  /// Runs [call] now when initialized, else after initialize. Never throws.
  Future<void> _whenReady(String name, Future<void> Function() call) {
    if (_initialized) return _guard(name, call);
    log.info('$name called before initialize; it will run after initialize');
    _beforeInit.add(call);
    return Future.value();
  }

  Future<void> _native(String name, Future<void> Function() call) async {
    if (!_initialized) {
      log.warn('$name called before initialize; ignored');
      return;
    }
    await _guard(name, call);
  }

  Future<T?> _guard<T>(String name, Future<T> Function() call) async {
    try {
      return await call();
    } on Object catch (e, st) {
      log.error('$name failed: $e');
      log.verbose('$st');
      return null;
    }
  }

  void _call(String name, void Function() call) {
    try {
      call();
    } on Object catch (e) {
      log.error('$name threw: $e');
    }
  }

  String _uuid() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-${h.substring(20)}';
  }
}

typedef _Credentials = ({String? user, String? token});

bool _sameMap(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

bool _sameJson(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && _sameJson(a[k], b[k]));
  }
  return a == b;
}
