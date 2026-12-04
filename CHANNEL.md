# Dart and native contract

The Dart layer talks to the native layer over one method channel and one event channel. `lib/src/platform/method_channel_platform.dart` is the Dart side, and `test/method_channel_platform_test.dart` pins it. Change all three sides together.

## Method channel `signalpost_flutter`

Dart calls native. Every argument map uses string keys.

| Method | Arguments | Returns |
| --- | --- | --- |
| `initialize` | none | `DeviceInfo` map (below). Also starts push registration: iOS calls `registerForRemoteNotifications`, Android asks Firebase for the token. The token arrives as a `token` event. |
| `getPermission` | none | permission string |
| `requestPermission` | `{provisional: bool, fallbackToSettings: bool}` | permission string after the prompt. With `fallbackToSettings` and the permission already denied, native opens the app's notification settings and returns the current status. `provisional` is iOS only. |
| `canRequestPermission` | none | bool: the system prompt can still be shown |
| `completeForegroundDisplay` | `{handle: String, display: bool}` | null. Answers a `foreground` event. |
| `displayNotification` | `{handle: String}` | null. Shows a foreground notification that was held back earlier. |
| `clearAll` | none | null. Removes delivered notifications. iOS also sets the badge, and the badge count the service extension keeps for increments, to 0. |
| `removeNotification` | `{id: int}` | null. Android only; iOS no-ops. |
| `removeGroupedNotifications` | `{group: String}` | null. Android only; iOS no-ops. |
| `setReceiptTarget` | `{apiUrl: String, clientKey: String, deviceId: String}`, or null to clear | null. Native stores it (Android shared preferences, iOS App Group defaults) and posts `POST /v1/events/received` to it for each Signalpost push, without Dart. Dart sends it when the device id first exists or changes, and null while consent is missing. |

| `openUrl` | `{url: String, inApp: bool}` | bool: something opened it. Used by in-app message buttons. With `inApp` and an http(s) URL, Android sends a VIEW intent with the Custom Tabs session extra (a browser tab over the app; no androidx.browser dependency) and iOS presents an `SFSafariViewController`. Otherwise both hand the URL to the system (Android VIEW intent, iOS `UIApplication.open`), which opens the browser or the app that owns a deep link's scheme. False when no app can open it. |

Permission strings: `granted`, `denied`, `provisional`, `not_determined`.

`DeviceInfo` map:

| Key | Type | Example |
| --- | --- | --- |
| `platform` | `ios` or `android` | `android` |
| `provider` | `apns` or `fcm` | `fcm` |
| `osVersion` | String | `15` |
| `deviceModel` | String | `Pixel 8` |
| `appVersion` | String | `3.4.1` |
| `language` | BCP-47 String | `en-GB` |
| `timezone` | IANA String | `Europe/London` |
| `country` | ISO 3166-1 alpha-2 or null | `GB` |
| `permission` | permission string | `granted` |
| `token` | String or null | last known push token |

## Event channel `signalpost_flutter/events`

Native sends events to Dart. Each event is a map with a `type`. Native buffers `token`, `permission` and `click` events until Dart listens, so a click that launched the app is not lost. Android drops `received` and `foreground` while no Dart listener is attached; it shows the notification itself instead.

| `type` | Other keys | When |
| --- | --- | --- |
| `token` | `token: String` | A push token arrived or changed. |
| `permission` | `permission: String` | The permission changed, including after the user returns from Settings. |
| `foreground` | `handle: String`, `payload: Payload` | A push arrived while the app is in the foreground. Native waits for `completeForegroundDisplay`, at most 5 seconds on Android and 25 seconds on iOS, then shows it. |
| `received` | `payload: Payload` | A push reached the app in the background (Android messaging service, iOS `didReceiveRemoteNotification`). |
| `click` | `payload: Payload`, `actionId: String?` | The user tapped a notification or one of its buttons, including the tap that launched the app. |

`Payload` map:

- iOS: `{format: "apns", userInfo: {...}}`, the raw `userInfo` dictionary.
- Android: `{format: "fcm", data: {String: String}, notification: {title, body, image, channelId, color, icon, sound}?, collapseKey: String?, messageId: String?, androidNotificationId: int?}`. For a tap on a notification the system showed, `data` holds the intent extras without the `google.` and `gcm.` keys, and `notification` is null.

Dart parses `Payload` with `lib/src/notifications/payload.dart`, following `PAYLOAD.md`.

## Received receipts

The `received` event above is for Dart listeners only. The server receipt is native: `android/.../Receipts.kt` (called from the messaging service) and `ios/ServiceExtension/SignalpostReceipts.swift` (called from the service extension and from the plugin's `willPresent` and `didReceiveRemoteNotification`). Both post `{notification_id, device_id, received_at}` with `Authorization: Bearer <client key>`, once per notification id, keeping the latest 200 ids, with no retry. See PAYLOAD.md, "Received receipts".
