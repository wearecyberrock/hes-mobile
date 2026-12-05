# HES — Founder Vision, Original Prompts & Agent Context

> **Read this first if you are an AI coding agent working on `wearecyberrock/hes-mobile`.**
> This document preserves Shakir Russell's (Founder, Agentsar / RAH Holdings) direct thoughts, original prompts, design references, and non-negotiable product boundaries for **HES (Human Efficiency System)** so every future agent builds in complete alignment with the founder's intent.

---

## 1. Core Identity & Ecosystem Split

HES is **NOT** a generic habit tracker and **NOT** a thin wrapper over a remote website. It is a **living, real-world Manhwa `[ SYSTEM ]` Life OS** that evolves with its user, controls and protects their phone, sees & hears in real time, and syncs its knowledge with **Assimilis**.

### Crucial Repo Boundary (Do Not Mix!)
Agentsar intentionally maintains **two separate Android apps**:

| App | Repo | Android Package ID | Purpose |
|---|---|---|---|
| **HES (Human Efficiency System)** | `wearecyberrock/hes-mobile` *(this repo)* | `com.assimilis.hes` | Standalone Flutter Manhwa Life OS (since v4.0.0, built on the 3MA agents' open-source code): HES HUD Core face (H.E.S. / ASSIMILIS), System Core local brain or Assimilis/ChatGPT brains, Fish Audio Jarvis, AI-forged addons, full phone control & Focus Shield warning ladder, alarms, calendar, optional home-screen launcher, dated-folder sync to Assimilis. |
| **3MA (3 Mobile Agents)** | `wearecyberrock/Assimilis-mobile` | `com.assimilis.mobile` | Clean, professional Flutter 3-agent workstation (`PrivateLM`, `PocketStrike`, `PrivateAgent`) + Shared Model Library + RAM Cluster + Local OpenAI Server + A2A/Assimilis V2 link. **No HES, no Canvas, no bloat.** |

---

## 2. Founder's Original Prompts (Chronological Context)

These are the founder's actual prompts and directives that shaped HES V3 (preserved verbatim so future agents understand the exact voice, priorities, and intuition behind every feature):

1. **Adaptive AI Addons + Full Assimilis Sync**
   > *"the ai should be able to make addons to adapt and evolve with the user and share all information with assimilis. design and look brain storm weight i will get some refrences"*
   - **Takeaway:** HES must never be locked to a static set of features. The AI must be able to forge, mount, and evolve modular JSON/UI addons on the fly for whatever goal the user picks up next (gym, macros, study, skincare, finance, custom habits) — and share everything back with Assimilis.

2. **Shared Data Format with Assimilis**
   > *"what format is the information shared? text and image"*
   - **Takeaway:** Sync between HES and Assimilis must carry **both structured text** (JSON state + Obsidian-compatible Markdown `HES_STATE.md`) **and compressed images** (e.g., food plates, receipts, study snapshots) — while keeping private biometric/looksmaxing vault photos strictly local on-device.

3. **Manhwa System GUI + Exact VPS Core & Particle Face**
   > *"i done with the refrence and other information its in the doc manhwa gui. note i making this be considerd assimilis mobile. so you can copy the core and the particel system for the face of the HES app/ assimilis mobile. what to call it HES OR ASSIMILIS MOBILE"*
   > *"THE CORE AND PARTICEL FROM THE VPS FOOL. THE CURRENT ASSIMILIS MOBILE WE NOT TOUCHING THAT"*
   - **Takeaway:** The visual "face" of HES is the **exact VPS Assimilis Core & 1,200-particle murmuration system** copied directly from `Elevedenbot` (`assimilis-core.js`, `assimilis-eye.js`, `assimilis-logo-live.js`), NOT a watered-down CSS circle or fake replacement. It reacts live to listening, thinking, speaking, quest clears, level-ups, and urgent system alerts.

4. **Name & Clean Standalone Architecture**
   > *"HES. just remove the current in assimilis mobile an build. maybe some of the code can be reuse but if you think that will cause curruption and wast of token to review which most likey just remove it and start from scratch at main"*
   - **Takeaway:** The app is named **HES**. Keep the codebase clean, modular, standalone, and offline-first (zero required external webserver to boot or use the app). Never accumulate half-migrated legacy clutter.

5. **Voice System & Real-Time Multimodal Direction**
   > *"show screen shots to me how is the voice system?"*
   > *"whats this https://www.youtube.com/watch?v=fEq_UxAnMVg this says i can improve voice and even make bussiness"*
   > *"just upgrades hes then send it to agentsar website and remove duplicate the old assimilis mobile app chnage that to 3MA = 3 mobile agents and just remove all the extra canvas and hes and just keep the 3 agents and the shareing model system so it just professional and usefull and can connect to other agents and can use there models/assimlis can connect. then thats it for mobilr"*
   - **Takeaway:** Voice in HES must feel fast, alive, and genuinely hands-free — combining **sub-second real-time Gemini Live voice + live camera scanning** (point at food for instant calories/macros, live tool calling) with **Fish Audio Jarvis (`s3-pro` + custom `reference_id`)**, native Android `SpeechRecognizer`, and `AudioManager` audio-focus ducking so Jarvis talks smoothly over music/podcasts without breaking flow.

---

## 3. Manhwa `[ SYSTEM ]` GUI & Life OS Blueprint (From Founder's Reference Doc)

Every UI decision and feature expansion in HES should stay faithful to the founder's **`Manhwa System GUI References`** specification:

### Visual & Aesthetic Rules
- **Panel Anatomy:** Semi-transparent dark holographic fill (70–85% opacity) on obsidian `#070A12`, thin glowing borders, crisp corner brackets/ticks, and subtle scanline/grid texture.
- **Strict Color Coding:**
  - **Cyan / Electric Blue** → Standard `[ SYSTEM ]` status, core telemetry, info.
  - **Gold / Amber** → Achievements, Class Promotions, System Coins, rare rewards.
  - **Crimson / Red** → Penalties, Urgent Quests, Focus Shield warnings, Momentum Decay.
- **Core Screens:** Status Window (centered VPS Core + Level, HP/MP, core stats, `[+]` AP allocation), Quest Board & Calendar Dungeons, AI Addon Forge & Modular Trackers, System Shop / Skill Rust / On-Device Privacy Vault, Android Phone Control & Focus Shields, and Brain / Voice / Assimilis Sync.
- **Typography:** Bold geometric uppercase headers inside `[ BRACKETS ]`, crisp high-legibility body copy, and tabular numerals for all stats/timers.

### Two-Layer Architecture (Never Violate)
1. **Rigid Core (Never Breaks):** Deterministic local state engine (`src/engine/hesEngine.ts`), XP/level/streak math, native Android hooks, and safe local storage.
2. **Malleable AI + Dynamic UI Layer:** Reads core state and dynamically generates new JSON-driven addons (`src/components/AddonRenderer.tsx`), Classes, Skill Trees, Quests, and exports (`.ics`, Anki `.csv`, `.md`, `.json`).

### Core Life OS Mechanics
- **Dynamic Class & Subclass System:** Main Class (e.g., Software Architect, Doctor, Quant) + Subclass (e.g., Calisthenics Athlete, Artist) unlocking **Synergy Passives** and auto-earned **Hidden Titles** (e.g., *"Iron Circadian"*, *"Deep Focus"*).
- **Grounded Real-World Stats:**
  - `VIT / STR` — Fitness, body composition, sleep, mobility, looksmaxing discipline.
  - `INT / WIS` — Deliberate practice, Anki retention, study/exam scores, shipping code.
  - `CHA` — Skincare/grooming streaks, presence, vocal clarity, social reps.
  - `DSC` — Habit consistency %, deep-work blocks, screen-time control.
  - *30-Day Boss Checkpoints* for aesthetics/physique/portfolio instead of neurotic daily micro-scoring.
- **Quests, Boss Fights & Recovery:**
  - 3–5 non-negotiable **Daily Quests** + calendar-triggered **Urgent Quests** + real-world **Boss Fights** (exams, launches, races, interviews).
  - Missing dailies triggers **Momentum Decay** (locked leisure or XP drop until clearing a Recovery Quest); rest days count as **Mana Regeneration**.
- **System Shop (Guilt-Free Reward Economy):** Quests drop **System Coins** spent on earned leisure (gaming, cheat meals, gear).
- **Skill `[RUSTY]` Mechanics:** Untouched skills decay to `[RUSTY]` after 21 days (never deleting earned XP) and clear via a 15-minute Refresher Quest.
- **Fog of War Onboarding:** Start clean (Level, Core Stats, 3 Daily Quests) and progressively reveal deeper tabs as real streaks are earned (Day 7 / 14 / 30).
- **On-Device Privacy Vault:** Progress photos, body measurements, and sensitive logs stay **100% encrypted/local on Android**. Only anonymized summary metrics (`Sleep: 7.5h, Skincare: 2/2`) ever go to cloud AI.
- **3 Switchable System Voice Personalities:**
  1. **Solo Leveling** — Cold, clinical `[ SYSTEM ]` alerts.
  2. **ORV Star (Constellation)** — Dramatic, witty commentary on streaks and close calls.
  3. **Jarvis Tactical Coach** — Calm, practical adaptation when tired or busy.
- **Native Android Hooks & Phone Control:**
  - `AccessibilityService` (`HesPhoneControlService`) for real phone automation & foreground app awareness.
  - `SYSTEM_ALERT_WINDOW` (`SystemOverlayManager`) for native Manhwa `[ SYSTEM ]` Focus Shield lock screens over distracting apps (TikTok, Instagram, YouTube) until Daily Quests are cleared.
  - Future native targets: **Health Connect** (sleep, steps, HR, workouts), **Home Screen Widgets & Quick Tiles**, **NFC Desk Tags**, and **Fish Audio Live WebSocket (`wss://api.fish.audio/v1/tts/live`)** streaming.

---

## 4. Technical Guardrails Learned During Build (Save Tokens — Don't Re-Hit These!)

1. **VPS Core High-DPI Mobile Centering:** `assimilis-core.js` sets `canvas.width = w * dpr` internally. Always keep `.vps-core-host > canvas { width: 100% !important; height: 100% !important; display: block; }` in `src/styles/index.css` so the particle sphere stays dead-center on high-DPI phones.
2. **Gradle Maven Central HTTP 429 in CI:** Keep `maven { url 'https://maven-central.storage-download.googleapis.com/maven2/' }` **above** `mavenCentral()` in `android/build.gradle` so GitHub Actions APK builds never get rate-limited.
3. **Standalone Offline-First Guarantee:** Never introduce a required remote backend to render the UI or run `hesEngine.ts`. Cloud AI (Gemini Live, Fish Audio, Assimilis VPS) must always degrade gracefully offline.
4. **Release Pipeline:** Pushing to `main` triggers `.github/workflows/build-apk.yml`, signs the arm64 APK, and publishes a GitHub Release that the **Agentsar** website (`wearecyberrock/agentsar`) automatically serves on the HES download card.
5. **Stack note (v4.0.0):** the React/Capacitor paths above (`src/...`) describe the old app. The Flutter equivalents are listed in `AGENTS.md`. The core canvas rule now lives in `assets/core/core.html`, and the Maven mirror lives in `android/settings.gradle.kts` and `android/build.gradle.kts`.
6. **Core face (Dec 2026):** the founder asked for the Core to look like a detailed Jarvis-style holographic HUD that reads "HES Assimilis". `assets/core/hes-hud.js` is now the default face; the VPS Core above remains available (`core.html?core=vps`).

---

## 5. HES v4 Direction (Founder, Dec 2026)

The founder's prompts that shaped the Flutter rebuild, kept verbatim:

> *"the current HES is working good when it comes to blocking me it tictok blocker works but it need to set alarm, clender and do more and it currently need to upgrade it brain system maybe just make it come with a pre installed local AI model that can handle the work if local is needed this will allow you to hook it perfectly into the code base and also the HES helper is for you to allow it to communicate with other assimilis and also make it can use assimilis models romotly if i not using local models... it should also be able to just sign into the oaut accounts directly as an option and upgrade the UI"*

> *"i just got an idea there was some apps that can change the andrio phone home UI what if assimilis does that so it looks like a future restic phone also the firsh voice update and a living core update equal qality to assimilis core if we change the home ui. simple toggle off in the top corner. the full adaptability using the ai brain to learn what you need and such main goal is looksmaxing, moneymaxing, personalitymaxing and other maxing shit.... with the current realworld class and quest system"*

> *"i fully took hes out from assimilis i think what i want is hes to just be mobile while the data it collects is shared to the other assimilis . hes mobile can use the models of connected assimilis should be easly setup or the can just direct log into the main ai accounts gpt,claud or anitgravity or if none they just use a local model.... also hes should be able to control the phone fully like dose 3 agents that make up 3ma and can do anything and can use it to help make me improve myself like close tictok for me if i keep using it and etc after many warnings... its like my personal manhwa system/jarivs"*

> *"i dont likw api key really but have it as a option also you said shared memmory? i was thing more off just sending a folder of all the data recording in a set time? and the other agents have the ability to search like videos and lots more hes should have there ability and all of the 3 are opensource can choose one to build on top of and change"*

> *"what about and area that store the current apps? will the home screen change prevent me from findind dose app?"*

**Takeaways (implemented in v4.0.0):**
- **Brain order:** connected Assimilis (easy pairing; it serves Claude, ChatGPT and Antigravity), then a direct ChatGPT sign-in, then an API key (optional, under Advanced), then the **System Core** local model, installed with one tap and chosen by RAM. Claude and Antigravity subscriptions are reached through Assimilis, where those sign-ins already live.
- **Data sharing is a folder, not shared memory:** a dated folder of everything recorded, on a schedule, delivered to the Assimilis workspace and kept on the phone.
- **Phone control like 3MA's PrivateAgent**, plus a **warning ladder** that ends in closing the app.
- **Search like the other agents:** YouTube and the web from the Core.
- **Home screen:** the living Core, quests, stats and an app drawer with every app (search, A–Z, recent, categories). Locked apps are greyed with their coin cost. Classic mode and Exit System sit in the corner. Essentials are never locked.
- **Maxing paths** drive the daily quests: looksmax, moneymax, personalitymax, physique, mind, discipline.

