# In-app message behaviour

How the SDK decides when an in-app message shows, how it draws it, and what each button action does. To set triggers and listeners, see "In-app messages" in the [README](../README.md#in-app-messages). The calls are listed in [api-reference.md](api-reference.md#signalpostinappmessages).

## When a message shows

- **Device.** The SDK registers the device at first launch even without a push token (iOS before permission). Until the token arrives the device gets in-app messages and records events, but no pushes, and `subscription.optedIn` is false.
- **Fetch.** At each session start the SDK fetches `GET /v1/inapp/messages` with the last `ETag`. The list is cached on the device and survives restarts. A 304 keeps the cache. A network error, a 5xx or a 404 also keeps it, so messages still show offline. Only a 200 replaces it.
- **Triggers.** Every trigger of a message must hold. `app_open` holds only in the check at session start, so the server refuses it next to `session_time` or `event`, and refuses two different `event` triggers. `session_time` holds once that many seconds of the session have passed in the foreground. A custom trigger compares your value with the message's: numbers compare as numbers, and a numeric string such as `"6"` counts as a number; `greater_than` and `less_than` are false when your value is not a number; `not_equals` holds when the key is not set. An `event` trigger holds when that custom event fires, through `Signalpost.Session.addOutcome` or a button's event action.
- **Checks.** At session start, on every trigger change, on every custom event, and when a `session_time` threshold passes.
- **Frequency.** The device counts shows per message, also across restarts. A "once" message shows one time; a repeating message shows up to its maximum, with at least its interval between shows. A show counts when the message is on screen.
- **Choice.** One message at a time: the highest priority, then the newest, then the larger id. A message triggered while another is on screen waits until it closes.
- **When it cannot show.** The SDK waits up to 10 seconds for your app's navigator. If there is none, an `app_open` message is tried again 2 seconds later and at the next return to the foreground, up to 3 more times per session. An `event` message triggered while another message was being put on screen is dropped when that message fails to show, because the moment has passed. If your app replaces its root navigator while a message is up, the SDK treats the message as gone at the next check, calls `onDidDismiss`, and records no dismissal.
- **Storage errors.** If the device cannot save the show count or queue an event, the SDK logs it and carries on: the message stays on screen and the lifecycle callbacks still run.

## Layouts

Layouts are a centered modal, full screen, a top banner and a bottom banner. Modal and full screen messages close with the back button; banners leave the app usable and close with a swipe. Messages respect safe areas, follow dark mode when they use the default colours (custom colours are kept), label every control for screen readers, and have a 48 by 48 close button. The image is downloaded before the message appears; if it fails or takes more than 5 seconds, the message shows without it.

## Button actions

Every button action also closes the message and records a click:

| Action | What the SDK does |
| --- | --- |
| Close | Closes the message. |
| Open a URL | Opens the page in an in-app browser view (Android Custom Tab, iOS Safari view) or in the browser, as the message says. |
| Open a deep link | Gives the link to your click listener. With no click listener, hands it to the system, which opens the app that owns its scheme. The SDK never opens a `javascript`, `data`, `file`, `content`, `intent`, `vbscript`, `blob`, `about` or `chrome` link, and skips a message that carries one. |
| Set tags | Sets or removes tags, like `User.addTags` and `removeTags`. |
| Ask for push permission | Runs `Notifications.requestPermission(fallbackToSettings: true)`. Works from the first launch: the SDK registers the device before it has a push token, so an iOS app that has not asked yet still gets this message. The token is sent when it arrives. |
| Fire a custom event | Sends it like `Session.addOutcome`, which can trigger another message once this one closes. |

## Events

Impressions, clicks and dismissals go through the same queue as other calls (`POST /v1/inapp/events`). Each event carries the time it happened (`occurred_at`), fixed when it happens and sent unchanged on every retry, so the server counts a retried event once.
