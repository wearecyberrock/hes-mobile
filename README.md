# HES Mobile (V2)

Native Kotlin Android sensor, alarm, and live-coded System popup companion for **HES (Human Efficiency System)** in Assimilis V2/V3.

## Highlights

- **100% Local-First (No VPS Required):** Pairs directly to Assimilis Desktop over Wi-Fi / LAN / Tailscale (`http://<lan-ip>:<port>`) OR to an optional Assimilis VPS (`https://...`) with automatic primary -> fallback failover.
- **Bold `HES` Launcher Icon:** Clean dark-hologram `HES` monogram (zero eye, zero mascot).
- **Lean 3-Tab Shell (Zero Duplicated Dashboard):**
  1. **HES Live:** Authenticated server-driven `/hes` dashboard WebView (Dynamic Class, Auto-Evolution, Gym/Domain workouts, Living Journal, Self-Mirror, Telemetry, Money).
  2. **Journal & Rules (Offline-Capable):** Instant offline quick journal queue + synced `<1s` local reflex rules + Soft/Hard popup testers.
  3. **Sensors & Link:** Guided Android permissions wizard + 1-paste Pairing Bundle JSON from `/hes#connect`.
- **Native Android Sensors & Hard/Soft Live Popups:**
  - `HesForegroundService`: persistent low-power daemon syncing UsageStats, Accessibility URLs, bank notifications, offline journals, and polling HMAC-SHA256 signed live-coded popups.
  - `HesAccessibilityService`: `<1s` offline URL/app reflex guard with `GLOBAL_ACTION_HOME` hard exit and built-in password-manager / bank-login exclusion.
  - `HesNotificationListener`: automatic bank transaction alert capture (skips OTP/2FA codes) directly into HES Money.
  - `HesOverlayService`: transparent `SYSTEM_ALERT_WINDOW` WebView rendering live-coded Assimilis HTML/CSS/JS with native `window.HES` bridge.
  - `HesVoicePlayer` + Popup Talk-Back: popups speak aloud in Fish Audio **JARVIS** voice (offline Android UK TTS fallback), and you can tap **Talk to JARVIS** inside any popup or Tab 2 to speak back to your connected Desktop or VPS Assimilis AI model.

## Build

GitHub Actions (`.github/workflows/build-apk.yml`) runs unit tests, signs with the repository keystore, builds the ARM64 release APK (`hes-mobile-<build>-arm64.apk`), and publishes it to GitHub Releases (automatically served by Agentsar).
