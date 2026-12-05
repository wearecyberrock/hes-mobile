# AGENTS.md: instructions for AI coding agents working on HES

Before making architectural, UI or feature changes, **read [`FOUNDER_VISION_AND_PROMPTS.md`](./FOUNDER_VISION_AND_PROMPTS.md) in full**.

## Quick orientation

- **Product:** HES (Human Efficiency System), a standalone, offline-first Android Life OS by Agentsar (RAH Holdings).
- **Package:** `com.assimilis.hes`. Never `com.assimilis.mobile`, which belongs to **3MA** (`wearecyberrock/Assimilis-mobile`).
- **Stack (since v4.0.0, Dec 2026):** Flutter 3 / Dart, GetX. Built on the 3MA codebase: PrivateLM (local GGUF via llama.cpp), PocketStrike tools, PrivateAgent accessibility phone control. Native Kotlin for the guard, alarms, calendar and launcher. The old React + Capacitor app was replaced, and its sources are in git history before this change.

## Source map

| Path | Responsibility |
|---|---|
| `lib/hes/engine/` | Rigid, deterministic core: `models.dart` (state, schema 4) and `engine.dart` (XP, levels, ranks, dailies at 04:00, Penalty Zone, momentum, streak titles, shop, skills and rust, meals, guard rules and Pacts, alarms, Fog of War). Pure Dart, covered by `test/hes/engine_test.dart`. |
| `lib/hes/brain/` | `actions.dart`: the action schema the models answer in, plus `InstantParser` (common orders without a model). `brain_router.dart`: source order Assimilis → ChatGPT → API key → System Core (local GGUF), and the System Core download. |
| `lib/hes/brain/skills.dart` + `assets/skills/*.md` | Skills: plain-text playbooks (front matter `name/when/triggers/photo`). The brain gets the ones that fit the message or photo; add a file and list it in `BrainSkill.files`. |
| `lib/hes/brain/game_master.dart` + `assets/roles/game_master.md` | Game Master: periodic AI review (every 3 h, morning review after 04:00) with bounded moves (notice, quest, stat, title, class, remember). Limits are enforced in `GameMaster.apply`, and moves go to the event log as kind `gm`. `GameMaster.rules` is the offline fallback. Run from `HesController.review`. |
| `lib/hes/engine/addons.dart` + `lib/hes/ui/addon_view.dart` + `assets/skills/forge_addon.md` | Auto-evolution. Addons are AI-designed trackers stored as maps in `state.addons`. `Addons.spec` checks every design (field kinds, goal, views, log words, skill, html ≤ 48 KB); `log` checks every value; the `addon` / `track` actions and the Game Master's `addon` move go through it. `addonPanel` draws the views with the `panel` card template. `AddonScreen` runs AI HTML in a web view with a `default-src 'none'` CSP, navigation refused, and only the `HESAddon` bridge (`hesLog`, `hesSave` 32 KB store, `hesQuest` 2/day, `hesNotify` 3/day, `hesAsk` 20/day: limits in `Addons.spend`), whose data is escaped with `safeJson`. `auto` fields are filled from `DaySignals` by `Addons.autofill` (one entry per day, upserted). `rules` (automations) run in `Addons.runRules` once per day each. Unless `settings.addonAutoInstall` is on, Game Master addon moves become `state.addonSuggestions` (`suggest` / `install` / `decline`); `fromData` gives offline suggestions. |
| `lib/hes/ui/cards.dart` | Card templates the AI fills in its JSON `cards`: `food`, `workout`, and `panel` (metrics, bars, rating, list, steps, table, text). |
| `lib/hes/signals/phone_signals.dart` ↔ `android/.../PhoneSignals.kt` | Sleep (phone-down), night use, screen time, pickups, unlocks, apps by category; `SignalDigest` turns them into a table and plain facts for the brain. |
| `android/.../WebFilter.kt` + `HesGuard.onBrowser` | Website Shield: reads browser address bars, adult list on by default (turning it off waits 24 h), the player's own sites. |
| `lib/hes/hes_controller.dart` | The running System: state file (atomic save), runs brain actions, keeps the native guard and alarms in step, briefings, folder sync. |
| `lib/hes/native/hes_native.dart` ↔ `android/.../HesChannel.kt` | Method channel `com.assimilis.hes/system`. |
| `android/.../HesGuard.kt`, `GuardLadder.kt` | Focus Shield inside `AgentAccessibilityService`: foreground tracking, minute counting, warning ladder overlays, TTS, closing apps, reports back to Dart. |
| `android/.../HesAlarms.kt`, `BootReceiver.kt` | Exact alarms (`setAlarmClock`), full-screen insistent notification, repeat re-arm, restore after boot. |
| `lib/hes/sync/snapshot.dart` + `HermesLink.uploadToWorkspace` | Dated folder snapshot, saved locally and uploaded to the Assimilis workspace. |
| `lib/hes/sync/hes_api.dart` | Assimilis HES API client (`/assimilis-api/v1/hes/…`, Bearer `hes_` device token from the pairing JSON): telemetry in the server's `organelle/hes/telemetry.py` shape, sent once per finished day (cursors `apiSentThrough` / `apiSleepThrough`), and HMAC-verified popups (`canonical` must match `popups.py`). Run from `HesController.apiSync`. |
| `lib/hes/sync/hes_update.dart` | Self-update from GitHub releases (`build-N`, versionCode 1000+N), signer check, install; backup/restore lives in `HesController` |
| `lib/hes/voice/hes_voice.dart` | Fish Audio, then the Assimilis voice, then the phone voice. |
| `lib/hes/tools/search_tools.dart` | YouTube and DuckDuckGo search without keys. |
| `lib/hes/ui/` | Manhwa UI: `hes_shell.dart` (4 tabs, notices, alarm ring, home routing), `core_view.dart` (the Core in a web view: `assets/core/core.html`), tabs, Guard, Brain, System pages, `launcher_view.dart` (home screen + app drawer), onboarding. |
| `assets/core/` | `hes-hud.js`: the HES HUD Core, the default face (founder's call, Dec 2026): tick and segment rings, XP band, six stat gauges, scanner, voice ring, "H.E.S. / ASSIMILIS". Data comes from `coreGraph(...)['hud']`. The VPS Core from Elevedenbot (`assimilis-core.js`, `assimilis-eye.js`, `assimilis-logo-live.js`) is kept unchanged and loads with `core.html?core=vps`. |
| `lib/phone_agent`, `lib/workstation`, `lib/hub`, rest of `lib/` | The three agents (Shadow Army). HES reuses their services; keep them working. |

## Non-negotiable rules

1. **Offline-first:** boot, UI, tracking, guard and alarms never need a server. Every cloud brain or voice degrades gracefully.
2. **Privacy Vault stays local:** progress photos, measurements and biometrics are never uploaded. Meal photos go out only if the user turns that on.
3. **Core face:** the HUD Core (`hes-hud.js`) is the face, at the detail level the founder asked for (a Jarvis-style holographic HUD, original artwork, reading H.E.S. / ASSIMILIS). Never swap it for a plain circle. Keep the VPS Core files unchanged, and keep the canvas at 100% width and height in `core.html`.
4. **Google Maven mirror first** in `android/settings.gradle.kts` and `android/build.gradle.kts` (avoids CI HTTP 429).
5. **Essentials are never blocked:** phone, messages, contacts, camera, settings, clock and emergency (`HesController.essential` and `HesGuard.essential`). The launcher must always offer a way out (Exit System opens the home picker).
6. **No secrets in source or APK:** keys and passwords live in `flutter_secure_storage`, entered by the user.
7. **Brain output is untrusted:** actions go through `BrainAction` types only, and Game Master moves go through `GameMaster.apply` limits. Phone tasks need the user's Accessibility grant, and `SafetyGate` still applies.
8. **The 3MA split stands for 3MA:** 3MA stays a clean 3-agent app in its own repo. HES may reuse its code (the founder chose this in Dec 2026). Changes to 3MA itself go to `Assimilis-mobile`.

## Build and verification

```bash
flutter pub get
flutter analyze lib/hes test/hes
flutter test test/hes          # engine, instant parser, screen smoke tests
flutter build apk --release --target-platform android-arm64   # HES_VULKAN=false if GitHub archives are unreachable
```
