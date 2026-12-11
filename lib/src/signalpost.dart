// ignore_for_file: non_constant_identifier_names

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'core/engine.dart';
import 'core/log.dart';
import 'core/state.dart';
import 'core/storage.dart';
import 'defines.dart';
import 'inapp/events.dart';
import 'inapp/overlay.dart';
import 'notifications/notification.dart';
import 'platform/method_channel_platform.dart';
import 'platform/platform.dart';

/// Entry point of the SDK. Every member is static and safe to call before [initialize]: calls that
/// change state wait for initialize, and the rest return defaults and log.
///
/// ```dart
/// await Signalpost.initialize('hrms', clientKey: 'pk_...');
/// await Signalpost.Notifications.requestPermission(true);
/// await Signalpost.login('emp_1042');
/// ```
abstract final class Signalpost {
  static SignalpostEngine? _engine;
  static _Lifecycle? _lifecycle;

  static SignalpostEngine get _e => _engine ??= SignalpostEngine(
    platform: MethodChannelPlatform(),
    store: SharedPreferencesStore(),
    log: Log(),
  );

  /// Replaces the engine, for tests of code that calls the static API.
  @visibleForTesting
  static set engine(SignalpostEngine? engine) => _engine = engine;

  static const defaultApiUrl = 'https://signalpost.get-licensed.co.uk';

  static const Debug = SignalpostDebug._();
  static const User = SignalpostUser._();
  static const Notifications = SignalpostNotifications._();
  static const Session = SignalpostSession._();
  static const Location = SignalpostLocation._();
  static const InAppMessages = SignalpostInAppMessages._();
  static const LiveActivities = SignalpostLiveActivities._();

  /// Starts the SDK. Call once, early in `main`. [clientKey] must be a client key (`pk_...`); never
  /// put a server key in an app. [apiUrl] is your Signalpost server.
  static Future<void> initialize(
    String appId, {
    required String clientKey,
    String apiUrl = defaultApiUrl,
  }) async {
    WidgetsFlutterBinding.ensureInitialized();
    _lifecycle ??= _Lifecycle(() => _e)..attach();
    if (_e.inApp.surface is! OverlaySurface) {
      _e.inApp.surface = OverlaySurface();
    }
    await _e.initialize(appId: appId, clientKey: clientKey, apiUrl: apiUrl);
  }

  /// Links this device to your user id (1 to 128 characters). With identity verification on, pass
  /// the [userToken] your backend minted for this user. Logging in as another user drops the
  /// previous user's token.
  static Future<void> login(String externalId, {String? userToken}) =>
      _e.login(externalId, userToken: userToken);

  /// Same as `login(externalId, userToken: jwt)`.
  @Deprecated('Use login(externalId, userToken: jwt)')
  static Future<void> loginWithJWT(String externalId, String jwt) =>
      _e.login(externalId, userToken: jwt);

  /// Removes the user id and its token from this device. Tags stay on the device.
  static Future<void> logout() => _e.logout();

  /// Records the user's privacy consent. Remembered across launches.
  static Future<void> consentGiven(bool granted) async =>
      _e.setConsentGiven(granted);

  /// When true, nothing is sent to the server until [consentGiven] is called with true.
  /// Call before [initialize].
  static Future<void> consentRequired(bool require) async =>
      _e.setConsentRequired(require);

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

  /// Sets how much the SDK prints. Push tokens appear in full only at [SPLogLevel.debug] and above.
  Future<void> setLogLevel(SPLogLevel logLevel) async =>
      Signalpost._e.log.level = logLevel;

  /// Unsupported: Signalpost never shows log messages as alerts.
  Future<void> setAlertLevel(SPLogLevel visualLevel) async =>
      Signalpost._e.log.unsupported('Debug.setAlertLevel');
}

class SignalpostUser {
  const SignalpostUser._();

  SignalpostPushSubscription get pushSubscription =>
      const SignalpostPushSubscription._();

  /// Overrides the device language (BCP-47, such as `en` or `en-GB`) used for targeting.
  Future<void> setLanguage(String language) =>
      Signalpost._e.setLanguage(language);

  /// Unsupported: Signalpost users have one id, the external id given to [Signalpost.login].
  Future<void> addAlias(String alias, dynamic id) async =>
      Signalpost._e.log.unsupported('User.addAlias');

  /// Unsupported: Signalpost users have one id, the external id given to [Signalpost.login].
  Future<void> addAliases(Map<String, dynamic> aliases) async =>
      Signalpost._e.log.unsupported('User.addAliases');

  /// Unsupported: Signalpost users have one id, the external id given to [Signalpost.login].
  Future<void> removeAlias(String label) async =>
      Signalpost._e.log.unsupported('User.removeAlias');

  /// Unsupported: Signalpost users have one id, the external id given to [Signalpost.login].
  Future<void> removeAliases(List<String> aliases) async =>
      Signalpost._e.log.unsupported('User.removeAliases');

  /// Adds or replaces one tag. The value is stored as its `toString()`.
  Future<void> addTagWithKey(String key, dynamic value) =>
      addTags({key: value});

  /// Adds or replaces tags; values are stored as their `toString()`. Keys match
  /// `^[a-z][a-z0-9_]{0,63}$`, values are at most 256 characters, and a device holds at most 50
  /// tags. Rapid calls are sent as one update.
  Future<void> addTags(Map<String, dynamic> tags) => Signalpost._e.addTags({
    for (final MapEntry(:key, :value) in tags.entries) key: value.toString(),
  });

  Future<void> removeTag(String key) => Signalpost._e.removeTags([key]);

  Future<void> removeTags(List<String> tags) => Signalpost._e.removeTags(tags);

  /// The tags on this device, as the SDK last set them.
  Future<Map<String, String>> getTags() async => Signalpost._e.tags;

  /// Unsupported: Signalpost sends push only.
  Future<void> addEmail(String email) async =>
      Signalpost._e.log.unsupported('User.addEmail');

  /// Unsupported: Signalpost sends push only.
  Future<void> removeEmail(String email) async =>
      Signalpost._e.log.unsupported('User.removeEmail');

  /// Unsupported: Signalpost sends push only.
  Future<void> addSms(String smsNumber) async =>
      Signalpost._e.log.unsupported('User.addSms');

  /// Unsupported: Signalpost sends push only.
  Future<void> removeSms(String smsNumber) async =>
      Signalpost._e.log.unsupported('User.removeSms');

  /// The id passed to [Signalpost.login], or null.
  Future<String?> getExternalId() async => Signalpost._e.externalId;

  /// The Signalpost device id, once the server has registered this device. The same as
  /// `pushSubscription.id`.
  Future<String?> getSignalpostId() async => Signalpost._e.subscription.id;

  /// Records a custom event, the same as [SignalpostSession.addOutcome]. The name must match
  /// `^[a-z0-9_.-]{1,64}$`. Signalpost does not store event [properties]; they are dropped with a
  /// warning.
  Future<void> trackEvent(
    String name, [
    Map<String, dynamic>? properties,
  ]) async {
    if (properties != null && properties.isNotEmpty) {
      Signalpost._e.log.unsupported('User.trackEvent properties');
    }
    await Signalpost._e.addOutcome(name);
  }

  /// Called when the external id or the Signalpost id changes.
  void addObserver(OnUserChangeObserver observer) =>
      Signalpost._e.userObservers.add(observer);

  void removeObserver(OnUserChangeObserver observer) =>
      Signalpost._e.userObservers.remove(observer);
}

class SignalpostPushSubscription {
  const SignalpostPushSubscription._();

  /// The Signalpost device id, once the server has registered this device. Send this to your
  /// backend to target the device.
  String? get id => Signalpost._e.subscription.id;

  /// The APNs (iOS) or FCM (Android) token.
  String? get token => Signalpost._e.subscription.token;

  /// True when notifications are allowed, the user has not opted out, and a token exists.
  bool? get optedIn => Signalpost._e.subscription.optedIn;

  /// Turns pushes back on. Asks for permission first when it is missing.
  Future<void> optIn() => Signalpost._e.optIn();

  /// Stops pushes to this device without touching the system permission. The device keeps its id,
  /// tags and user id on the server (`push_enabled: false`) until [optIn].
  Future<void> optOut() => Signalpost._e.optOut();

  /// Called with the previous and current state when the device id, token or opt-in changes.
  void addObserver(OnPushSubscriptionChangeObserver observer) =>
      Signalpost._e.subscriptionObservers.add(observer);

  void removeObserver(OnPushSubscriptionChangeObserver observer) =>
      Signalpost._e.subscriptionObservers.remove(observer);
}

class SignalpostNotifications {
  const SignalpostNotifications._();

  /// Whether the app may show notifications (granted or provisional).
  bool get permission => Signalpost._e.permission;

  /// The permission in detail.
  Future<SPNotificationPermission> permissionNative() async =>
      switch (Signalpost._e.permissionStatus) {
        PermissionStatus.granted => SPNotificationPermission.authorized,
        PermissionStatus.denied => SPNotificationPermission.denied,
        PermissionStatus.provisional => SPNotificationPermission.provisional,
        PermissionStatus.notDetermined =>
          SPNotificationPermission.notDetermined,
      };

  /// Whether the system prompt can still be shown.
  Future<bool> canRequest() => Signalpost._e.canRequestPermission();

  /// Android only: removes one notification by its [SPNotification.androidNotificationId].
  Future<void> removeNotification(int notificationId) =>
      Signalpost._e.removeNotification(notificationId);

  /// Android only: removes the notifications of one [SPNotification.groupKey].
  Future<void> removeGroupedNotifications(String notificationGroup) =>
      Signalpost._e.removeGroupedNotifications(notificationGroup);

  /// Removes every notification this app has shown. On iOS this also clears the badge.
  Future<void> clearAll() => Signalpost._e.clearAll();

  /// Shows the system prompt. With [fallbackToSettings], opens the app's notification settings
  /// when the prompt can no longer be shown.
  Future<bool> requestPermission(bool fallbackToSettings) =>
      Signalpost._e.requestPermission(fallbackToSettings: fallbackToSettings);

  /// iOS only: asks for quiet (provisional) delivery without a prompt. False on Android.
  Future<bool> registerForProvisionalAuthorization(
    bool fallbackToSettings,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return false;
    return Signalpost._e.requestPermission(
      fallbackToSettings: fallbackToSettings,
      provisional: true,
    );
  }

  /// Called when the permission changes, for example in the system settings.
  void addPermissionObserver(OnNotificationPermissionChangeObserver observer) =>
      Signalpost._e.permissionObservers.add(observer);

  void removePermissionObserver(
    OnNotificationPermissionChangeObserver observer,
  ) => Signalpost._e.permissionObservers.remove(observer);

  /// Called before a notification is shown while the app is in the foreground.
  void addForegroundWillDisplayListener(
    OnNotificationWillDisplayListener listener,
  ) => Signalpost._e.foregroundListeners.add(listener);

  void removeForegroundWillDisplayListener(
    OnNotificationWillDisplayListener listener,
  ) => Signalpost._e.foregroundListeners.remove(listener);

  /// Holds back the foreground notification [notificationId]. Call it from a will-display
  /// listener; the same as [SPNotificationWillDisplayEvent.preventDefault].
  void preventDefault(String notificationId) =>
      Signalpost._e.preventDefault(notificationId);

  /// Shows a foreground notification that [preventDefault] held back; the same as
  /// `notification.display()`.
  void displayNotification(String notificationId) =>
      Signalpost._e.displayNotification(notificationId);

  /// Called when the user taps a notification or one of its buttons. A tap that launched the app
  /// is held until the first click listener is added.
  void addClickListener(OnNotificationClickListener listener) =>
      Signalpost._e.addClickListener(listener);

  void removeClickListener(OnNotificationClickListener listener) =>
      Signalpost._e.clickListeners.remove(listener);

  /// Signalpost only: called when a push reaches the app in the background, including silent
  /// pushes.
  void addReceivedListener(
    void Function(SPNotification notification) listener,
  ) => Signalpost._e.receivedListeners.add(listener);

  void removeReceivedListener(
    void Function(SPNotification notification) listener,
  ) => Signalpost._e.receivedListeners.remove(listener);
}

class SignalpostSession {
  const SignalpostSession._();

  /// Records an outcome. The server credits it to a notification opened or received in the last
  /// 24 hours. The name must match `^[a-z0-9_.-]{1,64}$`.
  Future<void> addOutcome(String name) => Signalpost._e.addOutcome(name);

  /// Records an outcome at most once per 24 hour attribution window on this device.
  Future<void> addUniqueOutcome(String name) =>
      Signalpost._e.addUniqueOutcome(name);

  /// Records an outcome with a number, such as a purchase amount.
  Future<void> addOutcomeWithValue(String name, double value) =>
      Signalpost._e.addOutcome(name, value: value);
}

/// Unsupported: Signalpost does not collect location. Every member does nothing.
class SignalpostLocation {
  const SignalpostLocation._();

  Future<void> requestPermission() async =>
      Signalpost._e.log.unsupported('Location.requestPermission');

  Future<void> setShared(bool shared) async =>
      Signalpost._e.log.unsupported('Location.setShared');

  /// Always false.
  Future<bool> isShared() async {
    Signalpost._e.log.unsupported('Location.isShared');
    return false;
  }
}

class SignalpostInAppMessages {
  const SignalpostInAppMessages._();

  /// Sets a trigger on this device. Messages with a custom trigger on [key] compare against
  /// [value]; a numeric comparison parses it as a number. Triggers live only in memory.
  Future<void> addTrigger(String key, String value) async =>
      Signalpost._e.inApp.addTrigger(key, value);

  Future<void> addTriggers(Map<String, String> triggers) async =>
      Signalpost._e.inApp.addTriggers(triggers);

  Future<void> removeTrigger(String key) async =>
      Signalpost._e.inApp.removeTrigger(key);

  Future<void> removeTriggers(List<String> keys) async =>
      Signalpost._e.inApp.removeTriggers(keys);

  Future<void> clearTriggers() async => Signalpost._e.inApp.clearTriggers();

  /// While paused no new message shows; triggers are still recorded. A message already on screen
  /// stays. Unpausing checks again right away.
  Future<void> paused(bool pause) async => Signalpost._e.inApp.paused = pause;

  Future<bool> arePaused() async => Signalpost._e.inApp.paused;

  /// Called when the user taps a button or the image. The SDK runs the action too.
  void addClickListener(OnClickInAppMessageListener listener) =>
      Signalpost._e.inApp.clickListeners.add(listener);

  void removeClickListener(OnClickInAppMessageListener listener) =>
      Signalpost._e.inApp.clickListeners.remove(listener);

  void addWillDisplayListener(OnWillDisplayInAppMessageListener listener) =>
      Signalpost._e.inApp.willDisplayListeners.add(listener);

  void removeWillDisplayListener(OnWillDisplayInAppMessageListener listener) =>
      Signalpost._e.inApp.willDisplayListeners.remove(listener);

  void addDidDisplayListener(OnDidDisplayInAppMessageListener listener) =>
      Signalpost._e.inApp.didDisplayListeners.add(listener);

  void removeDidDisplayListener(OnDidDisplayInAppMessageListener listener) =>
      Signalpost._e.inApp.didDisplayListeners.remove(listener);

  void addWillDismissListener(OnWillDismissInAppMessageListener listener) =>
      Signalpost._e.inApp.willDismissListeners.add(listener);

  void removeWillDismissListener(OnWillDismissInAppMessageListener listener) =>
      Signalpost._e.inApp.willDismissListeners.remove(listener);

  void addDidDismissListener(OnDidDismissInAppMessageListener listener) =>
      Signalpost._e.inApp.didDismissListeners.add(listener);

  void removeDidDismissListener(OnDidDismissInAppMessageListener listener) =>
      Signalpost._e.inApp.didDismissListeners.remove(listener);
}

/// Unsupported: Signalpost has no Live Activities. Every member does nothing.
class SignalpostLiveActivities {
  const SignalpostLiveActivities._();

  Future<void> enterLiveActivity(String activityId, String token) async =>
      Signalpost._e.log.unsupported('LiveActivities.enterLiveActivity');

  @Deprecated('Unsupported; does nothing.')
  Future<void> exitLiveActivity(String activityId) async =>
      Signalpost._e.log.unsupported('LiveActivities.exitLiveActivity');

  Future<void> setupDefault({LiveActivitySetupOptions? options}) async =>
      Signalpost._e.log.unsupported('LiveActivities.setupDefault');

  Future<void> startDefault(
    String activityId,
    dynamic attributes,
    dynamic content,
  ) async => Signalpost._e.log.unsupported('LiveActivities.startDefault');

  Future<void> setPushToStartToken(String activityType, String token) async =>
      Signalpost._e.log.unsupported('LiveActivities.setPushToStartToken');

  Future<void> removePushToStartToken(String activityType) async =>
      Signalpost._e.log.unsupported('LiveActivities.removePushToStartToken');
}

/// Options for [SignalpostLiveActivities.setupDefault], which does nothing on Signalpost.
class LiveActivitySetupOptions {
  LiveActivitySetupOptions({
    this.enablePushToStart = true,
    this.enablePushToUpdate = true,
  });

  final bool enablePushToStart;
  final bool enablePushToUpdate;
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
