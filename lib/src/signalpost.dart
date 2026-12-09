import 'package:flutter/widgets.dart';

import 'core/engine.dart';
import 'core/log.dart';
import 'core/state.dart';
import 'core/storage.dart';
import 'inapp/events.dart';
import 'inapp/overlay.dart';
import 'notifications/events.dart';
import 'notifications/payload.dart';
import 'platform/method_channel_platform.dart';
import 'platform/platform.dart';

/// Entry point of the SDK. Every member is static and safe to call before [initialize]: calls that
/// change state wait for initialize, and the rest return defaults and log.
///
/// ```dart
/// await Signalpost.initialize(appId: 'hrms', clientKey: 'pk_...', apiUrl: 'https://push.example.com');
/// await Signalpost.Notifications.requestPermission(fallbackToSettings: true);
/// await Signalpost.login('emp_1042');
/// ```
abstract final class Signalpost {
  static SignalpostEngine? _engine;
  static final _log = Log();
  static _Lifecycle? _lifecycle;

  static SignalpostEngine get _e => _engine ??= SignalpostEngine(
    platform: MethodChannelPlatform(),
    store: SharedPreferencesStore(),
    log: _log,
  );

  /// Replaces the engine, for tests of code that calls the static API.
  @visibleForTesting
  static set engine(SignalpostEngine? engine) => _engine = engine;

  static const Debug = SignalpostDebug._();
  static const Notifications = SignalpostNotifications._();
  static const User = SignalpostUser._();
  static const Session = SignalpostSession._();
  static const InAppMessages = SignalpostInAppMessages._();

  /// Starts the SDK. Call once, early in `main`, after `WidgetsFlutterBinding.ensureInitialized()`.
  /// [clientKey] must be a client key (`pk_...`); never put a server key in an app.
  static Future<void> initialize({
    required String appId,
    required String clientKey,
    required String apiUrl,
  }) async {
    WidgetsFlutterBinding.ensureInitialized();
    _lifecycle ??= _Lifecycle(() => _e)..attach();
    if (_e.inApp.surface is! OverlaySurface) {
      _e.inApp.surface = OverlaySurface();
    }
    await _e.initialize(appId: appId, clientKey: clientKey, apiUrl: apiUrl);
  }

  /// When true, nothing is sent to the server until [consentGiven] is called with true.
  /// Call before [initialize].
  static void consentRequired(bool required) => _e.setConsentRequired(required);

  /// Records the user's privacy consent. Remembered across launches.
  static void consentGiven(bool given) => _e.setConsentGiven(given);

  /// Links this device to your user id (1 to 128 characters). With identity verification on, pass
  /// the [userToken] your backend minted for this user. Logging in as another user drops the
  /// previous user's token.
  static Future<void> login(String externalId, {String? userToken}) =>
      _e.login(externalId, userToken: userToken);

  /// Removes the user id and its token from this device. Tags stay on the device.
  static Future<void> logout() => _e.logout();

  /// Replaces the logged-in user's identity verification token, for example after
  /// [addUserTokenInvalidatedListener] fired. Requests held for a refused token are sent again.
  static Future<void> updateUserToken(String token) =>
      _e.updateUserToken(token);

  /// Called with the external id when the server refuses that user's token (missing, invalid or
  /// expired), once per refused token. Ask your backend for a new token and pass it to
  /// [updateUserToken]; until then the user's requests wait on the device. A listener added while
  /// a refusal is outstanding is called right away.
  static void addUserTokenInvalidatedListener(
    void Function(String externalId) listener,
  ) => _e.addUserTokenInvalidatedListener(listener);

  static void removeUserTokenInvalidatedListener(
    void Function(String externalId) listener,
  ) => _e.userTokenInvalidatedListeners.remove(listener);
}

class SignalpostDebug {
  const SignalpostDebug._();

  /// Sets how much the SDK prints. Push tokens appear only at [LogLevel.debug] and above.
  void setLogLevel(LogLevel level) => Signalpost._log.level = level;
}

class SignalpostNotifications {
  const SignalpostNotifications._();

  /// Whether the app may show notifications (granted or provisional).
  bool get permission => Signalpost._e.permission;

  /// The permission in detail.
  PermissionStatus get permissionStatus => Signalpost._e.permissionStatus;

  /// Shows the system prompt. With [fallbackToSettings], opens the app's notification settings
  /// when the prompt can no longer be shown. [provisional] asks for quiet delivery on iOS.
  Future<bool> requestPermission({
    bool fallbackToSettings = false,
    bool provisional = false,
  }) => Signalpost._e.requestPermission(
    fallbackToSettings: fallbackToSettings,
    provisional: provisional,
  );

  /// Whether the system prompt can still be shown.
  Future<bool> canRequestPermission() => Signalpost._e.canRequestPermission();

  void addPermissionObserver(void Function(bool granted) observer) =>
      Signalpost._e.permissionObservers.add(observer);

  void removePermissionObserver(void Function(bool granted) observer) =>
      Signalpost._e.permissionObservers.remove(observer);

  /// Called when the user taps a notification or one of its buttons. A tap that launched the app
  /// is held until the first click listener is added.
  void addClickListener(void Function(NotificationClickEvent event) listener) =>
      Signalpost._e.addClickListener(listener);

  void removeClickListener(
    void Function(NotificationClickEvent event) listener,
  ) => Signalpost._e.clickListeners.remove(listener);

  /// Called before a notification is shown while the app is in the foreground.
  void addForegroundWillDisplayListener(
    void Function(NotificationWillDisplayEvent event) listener,
  ) => Signalpost._e.foregroundListeners.add(listener);

  void removeForegroundWillDisplayListener(
    void Function(NotificationWillDisplayEvent event) listener,
  ) => Signalpost._e.foregroundListeners.remove(listener);

  /// Called when a push reaches the app in the background, including silent pushes.
  void addReceivedListener(
    void Function(SignalpostNotification notification) listener,
  ) => Signalpost._e.receivedListeners.add(listener);

  void removeReceivedListener(
    void Function(SignalpostNotification notification) listener,
  ) => Signalpost._e.receivedListeners.remove(listener);

  /// Removes every notification this app has shown. On iOS this also clears the badge.
  Future<void> clearAll() => Signalpost._e.clearAll();

  /// Android only: removes one notification by its Android notification id.
  Future<void> removeNotification(int id) =>
      Signalpost._e.removeNotification(id);

  /// Android only: removes the notifications of one group.
  Future<void> removeGroupedNotifications(String group) =>
      Signalpost._e.removeGroupedNotifications(group);
}

class SignalpostUser {
  const SignalpostUser._();

  SignalpostPushSubscription get pushSubscription =>
      const SignalpostPushSubscription._();

  Future<void> addTag(String key, Object value) =>
      Signalpost._e.addTags({key: value});

  /// Adds or replaces tags. Keys match `^[a-z][a-z0-9_]{0,63}$`, values are at most 256 characters,
  /// and a device holds at most 50 tags. Rapid calls are sent as one update.
  Future<void> addTags(Map<String, Object> tags) => Signalpost._e.addTags(tags);

  Future<void> removeTag(String key) => Signalpost._e.removeTags([key]);

  Future<void> removeTags(List<String> keys) => Signalpost._e.removeTags(keys);

  /// The tags on this device, as the SDK last set them.
  Future<Map<String, String>> getTags() async => Signalpost._e.tags;

  /// Overrides the device language (BCP-47, such as `en` or `en-GB`) used for targeting.
  Future<void> setLanguage(String language) =>
      Signalpost._e.setLanguage(language);

  /// The id passed to [Signalpost.login], or null.
  String? getExternalId() => Signalpost._e.externalId;

  void addObserver(void Function(UserChangedState state) observer) =>
      Signalpost._e.userObservers.add(observer);

  void removeObserver(void Function(UserChangedState state) observer) =>
      Signalpost._e.userObservers.remove(observer);
}

class SignalpostPushSubscription {
  const SignalpostPushSubscription._();

  /// The Signalpost device id, once the server has registered this device.
  String? get id => Signalpost._e.subscription.id;

  /// The APNs (iOS) or FCM (Android) token.
  String? get token => Signalpost._e.subscription.token;

  /// True when notifications are allowed, the user has not opted out, and a token exists.
  bool get optedIn => Signalpost._e.subscription.optedIn;

  /// Turns pushes back on. Asks for permission first when it is missing.
  Future<void> optIn() => Signalpost._e.optIn();

  /// Stops pushes to this device without touching the system permission. The device keeps its id,
  /// tags and user id on the server (`push_enabled: false`) until [optIn].
  Future<void> optOut() => Signalpost._e.optOut();

  void addObserver(
    void Function(PushSubscriptionChangedState state) observer,
  ) => Signalpost._e.subscriptionObservers.add(observer);

  void removeObserver(
    void Function(PushSubscriptionChangedState state) observer,
  ) => Signalpost._e.subscriptionObservers.remove(observer);
}

class SignalpostSession {
  const SignalpostSession._();

  /// Records an outcome. The server credits it to a notification opened or received in the last 24 hours.
  Future<void> addOutcome(String name) => Signalpost._e.addOutcome(name);

  /// Records an outcome at most once per 24 hour attribution window on this device.
  Future<void> addUniqueOutcome(String name) =>
      Signalpost._e.addUniqueOutcome(name);

  /// Records an outcome with a number, such as a purchase amount.
  Future<void> addOutcomeWithValue(String name, double value) =>
      Signalpost._e.addOutcome(name, value: value);
}

class SignalpostInAppMessages {
  const SignalpostInAppMessages._();

  /// Sets a trigger on this device. Messages with a custom trigger on [key] compare against
  /// [value], a String, num or bool. Triggers live only in memory on the device.
  void addTrigger(String key, Object value) =>
      Signalpost._e.inApp.addTrigger(key, value);

  void addTriggers(Map<String, Object> triggers) =>
      Signalpost._e.inApp.addTriggers(triggers);

  void removeTrigger(String key) => Signalpost._e.inApp.removeTrigger(key);

  void removeTriggers(List<String> keys) =>
      Signalpost._e.inApp.removeTriggers(keys);

  void clearTriggers() => Signalpost._e.inApp.clearTriggers();

  /// The triggers set on this device.
  Map<String, Object> get triggers => Signalpost._e.inApp.triggers;

  /// While true no new message shows; triggers are still recorded. A message already on screen
  /// stays. Setting it back to false checks again right away.
  bool get paused => Signalpost._e.inApp.paused;
  set paused(bool value) => Signalpost._e.inApp.paused = value;

  /// Called when the user taps a button or the image. The SDK runs the action too; route
  /// [InAppMessageClickEvent.url] here for a deep link.
  void addClickListener(void Function(InAppMessageClickEvent event) listener) =>
      Signalpost._e.inApp.clickListeners.add(listener);

  void removeClickListener(
    void Function(InAppMessageClickEvent event) listener,
  ) => Signalpost._e.inApp.clickListeners.remove(listener);

  /// Called around each message's time on screen: will and did display, will and did dismiss.
  void addLifecycleListener(InAppLifecycleListener listener) =>
      Signalpost._e.inApp.lifecycleListeners.add(listener);

  void removeLifecycleListener(InAppLifecycleListener listener) =>
      Signalpost._e.inApp.lifecycleListeners.remove(listener);
}

class _Lifecycle with WidgetsBindingObserver {
  _Lifecycle(this._engine);

  final SignalpostEngine Function() _engine;

  void attach() => WidgetsBinding.instance.addObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _engine().onForeground();
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        _engine().onBackground();
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }
}
