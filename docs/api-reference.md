# API reference

Every public member of `signalpost_flutter`. The [README](../README.md) shows how to install and use the SDK; this page lists what each call does.

The API mirrors `onesignal_flutter` 5.5.1: the same namespaces, names, parameters, return types and event classes, with `OneSignal` renamed `Signalpost` and the `OS` type prefix renamed `SP`. "Migrating from OneSignal" in the README lists every difference.

All members are static. Every method is safe to call before `initialize`: calls that change state run once `initialize` finishes, and the rest return a default and log a warning. No method throws into your app.

Members marked **unsupported** exist so that code written for OneSignal compiles. Each does nothing and logs one warning, at `warn` level, the first time it is called.

## Signalpost

| Member | What it does |
| --- | --- |
| `initialize(appId, {clientKey, apiUrl})` | Starts the SDK, registers or updates the device, and starts a session. Call once. `clientKey` is required and must start with `pk_`. `apiUrl` defaults to `https://signalpost.get-licensed.co.uk` (`Signalpost.defaultApiUrl`). |
| `login(externalId, {userToken})` | Sets your user id (1 to 128 characters) on this device. Pass `userToken` when identity verification is on. |
| `loginWithJWT(externalId, jwt)` | Deprecated. The same as `login(externalId, userToken: jwt)`. |
| `logout()` | Clears the user id and its token. Tags stay. |
| `consentRequired(bool)` | When true, nothing leaves the device until `consentGiven(true)`. Call before `initialize`. |
| `consentGiven(bool)` | Records consent. Remembered across launches. `false` stops sending again. |
| `updateUserToken(token)` | Signalpost only. Replaces the logged-in user's identity verification token and sends any requests held for it. |
| `addUserTokenInvalidatedListener(listener)` / `removeUserTokenInvalidatedListener(listener)` | Signalpost only. Called with the external id when the server refuses that user's token. |

## Signalpost.Debug

| Member | What it does |
| --- | --- |
| `setLogLevel(SPLogLevel)` | `none`, `fatal`, `error`, `warn` (default), `info`, `debug`, `verbose`. Push tokens appear in full only at `debug` and `verbose`. |
| `setAlertLevel(SPLogLevel)` | Unsupported. |

## Signalpost.Notifications

| Member | What it does |
| --- | --- |
| `permission` | `true` when the app may show notifications (granted or provisional). |
| `permissionNative()` | `SPNotificationPermission`: `notDetermined`, `denied`, `authorized` or `provisional`. |
| `canRequest()` | Whether the system prompt can still show. |
| `requestPermission(fallbackToSettings)` | Shows the system prompt and returns whether display is allowed. With `true`, opens the app's notification settings when the prompt can no longer show. |
| `registerForProvisionalAuthorization(fallbackToSettings)` | iOS only: asks for quiet delivery without a prompt. Returns false on Android. |
| `addPermissionObserver(fn)` / `removePermissionObserver(fn)` | `fn(bool permission)` runs when display permission changes, including after a visit to Settings. |
| `addClickListener(fn)` / `removeClickListener(fn)` | `fn(SPNotificationClickEvent)` runs when the user taps a push or a button. The tap that launched the app is held until the first listener is added. |
| `addForegroundWillDisplayListener(fn)` / `removeForegroundWillDisplayListener(fn)` | `fn(SPNotificationWillDisplayEvent)` runs before a push shows while the app is open. Call `event.preventDefault()` in the listener to hold it back, and `event.notification.display()` to show it later. |
| `preventDefault(notificationId)` / `displayNotification(notificationId)` | The same as `event.preventDefault()` and `notification.display()`. |
| `addReceivedListener(fn)` / `removeReceivedListener(fn)` | Signalpost only. `fn(SPNotification)` runs when a push reaches the app in the background, including silent pushes, while the Flutter engine runs. |
| `clearAll()` | Removes this app's notifications. On iOS it also clears the badge. |
| `removeNotification(notificationId)` | Android only. Pass `notification.androidNotificationId`. |
| `removeGroupedNotifications(notificationGroup)` | Android only. Pass `notification.groupKey`. |

`SPNotificationClickEvent` has `notification` and `result`. `result.actionId` is the tapped button id, or null for the body. `result.url` is the button's `url`, else the push's `launchUrl`. `preventDefault()` does nothing, because the SDK never opens the URL itself.

`SPNotification` has these fields, each null when the push does not carry it:

| Field | From the push |
| --- | --- |
| `notificationId` | `signalpost_notification_id`. Empty for a push from another sender. |
| `title`, `body` | The alert, or `signalpost_title` and `signalpost_body` in a data-only Android push. |
| `subtitle` | iOS alert subtitle. |
| `launchUrl` | `signalpost_url`, else the console's `deep_link` data key. |
| `additionalData` | Your own `data` keys, without the reserved `signalpost_*` keys. |
| `buttons` | `SPActionButton` list: `id`, `text`, `icon`, and Signalpost's `url`. |
| `bigPicture` | The image URL, on both platforms. |
| `groupKey` | `signalpost_group` (Android) or `aps.thread-id` (iOS). |
| `collapseId`, `androidNotificationId` | Android. |
| `smallIcon`, `largeIcon`, `smallIconAccentColor`, `lockScreenVisibility`, `groupMessage` | Android data-only display keys. `lockScreenVisibility` is 1 public, 0 private, -1 secret. |
| `category`, `badge`, `badgeIncrement`, `contentAvailable`, `mutableContent` | iOS. |
| `sound` | Both. |
| `rawPayload` | The push as the native layer delivered it. |
| `templateId`, `templateName`, `attachments`, `relevanceScore`, `interruptionLevel`, `groupedNotifications`, `ledColor`, `fromProjectNumber`, `priority`, `backgroundImageLayout` | Always null. Signalpost does not send them. |

## Signalpost.User

| Member | What it does |
| --- | --- |
| `pushSubscription.id` | The Signalpost device id, once registered. Send it to your backend to target the device. |
| `pushSubscription.token` | The APNs or FCM token. |
| `pushSubscription.optedIn` | True when display is allowed, the user has not opted out, and a token exists. |
| `pushSubscription.optIn()` | Turns pushes back on, asking for permission if needed. |
| `pushSubscription.optOut()` | Stops pushes to this device. The SDK sets `push_enabled: false` on the device, which keeps its id, tags and user id. The console shows it as "Unsubscribed in the app". |
| `pushSubscription.addObserver(fn)` / `removeObserver(fn)` | `fn(SPPushSubscriptionChangedState)` with `previous` and `current` (`id`, `token`, `optedIn`), when any of them changes. |
| `addTagWithKey(key, value)` / `addTags(map)` | Values are stored as their `toString()`. Keys match `^[a-z][a-z0-9_]{0,63}$`, values are at most 256 characters, at most 50 tags. Invalid tags are logged and skipped. |
| `removeTag(key)` / `removeTags(keys)` | Removes tags. |
| `getTags()` | The tags the SDK last set on this device. |
| `setLanguage(language)` | Overrides the device language (BCP-47) used for targeting. |
| `getExternalId()` | The id from `login`, or null. |
| `getSignalpostId()` | The Signalpost device id, the same as `pushSubscription.id`. OneSignal's `getOnesignalId()`. |
| `trackEvent(name, [properties])` | Records the custom event `name`, the same as `Session.addOutcome`. `properties` are dropped with a warning: Signalpost does not store them. |
| `addObserver(fn)` / `removeObserver(fn)` | `fn(SPUserChangedState)` when the external id or device id changes. `current` has `externalId` and `signalpostId` (OneSignal's `onesignalId`). |
| `addAlias`, `addAliases`, `removeAlias`, `removeAliases` | Unsupported. |
| `addEmail`, `removeEmail`, `addSms`, `removeSms` | Unsupported. |

## Signalpost.Session

| Member | What it does |
| --- | --- |
| `addOutcome(name)` | Records an outcome. Names match `^[a-z0-9_.-]{1,64}$`. |
| `addUniqueOutcome(name)` | Records it at most once per 24 hours on this device. |
| `addOutcomeWithValue(name, value)` | Records it with a number, such as an amount. |

The server credits an outcome to a push the device opened (direct) or received (influenced) in the last 24 hours.

## Signalpost.InAppMessages

In-app messages are written in the console (Messages, In-app) and shown inside the app while it is open. `initialize` is the only setup: the SDK finds your app's navigator and draws messages over it, under `MaterialApp`, `CupertinoApp` or `WidgetsApp`.

| Member | What it does |
| --- | --- |
| `addTrigger(key, value)` / `addTriggers(map)` | Sets custom triggers on this device. Values are strings; a numeric comparison reads them as numbers. Triggers live in memory only and are gone after a restart. Each change checks the messages again. |
| `removeTrigger(key)` / `removeTriggers(keys)` / `clearTriggers()` | Removes triggers. |
| `paused(bool)` / `arePaused()` | While paused, no new message shows; triggers and events are still recorded. A message already on screen stays. Unpausing checks again. |
| `addClickListener(fn)` / `removeClickListener(fn)` | `fn(SPInAppMessageClickEvent)` runs when the user taps a button or the image. `message.messageId`; `result.actionId` (the button id, or `image`), `result.url` and `result.closingMessage` (always true). |
| `addWillDisplayListener(fn)`, `addDidDisplayListener(fn)`, `addWillDismissListener(fn)`, `addDidDismissListener(fn)`, and their `remove...` | Called around each message's time on screen, with an event whose `message.messageId` names the message. |

In-app message behaviour, layouts and button actions: [in-app-messages.md](in-app-messages.md).

## Signalpost.Location

Unsupported: Signalpost does not collect location. `requestPermission()`, `setShared(bool)` and `isShared()` (always false).

## Signalpost.LiveActivities

Unsupported: Signalpost has no Live Activities. `enterLiveActivity`, `exitLiveActivity`, `setupDefault({options})` with `LiveActivitySetupOptions`, `startDefault`, `setPushToStartToken` and `removePushToStartToken`.

## Enums

`SPLogLevel`, `SPNotificationPermission`, `SPNotificationDisplayType`, `SPNotificationActionType`, `SPiOSSettings`, `SPSession`, `SPCreateNotificationBadgeType` and `SPCreateNotificationDelayOption`, with OneSignal's values. Only `SPLogLevel` and `SPNotificationPermission` are used by the SDK.

Every event and state class has a constructor that takes a JSON map and a `jsonRepresentation()` that returns indented JSON, as in OneSignal.

## How the SDK talks to the server

- The first run registers the device (`PUT /v1/devices`) once a push token exists. Later runs send a `PATCH` only when a field changed: token, permission, app version, OS version, model, language, time zone, user id, tags or opt-out (`push_enabled`).
- Every call goes through a queue stored on the device. Calls run in order. A failed call is retried after 2 s, 4 s, 8 s and so on up to 5 minutes, or after the server's `Retry-After`. The queue survives restarts and offline periods.
- Rapid tag, login and language changes become one `PATCH` with the full tag map.
- A tap posts `/v1/events/opened` once per notification.
- Each Signalpost push posts `/v1/events/received` once, from native code, so the console can count confirmed deliveries.
- A session starts at launch and when the app returns after 30 seconds or more in the background (`POST /v1/devices/{id}/sessions`). Outcomes and `trackEvent` post `/v1/events/custom`. A server that answers 404 for these is treated as not supporting them, and the SDK carries on.
- The device's time zone and its sessions are what the server's per-user delivery uses: local-time delivery sends at a time of day on the device's own clock, and intelligent delivery at the hour the device is most often in use.
