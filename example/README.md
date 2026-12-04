# Signalpost Tester

The example app for `signalpost_flutter`. It shows the device id, token and permission, and lets a tester log in, edit tags, send outcomes and watch pushes arrive. See [../TESTING.md](../TESTING.md).

Point it at a server on the **Settings** tab, or at build time with `--dart-define=SIGNALPOST_API_URL=...`, `SIGNALPOST_APP_ID` and `SIGNALPOST_CLIENT_KEY`. Debug builds may use plain HTTP to a Mac on the Wi-Fi; see [../TESTING.md](../TESTING.md), "Connect the app".
