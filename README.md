# HES Mobile

Standalone Android app for the Human Efficiency System, maintained separately from Assimilis Mobile.

- Android application ID: `com.assimilis.hes`
- Flutter entry point: `lib/main.dart`
- App flavor / HES screen: status, quests, trackers, abilities, activity log, and evolution
- Assimilis V2 sync: `POST /v1/hes/ops` (log_event), `GET /v1/hes/profile`, `GET /v1/hes/alerts`, `POST /v1/hes/alarms/ack`
- Android notifications include high-priority quest pings and full-screen alarm intent support (Android controls whether a full-screen notification is allowed).
- Offline activity events are persisted locally and queued for upload when a Hermes connection is available.

## Build

GitHub Actions runs `.github/workflows/build-apk.yml` on pushes to `main` and on manual dispatch. The workflow runs `flutter pub get`, `flutter analyze`, and builds an arm64 release APK artifact named `hes-mobile-apk`. If the Android signing secrets are absent, it currently uses a debug signing key; configure the `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD` repository secrets for stable signed updates.

## Configuration and security

Connect the app to the user's own HTTPS Hermes/Assimilis V2 server from the VPS Link button. The base URL and password are stored using app preferences and Android secure storage respectively. Do not commit credentials, keystores, or generated APKs.

The client expects the server to expose the HES endpoints above and authenticate them through the Hermes web session. Notification delivery while the app is terminated still needs a supported push/background delivery mechanism; periodically polling only while the UI is open is not equivalent to push delivery.
