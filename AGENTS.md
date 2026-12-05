# AGENTS.md — Instructions for AI Coding Agents Working on HES

Before making architectural, UI, or feature changes to this repository, **read [`FOUNDER_VISION_AND_PROMPTS.md`](./FOUNDER_VISION_AND_PROMPTS.md)** in full. It contains the founder's original prompts, Manhwa `[ SYSTEM ]` GUI reference specification, and product boundaries.

## Quick Orientation

- **Product:** **HES (Human Efficiency System)** — a 100% standalone, offline-first Android Life OS built by **Agentsar (RAH Holdings)**.
- **Android Package ID:** `com.assimilis.hes` (do **not** change to `com.assimilis.mobile` — that belongs to the separate **3MA — 3 Mobile Agents** Flutter app in `wearecyberrock/Assimilis-mobile`).
- **Stack:** React 18 + TypeScript + Vite + Tailwind + Framer Motion + Capacitor Android + Native Java services (`AccessibilityService`, `SYSTEM_ALERT_WINDOW`, `UsageStatsManager`, `SpeechRecognizer`, `AudioManager`).

## Key Source Map

| Path | Responsibility |
|---|---|
| `src/components/VpsCoreFace.tsx` & `public/core/` | Exact VPS Assimilis Core + 1,200-particle murmuration face (`assimilis-core.js`, `assimilis-eye.js`, `assimilis-logo-live.js` from `Elevedenbot`). |
| `src/engine/hesEngine.ts` | Rigid, deterministic core state engine (XP, Level, Stats, Quests, Bosses, System Shop, Skill Rust, Addons, Privacy Vault). Covered by Vitest (`hesEngine.test.ts`). |
| `src/components/AddonRenderer.tsx` | Malleable AI-forged JSON addon renderer (sliders, checklists, counters, timers, trackers). |
| `src/brain/geminiLive.ts` | Sub-second real-time Gemini Live voice + live camera vision + tool calling. |
| `src/brain/fishAudio.ts` | Fish Audio Jarvis TTS (`s3-pro` + `reference_id`) with local `CacheStorage` audio caching & 3 voice personalities. |
| `src/brain/brainRouter.ts` | Multi-model / Assimilis routing & AI Addon Forge prompt orchestration. |
| `src/sync/assimilisSync.ts` | Text (JSON + Obsidian `HES_STATE.md`) + compressed image sync to Assimilis VPS/Desktop. |
| `src/native/hesNative.ts` & `android/` | Capacitor bridge to native Android Accessibility phone control, Manhwa Focus Shield overlays, SpeechRecognizer, and AudioManager ducking. |

## Non-Negotiable Rules

1. **Keep HES 100% standalone & offline-first:** Never require an external server for core app boot, UI rendering, or local tracking.
2. **Protect the Privacy Vault:** Looksmaxing progress photos, body measurements, and private biometric vault files stay strictly local on-device. Never upload vault images to cloud LLMs.
3. **Preserve the VPS Core face:** Do not replace `VpsCoreFace.tsx` with generic animations, and keep `.vps-core-host > canvas { width: 100% !important; height: 100% !important; }` intact so it stays centered on high-DPI Android displays.
4. **Keep Google Maven mirror first in `android/build.gradle`:** Prevents HTTP 429 rate-limit failures on GitHub Actions runners.
5. **Respect the HES vs. 3MA split:** HES is the Manhwa Life OS (`com.assimilis.hes`). Do not fold 3MA's multi-agent GGUF/RAM-cluster runtime into this repo.

## Build & Verification Commands

```bash
npm install
npm test                    # Vitest engine tests
npm run build               # Production Vite bundle
npm run cap:sync            # Sync web assets + plugins into android/
cd android && ./gradlew assembleRelease
```
