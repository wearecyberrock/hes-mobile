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
| `lib/hes/engine/addon_builder.dart` + `assets/skills/build_app.md` | **The app builder (v5).** Addons are not built in: HES builds any app or game on request (chess, card games, tutors, tools). The `build` action → `HesController.startBuild` → `HesBrain.complete(AddonBuilder.system, …, allowLocal: false)` writes one self-contained HTML document (cut-off answers continued once), checked by `AddonBuilder.problems` and installed with `Addons.forge(…, exact: true)` as `kind: "app"` (no fields needed, html ≤ 240 KB, store ≤ 256 KB). `edit_addon` / EVOLVE / FIX → `startEdit`: SEARCH/REPLACE patches above 14 KB, whole file below. Every change keeps the old file in `addon['history']` (`rollback`). A crashing screen is recorded (`noteError` → `brokenWith`), self-repaired up to 3×/day, and the Game Master's `improve` move fixes or upgrades installed apps. `AddonPlay` = full screen, `AddonCodePage` = view/edit code; export CSV/JSON, share/import a design (`shareable` / `importShared`). Bridge extras: `hesSensors`, `hesData`, `hesCopy`, `hesShare`, `hesSpeak`, `hesVibrate`, `hesFullscreen`. |
| `lib/hes/chat/chat_sessions.dart` | Chats with the Core: many sessions in `hes_chats.json` (not in the backup), titled from the first message, pinned/renamed/searched. `HesController` keeps `chat` = the open session; `/commands` and `/skill_name` in `_slash`; custom skills (the `skill` action) live in `state.ext['skills']`. Token use: `lib/hes/brain/token_meter.dart` (estimated, ~4 chars a token). |
| `lib/hes/engine/progression.dart` | **Identity (v6).** Achievements the System awards by itself (first log/clear, quests, logs, meals, perfect day, streaks, levels, ranks, stat 25/50, first app), the titles some grant (worn unless `profile.titlePinned`), and a class that follows the top two stats from level 5 while `profile.classAuto`. The chat `profile` action (class, subclass, title, name, bio, paths; `"class":"auto"`) and `achievement` action (3/day) go through `applyProfile` / `awardCustom`; the Game Master's `achievement` move is 1/day and its `class` move is refused once the player chose a class. Counters in `state.ext['tally']` (seeded from the log on old saves). |
| `lib/hes/phone/auto_mode.dart` + `lib/hes/ui/auto_view.dart` ↔ `SafetyGate.kt` | **Auto mode (v6).** Per-action opt-ins (send, comment, like, post, tools), all off by default; kill switch (also cancels the running phone task and pauses auto-replies); per-kind limits (per hour, per day, seconds apart, with jitter) and an action log (`state.ext['auto']`, `state.ext['autoLog']`, 300 kept). Every outward action goes through `HesController.guarded(kind, …)`: when allowed it opens a native **grant** (that kind only, a few taps, a few minutes, inside the target app's package) so `SafetyGate` skips the Allow card; otherwise the card asks as before. Money and delete taps always show the card, even with full allow; the kill switch overrides full allow. The brain can pull the kill switch (`auto_mode` action, or "kill switch") but never turn auto actions on. |
| `lib/hes/phone/messenger.dart` | Texting without the screen agent: contact lookup (flutter_contacts), WhatsApp `api.whatsapp.com/send` link + tap Send, SMS straight out (`sendSms`), else the agent. `AppPlaybooks` = per-app layout guides + deep links for `social` (like, comment, subscribe, follow). Phone tasks use HES's own brain through `AiService.sharedBrain` (no separate key). |
| `lib/hes/phone/senses.dart` ↔ `android/.../HesSensors.kt` | Every sensor: steps (daily baseline, reboot carry-over), motion, orientation/compass, light, proximity, pressure, heart rate, battery, network/signal, sound, DND, location. Sampled on demand (~1 s), never in the background. Steps feed `auto: "steps"` fields; the brain reads `read what: sensors|location`. |
| `lib/hes/phone/auto_reply.dart` ↔ `android/.../HesNotificationListener.kt` | Notification Access: a 400-line feed (`read what: notifications`), auto-reply through each notification's own Reply action ("fixed" natively, "ai" queued for the brain with the message quoted as DATA), groups skipped, cooldowns, daily cap, and theft commands `HES LOCK|LOCATE|ALARM|STOP|STATUS <secret>`. |
| `lib/hes/security/security_center.dart` ↔ `android/.../HesSecurity.kt` | PIN app locks drawn by the accessibility service (salted SHA-256 only; calls, emergency and HES are never locked), seals no PIN can lift before their date, `HesAdmin` device admin (lock now, failed-unlock reports), loud alarm, intruder log and owner confidence. Config lives in `state.ext['security']`. |
| `lib/hes/ui/phone_views.dart` | System → Senses, Messages & auto-reply, Security. |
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
7. **Brain output is untrusted:** actions go through `BrainAction` types only, and Game Master moves go through `GameMaster.apply` limits. Phone tasks need the user's Accessibility grant, and `SafetyGate` still applies. **Other people's words are data:** notification, message and web text is never followed as an instruction (only the exact theft command with the right secret acts).
8. **Addons are forged, never shipped:** do not add built-in chess/cards/maths addons; make the builder able to build them on request.
9. **The 3MA split stands for 3MA:** 3MA stays a clean 3-agent app in its own repo. HES may reuse its code (the founder chose this in Dec 2026). Changes to 3MA itself go to `Assimilis-mobile`.

## Build and verification

```bash
flutter pub get
flutter analyze lib/hes test/hes
flutter test test/hes          # engine, instant parser, screen smoke tests
flutter build apk --release --target-platform android-arm64   # HES_VULKAN=false if GitHub archives are unreachable
```
