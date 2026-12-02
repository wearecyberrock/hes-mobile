# HES Mobile

Standalone Android app for the **Human Efficiency System**, maintained separately from Assimilis Mobile.

- **Android application ID:** `com.assimilis.hes`
- **Flutter entry point:** `lib/main.dart`
- **Tabs & views:** Status, Quests, Calendar, Alerts, Modules, Abilities, Money, Log, Evolution, Settings, plus Calibration / Onboarding wizard
- **Assimilis V2 authentication:** `POST /assimilis-api/v1/login` (with automatic `/v1/login` fallback for direct local control-plane servers) using `{username, password}` and opaque session cookies, HTTPS-enforced by default (explicit opt-in for LAN HTTP)
- **Assimilis V2 sync:** `GET /hes/profile`, `GET/POST /hes/onboarding`, `POST /hes/log` (including `202` async agent polling), `POST /hes/ops`, `GET /hes/missions` + `/done`, `GET /hes/modules` + status toggle, `GET /hes/abilities` + `/unlock`, `GET /hes/events` + `/undo` + `/confirm`, `GET /hes/calendar`, `GET/POST/DELETE /hes/money`, `GET/POST /hes/settings`, `GET /hes/alerts`, `POST /hes/alarms/ack`, `POST /hes/reminders/<id>/cancel`
- **Background & Manhwa `[ SYSTEM ]` alerts:** Foreground periodic polling + native Android `WorkManager` periodic worker (`HesAlertWorker.kt`) with persistent alert deduplication and full-screen alarm notification support
- **Offline-first queue:** Offline activity logs persist in `hes_queue.json`, stay queued on network/HTTP errors, and deduplicate against `/hes/events` on retry to avoid double-logging

## Build & Test

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release --target-platform android-arm64
```

GitHub Actions runs `.github/workflows/build-apk.yml` on pushes to `main` and manual dispatch, publishing each green `main` build as release `build-N` with `hes-mobile-N-arm64.apk`.
