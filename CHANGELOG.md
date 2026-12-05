## 0.4.0

- Identity verification. `Signalpost.login(externalId, userToken: ...)` and `Signalpost.updateUserToken` take a token minted by your backend, which the SDK sends as `Authorization-User: Bearer <token>` on every request while the user is logged in. The token is stored with the rest of the SDK state and never logged.
- `Signalpost.addUserTokenInvalidatedListener` is called once per refused token when the server answers 401 `user_token_missing`, `user_token_invalid` or `user_token_expired`. The user's requests wait in the queue, survive restarts, and go out after a new token, a login with a token, or a logout. A refused token passed back by the app is tried once more; refused again, it waits for a different token. A refused in-app fetch uses the cache.
- A refusal that crosses a user or token change in flight is resent at once at most three times in a row, then after the usual backoff, so the queue never spins.
- Requests no longer follow HTTP redirects, so the client key and the user token never go to another host. A redirect is retried with backoff.

## 0.3.0

- In-app messages: `Signalpost.InAppMessages` with triggers, `paused`, and click and lifecycle listeners. The SDK fetches messages at session start with `If-None-Match`, caches them across restarts (a failed fetch keeps the cache), evaluates triggers and frequency on the device, and draws modal, full screen, top banner and bottom banner layouts over the app with no setup beyond `initialize`.
- Impressions, clicks and dismissals go through the persistent queue as `POST /v1/inapp/events`, with `occurred_at` fixed when the event happens so retries count once.
- New channel method `openUrl` (Android VIEW intent with the Custom Tabs extra, iOS `SFSafariViewController` or `UIApplication.open`). The iOS pod links SafariServices. No new package dependencies.

## 0.2.0

- `optOut` and `optIn` set `push_enabled` on the device instead of deleting it, so the device id, tags and user id stay. A `delete_device` left in a 0.1.0 queue is dropped.
- Native code posts `POST /v1/events/received` once per push: the Android messaging service and the iOS Notification Service Extension, plus the iOS plugin for pushes it sees. iOS needs an App Group shared by Runner and the extension (new file `SignalpostReceipts.swift`).
- Android draws data-only pushes (`android_delivery: sdk`) with a large icon, lock screen visibility, button icons, and a group summary from `signalpost_group_message`.
- iOS buttons show SF Symbol icons on iOS 15 and later.
- The iOS Notification Service Extension applies `ios.badge_type: increase` from `signalpost_badge_increment`, keeping a badge count in the App Group; `clearAll` resets it. The server now sets `mutable-content` on every visible push, so the extension runs, and posts the received receipt, for plain-text pushes too.
- `NotificationButton.icon`, and the new data keys are reserved, so they stay out of `additionalData`.

## 0.1.0

- First release: device registration and updates, offline operation queue, login and tags, permission and subscription observers, click and foreground listeners, open reporting, sessions and outcomes.
- iOS plugin on APNs with a Notification Service Extension base class; Android plugin on Firebase Cloud Messaging with its own notification builder.
