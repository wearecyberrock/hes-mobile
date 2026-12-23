# HES (Human Efficiency System)

> **Working on HES as an AI agent or contributor?** Read [`FOUNDER_VISION_AND_PROMPTS.md`](./FOUNDER_VISION_AND_PROMPTS.md) and [`AGENTS.md`](./AGENTS.md) first.

HES is a manhwa-style `[ SYSTEM ]` for real life, running as a standalone Android app (`com.assimilis.hes`). It turns your days into quests, levels you up for doing them, warns you when you drift, and can act on your phone for you. Its face is the HES HUD Core: a living holographic ring display reading **H.E.S. / ASSIMILIS**, wired to your level, XP, stats and quests. Everything runs on the phone. If you pair your Assimilis, HES can use its models and sends it a dated folder of everything it recorded.

## What it does

| | |
|---|---|
| **Status** | Level, rank (E → Monarch), the six stats (VIT STR INT WIS CHA DSC), AP to spend, coins, streak, momentum, today's calories and protein, and screen time. |
| **Quests** | 3–5 daily quests built from your maxing paths (looksmax, moneymax, personalitymax, physique, mind, discipline), issued at 04:00. Also urgent, boss, dungeon (calendar), side, hidden and recovery quests. Missing dailies puts you in the Penalty Zone. |
| **Core** | Talk, type or scan with the camera. The System answers, then acts: logs workouts and meals, makes quests, shields apps, sets alarms, adds calendar events, opens or closes apps, runs phone tasks, and searches YouTube and the web. |
| **Wahgwan** | Clients, WhatsApp chats, money, posts and everything that waits for your yes, from HES on your laptop. Link it once with a code; the connection is encrypted and only that laptop is trusted. |
| **Focus Shield** | Per-app rules: daily limit, until your dailies are done, bedtime or always. The warning ladder goes NOTICE at 50%, then VOICE at 80%, then DEBUFF at 100% (2-minute grace), then CLOSE, then LOCKOUT. **Pacts** lock a rule: loosening it waits 10 minutes. 15-minute passes cost coins. Phone, messages, camera and settings can never be shielded. |
| **Alarms** | Exact alarms that ring through Do Not Disturb, on a full-screen wake quest. They survive reboots. |
| **Home screen** | Optional launcher: the living Core, today's quests and your stats, plus a drawer with every app (search, A–Z, recent and most used, categories). Shielded apps show greyed with their unlock cost. Classic mode or **Exit System** are in the corner menu. |
| **Brain** | The source is Auto, My Assimilis (any model it has: Claude, ChatGPT, Antigravity…), a ChatGPT sign-in, an API key (optional), or the **System Core**: Qwen2.5 3B or LFM2.5 1.2B running offline on the phone, picked by RAM and installed during first setup (or later with one tap). Simple orders ("I did 50 push-ups", "wake me at 6:30") run instantly without any model. |
| **Game Master** | Every 3 hours, and first thing each day, the brain reviews your day, sleep (phone-down time), late-night use, screen time and pickups. It can pop a notice ("SLEEP DEBT: 5h20, 4h50, 5h10"), set a quest, nudge a stat, or change your class or title. Its playbook is `assets/roles/game_master.md`. Hard limits are enforced in code: one popup, 2 quests a day, ±1 per stat a day, class and title once a week. With no brain reachable, built-in rules still catch sleep debt. |
| **Auto-evolution** | HES grows the functions you need. Ask for anything ("I need to watch my sugar", "track my TikTok time", "a study planner with a 25-minute timer", "flashcards for my Spanish words") and the Core builds an **addon**: fields (number, count, duration, rating, yes/no, choice, text), a daily or weekly goal, template views (today vs goal, bars, streak, recent, checklist) and a quick-add form. **Phone-filled fields** (sleep, bedtime, screen time, pickups, night use, any app's minutes) fill themselves every day and back-fill a week. **Automations** run daily, weekly or after a log, at most once a day each, and raise a notice or a quest ("20:00, TikTok over 45 min: warn me"). A **custom screen** coded by the AI turns an addon into any tool: planners, timers, flashcards, budgets. The screen runs with no network, and its bridge lets it log, keep its own data (`hesSave`), add quests (2 a day), notify (3 a day) and ask the AI (20 a day). Chat logs route to it by keyword ("had a coke" logs 35 g). **Suggestions**: the Game Master and **SUGGEST FROM MY DATA** propose addons from your numbers. They wait for **INSTALL / NO THANKS**, or install themselves if you switch that on. A declined one is not suggested again. Ask it to evolve an addon and your entries are kept. |
| **Updates in place** | **System → Updates & backup** checks GitHub once a day, downloads the new build and installs it over the old one, so nothing is lost and nothing needs uninstalling. A backup goes to Downloads before every update, and **RESTORE** brings everything back on a new phone. See [docs/UPDATES.md](docs/UPDATES.md). |
| **Skills & cards** | Playbooks in `assets/skills/` (food scan, workout, looks scan, sleep coach, life review). A food photo gets portions, calories and macros; a gym log gets sets, volume and PRs. The AI fills card templates that the app draws. |
| **Website Shield** | Adult and hentai sites are blocked in Samsung Internet, Chrome, Firefox, Edge, Brave, Opera and more, on by default; turning it off waits 24 hours. Add your own sites (casinos, forums). There is a tip for network-level Private DNS filtering. |
| **Assimilis data link** | Pair with the code from Assimilis (HES → Connect → Pair a device). Each finished day goes to your Assimilis HES (app time, unlocks, blocked sites), and so does each night's phone-down sleep. The popups Assimilis sends this phone come back as System notices, and any quest they carry is added. Popups are HMAC-checked with the device secret; unsigned ones are dropped. While HES is closed, a background check (every 15 minutes, Android's shortest) shows new popups as notifications; opening HES handles them and clears those notifications. The token it uses is kept encrypted with an Android Keystore key. Password managers and authenticator apps are never sent. |
| **Voice** | Fish Audio Jarvis voice (`s3-pro`), falling back to the Assimilis voice, then the phone's voice. Three personas: System, Constellation, Jarvis. |
| **Sync** | Every N hours HES writes `HES/yyyy-MM-dd_HHmm/` (README, journal.md, stats.json, events.jsonl, quests.json, meals.csv, screen-time.csv, state.json). It keeps a copy on the phone and uploads it to your Assimilis workspace, retrying while Assimilis is offline. Meal photos are only included if you allow it. The Privacy Vault never leaves the phone. |
| **Shadow Army** | The three open-source agents HES is built on, still available in full: PrivateLM (local models), PocketStrike (workstation tools), PrivateAgent (phone automation). |
| **Fog of War** | The Shop and Skills unlock on day 7, Addons on day 14, and the Log on day 30, sooner if your streak gets there first. It can be turned off. |

## Screenshots

Rendered from the app's own widgets with sample data (`flutter test test/screenshots --update-goldens`, see the file for setup). App icons in the drawer are placeholders.

<p align="center"><img src="docs/screenshots/00-core.png" width="360" alt="HES HUD Core"></p>

| Home screen | Status | Quests | Core |
|---|---|---|---|
| ![Home](docs/screenshots/01-home.png) | ![Status](docs/screenshots/02-status.png) | ![Quests](docs/screenshots/03-quests.png) | ![Core](docs/screenshots/04-core.png) |
| **System** | **Focus Shield** | **App drawer** | **Brain** |
| ![System](docs/screenshots/05-system.png) | ![Focus Shield](docs/screenshots/06-focus-shield.png) | ![Apps](docs/screenshots/07-app-drawer.png) | ![Brain](docs/screenshots/08-brain.png) |
| **Alarms** | **Wake quest** | **System notice** | **Onboarding** |
| ![Alarms](docs/screenshots/09-alarms.png) | ![Wake quest](docs/screenshots/10-alarm-ringing.png) | ![Notice](docs/screenshots/11-notice.png) | ![Onboarding](docs/screenshots/12-onboarding.png) |
| **Food scan** | **Workout log** | **Sleep review** | **Game Master** |
| ![Food scan](docs/screenshots/13-food-scan.png) | ![Workout](docs/screenshots/14-workout.png) | ![Sleep review](docs/screenshots/15-sleep-review.png) | ![Game Master](docs/screenshots/16-game-master.png) |
| **Addon forged in chat** | **Addon** | **AI-coded addon screen** | |
| ![Forged](docs/screenshots/18-addon-forged.png) | ![Addon](docs/screenshots/17-addon.png) | ![Custom screen](docs/screenshots/19-addon-custom-screen.png) | |
| **Addon suggestions** | **Filled by the phone** | **AI-coded tool (planner)** | **Updates in place** |
| ![Suggestions](docs/screenshots/20-addon-suggestions.png) | ![Phone data](docs/screenshots/21-addon-phone-data.png) | ![Tool screen](docs/screenshots/23-addon-tool-screen.png) | ![Updates](docs/screenshots/22-updates.png) |

## Build

```bash
flutter pub get
flutter test test/hes
flutter build apk --release --target-platform android-arm64
```

CI (`.github/workflows/build-apk.yml`) runs the tests, builds the signed arm64 APK and, on `main`, publishes the GitHub Release that agentsar.com serves. The llama.cpp Vulkan backend needs a recent `glslc` in `/usr/local/bin`. If GitHub archive downloads are blocked where you build, `HES_VULKAN=false` (or `-Phes.vulkan=false`) builds the System Core CPU-only.

## Permissions HES asks for

Accessibility ("HES Phone Control") lets it warn, close apps and run phone tasks. It also uses Usage Access (screen time), Alarms & reminders, Notifications, Calendar and Microphone, and asks to be excluded from battery limits. HES is sideloaded, so on Android 13+ you may first need Settings → Apps → HES → ⋮ → *Allow restricted settings* before Accessibility can be turned on.
