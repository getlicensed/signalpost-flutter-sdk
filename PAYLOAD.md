# Push payload contract

This page describes what Signalpost sends to a device and how `signalpost_flutter` reads it. It follows the Go providers in `internal/provider/apns/apns.go` and `internal/provider/fcm/fcm.go`. Change this page in the same commit as either provider.

## Notification request fields

A send (`POST /v1/notifications`) maps to the device payload as follows.

| Request field | iOS (APNs, provider `apns`) | Android (FCM, provider `fcm`) |
| --- | --- | --- |
| `title` | `aps.alert.title` | `notification.title` |
| `subtitle` | `aps.alert.subtitle` | not sent |
| `body` | `aps.alert.body` | `notification.body` |
| `image_url` | top-level `image_url`, plus `aps.mutable-content: 1` | `notification.image` |
| `data` | top-level keys of the payload | `data` map (string values) |
| `sound` | `aps.sound` (omitted when `none`) | `android.notification.sound` (omitted when `none`) |
| `badge` | `aps.badge` | not sent |
| `content_available` | `aps.content-available: 1` | not sent |
| `priority` | `apns-priority` 10 or 5 | `android.priority` `high` or `normal` |
| `collapse_key` | `apns-collapse-id` header | `android.collapse_key` |
| `android.channel_id` | not sent | `android.notification.channel_id` |
| `android.color` | not sent | `android.notification.color` |
| `android.small_icon` | not sent | `android.notification.icon` |
| `ios.thread_id` | `aps.thread-id` | not sent |
| `ios.category` | `aps.category` | not sent |
| `ios.interruption_level` | `aps.interruption-level` | not sent |
| (server) notification id | top-level `signalpost_notification_id` | `data.signalpost_notification_id` |

With neither `title` nor `body`, the push is silent: APNs gets `apns-push-type: background`, and FCM gets a data-only message.

The SDK registers iOS devices with provider `apns` (the raw APNs token as lowercase hex) and Android devices with provider `fcm`.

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
| `signalpost_buttons` | JSON array, at most 3: `[{"id":"approve","text":"Approve","url":"hrms://leave/88"}]` | Action buttons. Android adds them when the SDK builds the notification. iOS adds them in the Notification Service Extension, which runs only when the push has `mutable-content`; the server sets that only for pushes with an image today. The tapped `id` is `event.result.actionId`, and a button `url` replaces `signalpost_url` for that tap. |
| `signalpost_group` | String | Android notification group. iOS uses `ios.thread_id` instead. |

### Android data-only display keys

Android shows a notification message (one with a `notification` block) itself while the app is in the background, so the SDK cannot add buttons or run code before display. A data-only message always reaches the SDK's own messaging service, in every app state. When `data` has `signalpost_title` or `signalpost_body` and the message has no `notification` block, the SDK builds and shows the notification:

| Key | Meaning |
| --- | --- |
| `signalpost_title`, `signalpost_body` | Text |
| `signalpost_image` | HTTPS big picture |
| `signalpost_channel` | Channel id (created as "General" when missing) |
| `signalpost_color` | Accent colour, `#RRGGBB` |
| `signalpost_icon` | Small icon drawable name |
| `signalpost_sound` | Sound resource name, or `none` |

You can send this today: omit `title` and `body`, set `priority: high`, and put these keys in `data`. A server-side switch that sends this form for SDK apps is proposed in the SDK report.

## Parsed shape

Both platforms parse into one `SignalpostNotification`:

| Field | iOS source | Android source |
| --- | --- | --- |
| `notificationId` | `signalpost_notification_id` | `data.signalpost_notification_id` |
| `title`, `body` | `aps.alert.title`, `aps.alert.body` (or `aps.alert` as a string body) | `notification.title/body`, else `data.signalpost_title/body` |
| `subtitle` | `aps.alert.subtitle` | null |
| `imageUrl` | `image_url` | `notification.image`, else `data.signalpost_image` |
| `launchUrl` | `signalpost_url`, else `deep_link` | `data.signalpost_url`, else `data.deep_link` |
| `buttons` | `signalpost_buttons` | `data.signalpost_buttons` |
| `collapseId` | not in the payload | `collapse_key` |
| `group` | `aps.thread-id` | `data.signalpost_group` |
| `category` | `aps.category` | null |
| `badge` | `aps.badge` | null |
| `sound` | `aps.sound` | `notification.sound`, else `data.signalpost_sound` |
| `additionalData` | every top-level key except `aps`, `image_url` and reserved keys | every `data` key except reserved keys |
| `androidNotificationId` | null | id the notification was shown with |

A payload without `signalpost_notification_id` came from another sender. The SDK still reports it to listeners but never posts an open for it.
