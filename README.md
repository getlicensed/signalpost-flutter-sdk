# signalpost_flutter

The Flutter SDK for Signalpost, the company push service. Add the package, call `initialize`, ask for permission, and log the user in. The SDK registers the device and keeps it up to date, shows notifications and in-app messages, reports taps, and records sessions and outcomes.

This README is the installation guide. Each call is listed in [docs/api-reference.md](docs/api-reference.md). To set up Signalpost itself, start with the [setup guide](https://github.com/getlicensed/signalpost/blob/main/docs/setup-guide.md) in the server repo.

## What it does

- **Push notifications.** iOS talks to APNs directly and does not use Firebase. Android uses Firebase Cloud Messaging, and the SDK's own messaging service builds the notifications. Images, action buttons, badges, and received receipts work on both.
- **In-app messages.** Messages written in the console show over your app, with triggers and frequency caps that the SDK checks on the device.
- **Tags.** Key and value pairs on the device that your operators and backend can target.
- **Sessions and outcomes.** The SDK records app sessions. You record outcomes, such as `payslip_viewed`, and the server credits them to the push that led to them.
- **Identity verification.** Your backend signs a token for each user, so a phone can claim a user id only with that user's token.
- **Migration from OneSignal.** At first launch, a phone joins the record that was imported from the old provider.

## Requirements

| What | Version | Where it is set |
| --- | --- | --- |
| Dart | 3.11.4 or later | `environment.sdk: ^3.11.4` in `pubspec.yaml` |
| Flutter | 3.41.6 or later, the first stable release with Dart 3.11.4 | follows from the Dart version |
| Android | 7.0 (API 24) or later. The plugin compiles against API 36 and needs Java 17. | `minSdk` and `compileSdk` in `android/build.gradle.kts` |
| iOS | 13 or later | `s.platform` in `ios/signalpost_flutter.podspec` |
| Signalpost server | See [Versions and server compatibility](#versions-and-server-compatibility) | |

## Install

The package is not on pub.dev. It is a git dependency on this private repository, pinned to a release tag. Add it to your app's `pubspec.yaml`:

```yaml
dependencies:
  signalpost_flutter:
    git:
      url: git@github.com:getlicensed/signalpost-flutter-sdk.git
      ref: v0.5.0
```

Then run `flutter pub get`. Commit the `pubspec.lock` it writes, so every build uses the same commit.

Always pin `ref` to a tag. A branch name such as `main` lets a later change reach your app without anyone choosing it.

### Give developer machines access

The URL uses SSH, so each developer needs an SSH key that GitHub accepts for this repository.

1. Ask a `getlicensed` organization owner for read access to `getlicensed/signalpost-flutter-sdk`.
2. Add your SSH public key to your GitHub account.
3. Run `ssh -T git@github.com`. GitHub greets you by your user name.
4. Run `flutter pub get` in the app.

### Give CI access

A CI job cannot use a developer's key, and the `GITHUB_TOKEN` that GitHub Actions gives a job reads only its own repository. Choose one of these:

- **A read-only deploy key.** This is the recommended way. Create an SSH key pair for the app's CI, such as with `ssh-keygen -t ed25519 -f signalpost_sdk_deploy_key -N ''`. Add the public key to this repository under **Settings**, **Deploy keys**, without write access. Store the private key as a CI secret, such as `SIGNALPOST_SDK_DEPLOY_KEY`.
- **A token in the HTTPS URL.** Create a fine-grained personal access token with access to `getlicensed/signalpost-flutter-sdk` only and the permission **Contents: Read-only**. Store it as a CI secret, such as `SIGNALPOST_SDK_TOKEN`. A git `insteadOf` rule then rewrites the SSH URL to HTTPS with the token, so `pubspec.yaml` stays the same everywhere.

Never write a key or a token into `pubspec.yaml` or into the app's repository.

**GitHub Actions** with the deploy key. The `webfactory/ssh-agent` action loads the key and trusts GitHub's host key:

```yaml
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: webfactory/ssh-agent@v0.9.0
        with:
          ssh-private-key: ${{ secrets.SIGNALPOST_SDK_DEPLOY_KEY }}
      - uses: subosito/flutter-action@v2
        with:
          flutter-version: 3.41.6
          channel: stable
      - run: flutter pub get
```

**GitHub Actions** with the token. Put this step before `flutter pub get` instead of the `ssh-agent` step:

```yaml
      - name: Fetch the Signalpost SDK over HTTPS
        env:
          SIGNALPOST_SDK_TOKEN: ${{ secrets.SIGNALPOST_SDK_TOKEN }}
        run: >
          git config --global
          url."https://x-access-token:${SIGNALPOST_SDK_TOKEN}@github.com/getlicensed/signalpost-flutter-sdk".insteadOf
          "git@github.com:getlicensed/signalpost-flutter-sdk"
```

**Codemagic** with the deploy key. Add the private key as a secure environment variable named `SIGNALPOST_SDK_DEPLOY_KEY` in a variable group, such as `signalpost_sdk`. Then, in `codemagic.yaml`:

```yaml
workflows:
  android:
    environment:
      flutter: 3.41.6
      groups:
        - signalpost_sdk
    scripts:
      - name: Load the Signalpost SDK deploy key
        script: |
          mkdir -p ~/.ssh
          echo "$SIGNALPOST_SDK_DEPLOY_KEY" > ~/.ssh/signalpost_sdk
          chmod 600 ~/.ssh/signalpost_sdk
          ssh-keyscan github.com >> ~/.ssh/known_hosts
          printf 'Host github.com\n  IdentityFile ~/.ssh/signalpost_sdk\n' >> ~/.ssh/config
      - name: Get packages
        script: flutter pub get
```

To use the token on Codemagic instead, store it as `SIGNALPOST_SDK_TOKEN` and run the same `git config --global ... insteadOf ...` command as the GitHub Actions example, in a script before `flutter pub get`.

### Upgrade

1. Read [CHANGELOG.md](CHANGELOG.md) for the new version, and check [Versions and server compatibility](#versions-and-server-compatibility).
2. Change `ref` in `pubspec.yaml` to the new tag, such as `v0.5.0`.
3. Run `flutter pub upgrade signalpost_flutter`.
4. Run `pod install` in `ios/`. If you copied the files from `ios/ServiceExtension/` into your Notification Service Extension, copy them again.
5. Commit `pubspec.yaml` and `pubspec.lock`.

## Set up Android

Do each step once per app. Steps 1 to 3 are required for push. The rest are optional.

- [ ] **`google-services.json`.** In the Firebase project that the app uses, add an Android app for its package name. Download `google-services.json` into `android/app/`. If you migrate from another provider, use the Firebase project that provider used.
- [ ] **The Google services Gradle plugin.** In `android/settings.gradle.kts`, add `id("com.google.gms.google-services") version "4.4.2" apply false` to `plugins`. In `android/app/build.gradle.kts`, add `id("com.google.gms.google-services")` to `plugins`.
- [ ] **The Firebase service account in the console.** Upload it in the console under **Settings**, **Push setup**. The [integration guide](https://github.com/getlicensed/signalpost/blob/main/docs/integration-guide.md#5-set-up-firebase) shows how to create one with the narrowest role.
- [ ] **The notification icon and colour.** Set them in `android/app/src/main/AndroidManifest.xml`, inside `<application>`:

  ```xml
  <meta-data
      android:name="com.signalpost.default_notification_icon"
      android:resource="@drawable/ic_stat_notification" />
  <meta-data
      android:name="com.signalpost.default_notification_color"
      android:resource="@color/notification_accent" />
  ```

  The small icon must be a white shape on a transparent background. Without it, Android uses the app icon, which often shows as a grey square.
- [ ] **`POST_NOTIFICATIONS`.** Nothing to add. The plugin's manifest declares `INTERNET`, `POST_NOTIFICATIONS`, and the messaging service. On Android 13 and later, `Signalpost.Notifications.requestPermission` shows the system prompt.
- [ ] **Notification channels.** A push without an Android channel goes to a channel named "General" (`signalpost_default`), created on first use. A request's `android.channel_id` that the app has not created is created as "General" too. Create your channels at start-up if they need their own name or importance.
- [ ] **Android delivery.** For buttons, large icons, group summaries, and received receipts on every push, set **Android delivery** to `sdk` in the console (**Settings**, **Push setup**), or send `android_delivery: sdk`. The server then sends data-only messages that the SDK draws itself. See "Android data-only delivery" in [PAYLOAD.md](PAYLOAD.md#android-data-only-delivery).
- [ ] **Plain HTTP for local testing.** Debug builds only. See [Allow plain HTTP in debug builds](#allow-plain-http-in-debug-builds).

Received counts on Android need `sdk` delivery. With `notification` delivery, a push that arrives while the app is in the background or not running is drawn by Android, which never starts the SDK's messaging service, so the device posts no received receipt for it. Only pushes that arrive in the foreground are counted.

## Set up iOS

Do each step once per app, in Xcode, on the `Runner` target unless the step names another.

- [ ] **Push Notifications.** Open **Signing & Capabilities** and add **Push Notifications**.
- [ ] **Background Modes.** Add **Background Modes** and tick **Remote notifications**.
- [ ] **The APNs key in the console.** Upload the app's APNs key (`.p8`) under **Settings**, **Push setup**. The [integration guide](https://github.com/getlicensed/signalpost/blob/main/docs/integration-guide.md#4-set-up-apple) shows how to create it and which environment to choose.
- [ ] **CocoaPods.** Run `pod install` in `ios/` if your build does not run it.
- [ ] **The Notification Service Extension.** It shows images and action buttons, applies badge increments, and posts received receipts. See [Add the Notification Service Extension](#add-the-notification-service-extension).
- [ ] **The App Group.** Add the **App Groups** capability to both `Runner` and the extension, with the group `group.<Runner bundle id>.signalpost`, such as `group.com.example.hrms.signalpost`. The extension needs it to post received receipts and to keep the badge count. To use another group name, set the `SignalpostAppGroup` string to that name in both targets' `Info.plist`.
- [ ] **An ATS exception for local testing.** Debug builds only. See [Allow plain HTTP in debug builds](#allow-plain-http-in-debug-builds).

The SDK registers the raw APNs token with provider `apns`. You do not need `GoogleService-Info.plist`.

### Add the Notification Service Extension

iOS shows images and Signalpost action buttons only when a Notification Service Extension changes the push before display. Add one:

1. In Xcode, choose **File > New > Target > Notification Service Extension**. Name it `NotificationService`. When Xcode asks to activate the scheme, choose **Cancel**.
2. Set the extension's deployment target to the same iOS version as Runner.
3. Delete the `NotificationService.swift` Xcode created. Add these three files from this package to the extension target (check only the extension in **Target Membership**):
   - `ios/ServiceExtension/SignalpostNotificationService.swift`
   - `ios/ServiceExtension/SignalpostReceipts.swift`
   - `ios/ServiceExtension/NotificationService.swift`
4. In the extension's `Info.plist`, check that `NSExtensionPrincipalClass` is `$(PRODUCT_MODULE_NAME).NotificationService`.
5. In Runner's **Build Phases**, drag **Embed Foundation Extensions** above **Run Script** (the Flutter build script). Otherwise Xcode reports a dependency cycle.
6. Add the App Group to both `Runner` and the extension, as [Set up iOS](#set-up-ios) describes. Without it, the extension posts no received receipts and cannot keep the badge count.

The extension downloads `image_url` (20 second limit) and attaches it. For `signalpost_buttons` it registers a category for those buttons, with SF Symbol icons on iOS 15 and later, and applies it. The server sets `mutable-content` on every visible push, so the extension runs for each one, with or without an image or buttons. If the download is slow, iOS shows the push without the image. A push with buttons uses the buttons' category instead of the request's `ios.category`.

For `ios.badge_type: increase` it adds the increment to a badge count it keeps in the App Group, since APNs cannot increment (see [Badge increment](PAYLOAD.md#badge-increment) in PAYLOAD.md). The extension also posts the received receipt (see [Received receipts](PAYLOAD.md#received-receipts) in PAYLOAD.md). It waits at most 2 seconds for it after the image and buttons are ready. Without the App Group it posts nothing, and the console's Received count includes only pushes the running app saw.

## Allow plain HTTP in debug builds

A server on your Mac (`make run-live` in the server repo) serves plain HTTP on port 8081. Release builds must stay HTTPS only, so change debug files only.

**Android.** The SDK's native receipt code uses `HttpURLConnection`, which obeys the network security config. Without the config, receipts fail even when registration works.

1. Create `android/app/src/debug/res/xml/network_security_config.xml` with your Mac's address:

   ```xml
   <?xml version="1.0" encoding="utf-8"?>
   <network-security-config>
       <domain-config cleartextTrafficPermitted="true">
           <domain includeSubdomains="false">192.168.1.20</domain>
       </domain-config>
   </network-security-config>
   ```

2. In `android/app/src/debug/AndroidManifest.xml`, add this inside `<manifest>`:

   ```xml
   <application android:networkSecurityConfig="@xml/network_security_config"/>
   ```

When the Mac's address changes, update the `domain`. The example app uses `<base-config cleartextTrafficPermitted="true" />` in `example/android/app/src/debug/` instead, because testers' Mac addresses change. That allows plain HTTP to any host, in debug builds only.

**iOS.** The SDK's Dart HTTP calls do not go through App Transport Security (ATS). The receipt code does: `SignalpostReceipts.swift` uses `URLSession`. It runs in the Notification Service Extension, and the plugin also runs it inside `Runner` for pushes the open app sees. So both `Info.plist` files need an ATS exception, in Debug only.

1. Use the Mac's Bonjour name in `apiUrl`, such as `http://my-mac.local:8081`. To find the name, run `scutil --get LocalHostName` on the Mac. ATS allows `.local` names when `NSAllowsLocalNetworking` is set.
2. In Xcode, select the extension target, open **Build Phases**, and add a **Run Script** phase as the last phase:

   ```sh
   if [ "$CONFIGURATION" = "Debug" ]; then
     PLIST="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
     /usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity dict" "$PLIST" 2>/dev/null || true
     /usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" "$PLIST" 2>/dev/null \
       || /usr/libexec/PlistBuddy -c "Set :NSAppTransportSecurity:NSAllowsLocalNetworking true" "$PLIST"
   fi
   ```

3. Add the same phase to the `Runner` target, after the phase that copies the bundle resources.
4. Build a Release configuration once. Check that its built `Info.plist` has no `NSAppTransportSecurity` key.

The script edits the built copy of `Info.plist`, so the source file stays unchanged. These iOS steps have not been tested on a device. If receipts fail over HTTP in a debug build, the Xcode console shows an ATS error for the request.

## Quick start

1. Get the app ID and a client key (`pk_...`) from the console: **Settings**, then **API keys & IDs**.
2. Start the SDK in `main`, and add the click listener before `runApp`:

   ```dart
   import 'package:flutter/material.dart';
   import 'package:signalpost_flutter/signalpost_flutter.dart';

   Future<void> main() async {
     WidgetsFlutterBinding.ensureInitialized();
     Signalpost.Debug.setLogLevel(SPLogLevel.warn);
     await Signalpost.initialize('hrms', clientKey: 'pk_live_...');
     Signalpost.Notifications.addClickListener((event) {
       final link = event.result.url; // the push's url, or the tapped button's url
       // Route to `link` here. The SDK does not open it.
     });
     runApp(const MyApp());
   }
   ```

3. After the user signs in to your app, ask for permission and log in with your backend's id for the user. Log out when the user signs out:

   ```dart
   Future<void> onSignedIn(String employeeId) async {
     await Signalpost.Notifications.requestPermission(true); // true: open Settings if the prompt can no longer show
     await Signalpost.login(employeeId); // the id your backend sends to, such as 'emp_1042'
   }

   Future<void> onSignedOut() => Signalpost.logout();
   ```

4. Run the app on a phone. Send a test push to the user from the console: **Messages**, **Push**, **New push**, then **Send to specific users**.

`apiUrl` defaults to the production server, `https://signalpost.get-licensed.co.uk`. Pass `apiUrl:` to point a build at another server, using its public SDK endpoint, not the internal host. Put only the client key in the app. A server key (`sk_...`) can send pushes to every user, so it must stay on your servers. `initialize` refuses any key that does not start with `pk_`.

Every call is safe before `initialize` finishes, and no call throws into your app. To keep the client key out of source control, pass it with `--dart-define` and read it with `String.fromEnvironment`. It is not a secret, so a constant in the code is fine too.

## Identity verification

When identity verification is on for the app, the server checks that a device bound to a user id really belongs to that user. Your backend mints a short-lived token for the user after its own login, and the app hands it to the SDK. The backend side is in "Turn on identity verification" in the [integration guide](https://github.com/getlicensed/signalpost/blob/main/docs/integration-guide.md#9-turn-on-identity-verification).

```dart
Future<void> onSignedIn(String employeeId) async {
  final token = await yourBackend.signalpostToken(employeeId);
  await Signalpost.login(employeeId, userToken: token);
}

void listenForRefusedTokens() {
  Signalpost.addUserTokenInvalidatedListener((externalId) async {
    final fresh = await yourBackend.signalpostToken(externalId);
    await Signalpost.updateUserToken(fresh);
  });
}
```

- The SDK sends the token as `Authorization-User: Bearer <token>` on every request while a user is logged in. It never sends it while logged out. It does not read the token, and it logs only its length.
- The token is stored on the device with the rest of the SDK state. `login` with another user id drops the previous user's token, and `logout` drops it too.
- When the server refuses the token (missing, invalid or expired), the listener is called once for that token. The user's requests (device updates, sessions, outcomes, in-app events) wait in the queue and are not lost. If the app passes the refused token back, the SDK tries it once more, in case the server side changed (a new key, a corrected clock); refused again, it is not sent until a different token arrives, even after a restart. `updateUserToken` with a new token, `login` with a token, or `logout` sends them in order. After `logout` they go out for the now anonymous device.
- A refused in-app message fetch falls back to the cached messages. The next fetch after a new token asks again.
- Opens still go out while a token is refused, without the token. Native code posts received receipts without it.
- Anonymous devices are never held.
- The SDK does not follow HTTP redirects, so the client key and the token never go to another host. Set the API URL to the final address; a redirect is retried with backoff and logged.
- Under the `required` mode, builds with an SDK older than 0.4.0 send no token. The server refuses their login and their updates, sessions, outcomes and in-app calls for a logged-in device, and they cannot recover. Ship 0.4.0 and wait for your users to update before you switch to `required`. Use `optional` in the meantime.

## Tags

Tags are key and value pairs on the device. Operators target them in the console, and your backend targets them in a send's `target`.

```dart
await Signalpost.User.addTags({'department': 'finance', 'role': 'manager'});
await Signalpost.User.addTagWithKey('shift', 'night');
await Signalpost.User.removeTag('shift');
final tags = await Signalpost.User.getTags();
```

Keys match `^[a-z][a-z0-9_]{0,63}$`. Values are stored as their `toString()` and are at most 256 characters. A device holds at most 50 tags. The SDK logs and skips an invalid tag. Rapid changes go to the server as one update. Tags stay on the device after `logout`.

## Notification listeners and deep links

The SDK reports a tap but never opens its link. Route the link with your app's router. This example uses a `navigatorKey` on `MaterialApp`:

```dart
final navigatorKey = GlobalKey<NavigatorState>();
var chatScreenOpen = false;

void listenForNotifications() {
  Signalpost.Notifications.addClickListener((event) {
    final link = event.result.url;
    if (link == null) return;
    final uri = Uri.parse(link); // such as hrms://payslips/2026-11
    if (uri.host == 'payslips') {
      navigatorKey.currentState?.pushNamed('/payslips', arguments: uri.pathSegments.firstOrNull);
    }
  });

  Signalpost.Notifications.addForegroundWillDisplayListener((event) {
    if (chatScreenOpen && event.notification.additionalData?['type'] == 'chat') {
      event.preventDefault(); // hold it back; call event.notification.display() to show it later
    }
  });
}
```

- `event.result.url` is the tapped button's `url`, else the push's `url` (the `signalpost_url` data key). `event.result.actionId` is the button id, or null for a tap on the body.
- Add the click listener before `runApp`. The tap that launched the app is held until the first click listener is added.
- `event.notification.additionalData` holds the custom `data` keys of the send, without the SDK's reserved `signalpost_*` keys. It is null when the send had none.
- `event.notification` also carries `title`, `body`, `subtitle`, `launchUrl`, `bigPicture` (the image), `buttons`, `groupKey`, `collapseId`, `sound`, `badge`, `androidNotificationId` and `rawPayload` when the push has them.
- The foreground listener runs before a push shows while the app is open. Without `preventDefault`, the push shows as usual.
- `addReceivedListener` runs when a push reaches the app in the background, including silent pushes, while the Flutter engine runs. OneSignal has no such listener.
- `addPermissionObserver` runs when the display permission changes, including after a visit to Settings.

## In-app messages

Operators write in-app messages in the console (**Messages**, **In-app**). `initialize` is the only setup: the SDK finds your app's navigator and draws messages over it, under `MaterialApp`, `CupertinoApp`, or `WidgetsApp`.

```dart
void setUpInAppMessages() {
  Signalpost.InAppMessages.addTrigger('level', '6');
  Signalpost.InAppMessages.addClickListener((event) {
    final link = event.result.url;
    if (link != null && !link.startsWith('http')) {
      navigatorKey.currentState?.pushNamed(Uri.parse(link).path);
    }
  });
  Signalpost.InAppMessages.addDidDismissListener(
    (event) => debugPrint('closed ${event.message.messageId}'),
  );
}
```

- A message shows when every one of its triggers holds: `app_open` at session start, `session_time` after that many seconds in the foreground, a custom trigger that you set with `addTrigger`, or a custom event that you fire with `Signalpost.Session.addOutcome`.
- Trigger values are strings. A numeric comparison in the message, such as `level` greater than 5, reads the value as a number.
- Triggers live in memory only. Set them again after a restart.
- Call `Signalpost.InAppMessages.paused(true)` to hold new messages back, such as during a checkout. Call `paused(false)` to check again. `arePaused()` returns the current value.
- `event.result.actionId` is the button id, or `image` for a tap on the image. `event.result.closingMessage` is always true, because every click closes the message.
- A deep link button gives its link to your click listener. With no click listener, the SDK hands the link to the system.

[docs/in-app-messages.md](docs/in-app-messages.md) has the full rules: fetching and caching, trigger comparison, frequency, layouts, and button actions.

## Sessions and outcomes

The SDK starts a session at launch, and again when the app returns after 30 seconds or more in the background. You record outcomes:

```dart
await Signalpost.Session.addOutcome('payslip_viewed');
await Signalpost.Session.addUniqueOutcome('onboarding_done'); // at most once per 24 hours on this device
await Signalpost.Session.addOutcomeWithValue('expense_claimed', 42.5);
```

Names match `^[a-z0-9_.-]{1,64}$`. The server credits an outcome to a push the device opened (direct) or received (influenced) in the last 24 hours. An outcome also fires the custom event of the same name for in-app message triggers.

## Privacy consent

If nothing may leave the device before the user agrees, call `consentRequired(true)` before `initialize`:

```dart
Future<void> startWithConsent() async {
  await Signalpost.consentRequired(true);
  await Signalpost.initialize('hrms', clientKey: 'pk_live_...');
}

// When the user agrees:
void onConsent() => Signalpost.consentGiven(true);
```

The SDK remembers the answer across launches. `consentGiven(false)` stops sending again. Location is not collected. The iOS pod ships a privacy manifest (`ios/Resources/PrivacyInfo.xcprivacy`).

## Migrating from OneSignal

If your subscribers were imported from another provider, the first launch of the release with this SDK joins each phone to its imported record. You do not call anything for it.

- The first registration sends the phone's push token, and the server matches it to the imported device. The device keeps its Signalpost id, external user id, tags and delivery history.
- It also sends `legacy_id` once, when native code can read the push subscription id the OneSignal SDK 5.x stored on the phone. That covers a phone whose token changed since the export. Android reads the `OneSignal` SharedPreferences file (`MODEL_STORE_config`, then `MODEL_STORE_subscriptions`); iOS reads `OSUD_PUSH_SUBSCRIPTION_ID` from the App Group named by `OneSignal_app_groups_key` in Info.plist, or `group.<bundle id>.onesignal`, then from `UserDefaults.standard` (an app without an App Group), then `onesignal_identity.json`. Both reads are read-only and **have not been verified on a device**. Whether the stored id survives removing the OneSignal SDK in the same release is not confirmed either, so the token match is what to rely on.
- When the server answers that it joined the phone to an imported device (`joined_import`), whether on the first registration or when a token that arrives later matches one, the SDK keeps that device's id, external user id and tags unless the app has set its own, so the next update does not clear them. The SDK never sends an empty external user id unless the app called `logout()`. If the user had opted out in the old app, the SDK starts opted out (`optedIn` is false) until the app calls `optIn()`. A phone that had never allowed notifications is subscribed once the SDK reports that it does.
- Keep the Firebase project and the APNs team and bundle ID the old SDK used. Tokens from another project or bundle are new tokens, and those phones register as new devices.

The server side of the move (export, dry run, cut-over, rollback) is in "Migrating from another provider" in the [runbook](https://github.com/getlicensed/signalpost/blob/main/docs/runbook.md#migrating-from-another-provider). Import the subscribers before you ship the app release with this SDK, and remove the OneSignal SDK in that same release.

### Move an app's code

The public API mirrors `onesignal_flutter` 5.5.1 member for member: the same namespaces, method names, positional and named parameters, return types, listener and observer types, and event and state classes with the same fields. To move an app:

1. In `pubspec.yaml`, replace `onesignal_flutter` with `signalpost_flutter` (see [Install](#install)).
2. Replace `import 'package:onesignal_flutter/onesignal_flutter.dart';` with `import 'package:signalpost_flutter/signalpost_flutter.dart';`.
3. Rename `OneSignal` to `Signalpost`, and the `OS` prefix of every type to `SP`: `OSLogLevel` becomes `SPLogLevel`, `OSNotificationClickEvent` becomes `SPNotificationClickEvent`, and `OSiOSSettings` becomes `SPiOSSettings`. Listener typedefs such as `OnNotificationClickListener` and the class `LiveActivitySetupOptions` keep their names. Do not rename `OSError` from `dart:io`.
4. Add the client key to `initialize`: `Signalpost.initialize(appId, clientKey: 'pk_live_...')`.

Members whose OneSignal name contains the brand are renamed:

| OneSignal Flutter SDK | signalpost_flutter |
| --- | --- |
| `OneSignal.User.getOnesignalId()` | `Signalpost.User.getSignalpostId()`. Returns the Signalpost device id, the same as `pushSubscription.id`. |
| `OSUserState.onesignalId` | `SPUserState.signalpostId`. The Signalpost device id. |
| `OneSignalDebug`, `OneSignalUser`, `OneSignalPushSubscription`, `OneSignalNotifications`, `OneSignalSession`, `OneSignalLocation`, `OneSignalInAppMessages`, `OneSignalLiveActivities` | `SignalpostDebug`, `SignalpostUser`, and so on. Apps reach them only through `Signalpost.Debug`, `Signalpost.User` and the other namespaces. |

These members keep their name and do something slightly different:

| Member | On Signalpost |
| --- | --- |
| `initialize(appId)` | Also needs `clientKey:`. `apiUrl:` defaults to the production server. |
| `login(externalId)` | Also takes `userToken:` for [identity verification](#identity-verification). |
| `loginWithJWT(externalId, jwt)` | Deprecated, as in OneSignal. Works, as `login(externalId, userToken: jwt)`. |
| `User.pushSubscription.id` | The Signalpost device id. Send it to your backend where you sent the OneSignal player id. |
| `User.trackEvent(name, properties)` | Records the custom event `name`, the same as `Session.addOutcome`. The name must match `^[a-z0-9_.-]{1,64}$`. Signalpost does not store `properties`; the SDK drops them and warns once. |
| `Notifications.permissionNative()` | Returns the permission on Android too, not only `authorized` or `denied`. Never returns `ephemeral`. |
| `SPNotificationClickEvent.preventDefault()` | Does nothing. Signalpost never opens a push's URL itself, so there is nothing to prevent. |
| `SPNotification.notificationId` | Empty for a push from another sender. In a will-display event for such a push, an id the SDK makes up so `preventDefault` and `display` still work. |
| `SPNotification.additionalData` | The push's custom `data` keys, without the reserved `signalpost_*` keys. |
| `SPNotification.bigPicture` | The image URL on both platforms. `attachments` is always null. |
| `templateId`, `templateName`, `relevanceScore`, `interruptionLevel`, `groupedNotifications`, `ledColor`, `fromProjectNumber`, `priority`, `backgroundImageLayout` on `SPNotification` | Always null. Signalpost does not send them. |
| `InAppMessages.addTrigger(key, value)` | A numeric comparison in the message reads the value as a number. |
| `SPInAppMessageClickResult.closingMessage` | Always true: every click closes the message. |

These members exist so that code compiles, but Signalpost does not support the feature. Each does nothing and logs one warning at `warn` level the first time it is called:

- `Debug.setAlertLevel`
- `User.addAlias`, `User.addAliases`, `User.removeAlias`, `User.removeAliases`
- `User.addEmail`, `User.removeEmail`, `User.addSms`, `User.removeSms`
- `Location.requestPermission`, `Location.setShared`, `Location.isShared` (always false)
- `LiveActivities.enterLiveActivity`, `exitLiveActivity`, `setupDefault`, `startDefault`, `setPushToStartToken`, `removePushToStartToken`

These are Signalpost only, with no OneSignal equivalent: `Signalpost.updateUserToken`, `Signalpost.addUserTokenInvalidatedListener` and `removeUserTokenInvalidatedListener` for identity verification, and `Signalpost.Notifications.addReceivedListener` and `removeReceivedListener`.

OneSignal's `lifecycleInit()` and `Notifications.onNotificationPermissionDidChange()` are public only so that its own plugin can call them, and have no Signalpost equivalent.

Other differences to know:

- Signalpost has no user record separate from the device. `login` sets the device's external user id, and the server finds a user's devices by that id.
- Event and state classes are read-only. OneSignal's have settable fields.
- Android shows buttons, large icons and group summaries built by the SDK only when the push is data-only (`android_delivery: sdk`). See "Android data-only delivery" in PAYLOAD.md.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| No device id after launch | Set `SPLogLevel.debug` and look for `Waiting: no push token yet`. On Android, `google-services.json` is missing or the Gradle plugin is not applied. On iOS, the Push Notifications capability is missing, or you run on a simulator older than iOS 16 or without Apple silicon. |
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
| An in-app message never shows | Set `SPLogLevel.info`. Check that `arePaused()` is false, every trigger holds (an `app_open` message shows only at session start, which needs 30 seconds in the background), and the message has not reached its frequency cap on this device. |
| An in-app button does not open a deep link | A click listener is set, so the SDK leaves routing to it. Route `event.result.url` in the listener. |
| Nothing is sent at all | `consentRequired(true)` is set and `consentGiven(true)` was never called. |
| `adb devices` lists the phone as `unauthorized` | Unlock the phone and accept the **Allow USB debugging** prompt. If no prompt shows, unplug the cable and plug it in again. |
| `adb devices` does not list the phone at all | The cable may carry charge only. Use a data cable, and check that **USB debugging** is on in **Developer options**. |
| `adb install` is refused, such as with `INSTALL_FAILED_USER_RESTRICTED` | Some phones also need **Install via USB** turned on in **Developer options**. |
| The app cannot reach a server on your Mac | The phone and the Mac must be on the same Wi-Fi, without guest isolation. Allow `signalpost` when macOS asks about incoming connections. Use a debug build with [plain HTTP allowed](#allow-plain-http-in-debug-builds), and the address that `make run-live` printed, such as `http://192.168.1.20:8081`. |

## Versions and server compatibility

Releases are git tags of the form `vX.Y.Z` on this repository, following semantic versioning. Before 1.0.0, a minor version (0.4.0 to 0.5.0) may change the API. [CHANGELOG.md](CHANGELOG.md) lists each release.

An SDK version works against an older server in most cases: an endpoint the server does not have answers 404, and the SDK carries on without that feature. The exception is a registration without a push token, which 0.3.0 and later send and a server before phase 3 refuses. The features need these server releases. The server has no version tags, so each release is named by its migrations, as the [runbook](https://github.com/getlicensed/signalpost/blob/main/docs/runbook.md#rolling-deploy) does.

| SDK | Feature | Server release it needs | Against an older server |
| --- | --- | --- | --- |
| 0.1.0 | Devices, tags, opens, sessions, outcomes | Audience release, migration 0005, for sessions and outcomes | Sessions and outcomes answer 404 and are skipped. |
| 0.2.0 | Opt-out that keeps the device, received receipts | Phase 2, migrations 0006 to 0010 | Receipts answer 404. The console shows no Received count. |
| 0.3.0 | In-app messages, registration before a push token | Phase 3, migrations 0011 and 0012 | The server refuses a registration without a token (400), and in-app calls answer 404. Ship 0.3.0 or later only after the server has phase 3. |
| any | Joining an imported device (`joined_import`) | Subscriber import, migrations 0013 and 0014 | The server never answers `joined_import`, so the SDK does not adopt the imported identity. |
| 0.4.0 | `userToken` for identity verification | Identity verification, migration 0015 | The server ignores the `Authorization-User` header. The SDK works, and the token has no effect. |
| 0.5.0 | A public API that mirrors `onesignal_flutter` 5.5.1 | No new server release | Same as 0.4.0. |

The reverse also holds. Once an app is set to **Required** identity verification, builds with an SDK older than 0.4.0 can no longer log a user in.

## Reference

- [docs/api-reference.md](docs/api-reference.md) lists every call, and how the SDK talks to the server.
- [docs/in-app-messages.md](docs/in-app-messages.md) has the in-app message rules, layouts, and button actions.
- [PAYLOAD.md](PAYLOAD.md) is the push payload contract between the server and the SDK, and how to keep its test fixture in sync.
- [CHANNEL.md](CHANNEL.md) is the contract between the Dart layer and the native layer.
- [TESTING.md](TESTING.md) is the manual test guide for the example app, Signalpost Tester, and the SDK's integration tests.
- [example/](example/) is Signalpost Tester. Its [README](example/README.md) shows how to point it at a server.
