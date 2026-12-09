# API reference

Every public member of `signalpost_flutter`. The [README](../README.md) shows how to install and use the SDK; this page lists what each call does.

All members are static. Every method is safe to call before `initialize`: calls that change state run once `initialize` finishes, and the rest return a default and log a warning. No method throws into your app.

## Signalpost

| Member | What it does |
| --- | --- |
| `initialize({appId, clientKey, apiUrl})` | Starts the SDK, registers or updates the device, and starts a session. Call once. |
| `login(externalId, {userToken})` | Sets your user id (1 to 128 characters) on this device. Pass `userToken` when identity verification is on. |
| `logout()` | Clears the user id and its token. Tags stay. |
| `updateUserToken(token)` | Replaces the logged-in user's identity verification token and sends any requests held for it. |
| `addUserTokenInvalidatedListener(listener)` / `removeUserTokenInvalidatedListener(listener)` | Called with the external id when the server refuses that user's token. |
| `consentRequired(bool)` | When true, nothing leaves the device until `consentGiven(true)`. Call before `initialize`. |
| `consentGiven(bool)` | Records consent. Remembered across launches. `false` stops sending again. |

## Signalpost.Debug

| Member | What it does |
| --- | --- |
| `setLogLevel(LogLevel)` | `none`, `fatal`, `error`, `warn` (default), `info`, `debug`, `verbose`. Push tokens appear only at `debug` and `verbose`. |

## Signalpost.Notifications

| Member | What it does |
| --- | --- |
| `permission` | `true` when the app may show notifications (granted or provisional). |
| `permissionStatus` | `granted`, `denied`, `provisional` or `notDetermined`. |
| `requestPermission({fallbackToSettings, provisional})` | Shows the system prompt and returns whether display is allowed. `fallbackToSettings` opens the app's notification settings when the prompt can no longer show. `provisional` asks iOS for quiet delivery without a prompt. |
| `canRequestPermission()` | Whether the system prompt can still show. |
| `addPermissionObserver(fn)` / `removePermissionObserver(fn)` | `fn(bool granted)` runs when display permission changes, including after a visit to Settings. |
| `addClickListener(fn)` / `removeClickListener(fn)` | `fn(NotificationClickEvent)` runs when the user taps a push or a button. The tap that launched the app is held until the first listener is added. |
| `addForegroundWillDisplayListener(fn)` / `remove...` | `fn(NotificationWillDisplayEvent)` runs before a push shows while the app is open. Call `event.preventDefault()` to hold it back and `event.notification.display()` to show it later. |
| `addReceivedListener(fn)` / `removeReceivedListener(fn)` | `fn(SignalpostNotification)` runs when a push reaches the app in the background, including silent pushes, while the Flutter engine runs. |
| `clearAll()` | Removes this app's notifications. On iOS it also clears the badge. |
| `removeNotification(id)` | Android only. `id` is `notification.androidNotificationId`. |
| `removeGroupedNotifications(group)` | Android only. Removes a `signalpost_group`. |

`NotificationClickEvent` has `notification` and `result`. `result.actionId` is the tapped button id, or null for the body. `result.url` is the button's `url`, else the push's `signalpost_url`.

`SignalpostNotification` has `notificationId`, `title`, `subtitle`, `body`, `imageUrl`, `launchUrl`, `buttons`, `collapseId`, `group`, `category`, `badge`, `sound`, `additionalData` (your own `data` keys), `androidNotificationId` and `rawPayload`.

## Signalpost.User

| Member | What it does |
| --- | --- |
| `pushSubscription.id` | The Signalpost device id, once registered. |
| `pushSubscription.token` | The APNs or FCM token. |
| `pushSubscription.optedIn` | True when display is allowed, the user has not opted out, and a token exists. |
| `pushSubscription.optIn()` | Turns pushes back on, asking for permission if needed. |
| `pushSubscription.optOut()` | Stops pushes to this device. The SDK sets `push_enabled: false` on the device, which keeps its id, tags and user id. The console shows it as "Unsubscribed in the app". |
| `pushSubscription.addObserver(fn)` / `removeObserver(fn)` | `fn(PushSubscriptionChangedState)` with `previous` and `current` (`id`, `token`, `optedIn`). |
| `addTag(key, value)` / `addTags(map)` | Keys match `^[a-z][a-z0-9_]{0,63}$`, values are at most 256 characters, at most 50 tags. Invalid tags are logged and skipped. |
| `removeTag(key)` / `removeTags(keys)` | Removes tags. |
| `getTags()` | The tags the SDK last set on this device. |
| `setLanguage(code)` | Overrides the device language (BCP-47) used for targeting. |
| `getExternalId()` | The id from `login`, or null. |
| `addObserver(fn)` / `removeObserver(fn)` | `fn(UserChangedState)` when the external id or device id changes. |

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
| `addTrigger(key, value)` / `addTriggers(map)` | Sets custom triggers on this device. Values are `String`, `num` or `bool`. Triggers live in memory only and are gone after a restart. Each change checks the messages again. |
| `removeTrigger(key)` / `removeTriggers(keys)` / `clearTriggers()` | Removes triggers. |
| `triggers` | The triggers set now. |
| `paused` | Get or set. While `true`, no new message shows; triggers and events are still recorded. A message already on screen stays. Setting it to `false` checks again. |
| `addClickListener(fn)` / `removeClickListener(fn)` | `fn(InAppMessageClickEvent)` runs when the user taps a button or the image. It has `message`, `clickId` (the button id, or `image`), `action` and `url`. |
| `addLifecycleListener(listener)` / `removeLifecycleListener(listener)` | `InAppLifecycleListener(onWillDisplay:, onDidDisplay:, onWillDismiss:, onDidDismiss:)`, each called with the `InAppMessage`. Pass only the callbacks you need. |

In-app message behaviour, layouts and button actions: [in-app-messages.md](in-app-messages.md).

## How the SDK talks to the server

- The first run registers the device (`PUT /v1/devices`) once a push token exists. Later runs send a `PATCH` only when a field changed: token, permission, app version, OS version, model, language, time zone, user id, tags or opt-out (`push_enabled`).
- Every call goes through a queue stored on the device. Calls run in order. A failed call is retried after 2 s, 4 s, 8 s and so on up to 5 minutes, or after the server's `Retry-After`. The queue survives restarts and offline periods.
- Rapid tag, login and language changes become one `PATCH` with the full tag map.
- A tap posts `/v1/events/opened` once per notification.
- Each Signalpost push posts `/v1/events/received` once, from native code, so the console can count confirmed deliveries.
- A session starts at launch and when the app returns after 30 seconds or more in the background (`POST /v1/devices/{id}/sessions`). Outcomes post `/v1/events/custom`. A server that answers 404 for these is treated as not supporting them, and the SDK carries on.
- The device's time zone and its sessions are what the server's per-user delivery uses: local-time delivery sends at a time of day on the device's own clock, and intelligent delivery at the hour the device is most often in use.

## Placeholders

`Signalpost.LiveActivities` (iOS Live Activities) is planned and not available yet. Location is not collected.
