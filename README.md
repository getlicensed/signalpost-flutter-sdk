# signalpost_flutter

Flutter SDK for Signalpost, the company push service. Add the package, call `initialize`, ask for permission and log the user in. The SDK registers the device, keeps it up to date, shows notifications and in-app messages, reports taps, and records sessions and outcomes.

- iOS talks to APNs directly. It does not use Firebase.
- Android uses Firebase Cloud Messaging and its own messaging service, which builds the notifications itself.
- Payload format: [PAYLOAD.md](PAYLOAD.md). Dart and native contract: [CHANNEL.md](CHANNEL.md). Manual test guide: [TESTING.md](TESTING.md).
- To integrate a company app end to end (console, Apple, Firebase, this SDK, sends from your backend, go-live), follow [docs/integration-guide.md](../../docs/integration-guide.md).

## Install

The package is not on pub.dev. Use a git dependency on the private repository:

```yaml
dependencies:
  signalpost_flutter:
    git:
      url: https://github.com/getlicensed/signalpost.git
      path: sdk/flutter
      ref: main # or a release tag
```

Inside this repository, use a path dependency: `signalpost_flutter: { path: ../sdk/flutter }`.

Requirements: Flutter 3.41 or later, iOS 13 or later, Android 7.0 (API 24) or later.

## Quick start

```dart
import 'package:flutter/widgets.dart';
import 'package:signalpost_flutter/signalpost_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Signalpost.Debug.setLogLevel(LogLevel.warn);
  await Signalpost.initialize(
    appId: 'hrms',
    clientKey: 'pk_live_...',
    apiUrl: 'https://push.example.com',
  );
  Signalpost.Notifications.addClickListener((event) {
    final link = event.result.url; // the push's signalpost_url, or the tapped button's url
    // Route to `link` here. The SDK does not open it.
  });
  runApp(const MyApp());
}

// After the user signs in:
await Signalpost.Notifications.requestPermission(fallbackToSettings: true);
await Signalpost.login('emp_1042');
await Signalpost.User.addTags({'department': 'finance', 'role': 'manager'});
```

Get the client key (`pk_...`) from the console: **Settings**, then **API keys & IDs**. Set `apiUrl` to the public SDK endpoint, not the internal host. Put only the client key in the app. A server key (`sk_...`) can send pushes to every user, so it must stay on your servers. `initialize` refuses any key that does not start with `pk_`.

## iOS setup

1. In Xcode, select the Runner target, open **Signing & Capabilities**, and add **Push Notifications**.
2. Add **Background Modes** and tick **Remote notifications**.
3. In the console, upload the app's APNs key (`.p8`) under Settings, Push setup.
4. Run `pod install` in `ios/` if your project does not do it on build.

The SDK registers the raw APNs token with provider `apns`. You do not need `GoogleService-Info.plist`.

### Notification Service Extension (images and action buttons)

iOS shows images and Signalpost action buttons only when a Notification Service Extension changes the push before display. Add one:

1. In Xcode, choose **File > New > Target > Notification Service Extension**. Name it `NotificationService`. When Xcode asks to activate the scheme, choose **Cancel**.
2. Set the extension's deployment target to the same iOS version as Runner.
3. Delete the `NotificationService.swift` Xcode created. Add these three files from this package to the extension target (check only the extension in **Target Membership**):
   - `ios/ServiceExtension/SignalpostNotificationService.swift`
   - `ios/ServiceExtension/SignalpostReceipts.swift`
   - `ios/ServiceExtension/NotificationService.swift`
4. In the extension's `Info.plist`, check that `NSExtensionPrincipalClass` is `$(PRODUCT_MODULE_NAME).NotificationService`.
5. In Runner's **Build Phases**, drag **Embed Foundation Extensions** above **Run Script** (the Flutter build script). Otherwise Xcode reports a dependency cycle.
6. For received receipts, add the **App Groups** capability to both Runner and the extension, with the group `group.<Runner bundle id>.signalpost`, for example `group.com.example.hrms.signalpost`. To use another group name, set the `SignalpostAppGroup` string to it in both targets' `Info.plist`.

The extension downloads `image_url` (20 second limit) and attaches it. For `signalpost_buttons` it registers a category for those buttons, with SF Symbol icons on iOS 15 and later, and applies it. The server sets `mutable-content` on every visible push, so the extension runs for each one, with or without an image or buttons. If the download is slow, iOS shows the push without the image. A push with buttons uses the buttons' category instead of the request's `ios.category`.

For `ios.badge_type: increase` it adds the increment to a badge count it keeps in the App Group, since APNs cannot increment (PAYLOAD.md, "Badge increment"). The extension also posts the received receipt (PAYLOAD.md, "Received receipts"). It waits at most 2 seconds for it after the image and buttons are ready. Without the App Group it posts nothing, and the console's Received count includes only pushes the running app saw.

## Android setup

1. Create an Android app in the Firebase project and download `google-services.json` into `android/app/`.
2. Apply the Google services Gradle plugin. In `android/settings.gradle.kts`, add `id("com.google.gms.google-services") version "4.4.2" apply false` to `plugins`. In `android/app/build.gradle.kts`, add `id("com.google.gms.google-services")` to `plugins`.
3. In the console, upload the Firebase service account JSON under Settings, Push setup.
4. Optional: set the default small icon and accent colour in `android/app/src/main/AndroidManifest.xml`, inside `<application>`:

```xml
<meta-data
    android:name="com.signalpost.default_notification_icon"
    android:resource="@drawable/ic_stat_notification" />
<meta-data
    android:name="com.signalpost.default_notification_color"
    android:resource="@color/notification_accent" />
```

The small icon must be a white shape on a transparent background. Without it, Android uses the app icon, which often shows as a grey square.

The plugin's manifest adds `INTERNET`, `POST_NOTIFICATIONS` and the messaging service, so you do not add them yourself.

For buttons, large icons, group summaries and received receipts on every push, set **Android delivery** to `sdk` in the console (Settings, Push setup) or send `android_delivery: sdk`. The server then sends data-only messages that the SDK draws itself. With `notification`, Android draws background pushes without the SDK. See PAYLOAD.md, "Android data-only delivery".

Received counts on Android need `sdk` delivery. With `notification` delivery, a push that arrives while the app is in the background or not running is drawn by Android, which never starts the SDK's messaging service, so the device posts no received receipt for it. Only pushes that arrive in the foreground are counted.

A push without an Android channel goes to a channel named "General" (`signalpost_default`), created on first use. A request's `android.channel_id` that the app has not created is created as "General" too, so create your channels at start-up if they need their own name or importance.

## API reference

All members are static. Every method is safe to call before `initialize`: calls that change state run once `initialize` finishes, and the rest return a default and log a warning. No method throws into your app.

### Signalpost

| Member | What it does |
| --- | --- |
| `initialize({appId, clientKey, apiUrl})` | Starts the SDK, registers or updates the device, and starts a session. Call once. |
| `login(externalId, {userToken})` | Sets your user id (1 to 128 characters) on this device. Pass `userToken` when identity verification is on. |
| `logout()` | Clears the user id and its token. Tags stay. |
| `updateUserToken(token)` | Replaces the logged-in user's identity verification token and sends any requests held for it. |
| `addUserTokenInvalidatedListener(listener)` / `removeUserTokenInvalidatedListener(listener)` | Called with the external id when the server refuses that user's token. |
| `consentRequired(bool)` | When true, nothing leaves the device until `consentGiven(true)`. Call before `initialize`. |
| `consentGiven(bool)` | Records consent. Remembered across launches. `false` stops sending again. |

### Signalpost.Debug

| Member | What it does |
| --- | --- |
| `setLogLevel(LogLevel)` | `none`, `fatal`, `error`, `warn` (default), `info`, `debug`, `verbose`. Push tokens appear only at `debug` and `verbose`. |

### Signalpost.Notifications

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

### Signalpost.User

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

### Signalpost.Session

| Member | What it does |
| --- | --- |
| `addOutcome(name)` | Records an outcome. Names match `^[a-z0-9_.-]{1,64}$`. |
| `addUniqueOutcome(name)` | Records it at most once per 24 hours on this device. |
| `addOutcomeWithValue(name, value)` | Records it with a number, such as an amount. |

The server credits an outcome to a push the device opened (direct) or received (influenced) in the last 24 hours.

### Signalpost.InAppMessages

In-app messages are written in the console (Messages, In-app) and shown inside the app while it is open. `initialize` is the only setup: the SDK finds your app's navigator and draws messages over it, under `MaterialApp`, `CupertinoApp` or `WidgetsApp`.

```dart
Signalpost.InAppMessages.addTrigger('level', 6);
Signalpost.InAppMessages.addClickListener((event) {
  if (event.action is DeepLinkAction) router.go(event.url!);
});
```

| Member | What it does |
| --- | --- |
| `addTrigger(key, value)` / `addTriggers(map)` | Sets custom triggers on this device. Values are `String`, `num` or `bool`. Triggers live in memory only and are gone after a restart. Each change checks the messages again. |
| `removeTrigger(key)` / `removeTriggers(keys)` / `clearTriggers()` | Removes triggers. |
| `triggers` | The triggers set now. |
| `paused` | Get or set. While `true`, no new message shows; triggers and events are still recorded. A message already on screen stays. Setting it to `false` checks again. |
| `addClickListener(fn)` / `removeClickListener(fn)` | `fn(InAppMessageClickEvent)` runs when the user taps a button or the image. It has `message`, `clickId` (the button id, or `image`), `action` and `url`. |
| `addLifecycleListener(listener)` / `removeLifecycleListener(listener)` | `InAppLifecycleListener(onWillDisplay:, onDidDisplay:, onWillDismiss:, onDidDismiss:)`, each called with the `InAppMessage`. Pass only the callbacks you need. |

When a message shows:

- **Device.** The SDK registers the device at first launch even without a push token (iOS before permission). Until the token arrives the device gets in-app messages and records events, but no pushes, and `subscription.optedIn` is false.
- **Fetch.** At each session start the SDK fetches `GET /v1/inapp/messages` with the last `ETag`. The list is cached on the device and survives restarts. A 304 keeps the cache. A network error, a 5xx or a 404 also keeps it, so messages still show offline. Only a 200 replaces it.
- **Triggers.** Every trigger of a message must hold. `app_open` holds only in the check at session start, so the server refuses it next to `session_time` or `event`, and refuses two different `event` triggers. `session_time` holds once that many seconds of the session have passed in the foreground. A custom trigger compares your value with the message's: numbers compare as numbers, and a numeric string such as `"6"` counts as a number; `greater_than` and `less_than` are false when your value is not a number; `not_equals` holds when the key is not set. An `event` trigger holds when that custom event fires, through `Signalpost.Session.addOutcome` or a button's event action.
- **Checks.** At session start, on every trigger change, on every custom event, and when a `session_time` threshold passes.
- **Frequency.** The device counts shows per message, also across restarts. A "once" message shows one time; a repeating message shows up to its maximum, with at least its interval between shows. A show counts when the message is on screen.
- **Choice.** One message at a time: the highest priority, then the newest, then the larger id. A message triggered while another is on screen waits until it closes.
- **When it cannot show.** The SDK waits up to 10 seconds for your app's navigator. If there is none, an `app_open` message is tried again 2 seconds later and at the next return to the foreground, up to 3 more times per session. An `event` message triggered while another message was being put on screen is dropped when that message fails to show, because the moment has passed. If your app replaces its root navigator while a message is up, the SDK treats the message as gone at the next check, calls `onDidDismiss`, and records no dismissal.
- **Storage errors.** If the device cannot save the show count or queue an event, the SDK logs it and carries on: the message stays on screen and the lifecycle callbacks still run.

Layouts are a centered modal, full screen, a top banner and a bottom banner. Modal and full screen messages close with the back button; banners leave the app usable and close with a swipe. Messages respect safe areas, follow dark mode when they use the default colours (custom colours are kept), label every control for screen readers, and have a 48 by 48 close button. The image is downloaded before the message appears; if it fails or takes more than 5 seconds, the message shows without it.

Every button action also closes the message and records a click:

| Action | What the SDK does |
| --- | --- |
| Close | Closes the message. |
| Open a URL | Opens the page in an in-app browser view (Android Custom Tab, iOS Safari view) or in the browser, as the message says. |
| Open a deep link | Gives the link to your click listener. With no click listener, hands it to the system, which opens the app that owns its scheme. The SDK never opens a `javascript`, `data`, `file`, `content`, `intent`, `vbscript`, `blob`, `about` or `chrome` link, and skips a message that carries one. |
| Set tags | Sets or removes tags, like `User.addTags` and `removeTags`. |
| Ask for push permission | Runs `Notifications.requestPermission(fallbackToSettings: true)`. Works from the first launch: the SDK registers the device before it has a push token, so an iOS app that has not asked yet still gets this message. The token is sent when it arrives. |
| Fire a custom event | Sends it like `Session.addOutcome`, which can trigger another message once this one closes. |

Impressions, clicks and dismissals go through the same queue as other calls (`POST /v1/inapp/events`). Each event carries the time it happened (`occurred_at`), fixed when it happens and sent unchanged on every retry, so the server counts a retried event once.

### How the SDK talks to the server

- The first run registers the device (`PUT /v1/devices`) once a push token exists. Later runs send a `PATCH` only when a field changed: token, permission, app version, OS version, model, language, time zone, user id, tags or opt-out (`push_enabled`).
- Every call goes through a queue stored on the device. Calls run in order. A failed call is retried after 2 s, 4 s, 8 s and so on up to 5 minutes, or after the server's `Retry-After`. The queue survives restarts and offline periods.
- Rapid tag, login and language changes become one `PATCH` with the full tag map.
- A tap posts `/v1/events/opened` once per notification.
- Each Signalpost push posts `/v1/events/received` once, from native code, so the console can count confirmed deliveries.
- A session starts at launch and when the app returns after 30 seconds or more in the background (`POST /v1/devices/{id}/sessions`). Outcomes post `/v1/events/custom`. A server that answers 404 for these is treated as not supporting them, and the SDK carries on.
- The device's time zone and its sessions are what the server's per-user delivery uses: local-time delivery sends at a time of day on the device's own clock, and intelligent delivery at the hour the device is most often in use.

### Identity verification

When identity verification is on for the app, the server checks that a device bound to a user id really belongs to that user. Your backend mints a short-lived token for the user after its own login, and the app hands it to the SDK. The backend side is in `docs/integration-guide.md`, "Turn on identity verification".

```dart
await Signalpost.login('emp_1042', userToken: tokenFromYourBackend);

Signalpost.addUserTokenInvalidatedListener((externalId) async {
  final fresh = await yourBackend.signalpostToken(externalId);
  await Signalpost.updateUserToken(fresh);
});
```

- The SDK sends the token as `Authorization-User: Bearer <token>` on every request while a user is logged in. It never sends it while logged out. It does not read the token, and it logs only its length.
- The token is stored on the device with the rest of the SDK state. `login` with another user id drops the previous user's token, and `logout` drops it too.
- When the server refuses the token (missing, invalid or expired), the listener is called once for that token. The user's requests (device updates, sessions, outcomes, in-app events) wait in the queue and are not lost. If the app passes the refused token back, the SDK tries it once more, in case the server side changed (a new key, a corrected clock); refused again, it is not sent until a different token arrives, even after a restart. `updateUserToken` with a new token, `login` with a token, or `logout` sends them in order. After `logout` they go out for the now anonymous device.
- A refused in-app message fetch falls back to the cached messages. The next fetch after a new token asks again.
- Opens still go out while a token is refused, without the token. Native code posts received receipts without it.
- Anonymous devices are never held.
- The SDK does not follow HTTP redirects, so the client key and the token never go to another host. Set the API URL to the final address; a redirect is retried with backoff and logged.
- Under the `required` mode, builds with an SDK older than 0.4.0 send no token. The server refuses their login and their updates, sessions, outcomes and in-app calls for a logged-in device, and they cannot recover. Ship 0.4.0 and wait for your users to update before you switch to `required`. Use `optional` in the meantime.

### Placeholders

`Signalpost.LiveActivities` (iOS Live Activities) is planned and not available yet. Location is not collected.

## Migrating

If your subscribers were imported from another provider (see "Migrating from another provider" in docs/runbook.md), the first launch of the release with this SDK joins each phone to its imported record. You do not call anything for it.

- The first registration sends the phone's push token, and the server matches it to the imported device. The device keeps its Signalpost id, external user id, tags and delivery history.
- It also sends `legacy_id` once, when native code can read the push subscription id the OneSignal SDK 5.x stored on the phone. That covers a phone whose token changed since the export. Android reads the `OneSignal` SharedPreferences file (`MODEL_STORE_config`, then `MODEL_STORE_subscriptions`); iOS reads `OSUD_PUSH_SUBSCRIPTION_ID` from the App Group named by `OneSignal_app_groups_key` in Info.plist, or `group.<bundle id>.onesignal`, then from `UserDefaults.standard` (an app without an App Group), then `onesignal_identity.json`. Both reads are read-only and **have not been verified on a device**. Whether the stored id survives removing the OneSignal SDK in the same release is not confirmed either, so the token match is what to rely on.
- When the server answers that it joined the phone to an imported device (`joined_import`), whether on the first registration or when a token that arrives later matches one, the SDK keeps that device's id, external user id and tags unless the app has set its own, so the next update does not clear them. The SDK never sends an empty external user id unless the app called `logout()`. If the user had opted out in the old app, the SDK starts opted out (`optedIn` is false) until the app calls `optIn()`. A phone that had never allowed notifications is subscribed once the SDK reports that it does.
- Keep the Firebase project and the APNs team and bundle ID the old SDK used. Tokens from another project or bundle are new tokens, and those phones register as new devices.

## Coming from OneSignal

The shape is the same: static namespaces, listeners and observers. Most calls keep their name.

| OneSignal Flutter SDK | signalpost_flutter |
| --- | --- |
| `OneSignal.initialize(appId)` | `Signalpost.initialize(appId:, clientKey:, apiUrl:)` |
| `OneSignal.Debug.setLogLevel(OSLogLevel.verbose)` | `Signalpost.Debug.setLogLevel(LogLevel.verbose)` |
| `OneSignal.consentRequired(true)` / `consentGiven(true)` | `Signalpost.consentRequired(true)` / `consentGiven(true)` |
| `OneSignal.login(id)` / `logout()` | `Signalpost.login(id)` / `logout()` |
| `OneSignal.Notifications.requestPermission(true)` | `Signalpost.Notifications.requestPermission(fallbackToSettings: true)` |
| `OneSignal.Notifications.permission` | `Signalpost.Notifications.permission` |
| `OneSignal.Notifications.canRequest()` | `Signalpost.Notifications.canRequestPermission()` |
| `OneSignal.Notifications.addPermissionObserver` | `Signalpost.Notifications.addPermissionObserver` |
| `OneSignal.Notifications.addClickListener` | `Signalpost.Notifications.addClickListener` |
| `OneSignal.Notifications.addForegroundWillDisplayListener` | `Signalpost.Notifications.addForegroundWillDisplayListener` |
| `event.notification.display()` | `event.notification.display()` |
| `OneSignal.Notifications.clearAll()` | `Signalpost.Notifications.clearAll()` |
| `OneSignal.Notifications.removeNotification(id)` | `Signalpost.Notifications.removeNotification(id)` |
| `OneSignal.Notifications.removeGroupedNotifications(group)` | `Signalpost.Notifications.removeGroupedNotifications(group)` |
| `OneSignal.User.pushSubscription.id / token / optedIn` | `Signalpost.User.pushSubscription.id / token / optedIn` |
| `OneSignal.User.pushSubscription.optIn()` / `optOut()` | same names |
| `OneSignal.User.pushSubscription.addObserver` | same name |
| `OneSignal.User.addTag` / `addTags` / `removeTag` / `removeTags` / `getTags` | same names |
| `OneSignal.User.setLanguage` | `Signalpost.User.setLanguage` |
| `OneSignal.User.getExternalId()` | `Signalpost.User.getExternalId()` |
| `OneSignal.User.addObserver` | `Signalpost.User.addObserver` |
| `OneSignal.Session.addOutcome` / `addUniqueOutcome` / `addOutcomeWithValue` | same names |
| `event.result.url` (launch URL) | `event.result.url` (`signalpost_url` data key) |
| `additionalData` | `additionalData` |
| `OneSignal.User.getOnesignalId()` | `Signalpost.User.pushSubscription.id` |
| Aliases, email and SMS subscriptions | Not available |
| `OneSignal.LiveActivities`, `OneSignal.Location` | Not available yet |

Differences to know:

- `initialize` takes the client key and your server URL as well as the app id.
- Signalpost has no user record separate from the device. `login` sets the device's external user id, and the server finds a user's devices by that id.
- Android shows buttons, large icons and group summaries built by the SDK only when the push is data-only (`android_delivery: sdk`). See "Android data-only delivery" in PAYLOAD.md.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| No device id after launch | Set `LogLevel.debug` and look for `Waiting: no push token yet`. On Android, `google-services.json` is missing or the Gradle plugin is not applied. On iOS, the Push Notifications capability is missing, or you run on a simulator older than iOS 16 or without Apple silicon. |
| `client key rejected (401)` in the log | The key is wrong, revoked, or belongs to another app. Create a new client key in the console. |
| Device registered but pushes never arrive | In the console, check the app's APNs key or Firebase credentials. iOS: a development build needs the APNs sandbox environment; TestFlight and App Store builds need production. |
| Push arrives but no banner while the app is open | A foreground listener called `preventDefault()` and never called `display()`. |
| No image on iOS | The Notification Service Extension is missing, or its target membership is wrong. |
| No buttons on iOS | Same as images. |
| Received count stays at 0 | iOS: the App Group is missing from Runner or the extension, or the names differ. Android: the app uses `notification` delivery and was in the background; use `sdk`. A server older than phase 2 answers 404 and the SDK ignores it. |
| No buttons or wrong icon on Android when the app is in the background | Android shows notification messages itself. Use `android_delivery: sdk`. |
| Grey square icon on Android | Set `com.signalpost.default_notification_icon` to a white-on-transparent drawable. |
| A tap does nothing | Add a click listener. The SDK reports `event.result.url` but does not open it. |
| Outcomes or sessions do not show in the console | The server may predate them; the log shows `server does not support ... (404)`. |
| An in-app message never shows | Set `LogLevel.info`. Check that `paused` is false, every trigger holds (an `app_open` message shows only at session start, which needs 30 seconds in the background), and the message has not reached its frequency cap on this device. |
| An in-app button does not open a deep link | A click listener is set, so the SDK leaves routing to it. Route `event.url` in the listener. |
| Nothing is sent at all | `consentRequired(true)` is set and `consentGiven(true)` was never called. |
