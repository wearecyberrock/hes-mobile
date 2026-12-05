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
| **HES (Human Efficiency System)** | `wearecyberrock/hes-mobile` *(this repo)* | `com.assimilis.hes` | Standalone React + Capacitor Manhwa Life OS, live VPS Assimilis Core particle face, Gemini Live voice + camera, Fish Audio Jarvis, AI-forged addons, Android phone control & Focus Shields, Assimilis text+image sync. |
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
