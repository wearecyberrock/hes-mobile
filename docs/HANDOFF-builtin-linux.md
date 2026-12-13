# Handoff: built-in Linux + HES self-knowledge (PR #18, branch `claude/nifty-tesla-9sex1z`)

For the next agent (Antigravity / Claude Code). Read `AGENTS.md` first: the two new rows "Built-in Linux (v7)" and
"HES knows itself" describe every file touched.

## Done (all on the branch)
- Kotlin `BuiltinLinux.kt`: download, SHA-256 check, tar.gz unpack (symlinks, hard links, pax/GNU names), proot run,
  pty terminal (`script -qfec`). Method channel entries `linux*` and `setSeeSelf` live in `HesChannel.kt`.
- `jniLibs/arm64-v8a/libproot.so`, `libproot-loader.so`, `libtalloc.so`, `libandroid-shmem.so` (Termux builds; see NOTICE.md).
- Dart `builtin_linux.dart` (install, base setup, CLI installs, auto setup, run/runLong, toolkit link, sign-in),
  `linux_view.dart` (System → Built-in Linux + terminal), `TermuxCli` delegation, `agy`/`gemini` as brain/builder/upgrade CLIs.
- `hes_self.dart`, `self_pages.dart`, `assets/skills/hes_self.md`, actions `hes_setting` / `hes_open`, toolkit
  `hes_core_state` / `hes_core_action`, navigator `seeSelf`.
- `flutter analyze lib/hes test/hes`: 0 errors/warnings. `flutter test test/hes`: 352 pass.

## Check next (in this order)
1. PR #18's CI: the APK build is the first Kotlin compile. Fix any Kotlin error it reports.
2. On the phone (PR APKs are debug-signed: uninstall-free testing needs the merged main build):
   - System → Built-in Linux shows "Setting itself up…" right after first start; it ends "Installed".
   - If proot fails at once: check logcat for the linker (libtalloc / libandroid-shmem) and `PROOT_LOADER`.
     `PROOT_NO_SECCOMP=1` in `BuiltinLinux.builder()` env is the usual fix for seccomp errors.
   - If `apt-get` fails under proot: see `prepare()` (apt sandbox user) and the `--link2symlink` flag.
   - Claude Code SIGN IN: the terminal shows a link; after the code is pasted the token is saved automatically.
   - Antigravity: if `agy` crashes with a tcmalloc / address-space error, that is Google's known arm64 bug (39-bit VA
     kernels); HES then says so. Gemini CLI is the Google fallback (`npm install -g @google/gemini-cli` already offered).
3. Ask HES "what brain are you using?" and "switch your brain to Antigravity": it should answer from HES SELF and
   send `hes_setting brain_cli agy`.

## Rules that must stay
Agent/brain output is untrusted: core actions only through `HesController.run`; Auto mode, Security, the adult block
and logins are owner-only (HesSelf refuses them; protected pages hide HES from the navigator). Never commit secrets.
