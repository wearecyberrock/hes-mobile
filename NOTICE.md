# Notices

HES is built on the 3MA codebase, which combines code from three open-source apps.

| Part of HES | Came from | Licence / copyright |
|---|---|---|
| `lib/` (everything outside `lib/workstation`, `lib/phone_agent`, `lib/hub`), `local_plugins/llama_flutter_android`, `local_plugins/sd_flutter_android`, `local_plugins/flutter_litert_lm`, most of `android/` | PrivateLM: github.com/wearecyberrock/cross-platform-llm-client (upstream orailnoor) | MIT. Copyright (c) 2026 cross-platform-llm-client contributors. See `third_party/LICENSE-PrivateLM`. |
| `lib/workstation/`, `assets/workstation/` | PocketStrike: github.com/wearecyberrock/PocketStrike (upstream AbuZar-Ansarii) | MIT. Copyright (c) 2026 Mohd Abuzar (AbuZar-Ansarii). See `third_party/LICENSE-PocketStrike`. |
| `lib/phone_agent/`, `local_plugins/flutter_overlay_window`, `android/.../AgentAccessibilityService.kt` | PrivateAgent: github.com/wearecyberrock/private-agent (fork of orailnoor/private-agent) | The upstream repo has no licence file. |

The bundled native engines keep their own licences: llama.cpp (MIT), stable-diffusion.cpp (MIT) and LiteRT-LM (Apache-2.0).

New for Assimilis Mobile: `lib/hub/`, `SafetyGate.kt`, `AgentChannel.kt`, the Full-allow mode and the brand assets in `assets/brand/`.

## Added 2026-11-22

* `assets/core/assimilis-core.js` and `assets/core/assimilis-eye.js`: the Assimilis Core and eye from the Assimilis web UI
  (Elevedenbot `webui/static`, commit 2956c69f9), the owner's own code, copied unchanged.
* `assets/fonts/`: Orbitron, JetBrains Mono and Inter (SIL Open Font License 1.1), static files from Fontsource.
* `lib/assimilis/links/chatgpt_auth.dart` uses the public Codex CLI OAuth client id, the same sign-in Hermes uses.
* `node/`: scripts that download llama.cpp release b11157 (MIT, ggml-org) on a PC; llama.cpp itself is not bundled.

## Added for HES (2026-12)

* `lib/hes/`, `test/hes/`, `assets/core/core.html`, and the Kotlin files `HesChannel.kt`, `HesGuard.kt`, `GuardLadder.kt`
  and `HesAlarms.kt` are new for HES (Agentsar).
* `assets/core/assimilis-logo-live.js` comes from the Assimilis web UI (Elevedenbot), the owner's own code, copied unchanged.
* `local_plugins/sd_flutter_android` is now a pure-Dart stub with the same API. The stable-diffusion.cpp image engine is not
  bundled in HES.
* The System Core models are downloaded on demand, not bundled: Qwen2.5-3B-Instruct (Apache-2.0, Alibaba Cloud) and
  LFM2.5-1.2B-Instruct (LFM Open License, Liquid AI).

## ARTEMIS techniques (2026-12-13)

* `lib/phone_agent/services/navigator.dart` re-implements in Dart techniques from ARTEMIS
  (github.com/google/artemis, owner's fork github.com/wearecyberrock/artemis), Copyright 2026 Google LLC, Apache License
  2.0: the screen index with fuzzy text matching (`artemis/agents/explorer/screen_index.py`); the pre-action target
  check with self-healing, its shifted/occupied/disappeared outcomes and signal weights
  (`artemis/agents/validator/precondition_xml.py`); and short running step summaries
  (`artemis/agents/flash/context_compressor.py`). No ARTEMIS source file is copied. The Apache-2.0 text is in
  `third_party/LICENSE-ARTEMIS`.
* ARTEMIS itself runs on the laptop as an external MCP server; it is not bundled in HES.
* **Built-in Linux (proot).** `android/app/src/main/jniLibs/arm64-v8a/libproot.so` and `libproot-loader.so` are the
  unmodified Termux builds of PRoot 5.1.107.105 (GPL-2.0, source: https://github.com/termux/proot), with the one
  library name `libtalloc.so.2` rewritten to `libtalloc.so` in place so Android packages it. `libtalloc.so` is talloc
  2.5.0 (LGPL-3.0, https://talloc.samba.org) and `libandroid-shmem.so` is libandroid-shmem 0.7 (BSD-3-Clause,
  https://github.com/termux/libandroid-shmem), both from packages.termux.dev. They run as separate programs; HES's own
  code does not link them. The Ubuntu root filesystem, Node.js and the agent CLIs are downloaded on the phone from
  their official sources and are not part of the APK.

## Added for HES v8 (2026-12)

* **xterm (Dart/Flutter):** `xterm` 4.x (MIT License, TerminalStudio) powers the VT100/xterm-256color Built-in Linux terminal in `lib/hes/ui/linux_view.dart`.
* **Google ML Kit Text Recognition:** `com.google.mlkit:text-recognition` (Apache-2.0 / Google APIs Terms) powers offline on-device image and screen OCR in `android/.../HesOcr.kt`.
* **ICM Workspace Layout:** Folder-as-agent-architecture conventions (`00_profile/`, `01_memory/`, `02_skills/`, `03_scripts/`, `04_overlays/`, `AGENTS.md`) follow `wearecyberrock/icm-architect` (MIT).

