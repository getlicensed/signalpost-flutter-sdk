# Signalpost Tester

The example app for `signalpost_flutter`. It shows the device id, push token, and permission. It lets a tester log in, edit tags, send outcomes, set in-app triggers, and watch pushes arrive. [../TESTING.md](../TESTING.md) is the full tester walkthrough.

## Point it at a server

Choose one of these. Values saved on the **Settings** tab win over values built in.

- **On the phone.** Open the **Settings** tab. Enter the **API URL**, the **App id**, and the **Client key**, and select **Save**. Close the app fully and open it again.
- **At build time.** Pass `--dart-define` values to `flutter run` or `flutter build`:

  ```sh
  flutter run --dart-define=SIGNALPOST_API_URL=https://push-sdk.example.com \
    --dart-define=SIGNALPOST_APP_ID=hrms --dart-define=SIGNALPOST_CLIENT_KEY=pk_live_...
  ```

Get the app id and a client key (`pk_...`) from the console, under **Settings**, then **API keys & IDs**. Never put a server key (`sk_...`) in the app.

## Run it against a server on your Mac

1. Start the server with `make run-live` in the server repo. It prints the address for phones, such as `http://192.168.1.20:8081`.
2. Put the Firebase project's `google-services.json` for the package `com.signalpost.tester` in `android/app/`. Without it the app builds, but gets no push token.
3. Connect the phone with a data cable and accept its USB debugging prompt. Check that `adb devices` lists it as `device`.
4. Build and install a debug build:

   ```sh
   flutter build apk --debug --dart-define=SIGNALPOST_API_URL=http://192.168.1.20:8081 \
     --dart-define=SIGNALPOST_APP_ID=hrms --dart-define=SIGNALPOST_CLIENT_KEY=pk_live_...
   adb install -r build/app/outputs/flutter-apk/app-debug.apk
   ```

Debug builds allow plain HTTP to any host on Android, through `android/app/src/debug/res/xml/network_security_config.xml`. Release builds do not. The server's [setup guide](https://github.com/getlicensed/signalpost/blob/main/docs/setup-guide.md) has every step, from `make up` to a test push.
