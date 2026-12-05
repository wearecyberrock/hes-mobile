# HES (Human Efficiency System)

> **Working on HES as an AI agent or contributor?** Read [**`FOUNDER_VISION_AND_PROMPTS.md`**](./FOUNDER_VISION_AND_PROMPTS.md) and [**`AGENTS.md`**](./AGENTS.md) first for the founder's original prompts, Manhwa `[ SYSTEM ]` GUI design spec, and architectural guardrails.

100% standalone, offline-first **Human Efficiency System** Android app built with **React + Vite + Tailwind + Framer Motion + Capacitor + Native Android Accessibility/Overlay Services**, powered by the **VPS Assimilis Core + 1,200-particle murmuration face**.

- **App Name & Package:** `HES` (`com.assimilis.hes`) — separate from **3MA (3 Mobile Agents)** (`wearecyberrock/Assimilis-mobile`, `com.assimilis.mobile`).
- **Zero Webserver Dependency:** Entire React Manhwa HUD and deterministic HES engine run locally inside the APK.
- **VPS Core & Particle Face:** Bundles `assimilis-core.js`, `assimilis-eye.js`, and `assimilis-logo-live.js` directly from `Elevedenbot`, reacting to listening/thinking/speaking states, quest clears, level-ups, and urgent alerts.
- **Modular AI-Editable Addons:** Built-in Gym Split, Calorie/Macro Watch, Deep Work Dungeon, and Skincare/Looksmaxing addons — plus an **AI Addon Forge** where the brain creates and mounts new JSON addons live to adapt and evolve with the user.
- **Real-Time Voice & Live Camera:** Sub-second **Gemini Live** real-time voice + live camera scanning (point at food for instant calories/macros + tool calling), **Fish Audio Jarvis (`s3-pro` + `reference_id`)** with 3 switchable voice personalities (Solo Leveling, ORV Constellation, Jarvis Tactical Coach), native Android `SpeechRecognizer`, and `AudioManager` audio-focus ducking.
- **Full Native Android Phone Control & Restrictions:**
  - `HesPhoneControlService` (`AccessibilityService`): UI-tree inspection, tap, swipe, click text, input text, app launch, HOME/BACK/RECENTS, and live foreground app monitoring.
  - `SystemOverlayManager` (`SYSTEM_ALERT_WINDOW`): Native floating Manhwa `[ SYSTEM ]` lock windows rendered over distracting apps (Instagram, TikTok, YouTube) until Daily Quests are cleared.
  - `UsageStatsManager` passive screen-time tracking + On-Device Privacy Vault (progress photos stay strictly local).
- **Assimilis Sharing:** Pushes structured JSON + Obsidian Markdown (`HES_STATE.md`) + compressed WebP/JPEG meal images to Assimilis VPS/Desktop on demand, plus exports `.ics`, Anki `.csv`, `.md`, and `.json`.

## Build & Test

```bash
npm install
npm test
npm run cap:sync
cd android && ./gradlew assembleRelease
```
