# HES Mobile — Final Master Upgrade Plan (Build 75+ Self-Sufficient Release)

> **Mission:** Deliver the definitive, bug-free, self-upgrading & self-debugging release of **HES Mobile (`com.assimilis.hes`)** starting from `main` (`33c951c`, Build 74).
>
> **Mandatory Context for Any Implementing Session:** Read in order:
> 1. [`../AGENTS.md`](../AGENTS.md) (especially the **Non-Negotiable Rules**)
> 2. [`../FOUNDER_VISION_AND_PROMPTS.md`](../FOUNDER_VISION_AND_PROMPTS.md)
> 3. [`../HES_NORTH_STAR.md`](../HES_NORTH_STAR.md)
> 4. [`./QA_MEMORY_2026_12_15.md`](./QA_MEMORY_2026_12_15.md) (all live hardware bugs & telemetry)
> 5. This plan (`docs/HES_FINAL_UPGRADE_PLAN.md`)

---

## Executive Goals (Founder Directives)

1. **Fix Every P0/P1/P2 Bug Found on Real Hardware** (security, `FileProvider` social posting, A2A LAN multicast, dual-engine `:8765` conflict, 100% idle CPU/jank, proot process leaks, orb tab routing, back-button traps, layout truncation, 3-button nav insets).
2. **Fuse All 3 Shadow Army Agents (`PrivateLM`, `PocketStrike`, `PrivateAgent`) Directly Into One Unified HES Core Chat & Retire Separate Agent Chat UIs:** Import every unique capability HES Core doesn't yet expose directly (MCP client & marketplace, ReAct multi-step tool loop, local GGUF + on-device/cloud image gen, Shizuku + ARTEMIS self-healing navigator + skill memory + recovery engine + system control, Telegram remote relay, file/doc/gallery tools) straight into **HES Core**, keep shared infrastructure screens (`Models & Library`, `RAM Cluster`, `OpenAI LAN Server`, `A2A Nearby`, `MCP Servers`) cleanly reachable under `SYSTEM`, and remove the redundant 3-agent chat screens/hub switcher.
3. **Max Out Graphics & Multiplayer Capabilities for Forged Addons & Popups:** Break past the current hand-rolled Canvas/240KB ceiling by shipping a bundled offline **WebGL2 / Three.js + PBR + Post-Processing + Particle/Physics + WebAudio** runtime injected into forged addons, raising/optimizing the addon builder limits, and adding an owner-approved **`hesPeer` Bluetooth / Wi-Fi Direct (Nearby Connections) + LAN WebSocket** multiplayer bridge.
4. **Upgrade Floating Core Orb to Gemini-Style Live Screen Vision:** Floating translucent mini-sheet over any active app (without kicking the user out of the app) with live multimodal screenshot + UI-tree vision, Live Watch continuous voice/screen mode, draft OCR, proper `CORE` tab routing, and auto-hide inside HES.
5. **End-to-End Autonomous Image Generation + Social/WhatsApp Posting:** Wire a unified `generate_image` action (cloud Gemini Imagen / OpenAI Images / Assimilis → on-device Stable Diffusion → offline Built-in Linux Pillow/Canvas fallback) + fixed `FileProvider` staging + agent-scoped Focus Shield bypass + fixed AutoMode cooldown accounting.
6. **Full On-Phone Self-Debugging & Self-Upgrading Autonomy:** Give HES everything it needs to diagnose itself, inspect its own errors/logs/WebViews, forge/evolve/patch any addon/overlay/script/skill on the phone, and stay resilient without needing another desktop emergency pass.

> **Non-Negotiable Guardrails Preserved:**
> - Package remains `com.assimilis.hes` (3MA repo `Assimilis-mobile` untouched).
> - Offline-first; Privacy Vault stays local; `hes-hud.js` Jarvis HUD & VPS Core files untouched; Google Maven mirror first in Gradle; essentials never blocked; no secrets in source/APK; `BrainAction` + `SafetyGate` + `AutoMode` boundaries enforced; addons remain forged on demand (we ship a reusable **graphics engine runtime**, never pre-installed static games).

---

## Phase 1 — P0/P1 Architecture, Security & Hardware Bug Fixes

### 1.1 Single Shared `FlutterEngine` (Fixes `:8765` `EADDRINUSE` + Cuts RAM/WebViews in Half)
- **Files:** `android/app/src/main/kotlin/com/assimilis/hes/MainActivity.kt`, new `HesApplication.kt`, `android/app/src/main/AndroidManifest.xml`, `lib/hes/tools/phone_toolkit.dart`.
- **Changes:**
  - Create `HesApplication : Application()` and register it in `AndroidManifest.xml` (`android:name=".HesApplication"`).
  - Pre-warm/cache a single `FlutterEngine` under `FlutterEngineCache.getInstance().put("hes_main_engine", engine)` on first use, and override `provideFlutterEngine(context)` in `MainActivity` to return the cached engine so launching via `MainActivity` OR `HesHome` (`activity-alias`) ALWAYS attaches to the **same** Dart isolate.
  - Ensure `MainActivity` has `android:launchMode="singleTask"` and properly forwards `onNewIntent` extras (`alarm`, `sharedInput`, `homePressed`, `orbTap`, `coreOrbOcr`).
  - In `PhoneToolkit.start()`, if binding port `8765` throws `SocketException` (`errno 98`), probe `GET http://127.0.0.1:8765/v1/ping` to reconcile state cleanly instead of leaving `System Health HUD` stuck on `Stopped`.

### 1.2 Security & Built-in Linux Reliability (`BuiltinLinux.kt` + `linux_view.dart`)
- **Files:** `android/app/src/main/kotlin/com/assimilis/hes/BuiltinLinux.kt`, `lib/hes/tools/builtin_linux.dart`, `lib/hes/ui/linux_view.dart`.
- **Changes:**
  - **Eliminate Secret Leak in `argv`:** Stop passing `CLAUDE_CODE_OAUTH_TOKEN`, `GEMINI_API_KEY`, `OPENAI_API_KEY`, or toolkit bearer tokens via `/usr/bin/env -i KEY=VAL` on `libproot.so` argv. Instead:
    - Write ephemeral secrets to `<filesDir>/linux/rootfs/tmp/.hes_env_<session>` with `0600` permissions (or pass via `ProcessBuilder.environment()` when `proot` inherits env without `-i`), source and `rm -f` on shell entry, or keep a single `0600` `~/.hes/env.sh` owned by the app UID.
  - **Fix Claude Token Capture Regex:** In `lib/hes/tools/builtin_linux.dart` and `lib/hes/ui/linux_view.dart#L471`, do NOT strip all whitespace across the entire terminal buffer before matching! Match specifically on token lines (`sk-ant-oat01-[A-Za-z0-9_-]{20,160}`) joining only wrapped lines that contain pure base64url/token chars, stopping before prose (`Store this token...`). Add a migration sanitizer on boot/read that strips any trailing `"Store..."` suffix from an existing saved token.
  - **Fix `libproot.so` Process Leak:** Track process group / PIDs per shell session in `BuiltinLinux.kt`; on `shellStop(id)` (and `onDestroy`), send `SIGTERM` then `SIGKILL` to the `proot` process AND its child process tree (`pty_bridge.py` + `bash`), reaping zombie processes. Also expose active background sessions (optional `Kill all shells` button) in `LinuxView`.
  - **Fix `xterm` Input, Selection, Startup Noise & Toolbar:**
    - Queue/serialize `shellWrite` calls in Dart (FIFO write queue) so rapid bursts (`echo HES_QA_OK && uname -m`) never drop trailing characters across async `MethodChannel` calls.
    - Add a `SELECT` toggle button in Terminal toolbar (`readOnly: _selectMode`) so dragging selects text cleanly without summoning the IME keyboard.
    - Suppress `groups: cannot find name for group ID ...` noise in `/etc/profile` / `~/.bashrc` (`2>/dev/null` or synthetic `/etc/group` entries for Android GIDs inside rootfs).
    - Fix extra-key toolbar font/padding so `←` aligns identically with `↑↓→` and `ENTER` never clips on 360dp–412dp screens.

### 1.3 Fix `FileProvider` Media Sharing (`update_file_paths.xml` + `HesMedia.kt`)
- **Files:** `android/app/src/main/res/xml/update_file_paths.xml`, `android/app/src/main/kotlin/com/assimilis/hes/HesMedia.kt`.
- **Changes:**
  - Add `<cache-path name="root_cache" path="." />` and `<files-path name="app_files" path="." />` to `update_file_paths.xml`.
  - In `HesMedia.share()`, before calling `FileProvider.getUriForFile()`, check whether `f.canonicalPath` is inside `File(ctx.cacheDir, "hes_media").canonicalPath`. If not, copy `f` into `File(ctx.cacheDir, "hes_media/${System.currentTimeMillis()}_${f.name}")` (and prune staged files >24h old) and generate the `content://` URI from that staged file. Now **every** gallery image, screenshot, generated image, and chat attachment shares cleanly to Instagram, TikTok, YouTube, and WhatsApp!

### 1.4 Fix A2A LAN Discovery (`AndroidManifest.xml` + `lib/assimilis/a2a/`)
- Add `<uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE" />` to `AndroidManifest.xml`.
- Acquire a reference-counted `WifiManager.MulticastLock` during active mDNS/NSD scans and release it immediately when scanning stops.

### 1.5 Eliminate 100% Idle CPU & 30% Frame Jank (`CoreView` + `HesShell`)
- **Files:** `lib/hes/ui/hes_shell.dart`, `lib/hes/ui/core_tab.dart`, `lib/hes/ui/core_view.dart`.
- **Changes:**
  - Pass `bool active` into `CoreTab(active: _tab.value == 2)` → `CoreView(active: active)`.
  - In `_CoreViewState`, add `WidgetsBindingObserver` and call `_js('hesPause(true)')` whenever `!widget.active || _appState != AppLifecycleState.resumed`, and `_js('hesPause(false)')` only when `widget.active && _appState == AppLifecycleState.resumed`.
  - Also clamp `devicePixelRatio` / frame pacing inside `assets/core/hes-hud.js` (respecting the non-negotiable HUD art rule — only gating the `requestAnimationFrame` callback when paused, never altering the visual design!).
  - Target: idle CPU drops from ~100% to `<5%`, janky frames drop from `30.4%` to `<5%`.

### 1.6 Fix Overlays, Orb Routing, Back Navigation, Step Sync, TTS, Wake-Word, AutoMode & Layout Sweep
- **Repeating Overlays (`HesWebOverlay.kt` + `overlay_engine.dart` + `overlay_studio_view.dart`):**
  - Verify Build 74's background interval rescheduler works across Doze/App Standby (use `AlarmManager` / foreground ticker or `AccessibilityService` handler when interval ≤60s).
  - Enforce compact layout for `mode == "banner"` (`WRAP_CONTENT`, max height `160dp`, `FLAG_NOT_FOCUSABLE | FLAG_NOT_TOUCH_MODAL`) so apps underneath stay 100% scrollable & tappable.
  - Fix `mode == "card"` WebView sizing so it wraps content tightly instead of leaving 65% empty navy void.
  - Auto-present a 1-tap `Approve & Activate` card in chat when Core creates an overlay rule (no hidden `⚠ overlay` blocker on `TEST LIVE`).
  - Add confirmation dialog (or Undo snackbar) before deleting a popup rule; do NOT push enable/disable toggles onto the code `UNDO` history stack.
- **Floating Orb Tab Routing (`hes_shell.dart#L49-L61`):**
  - Fix `orbTap`, `coreOrbTap`, `sharedInput`, and `coreOrbOcr` to switch to `_tab.value = 2` (`CORE`), not `0` (`STATUS`).
  - Auto-hide `HesCoreOrb` while `HesPopupWatch.appVisible == true` (when HES itself is in the foreground) so it never overlaps `BOSS RAIDS >` or `HEY HES` switches.
- **Addon Back-Button Trap & Fullscreen `×` Overlap (`lib/hes/ui/addon_view.dart`):**
  - Wrap `AddonView` / `AddonScreen` in clean `PopScope` so hardware Back reliably pops back to `AddonsView` after exiting `AddonPlay`.
  - Replace the static top-right `×` in `AddonPlay` with a sleek translucent **top-center drag pill / auto-fading edge handle** (or swipe-down from top-center + back button) so it never covers top-right game HUD buttons (`Sound`, `Pause`).
- **Unified Step Telemetry (`HesSensors.kt` + `HesLiveTelemetry.kt` + `status_tab.dart` + `boss_raid_view.dart`):**
  - Use ONE single daily step baseline & live stream across `SENSES`, `STATUS`, and `BOSS RAIDS` so counts are 100% identical everywhere.
  - Clear stale `"STANDSTILL — MOVE TO DAMAGE THE BOSS"` banner immediately when `activeRaids` becomes empty.
  - Only toast `"Sent ... wrist haptic"` when `HesWatchBridge` confirms a connected watch node/BLE device; otherwise toast `"No paired watch detected — connect in Wear OS / Galaxy Wearable."`.
- **TTS Idle Disconnect Loop (`hes_voice.dart`):**
  - Lazily initialize `FlutterTts` on demand (and release/avoid aggressive polling re-init while idle) so `TextToSpeech` stops churning every 30–60s.
- **Wake-Word Microphone FGS (`HesWakeWord.kt` + `AndroidManifest.xml`):**
  - Declare `FOREGROUND_SERVICE_MICROPHONE` (`android:foregroundServiceType="microphone"`) on the wake-word foreground service and gracefully retry with 500ms backoff on `AudioRecord` status `-38` preemption.
- **AutoMode Cooldown & Focus Shield Agent Bypass (`auto_mode.dart`, `hes_controller.dart`, `HesGuard.kt`):**
  - Only record/charge `AutoMode` cooldown AFTER an outward action (`post`, `send`, `comment`, `like`) actually opens/succeeds — never burn a 10-minute cooldown on a pre-flight error!
  - Add a scoped native `HesGuard.grantAgentBypass(packageName, durationMs)` (only callable by an active user-initiated `phone_task` / `post` / `send_message`, automatically revoked when the task ends or on Kill Switch) so HES's own Focus Shield doesn't close TikTok/Instagram while HES is executing the user's own post command.
- **Systemic UI Polish Sweep:**
  - **Fix `HudHeader` (`lib/hub/hud.dart#L122-L140`):** Change title `Flexible(flex: 1, ...)` vs hairline `Expanded(flex: 1, ...)` so the title gets priority (`Flexible(flex: 8, fit: FlexFit.loose, ...)` + `Expanded(flex: 1, ...)` with minimum hairline width `16.0`), eliminating `...` truncation across all 9+ screens! Also allow 2-line / compact AppBar subtitles without aggressive ellipsis.
  - **Fix 3-Button Nav Bar `SafeArea`:** Wrap `HesPage` body / scrollable lists and `Hes.toast()` snackbar margins with `MediaQuery.of(context).viewPadding.bottom` so no bottom buttons, cards, or snackbars ever sit behind Android's 3-button nav bar.
  - **Fix Specific Overlaps & Copy:**
    - `Focus Shield`: add bottom list padding (`+88dp`) so `+` FAB never overlaps the last app switch; widen `PASS` button so it doesn't truncate to `PASS...`.
    - `Connected Apps`: add `SizedBox(height: 12)` between API key and `Composio user id` inputs.
    - `Brain & Voice`: merge `MY ASSIMILIS` and `ASSIMILIS LINK` into ONE single unified Assimilis Connection card (no contradictory `Not paired` vs `Paired` states).
    - `Core` launcher HUD: inset degree labels `150`/`330` slightly inward; pad `[ HES CORE // STATUS ]` badge clear of outer tick ring.
    - Fix pluralization (`1 overlay` / `1 entry` / `1 automation`), add proper `ellipsis` on addon card descriptions, and stop hardcoding `3D Hologram, Cyber Racer, Pocket IDE` in `SYSTEM → ADDONS` subtitle when not installed.
    - Fix `tools/android-toolkit/android_toolkit_mcp.py` `adb_screen()` package detection on Samsung One UI (`mCurrentFocus` / `mFocusedApp` / `topResumedActivity` fallback).
    - Add short cooldown backoff (e.g. 60s) when an Agent CLI hits `429 RESOURCE_EXHAUSTED` so consecutive turns don't waste 30s each retrying a rate-limited CLI.

---

## Phase 2 — Fuse All 3 Shadow Army Agents Directly Into Unified HES Core Chat

> **Founder Directive:** *"also the other 3 agents i actrually wanted to fuse there ability into the core like look at what each agent provides in terms of navigation and there chat ability or mcp ...what hes dont have and just import them directly into hes and remove them practically combine all of them into one chat hes core"*

### 2.1 Capability Diff & Fusion Matrix (Exact Files Audited on `33c951c`)

| Legacy Agent | Unique Capabilities HES Core Currently Lacks or Hides | How to Fuse Directly Into HES Core | Legacy UI to Retire |
|---|---|---|---|
| **Agent 01: PrivateLM** (`lib/services/`, `lib/views/`) | 1. **On-Device Image Generation** (`local_image_service*.dart`, `sd_isolate_processor.dart`)<br>2. **GGUF/LiteRT Local Model Library, Importer & Downloader** (`download_service.dart`, `gguf_metadata.dart`, `model_view.dart`)<br>3. **RAM Cluster Pooling** (`cluster_service.dart`, `cluster_view.dart`)<br>4. **LAN OpenAI API Server** (`openai_server_service_io.dart`, `server_view.dart`)<br>5. **App Crash/Log Inspector** (`app_log_service.dart`, `crash_reporting_service.dart`) | - Wire `generate_image` action in `HesController` (Cloud Imagen/OpenAI/Assimilis → `LocalImageService` SD if model installed → Built-in Linux Pillow/Canvas fallback).<br>- Surface `Model Library`, `RAM Cluster`, and `LAN OpenAI Server` directly as clean sub-panels inside `SYSTEM → Brain & Voice` (or `SYSTEM → Compute & Network`).<br>- Feed `AppLogService` + `CrashReportingService` into HES's Self-Debug Error Vault (Phase 5). | Remove `PrivateLM` standalone chat entry (`ChatView` / `HomeView` / `TaskView` routes from HES navigation; keep services intact for engine reuse). |
| **Agent 02: PocketStrike** (`lib/workstation/features/`) | 1. **External MCP Client & Marketplace** (`mcp_connection_manager.dart`, `mcp_controller.dart`, `mcp_marketplace_sheet.dart`, `connect_mcp_sheet.dart`) — connect arbitrary remote/local MCP tool servers!<br>2. **Multi-Step ReAct Agent Engine & Built-in Tool Suite** (`agent_engine.dart`, `built_in_tools.dart`: `DeviceAgentTools`, `AndroidAutomationTools`, `DocumentAgentTools`, `StorageAgentTools`, `ExtraAgentTools`) — currently sandboxed behind `ShadowRunners.pocketStrike` with safe-only tools & deny-all!<br>3. **Media / Generated Image Gallery** (`gallery_controller.dart`, `gallery_screen.dart`)<br>4. **Telegram Remote Relay** (`telegram_service.dart`, `background_relay_service.dart`, `telegram_settings_screen.dart`)<br>5. **Cron Task Store** (`cron_task_store.dart`) | - Wire **`McpConnectionManager` directly into `HesBrain` & `HesController`**: expose connected MCP tools via a new Core `mcp_tool` action (and list connected MCP tool schemas in Core's prompt/skills), plus add `SYSTEM → MCP Servers` (reusing `McpSettingsScreen` / `McpMarketplaceSheet` styled in `HesPage`).<br>- Upgrade Core's multi-step tool loop (`react` / `workstation_tools` / `document_tools` / `storage_tools` / `device_tools`) so HES Core natively calls `BuiltInTools` directly inside the main chat with **in-chat confirmation cards** (via `SafetyGate` / `AutoMode`) instead of blind deny-all delegation.<br>- Add `SYSTEM → Media Gallery` (or chat attachment gallery) for generated images & captures.<br>- Expose `Telegram Remote Control` toggle under `SYSTEM → Messages & Auto-Reply` so users can message their HES Core remotely via Telegram! | Remove `PocketStrikeApp` standalone chat UI, onboarding, drawer, and separate conversation list from HES navigation. |
| **Agent 03: PrivateAgent** (`lib/phone_agent/services/`) | 1. **Shizuku Privileged Automation** (`shizuku_service.dart`) — ADB-level taps/shell without Accessibility glitches when paired!<br>2. **System Control Service** (`system_control_service.dart`) — Wi-Fi, Bluetooth, Brightness, Flashlight, Media playback, Volume, DND!<br>3. **Skill Memory & Recovery Engine** (`skill_memory_service.dart`, `recovery_engine.dart`, `task_history_logger.dart`) — learns app UI paths across runs and auto-recovers stuck screens!<br>4. **ARTEMIS Self-Healing Navigator & Screen Eyes** (`navigator.dart`, `screen_eyes.dart`, `task_executor.dart`) — already called by `phone_task`, needs tighter live step streaming + multimodal screenshot vision directly in Core chat! | - Promote `ShizukuService` as an optional turbo backend inside `ScreenAutomationService` / `Navigator` (auto-used when Shizuku is granted, seamlessly falling back to Accessibility).<br>- Wire `SystemControlService` into Core's `set_phone_setting` action (expand from `silent|ringer|dnd|volume` to include `wifi`, `bluetooth`, `brightness`, `flashlight`, `media`, `dnd`, `airplane_settings`).<br>- Ensure `phone_task` ALWAYS uses `SkillMemoryService` + `RecoveryEngine` + multimodal `ScreenEyes` (Accessibility tree + `takeScreenshot()` vision + ML Kit OCR fallback) and streams live step progress pills directly inside the Core chat bubble! | Remove `PrivateAgentApp` standalone chat UI, onboarding, and separate task screen from HES navigation. |

### 2.2 Clean Up `SYSTEM` & `Shadow Army` Hub
- **Remove** the `Shadow Army (PrivateLM · PocketStrike · PrivateAgent)` tile in `lib/hes/ui/system_tab.dart` and stop exposing `HubView`'s 3 separate agent chat cards.
- **Promote the 4 shared infrastructure tools** that used to hide inside `Shadow Army` directly into `SYSTEM → AI, Brains & Connections` (or a single clean `Compute & Network` Bento/sub-page):
  1. **Local Models & Library** (GGUF/LiteRT/SD download & import)
  2. **MCP Servers & Marketplace** (connect external MCP servers directly to HES Core)
  3. **A2A Nearby & Mesh** (LAN/Tailscale peer discovery + data/prompt sharing to other devices)
  4. **RAM Cluster & LAN OpenAI Server** (pool devices & serve local models on LAN)
- **Keep `BrainAction.types` backward-compatible:** Keep `delegate` as an internal alias that routes straight to the unified Core ReAct / Phone Navigator / Local Model engine so existing skills, MCP callers, and prompts never break.
- **Keep `lib/services/`, `lib/workstation/features/{agent,mcp,gallery,telegram,providers}/`, and `lib/phone_agent/services/` cleanly wired** (no destructive deletion of shared engines still imported by HES or tests; only remove redundant standalone chat entrypoints from HES navigation and clean dead routes/imports).

---

## Phase 3 — Max-Graphics 3D Engine & BT/Wi-Fi Multiplayer Bridge for Forged Addons

> **Founder Directive:** *"is the shown graphics for the game the limits?? within the upgrade beef up the graphics ability to max"* + *"how complex of an addon or popup it can make like a 3d car game, gun game, multiplayer bluetooth or wifi"*

### 3.1 Why Current Addons Hit a Graphics Ceiling (and How to Break It)
Right now, `AddonBuilder` forces every forged game to fit ALL rendering math, 3D projection, shaders, textures, physics, audio, and game logic inside a single hand-written HTML file (`≤240 KB`, no external CDNs, `default-src 'none'`). That forces models to write basic 2D-projected pseudo-3D canvas loops instead of real GPU-accelerated 3D!

### 3.2 Bundled Offline GPU Graphics Runtime (`HESGFX` / WebGL2 + Three.js)
- **Bundle a compact offline graphics runtime inside Flutter assets (`assets/addon_runtime/`):**
  1. **`three.min.js`** (MIT license — ~160 KB gzipped / ~650 KB raw, loaded locally via WebView asset injection / `hes_runtime` script tag, **zero internet required**, zero impact on the LLM's output token budget!).
  2. **`hes-gfx.js`** (~15–25 KB lightweight helper library on top of `THREE` + `WebGL2`) providing 1-call primitives that any forged game can use immediately:
     - `HESGFX.createScene(canvas, {hdr, bloom, shadows, fog, skybox, dpr})` — instant ACES Filmic tone mapping, dynamic soft shadows (`PCFSoftShadowMap`), procedural HDRI/skybox gradients, neon glow / bloom post-pass, and automatic 60fps adaptive resolution scaling for mid-range phones like Galaxy A14.
     - `HESGFX.textures` — procedural PBR texture generators (`asphalt`, `carbonFiber`, `brushedMetal`, `neonGrid`, `terrainNoise`, `waterNormal`, `wood`, `marble`) returning `THREE.CanvasTexture` + roughness/normal maps on the fly (so 3D cars, guns, buildings, and arenas look textured and metallic instead of flat polygons!).
     - `HESGFX.prefabs` — high-craft procedural 3D builders (`sportsCar`, `cyberTank`, `drone`, `fpsWeapon`, `cityBlock`, `terrainChunk`, `particleEmitter`, `muzzleFlash`, `explosion`, `hologramRing`) so the LLM spends its tokens on rich gameplay, AI, levels, and controls instead of hand-coding 800 vertices.
     - `HESGFX.audio` — rich WebAudio synthesizer (`engineLoop`, `laser`, `gunshot`, `explosion`, `drift`, `pickup`, `hit`, `synthPad`) with pitch modulation by speed/RPM.
     - `HESGFX.controls` — plug-and-play mobile dual-thumbstick (FPS/twin-stick shooter), steering/pedals + gyro tilt (`hesSensors`), multi-touch buttons, and haptic feedback (`hesVibrate`).
     - `HESGFX.physics` — lightweight AABB/sphere/raycast + arcade vehicle suspension/drift physics helper.
- **How Injection Works Securely (`AddonScreen` in `lib/hes/ui/addon_view.dart`):**
  - Keep strict `connect-src 'none'` CSP!
  - When an addon declares `"runtime": ["three", "hesgfx"]` (or its HTML uses `THREE.` / `HESGFX.`), `AddonScreen` injects the bundled local asset scripts before the addon's `<script>` (or serves via Android `WebViewAssetLoader` on a sealed `https://hes-assets.local/` origin with network blocked).
  - Enable WebView hardware acceleration, WebGL2, and `allowUniversalAccessFromFileURLs = false` (never weaken security).
- **Raise Addon Code & Store Caps (`lib/hes/engine/addons.dart` & `addon_builder.dart`):**
  - Raise `Addons.maxHtmlBytes` from `240 KB` → **`512 KB`** (and `maxStoreBytes` from `256 KB` → **`1 MB`**) for multi-level 3D games, save slots, and custom maps.
  - Update `AddonBuilder.system` prompt (`lib/hes/engine/addon_builder.dart`) and `assets/skills/build_app.md` to document `THREE` + `HESGFX` + `hesPeer` so whenever the user asks for a 3D car game, FPS gun game, hologram, or arena shooter, the builder immediately creates true hardware-accelerated 3D WebGL2 PBR games with lighting, particles, procedural textures, and smooth mobile controls!

### 3.3 Real Bluetooth / Wi-Fi Direct / LAN Multiplayer Bridge (`hesPeer` Permission)
- **Files:** `lib/hes/engine/addon_perms.dart`, new `android/app/src/main/kotlin/com/assimilis/hes/HesPeerBridge.kt`, `android/app/src/main/kotlin/com/assimilis/hes/HesChannel.kt`, `lib/hes/ui/addon_view.dart`, `android/app/build.gradle.kts`.
- **Permission:** Add `'multiplayer'` (`hesPeer`) to `AddonPerms.all`, `AddonPerms.labels`, `AddonPerms.limits`, and `AddonPerms.bridgeCalls` — owner approves once per addon, revocable anytime!
- **Transport (Offline-First Dual Mode):**
  1. **LAN Wi-Fi P2P (Zero Extra Play Services Dependency):** Host starts a lightweight local WebSocket/UDP room server on an ephemeral port advertised over Android NSD/mDNS (`_hesgame._tcp.`) with a 4-digit join code or 1-tap nearby room list; clients connect over local Wi-Fi / hotspot with `<15ms` latency!
  2. **Bluetooth / Wi-Fi Direct Fallback:** Android Nearby Connections (`com.google.android.gms:play-services-nearby`) or Bluetooth RFCOMM/BLE GATT room discovery so two phones can play head-to-head even **without a Wi-Fi router** (pure offline Bluetooth/Wi-Fi Direct)!
- **Simple JS Bridge API Inside Forged Addons:**
  - `hesPeer.host(roomName, cb)` → returns `{roomId, code, transport}`
  - `hesPeer.scan(cb)` → lists nearby rooms `{rooms: [{id, name, host, transport}]}`
  - `hesPeer.join(roomIdOrCode, cb)` → connects to host
  - `hesPeer.send(payloadObj)` → broadcasts state tick (JSON ≤4 KB, throttled up to 30 Hz)
  - `hesPeer.onMessage(fn(peerId, payloadObj))` & `hesPeer.onPeers(fn(peers))`
  - `hesPeer.leave()`
- **Result:** Forged 3D car racers, 3D arena gun shooters, chess, and card games can now run **true 2–4 player Bluetooth/Wi-Fi multiplayer** while keeping `connect-src 'none'` on the WebView!

---

## Phase 4 — Gemini-Style Live Screen-Vision Floating Core Orb & Composer Overhaul

> **Founder Directive:** *"it should have the function to see whats on the screen live like how gemini on device can aswell."*

### 4.1 Floating Screen-Vision Mini-Sheet (Without Leaving the Current App)
- **Files:** `android/app/src/main/kotlin/com/assimilis/hes/HesCoreOrb.kt`, `android/app/src/main/kotlin/com/assimilis/hes/AgentAccessibilityService.kt`, `android/app/src/main/kotlin/com/assimilis/hes/HesChannel.kt`, `lib/hes/hes_controller.dart`, `lib/hes/brain/brain_router.dart`.
- **Behavior:**
  - **Auto-Hide Inside HES:** Hide the floating orb automatically when `HesPopupWatch.appVisible == true`; restore it smoothly when switching to any other app.
  - **Tap Orb → Floating Translucent Mini-Sheet Over Active App** (instead of yanking the user out of Chrome/Instagram/YouTube):
    - Displays a sleek cyan Manhwa HUD floating sheet at the bottom of the screen (with `FLAG_NOT_TOUCH_MODAL` + soft input support when typing) containing:
      1. **`ASK ABOUT SCREEN` (Multimodal Vision):** Immediately captures BOTH a live screenshot (`AccessibilityService.takeScreenshot()` compressed JPEG ≤1024px) AND the live Accessibility UI tree + offline ML Kit OCR text **while the target app stays visible**, sends image + context + user's voice/text prompt directly to HES Core's multimodal brain, speaks the reply via FIFO voice queue, and displays a concise answer card right over the app (with 1-tap `Act on screen` / `Open in Core`).
      2. **`LIVE WATCH` (Gemini-Live Continuous Screen + Voice Mode):** Toggles a pulsing cyan border indicator around the screen edge; while active, listens hands-free and attaches a fresh compressed screenshot + UI summary on every spoken turn (and optionally every N seconds on major screen change) so you can talk continuously about whatever you're scrolling, reading, gaming, or shopping on!
      3. **`OCR TO DRAFT`:** Captures screen text offline and stages it in Core's composer without auto-burning LLM tokens.
      4. **`OPEN CORE`:** Opens HES directly to **`CORE` tab (`_tab.value = 2`)**.
  - **Long-Press Orb:** Instant one-gesture trigger for **`LIVE WATCH` / Voice Ask About Screen** (just like holding the power button for Gemini Live!).
  - **Privacy Guarantee:** Respects `ScreenMemory.blockedApps` (banking, password managers, `FLAG_SECURE` windows) — never screenshots or sends sensitive screens to cloud models; displays a `[PRIVACY VAULT: SCREEN PROTECTED]` notice instead.

### 4.2 Adaptive Core Chat Composer & Collapsible Mini-HUD (`lib/hes/ui/core_tab.dart`)
- When the soft keyboard opens (`MediaQuery.viewInsets.bottom > 80`), smoothly animate `CoreView` from full height into a slim **`44px` holographic status strip** (`[ HES CORE // ONLINE · ⚡ AGY ]`), freeing 70%+ of the viewport for chat messages.
- Redesign the composer bar so the text field gets **full width**:
  - Top/inline compact `+` button opens a sleek horizontal action tray (`Attach Photo`, `Paste Image`, `Scan Document/PDF`, `Ask About Screen (3s countdown)`, `Generate Image`, `Hands-Free Walk Loop`).
  - Bottom composer row has only: `[ + ]  [ Full-width multi-line TextField ]  [ Mic ]  [ Send ]`.
- Fix `New chat (+)` button to also clear `_input.clear()` and `_clearAttachment()`.
- Fix `Read current screen (offline OCR)` inside Core's attach menu to dismiss the modal first (`await Future.delayed(350ms)` or offer a 3-second countdown to switch apps) and place the OCR text into a reviewable draft/chip instead of blindly auto-sending HES's own menu!

---

## Phase 5 — End-to-End Image Generation, Social Posting & On-Phone Self-Debugging / Self-Upgrading Autonomy

> **Founder Directive:** *"the final upgrade that will allow it to make addons if i need anymore upgrade and debug itself on the phone. just give it all it needs."*

### 5.1 Unified `generate_image` Core Action & Reliable Social/WhatsApp Posting
- **Files:** `lib/hes/brain/actions.dart`, `lib/hes/hes_controller.dart`, `lib/hes/tools/image_generator.dart` (new), `lib/hes/phone/messenger.dart`, `lib/services/local_image_service*.dart`.
- **Add `generate_image` to `BrainAction.types`:** `{prompt, style?, aspect?: "1:1"|"9:16"|"16:9", overlay_text?, save_to_gallery?: true}`.
- **Smart Tiered Generation Chain (Offline-First Fallback):**
  1. **Cloud Image API** (when online & key/link configured): Assimilis VPS image endpoint → Gemini Imagen (`imagen-3.0-generate-002` / Gemini multimodal image output) → OpenAI `images/generations` (`gpt-image-1`).
  2. **On-Device Stable Diffusion** (`LocalImageService` from PrivateLM) when a local SD model is installed.
  3. **Guaranteed Offline Graphic Forge Fallback (Built-in Linux Python/Pillow or headless HTML5 Canvas):** Always able to render crisp high-res posters, memes, quote cards, thumbnails, and stylized `"TEST PHONE AUTOMATION"` graphics even with zero API keys or zero internet!
- **Auto-Chain With `post` & `send_media`:** Store the generated PNG in `cache/hes_media/` AND `GalleryController`, emit it as a preview card in Core chat, and automatically pass its path as the active media attachment for any chained `post` (`instagram`, `tiktok`, `youtube`) or `send_media` (`whatsapp`) action in the same turn!
- **Verify Full End-to-End Social Flow:**
  - `generate_image` → staged in `cache/hes_media/` → `HesMedia.share()` creates valid `FileProvider` URI → Focus Shield grants scoped agent bypass → Instagram / TikTok / WhatsApp opens with image attached → ARTEMIS Navigator + `AppPlaybooks` completes caption, `#hashtags`, post/send, and follow-up comment (gated by `AutoMode` + `SafetyGate`).

### 5.2 On-Phone Self-Debugging & Error Vault (`diagnose_self` + Auto-Repair)
- **Files:** new `lib/hes/tools/self_debugger.dart`, `lib/hes/brain/actions.dart`, `lib/hes/brain/hes_self.dart`, `lib/hes/ui/system_health_view.dart`, `lib/hes/tools/phone_toolkit.dart`, `tools/android-toolkit/android_toolkit_mcp.py`.
- **Unified Local Error & Telemetry Vault (`SelfDebugger`):**
  - Hook `FlutterError.onError`, `PlatformDispatcher.instance.onError`, `AddonScreen` JS `console.error` / `window.onerror`, `HesWebOverlay` WebView errors, `HesBrain` CLI/API failures, `AutoMode` failures, and a native `HesChannel.readLogcat(lines: 200)` ring buffer (filtered to `com.assimilis.hes` / `AndroidRuntime` / `flutter` / `WebView` — strictly redacted of any tokens/secrets before storage!).
  - Persist the latest 100 structured diagnostic entries in `state.ext['errorVault']`.
- **Add `diagnose_self` Action & MCP Tool (`hes_diagnose`):**
  - Core (or Claude Code / Codex / Antigravity running inside Built-in Linux via `android_toolkit_mcp.py`) can inspect:
    - Live Error Vault entries & recent logcat errors
    - Organ health (Permissions, Accessibility, Notification Listener, Overlay, Wake-Word, Phone Toolkit `:8765`, Built-in Linux, Composio, Assimilis Link, A2A, MCP Servers)
    - Broken addons (`Addons.brokenWith`) & failing overlay/script blueprints
    - Live memory/WebView count & active `proot` shell count
- **Autonomous On-Phone Repair & Evolution Loop:**
  - **Self-Heal Addons, Overlays, Scripts & Skills Directly on Phone:** When any addon throws a JS error or user says *"debug & fix my [addon/popup/script]"*, Core reads the captured stack trace + DOM/console error from `SelfDebugger`, invokes `AddonBuilder` / `OverlayEngine` / `ScriptEngine` (via Built-in Linux Claude Code / Codex / AGY or Core brain) to patch it, validates with `AddonBuilder.problems()`, keeps rollback history, and reloads live.
  - **Self-Heal Native/Runtime Glitches:** One-tap (or `diagnose_self` guided) auto-remediation actions:
    - Kill leaked `proot` sessions
    - Restart `PhoneToolkit` `:8765` cleanly
    - Sanitize corrupted CLI OAuth tokens & re-link `android_toolkit_mcp.py` into Built-in Linux
    - Reset stuck TTS / Wake-Word / Overlay windows
    - Export a scrubbed diagnostic bundle or dispatch a **`laptop` Coder PR job** to `wearecyberrock/hes-mobile` if a bug requires changing compiled Dart/Kotlin app source!
- **Expose `Self-Debug Console` Panel in `SYSTEM → Health & Orb`:** Shows recent errors with `ASK CORE TO FIX`, `COPY SCRUBBED LOG`, and `KILL LEAKED SHELLS` buttons.

---

## Phase 6 — Verification, Automated Tests & Release Gate

Before pushing the final upgraded code to `main` (which triggers `.github/workflows/build-apk.yml` to build & publish the signed arm64 release APK):

1. **Static Analysis & Unit/Widget Tests:**
   ```bash
   flutter pub get
   flutter analyze lib/hes test/hes
   flutter test test/hes
   ```
2. **Add New Regression Unit Tests (`test/hes/`):**
   - `test/hes/final_upgrade_test.dart` covering:
     - `BuiltinLinux.claudeTokenPattern` rejects/strips `"Storethistokensecurely"` suffix and extracts exact token cleanly.
     - `AddonPerms` supports `'multiplayer'` (`hesPeer`) detection, grant/revoke, and rate limiting.
     - `AddonBuilder` accepts `512 KB` HTML, injects/recognizes `THREE` / `HESGFX` without false network warnings.
     - `BrainAction.types` includes `generate_image`, `diagnose_self`, `mcp_tool`.
     - `AutoMode` does NOT burn cooldown when a guarded action fails pre-flight.
     - `SelfDebugger` redacts `sk-ant-*` / `Bearer *` tokens from captured diagnostics.
     - `HudHeader` renders long titles without truncating at 50% width.
     - `HesShell` routes `coreOrbTap`, `coreOrbOcr`, and `sharedInput` to tab index `2` (`CORE`).
3. **Android JVM Unit Tests & Release Build Verification:**
   ```bash
   flutter build apk --release --target-platform android-arm64
   cd android && HES_VULKAN=false ASSIMILIS_ALLOW_DEBUG_RELEASE_SIGNING=true ./gradlew :app:testDebugUnitTest
   ```
4. **Founder On-Phone Smoke Test Checklist (After Installing New Build):**
   - [ ] `SYSTEM → Health & Orb`: `ARTEMIS / PHONE TOOLKIT MCP` shows **Running** immediately (`:8765`, no `errno 98`).
   - [ ] Idle on `SYSTEM` for 2 min: phone stays cool, smooth 60fps scrolling, zero `frameRate=NaN` logcat flood.
   - [ ] Toggle **Floating Core Orb** → open Chrome → tap orb → **floating mini-sheet** opens over Chrome → tap `ASK ABOUT SCREEN` → describes live Chrome screen without switching away; tap `OPEN CORE` → lands on `CORE` tab (`2`).
   - [ ] Core chat: `"make a popup every 15s for 4s"` → compact non-blocking banner pops over Chrome every 15s and disappears after 4s while Chrome remains scrollable.
   - [ ] Core chat: `"build a 3D neon street racing & laser gun shooter with WebGL lighting, drift physics, and 2-player Wi-Fi multiplayer"` → renders true Three.js WebGL2 PBR 3D graphics smoothly, back button exits cleanly, no `×` button overlap.
   - [ ] Core chat: `"generate a cyberpunk image that says TEST PHONE AUTOMATION and post it to Instagram with caption & hashtags"` → generates image, stages via `FileProvider`, opens Instagram cleanly with image attached.
   - [ ] Core chat: `"connect MCP server"` & `"turn on flashlight"` & `"run self diagnostics"` → all work directly inside unified **HES Core** chat with zero separate Shadow Army chat switching!
   - [ ] `SYSTEM → Built-in Linux → TERMINAL`: type fast command (zero dropped chars), exit via `←` → zero leaked `libproot.so` processes, zero token in `ps`/`top` argv.
   - [ ] `SYSTEM → A2A Nearby`: LAN scan runs cleanly with zero `CHANGE_WIFI_MULTICAST_STATE` error.
