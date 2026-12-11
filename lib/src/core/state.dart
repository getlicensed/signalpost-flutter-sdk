import 'dart:convert';

import '../defines.dart';
import '../platform/platform.dart';

/// Everything the SDK knows about this install, persisted as one JSON document.
class DeviceState {
  DeviceState({
    this.deviceId,
    this.token,
    this.platform = 'android',
    this.provider = 'fcm',
    this.externalId,
    Map<String, String>? tags,
    this.optedOut = false,
    this.permission = PermissionStatus.notDetermined,
    this.osVersion,
    this.deviceModel,
    this.appVersion,
    this.deviceLanguage,
    this.languageOverride,
    this.timezone,
    this.country,
    this.legacyId,
    this.legacyClaimed = false,
    this.logoutPending = false,
    this.userToken,
    this.userTokenRefused = false,
    this.userTokenRetried = false,
    this.synced,
  }) : tags = tags ?? {};

  static const storageKey = 'signalpost.device';

  String? deviceId;
  String? token;
  String platform;
  String provider;
  String? externalId;
  Map<String, String> tags;
  bool optedOut;
  PermissionStatus permission;
  String? osVersion;
  String? deviceModel;
  String? appVersion;
  String? deviceLanguage;
  String? languageOverride;
  String? timezone;
  String? country;

  /// The previous push SDK's subscription id, sent with the first registration only.
  String? legacyId;

  /// Whether a registration carrying [legacyId] (or made without one) has been accepted, so the id is
  /// never sent again.
  bool legacyClaimed;

  /// The app logged out and the server has not yet been told. Only then does a sync send
  /// `external_user_id: null`; otherwise a missing external id is left out, so the server keeps the one
  /// it has (an imported device's, for one).
  bool logoutPending;

  /// The identity verification token for [externalId], minted by the app's backend. Opaque: never
  /// decoded, and never logged.
  String? userToken;

  /// The server refused [userToken] (or the lack of one) for [externalId]. User-level requests wait
  /// until the app supplies another token, logs in as someone else, or logs out.
  bool userTokenRefused;

  /// The app passed the refused [userToken] back once and it was tried again. A second refusal of it
  /// waits for a different token.
  bool userTokenRetried;

  /// Changes the user. A token belongs to one user, so the previous user's goes with them.
  void setUser(String? id, {String? token}) {
    externalId = id;
    userToken = token;
    userTokenRefused = false;
    userTokenRetried = false;
  }

  /// Whether the server's device row is bound to [externalId], as far as the last accepted sync shows.
  bool get userSynced =>
      deviceId != null &&
      !logoutPending &&
      synced?['external_user_id'] == externalId;

  /// The body the server last accepted for [deviceId]; a sync with an equal body is skipped.
  Map<String, Object?>? synced;

  String? get language => languageOverride ?? deviceLanguage;

  /// Subscribed in the product sense: the user allows display, has not opted out, and a token exists.
  bool get optedIn => permission.allowsDisplay && !optedOut && token != null;

  void applyInfo(DeviceInfo info) {
    platform = info.platform;
    provider = info.provider;
    permission = info.permission;
    osVersion = info.osVersion;
    deviceModel = info.deviceModel;
    appVersion = info.appVersion;
    deviceLanguage = info.language;
    timezone = info.timezone;
    country = info.country;
    token = info.token ?? token;
    if (!legacyClaimed) legacyId = info.legacyId ?? legacyId;
  }

  /// The extra fields of a first registration.
  Map<String, Object?> registration() => {
    'provider': provider,
    'platform': platform,
    if (!legacyClaimed) 'legacy_id': ?legacyId,
  };

  /// Takes the external id, tags and opt-out of an imported device the server joined this install to
  /// (the answer carried `joined_import: true`), so the next sync does not undo what the import brought.
  /// Local external id and tags win; an imported opt-out is kept until the app opts in again.
  void adoptImported(Map<String, Object?> device) {
    if (!logoutPending) externalId ??= device['external_user_id'] as String?;
    if (device['push_enabled'] == false) optedOut = true;
    final remote = device['tags'];
    if (remote is Map) {
      for (final e in remote.entries) {
        if (e.value is String) {
          tags.putIfAbsent(e.key as String, () => e.value as String);
        }
      }
    }
  }

  /// The device fields the server stores. `language`, `country`, `sdk_version` and
  /// `notification_permission` are phase 1 fields and `push_enabled` is a phase 2 field; older
  /// servers ignore unknown fields.
  Map<String, Object?> body(String sdkVersion) => {
    'token': ?token,
    if (externalId != null || logoutPending) 'external_user_id': externalId,
    'tags': Map.of(tags),
    'locale': ?language,
    'language': ?language,
    'timezone': ?timezone,
    'country': ?country,
    'app_version': ?appVersion,
    'os_version': ?osVersion,
    'device_model': ?deviceModel,
    'sdk_version': sdkVersion,
    'notification_permission': permission.wire,
    'push_enabled': !optedOut,
  };

  String encode() => jsonEncode({
    'device_id': deviceId,
    'token': token,
    'platform': platform,
    'provider': provider,
    'external_id': externalId,
    'tags': tags,
    'opted_out': optedOut,
    'permission': permission.wire,
    'os_version': osVersion,
    'device_model': deviceModel,
    'app_version': appVersion,
    'device_language': deviceLanguage,
    'language_override': languageOverride,
    'timezone': timezone,
    'country': country,
    'legacy_id': legacyId,
    'legacy_claimed': legacyClaimed,
    'logout_pending': logoutPending,
    'user_token': userToken,
    'user_token_refused': userTokenRefused,
    'user_token_retried': userTokenRetried,
    'synced': synced,
  });

  static DeviceState decode(String raw) {
    final j = (jsonDecode(raw) as Map).cast<String, Object?>();
    return DeviceState(
      deviceId: j['device_id'] as String?,
      token: j['token'] as String?,
      platform: j['platform'] as String? ?? 'android',
      provider: j['provider'] as String? ?? 'fcm',
      externalId: j['external_id'] as String?,
      tags: (j['tags'] as Map?)?.cast<String, String>(),
      optedOut: j['opted_out'] as bool? ?? false,
      permission: PermissionStatus.parse(j['permission']),
      osVersion: j['os_version'] as String?,
      deviceModel: j['device_model'] as String?,
      appVersion: j['app_version'] as String?,
      deviceLanguage: j['device_language'] as String?,
      languageOverride: j['language_override'] as String?,
      timezone: j['timezone'] as String?,
      country: j['country'] as String?,
      legacyId: j['legacy_id'] as String?,
      legacyClaimed: j['legacy_claimed'] as bool? ?? false,
      logoutPending: j['logout_pending'] as bool? ?? false,
      userToken: j['user_token'] as String?,
      userTokenRefused: j['user_token_refused'] as bool? ?? false,
      userTokenRetried: j['user_token_retried'] as bool? ?? false,
      synced: (j['synced'] as Map?)?.cast<String, Object?>(),
    );
  }
}

typedef OnPushSubscriptionChangeObserver =
    void Function(SPPushSubscriptionChangedState stateChanges);

typedef OnUserChangeObserver = void Function(SPUserChangedState stateChanges);

/// The push subscription of this device.
class SPPushSubscriptionState {
  SPPushSubscriptionState(Map<String, dynamic> json)
    : id = json['id'] as String?,
      token = json['token'] as String?,
      optedIn = json['optedIn'] as bool? ?? false;

  /// The Signalpost device id, once the server has registered this device.
  final String? id;

  /// The APNs (iOS) or FCM (Android) push token.
  final String? token;
  final bool optedIn;

  Map<String, dynamic> _json() => {
    'id': id,
    'token': token,
    'optedIn': optedIn,
  };

  String jsonRepresentation() => prettyJson(_json());

  @override
  bool operator ==(Object other) =>
      other is SPPushSubscriptionState &&
      other.id == id &&
      other.token == token &&
      other.optedIn == optedIn;

  @override
  int get hashCode => Object.hash(id, token, optedIn);

  @override
  String toString() => 'SPPushSubscriptionState(id: $id, optedIn: $optedIn)';
}

/// Given to push subscription observers when the device id, token or opt-in changes.
class SPPushSubscriptionChangedState {
  SPPushSubscriptionChangedState(Map<String, dynamic> json)
    : current = SPPushSubscriptionState(_map(json['current'])),
      previous = SPPushSubscriptionState(_map(json['previous']));

  final SPPushSubscriptionState current;
  final SPPushSubscriptionState previous;

  String jsonRepresentation() =>
      prettyJson({'current': current._json(), 'previous': previous._json()});
}

/// The user on this device.
class SPUserState {
  SPUserState(Map<String, dynamic> json)
    : signalpostId = json['signalpostId'] as String?,
      externalId = json['externalId'] as String?;

  /// The Signalpost device id.
  final String? signalpostId;
  final String? externalId;

  Map<String, dynamic> _json() => {
    'signalpostId': signalpostId,
    'externalId': externalId,
  };

  String jsonRepresentation() => prettyJson(_json());
}

/// Given to user observers when the external id or the Signalpost id changes.
class SPUserChangedState {
  SPUserChangedState(Map<String, dynamic> json)
    : current = SPUserState(_map(json['current']));

  final SPUserState current;

  String jsonRepresentation() => prettyJson({'current': current._json()});
}

Map<String, dynamic> _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const {};
