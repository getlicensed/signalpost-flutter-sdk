# Testing the SDK with Signalpost Tester

This guide is for a tester who checks push notifications on a real phone. You do not need to write code. A developer does the build steps marked **(developer)** once.

You need:

- A Signalpost console you can sign in to, with an app whose APNs key (iOS) or Firebase credentials (Android) are uploaded.
- An iPhone or an Android phone.
- For iOS: a Mac with Xcode, and an Apple developer account that can sign the app. For Android: a Firebase project with an Android app for the package `com.signalpost.tester`.

## 1. Get a client key from the console

1. Sign in to the console and open the app you want to test.
2. Open **Settings**, then **API keys & IDs**.
3. Note the **App ID**, for example `hrms`.
4. Select **Add key**. Choose kind **Client**, name it `tester-<your name>`, and select **Create key**.
5. Copy the key now. It starts with `pk_` and is shown only once. Keep it in your password manager.

Never use a **Server** key (`sk_`) in the tester app. A server key can send pushes to every user.

## 2. Install the app on Android (developer, then tester)

1. **(developer)** Download `google-services.json` for `com.signalpost.tester` from Firebase and put it in `example/android/app/` of this repo.
2. **(developer)** Build and install:

   ```sh
   cd example
   flutter build apk --debug
   adb install build/app/outputs/flutter-apk/app-debug.apk
   ```

   Or send the APK file to the tester, who opens it on the phone and allows the install.
3. Open **Signalpost Tester** on the phone.

## 3. Install the app on iOS (developer, then tester)

1. **(developer)** Open `example/ios/Runner.xcworkspace` in Xcode (run `flutter pub get` and `pod install` in `example/ios` first).
2. **(developer)** Select the Runner target. Under **Signing & Capabilities**, choose your team and, if needed, change the bundle id from `com.signalpost.tester` to one your team owns. Upload an APNs key for that bundle id in the console.
3. **(developer)** For images and buttons, add the Notification Service Extension as [Add the Notification Service Extension](README.md#add-the-notification-service-extension) in the README describes.
4. **(developer)** Connect the iPhone and run `flutter run --release`, or archive and distribute through TestFlight. A build from Xcode uses the APNs sandbox; set the console's APNs environment to match.
5. Open **Signalpost Tester** on the iPhone.

## 4. Connect the app

1. Open the **Settings** tab.
2. Enter the **API URL** (for example `https://push.example.com`), the **App id** and the **Client key**.
3. Leave **Require consent** off unless you are testing consent.
4. Select **Save**. Close the app fully (swipe it away), then open it again.
5. Open the **Actions** tab and select **Request permission**. Allow notifications.
6. Open the **Device** tab. Within a few seconds you see a **Device id**, a **Push token**, permission `granted` and opted in `yes`.
7. Select the copy button next to **Device id**. You need it to send a test push.

If the device id stays "not registered yet", see [Troubleshooting](README.md#troubleshooting) in the README.

**(developer)** To skip typing on the phone, build the connection in. Values saved on **Settings** still win:

```sh
flutter run --dart-define=SIGNALPOST_API_URL=https://push-sdk.example.com \
  --dart-define=SIGNALPOST_APP_ID=hrms --dart-define=SIGNALPOST_CLIENT_KEY=pk_live_...
```

To test against a Mac on the same Wi-Fi (`make run-live`), use `http://<mac-lan-ip>:8081` as the API URL. Debug builds allow plain HTTP on Android (`android/app/src/debug/res/xml/network_security_config.xml`); release builds do not. Option 1 of the server's [setup guide](https://github.com/getlicensed/signalpost/blob/main/docs/setup-guide.md) walks through it, and "Test on your own phone before AWS" in the [integration guide](https://github.com/getlicensed/signalpost/blob/main/docs/integration-guide.md#test-on-your-own-phone-before-aws) has the server side.

## 5. Check user and tags

1. On **Actions**, enter an external id such as `tester_01` and select **Log in**.
2. Add a tag: key `department`, value `qa`, then select the plus button.
3. In the console, open **Audience**, then **Users & subscriptions**, and search for `tester_01`. The device shows the external id and the tag.
4. Select **Log out** in the app. After a few seconds the console shows no external id for the device.

## 6. Send a test push from the console

1. In the console, open **Messages**, then **Push**, and select **New push**.
2. Under **Audience**, choose **Send to specific devices** and paste the device id.
3. Under **Message**, enter a title and a body. Optional: enter a **Launch URL or deep link** such as `hrms://test`, and an **Image URL** (HTTPS).
4. Select **Review and send**, then send.

Check each of these on the phone:

| Test | How | Expected |
| --- | --- | --- |
| App closed | Swipe the app away, then send. | The notification appears. Tapping it opens the app, and the **Log** tab shows "Clicked" with the deep link. |
| App in background | Press Home, then send. | The notification appears. Tapping it shows "Clicked" in the log. |
| App open | Keep the app on screen, then send. | A banner appears and the log shows "Foreground ... shown". |
| Paused foreground | On **Actions**, turn on **Pause foreground display**, then send with the app open. | No banner. The log shows "Foreground ... held back (paused)". |
| Image | Send with an image URL. | Android shows the big picture when expanded. iOS shows it only with the service extension. |
| Two taps | Send one push, tap it, send nothing else. | The report counts one open. |
| Buttons | Add two buttons, one with a URL. | Both buttons show (iOS needs the service extension). Tapping the one with a URL logs "Clicked" with that URL. |
| Opt out | On **Device**, select **Opt out**, then send. | No notification. The device id stays the same, and the console shows the device as "Unsubscribed in the app". **Opt in** turns it back on with the same id. |

## 7. Send an outcome

1. On **Actions**, under **Outcomes**, keep `payslip_viewed` or enter another name, and select **Send outcome**.
2. Enter a value such as `12.5` and send again.
3. Select **Send once** twice. Only the first one is sent today; the second is skipped for 24 hours.

Outcomes appear in the console once the server supports them (phase 1). Before that, the server ignores them and the app keeps working.

## 8. Check the report

1. In the console, open **Messages**, then **Push**, and select the message you sent.
2. Check that **Sent** is 1 for your device, **Received** is 1 once the phone got it, and **Opened** is 1 after you tapped it. Received needs the iOS App Group, or `sdk` Android delivery when the app was in the background.
3. In the per-device results, find your device id. Its status is **opened**.

## 9. Consent (optional)

1. On **Settings**, turn on **Require consent**, select **Save**, and restart the app.
2. Add a tag on **Actions**. The console does not show it.
3. Turn on **Privacy consent given**. Within a few seconds the console shows the tag.

## 10. In-app messages

1. In the console, open **Messages**, then **In-app**, and create a message. Use layout **Modal**, one trigger **Custom trigger** `level` **is greater than** `5`, and **How often one device shows it** set to **Once**. Activate it.
2. Close the app fully and open it again, so it fetches the new message.
3. Open the **In-app** tab. Enter key `level`, value `6`, and select the plus button. The message appears.
4. Select a button. Open the **Log** tab: you see "In-app will display", "In-app displayed", "In-app click" and "In-app dismissed".
5. Set `level` to `7`. The message does not appear again, because it shows once.
6. For an event trigger, create a message with trigger **Custom event** `checkout_done`, then select **Fire event** on the **In-app** tab.
7. Turn on **Pause in-app messages** and fire the event again. Nothing appears. Turn it off: the message appears only if its triggers still hold, and an event trigger holds only at the moment the event fires.
8. Check each layout (modal, full screen, top banner, bottom banner) in light and dark mode. The close button and the content stay clear of the notch and the home indicator.

## Report a problem

Include the phone model and OS version, the device id from the **Device** tab, the time you sent the push, and a screenshot of the **Log** tab.

## Integration test (developer)

`test/backend_integration_test.dart` drives the SDK's HTTP layer against a running server, without a phone. It registers a device with a token, and an iOS device without one that fetches in-app messages before its token arrives. `test/import_integration_test.dart` imports two subscribers through the API and checks that both kinds of join the server can make (a later token by `PATCH`, and a token match with no old subscription id) keep the imported external id and tags through later updates; run it the same way. Start a local stack on its own database and port. Run the first part in a checkout of the server repo, [getlicensed/signalpost](https://github.com/getlicensed/signalpost), after `make up` started Postgres and LocalStack:

```sh
# In the server checkout:
docker exec signalpost-postgres-1 psql -U signalpost -d postgres -c "CREATE DATABASE signalpost_sdk"
export SIGNALPOST_DATABASE_URL='postgres://signalpost:signalpost@localhost:55432/signalpost_sdk?sslmode=disable'
export SIGNALPOST_HTTP_ADDR=127.0.0.1:8093 SIGNALPOST_PROVIDERS=fake
# plus the other Makefile defaults, own SQS queue names (SIGNALPOST_QUEUE_HIGH and so on),
# and dummy Google sign-in values such as SIGNALPOST_GOOGLE_CLIENT_ID=1234-abc.apps.googleusercontent.com
go build -o /tmp/signalpost ./cmd/signalpost
/tmp/signalpost migrate && /tmp/signalpost admin-bootstrap sdk-test   # prints the admin key
/tmp/signalpost api & /tmp/signalpost relay & /tmp/signalpost worker &

# In this repo:
SIGNALPOST_IT_URL=http://127.0.0.1:8093 SIGNALPOST_IT_ADMIN_KEY=ak_live_... flutter test test/backend_integration_test.dart test/import_integration_test.dart
```

The SQS queues named in `SIGNALPOST_QUEUE_*` must exist in LocalStack first, for example `docker exec signalpost-localstack-1 awslocal sqs create-queue --queue-name sdk-push-high` for each.

Drop the database when done. `tool/mutants.sh` checks that each behavioural unit test catches a deliberate break.
