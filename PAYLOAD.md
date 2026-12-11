# Push payload contract

This page describes what Signalpost sends to a device and how `signalpost_flutter` reads it. It follows the Go providers in the server repo, [`internal/provider/apns/apns.go`](https://github.com/getlicensed/signalpost/blob/main/internal/provider/apns/apns.go) and [`internal/provider/fcm/fcm.go`](https://github.com/getlicensed/signalpost/blob/main/internal/provider/fcm/fcm.go). When either provider changes what it sends, update this page and the test fixture in the same change. See [Keep the test fixture in sync](#keep-the-test-fixture-in-sync).

## Notification request fields

A send (`POST /v1/notifications`) maps to the device payload as follows. With `android_delivery: sdk`, the Android column changes; see "Android data-only delivery" below.

| Request field | iOS (APNs, provider `apns`) | Android (FCM, provider `fcm`) |
| --- | --- | --- |
| `title` | `aps.alert.title` | `notification.title` |
| `subtitle` | `aps.alert.subtitle` | not sent |
| `body` | `aps.alert.body` | `notification.body` |
| `image_url` | top-level `image_url` | `notification.image` |
| `url` | top-level `signalpost_url` | `data.signalpost_url` |
| `buttons` | top-level `signalpost_buttons` (JSON array string) | `data.signalpost_buttons` (JSON array string) |
| `data` | top-level keys of the payload | `data` map (string values) |
| `sound` | `aps.sound` (omitted when `none`), unless `ios.sound` is set | `android.notification.sound` (omitted when `none`), unless `android.sound` is set |
| `badge` | `aps.badge` (the same as `ios.badge_type: set`) | not sent |
| `content_available` | `aps.content-available: 1` | not sent |
| `priority` | `apns-priority` 10 or 5 (silent pushes always 5) | `android.priority` `high` or `normal` |
| `collapse_key` | `apns-collapse-id` header | `android.collapse_key` |
| `ttl` (seconds, default 86400) | `apns-expiration` header: the time the push was due to go out plus `ttl`, in Unix seconds. `ttl: 0` sends `0`, which means deliver now or never. | `android.ttl`: the time left until that same moment when the worker sends, for example `"3600s"`. `ttl: 0` sends `"0s"`. |
| `ios.thread_id` | `aps.thread-id` | not sent |
| `ios.category` | `aps.category` | not sent |
| `ios.interruption_level` | `aps.interruption-level` (`passive`, `active`, `time-sensitive`, `critical`) | not sent |
| `ios.relevance_score` | `aps.relevance-score` (0 to 1) | not sent |
| `ios.badge_type`, `ios.badge_count` | `set`: `aps.badge` = count (0 or more). `increase`: top-level integer `signalpost_badge_increment` = count (negative to decrement), and no `aps.badge`. APNs has no increment, so the SDK's Notification Service Extension adds it to the badge count it keeps (see "Badge increment" below). `none`: no badge. | not sent |
| `ios.sound` | `aps.sound` | not sent |
| `android.channel_id` | not sent | `android.notification.channel_id` |
| `android.color` | not sent | `android.notification.color` (accent colour, `#RRGGBB`) |
| `android.small_icon` | not sent | `android.notification.icon` |
| `android.large_icon` | not sent | not sent in `notification` mode, because FCM's notification block has no large icon. `sdk` mode: `data.signalpost_large_icon`. |
| `android.big_picture` | not sent | `android.notification.image`, only when it differs from `image_url` (which stays in `notification.image`, and which Android uses when `big_picture` is absent). `sdk` mode: `data.signalpost_image`. |
| `android.sound` | not sent | `android.notification.sound` |
| `android.visibility` | not sent | `android.notification.visibility` (`PUBLIC`, `PRIVATE`, `SECRET`) |
| `android.group` | not sent | `data.signalpost_group`, in both modes |
| `android.group_message` | not sent | not sent in `notification` mode. `sdk` mode: `data.signalpost_group_message`. |
| `android_delivery` | not used | `notification` (the default) or `sdk`. Absent means the app's "Android delivery" setting. |
| (server) notification id | top-level `signalpost_notification_id` | `data.signalpost_notification_id` |

`buttons` is an array of at most 3 `{id, text, icon?, url?}`. `id` matches `^[A-Za-z0-9_-]{1,64}$` and is unique in the push. `text` is 1 to 64 characters. `icon` is up to 64 characters: an Android drawable name or an iOS SF Symbol name. `url` follows the same rules as `url`: an absolute URI or app deep link of up to 2048 characters, with none of the schemes the server refuses (`javascript`, `data`, `file`, `content`, `intent`, `vbscript`, `blob`, `about`, `chrome`). The JSON string holds `id` and `text`, then `icon` and `url` only when set, in that order.

Every visible push, one with a `title` or `body`, carries `aps.mutable-content: 1`, both from the APNs provider and in FCM's `apns` block. The SDK's Notification Service Extension then runs for every visible push: it posts the received receipt, attaches the image, adds the buttons and applies a badge increment.

With neither `title` nor `body`, the push is silent: APNs gets `apns-push-type: background` and no `mutable-content`, because iOS never runs the extension for a silent push, and FCM gets a data-only message. An image on a silent push has no effect on iOS, and the API refuses `ios.badge_type: increase` on a silent push with 422.

The SDK registers iOS devices with provider `apns` (the raw APNs token as lowercase hex) and Android devices with provider `fcm`.

### Android data-only delivery

Android shows a notification message (one with a `notification` block) itself while the app is in the background. The SDK cannot then add buttons, a large icon or a group summary, or post a received receipt. A data-only message always reaches the SDK's messaging service, in every app state, and the SDK builds the notification.

With `android_delivery: sdk` (or the app setting), FCM gets a data-only message: no `notification` block, `android.priority` from `priority`, and every visible field in these `data` keys. The Go FCM provider must send exactly these names.

| Key | Request field | SDK use |
| --- | --- | --- |
| `signalpost_notification_id` | (server) | Open and received reporting, click dedupe |
| `signalpost_title` | `title` | Title |
| `signalpost_body` | `body` | Text, and the expanded big text |
| `signalpost_image` | `android.big_picture`, else `image_url` | Big picture (HTTPS only, 5 MB at most) |
| `signalpost_channel` | `android.channel_id` | Channel id. A missing channel is created as "General". |
| `signalpost_color` | `android.color` | Accent colour, `#RRGGBB` |
| `signalpost_icon` | `android.small_icon` | Small icon drawable name |
| `signalpost_large_icon` | `android.large_icon` | Large icon: an HTTPS image URL or a drawable name |
| `signalpost_sound` | `android.sound`, else `sound` | Sound resource name in `res/raw`, `default`, or `none` for silent |
| `signalpost_visibility` | `android.visibility` | Lock screen visibility: `public`, `private` or `secret` (lowercase) |
| `signalpost_group` | `android.group` | Notification group |
| `signalpost_group_message` | `android.group_message` | Group summary text. `$[notif_count]` becomes the number of notifications in the group. The SDK posts the summary once the group holds two or more. |
| `signalpost_buttons` | JSON array, at most 3: `[{"id":"approve","text":"Approve","icon":"checkmark","url":"hrms://leave/88"}]` | Action buttons. Android adds them when the SDK builds the notification. iOS adds them in the Notification Service Extension, which runs because the server sets `mutable-content` on every visible push. The tapped `id` is `event.result.actionId`, and a button `url` replaces `signalpost_url` for that tap. |
| `signalpost_url` | `url` | Launch URL given to click listeners |

Your own `data` keys travel next to these. A data-only message without `signalpost_title` and `signalpost_body` is silent: the SDK shows nothing and passes it to received listeners.

## Example payloads

iOS, as the app receives it in `userInfo`:

```json
{
  "aps": {
    "alert": { "title": "Payslip ready", "subtitle": "November", "body": "Tap to view" },
    "sound": "default",
    "badge": 3,
    "mutable-content": 1,
    "thread-id": "payroll",
    "category": "payslip"
  },
  "signalpost_url": "hrms://payslips/2026-11",
  "image_url": "https://cdn.example.com/p.png",
  "signalpost_notification_id": "6f1c1f3e-8f0e-4a43-9a2d-4c7f8b1d2e90"
}
```

Android, as `RemoteMessage` delivers it:

```json
{
  "data": {
    "signalpost_url": "hrms://payslips/2026-11",
    "signalpost_notification_id": "6f1c1f3e-8f0e-4a43-9a2d-4c7f8b1d2e90"
  },
  "notification": {
    "title": "Payslip ready",
    "body": "Tap to view",
    "image": "https://cdn.example.com/p.png",
    "channel_id": "payroll",
    "color": "#1F6FEB",
    "icon": "ic_stat_payslip"
  },
  "collapse_key": "payslip"
}
```

## Reserved data keys

The SDK reads these keys from `data`. It removes them from `notification.additionalData`, so your own keys stay separate. All other keys are passed through unchanged.

| Key | Value | Effect |
| --- | --- | --- |
| `signalpost_notification_id` | UUID, set by the server | Open reporting and click dedupe. Do not set it yourself. |
| `signalpost_url` | A URL or deep link | Given to click listeners as `event.result.url`. The SDK does not open it. When absent, the SDK uses `deep_link`, the key the console composer's "Deep link" field writes, and leaves `deep_link` in `additionalData`. |
| `signalpost_buttons` | JSON array, at most 3: `[{"id":"approve","text":"Approve","url":"hrms://leave/88"}]` | Action buttons. Android adds them when the SDK builds the notification. iOS adds them in the Notification Service Extension, which runs because the server sets `mutable-content` on every visible push. The tapped `id` is `event.result.actionId`, and a button `url` replaces `signalpost_url` for that tap. |
| `signalpost_group` | String | Android notification group. iOS uses `ios.thread_id` instead. |
| `signalpost_badge_increment` | Integer, top level of the APNs payload | Badge increment (see "Badge increment"). |
| `signalpost_data_json` | String (JSON object) | The sender's `data` object with its JSON types, sent by the server's OneSignal-compatible endpoints when `data` holds non-string values. The other data keys then carry those values JSON-encoded as strings. When present and valid, the SDK uses it as `additionalData` instead of the plain keys. |
| `signalpost_title`, `signalpost_body`, `signalpost_image`, `signalpost_channel`, `signalpost_color`, `signalpost_icon`, `signalpost_large_icon`, `signalpost_sound`, `signalpost_visibility`, `signalpost_group_message` | Strings | Android data-only display keys (above). |

## Parsed shape

Both platforms parse into one `SPNotification`. Fields not listed are always null.

| Field | iOS source | Android source |
| --- | --- | --- |
| `notificationId` | `signalpost_notification_id` | `data.signalpost_notification_id` |
| `title`, `body` | `aps.alert.title`, `aps.alert.body` (or `aps.alert` as a string body) | `notification.title/body`, else `data.signalpost_title/body` |
| `subtitle` | `aps.alert.subtitle` | null |
| `bigPicture` | `image_url` | `notification.image`, else `data.signalpost_image` |
| `launchUrl` | `signalpost_url`, else `deep_link` | `data.signalpost_url`, else `data.deep_link` |
| `buttons` | `signalpost_buttons` (each with `id`, `text`, `icon`, `url`) | `data.signalpost_buttons` |
| `collapseId` | not in the payload | `collapse_key` |
| `groupKey` | `aps.thread-id` | `data.signalpost_group` |
| `groupMessage` | null | `data.signalpost_group_message` |
| `smallIcon`, `largeIcon`, `smallIconAccentColor` | null | `data.signalpost_icon`, `data.signalpost_large_icon`, `data.signalpost_color` |
| `lockScreenVisibility` | null | `data.signalpost_visibility`: `public` 1, `private` 0, `secret` -1 |
| `category` | `aps.category` | null |
| `badge` | `aps.badge` | null |
| `badgeIncrement` | `signalpost_badge_increment` | null |
| `contentAvailable`, `mutableContent` | true when `aps.content-available` or `aps.mutable-content` is 1 | null |
| `sound` | `aps.sound` | `notification.sound`, else `data.signalpost_sound` |
| `additionalData` | every top-level key except `aps`, `image_url` and reserved keys; null when none is left | every `data` key except reserved keys; null when none is left |
| `androidNotificationId` | null | id the notification was shown with |
| `rawPayload` | the payload map from native code | the payload map from native code |

A payload without `signalpost_notification_id` came from another sender. Its `notificationId` is empty. The SDK still reports it to listeners but never posts an open or a received receipt for it.

## Received receipts

For each push with `signalpost_notification_id`, native code posts `POST /v1/events/received` with the client key:

```json
{ "notification_id": "6f1c1f3e-8f0e-4a43-9a2d-4c7f8b1d2e90", "device_id": "<device id>", "received_at": "2026-12-03T09:00:00.000Z" }
```

It posts once per notification id (the latest 200 ids are remembered), does not retry, and never delays display by more than 2 seconds on iOS. It posts from:

- Android: the messaging service, for data-only pushes in every app state and for notification messages while the app is in the foreground. When the app is in the background or not running, Android draws a notification message itself and never starts the SDK's messaging service, so no code of the app runs and no receipt is posted. Received counts on Android are therefore complete only with `android_delivery: sdk`.
- iOS: the Notification Service Extension, for every visible push (the server sets `mutable-content` on each), when the app and the extension share the App Group (see [Add the Notification Service Extension](README.md#add-the-notification-service-extension) in the README). The plugin also posts for pushes it sees while running: `willPresent` in the foreground and background `content-available` pushes.

The console's Received count therefore counts SDK devices only, and on Android only `sdk` delivery or foreground pushes.

## Badge increment

`ios.badge_type: increase` with `ios.badge_count: n` sends the top-level integer `signalpost_badge_increment: n` and no `aps.badge`. The Notification Service Extension keeps the badge count in the App Group's defaults (key `signalpost.badge`):

- For a push with `aps.badge` (a `set` push), it stores that number. iOS shows the badge as sent.
- For a push with `signalpost_badge_increment`, it adds the increment to the stored count, keeps the result at 0 or more, stores it, and sets it as the notification's badge.

`clearAll()` sets the badge and the stored count to 0. The extension cannot read the real badge, so a badge your app sets another way, for example through another plugin, is not seen, and the next increment starts from the last count the SDK stored. Without the App Group, or without the extension, an increment push leaves the badge unchanged.

## Keep the test fixture in sync

`test/fixtures/provider_payloads.json` holds payloads that the server's real providers rendered. `test/payload_test.dart` parses each one, so the SDK is tested against what the server sends, not against hand-written JSON.

The server repo owns the original, [`internal/provider/testdata/provider_payloads.json`](https://github.com/getlicensed/signalpost/blob/main/internal/provider/testdata/provider_payloads.json). Its golden test, `TestSDKFixturesMatchProviders` in [`internal/provider/sdkfixture_test.go`](https://github.com/getlicensed/signalpost/blob/main/internal/provider/sdkfixture_test.go), fails when a provider change makes the file stale.

When a server change touches the payload:

1. In the server checkout, regenerate the file:

   ```sh
   go test ./internal/provider -run TestSDKFixtures -update
   ```

2. In this repo, copy it over and run the payload tests:

   ```sh
   tool/sync_payload_fixture.sh ../signalpost
   ```

   The argument is the path to the server checkout.
3. If a test fails, update the SDK's parser in `lib/src/notifications/payload.dart` and this page.
4. Commit the fixture with the SDK change. Release a new SDK version if the parser changed.
