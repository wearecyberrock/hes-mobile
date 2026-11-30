# Copilot handoff — HES Mobile standalone app

## Goal and product boundary

Continue the standalone HES Android app in this repository: `wearecyberrock/hes-mobile` (`main`). HES is **not part of the Assimilis Mobile product/UI**; Assimilis V2 remains the server and source of truth. Keep the two APKs, app IDs, and repositories distinct. HES Mobile uses `com.assimilis.hes`; Assimilis Mobile uses `com.assimilis.mobile`.

## Repository state at handoff

- This is a separate, private repository with a Flutter Android app and an arm64 APK workflow.
- App entry is `lib/main.dart`; HES UI/engine/store/notifications are under `lib/hes/`; Hermes link is `lib/links/hermes_link.dart`; HES data is in `assets/hes/`.
- `.github/workflows/build-apk.yml` runs analysis and builds `hes-mobile-apk` on `main` pushes or manual dispatch.
- The first build run, `https://github.com/wearecyberrock/hes-mobile/actions/runs/46474768236`, failed. The available session could not retrieve its job logs, so inspect the run's failed step before concluding why. Do not claim a successful build until a green run and artifact are confirmed.
- Prior work claimed HES was removed from Assimilis Mobile's hub. The current `Assimilis-mobile` main branch hub has no HES tile/import, but its repo tree still contains `lib/assimilis/hes/` and `assets/hes/`. Confirm no live references and remove only HES-only code/data/dependencies from Assimilis Mobile in a separate, safe change if the request remains to fully separate it. Do not delete the user's unrelated HES V2 backend code.

## Work already made in this handoff

- Added authenticated `GET` and `POST` helpers to `HermesLink`, including one login retry on expired/unauthorized sessions.
- Routed HES state fetch, event queue upload, ping fetch, and acknowledgement through those authenticated helpers. The prior direct HTTP calls did not carry the Hermes cookie session; queue flushing also read a nonexistent dynamic password field.
- Requested Android notification permission on initialization and fixed the quest title whitespace normalization regex.
- Added this README and handoff. These changes have been pushed as a single commit to `main`; confirm the commit SHA in GitHub before proceeding.

## Immediate next actions

1. Inspect the latest GitHub Actions run and logs for `hes-mobile`; fix the actual failure, not a guessed one. Run `flutter pub get`, `flutter analyze --no-fatal-infos`, and `flutter build apk --release --target-platform android-arm64` in CI. Confirm the artifact is downloadable.
2. Add focused tests for the HES replay rules and safe queue/auth behavior where practical. In particular check idempotent event retries, authentication expiry, HTTP error retention in the offline queue, and local/VPS event reconciliation.
3. Verify server contract in the Assimilis V2 repository (`wearecyberrock/Elevedenbot`, branch `feat/assimilis-notes-v2`): exact auth policy and payload/response shapes for `/v1/hes/state`, `/v1/hes/event`, `/v1/hes/pings`, `/v1/hes/ack`. Ensure the app's client and server agree; do not make up endpoint semantics.
4. Polling in `HesView` currently occurs during app refresh/open only. Implement reliable background notification delivery (prefer the server's supported Web Push/FCM approach, or a battery-conscious scheduled poll with Android limitations clearly handled). Test permission denial, reboot, Doze, and Android exact-alarm/full-screen-intent restrictions. Do not imply Android guarantees a full-screen popup.
5. Review user-facing security: validate HTTPS by default (allow HTTP only as an explicit development/LAN choice), avoid logging secrets, and make auth failures visible instead of silently appearing as offline.
6. Keep HES out of Assimilis Mobile navigation/build products. If removing leftover HES files from `Assimilis-mobile`, first search all imports/assets/dependency references, then submit the cleanup as a separate reviewable commit and verify its APK still builds.

## Known caveats to investigate

- The HES endpoint server implementation and its authentication behavior have not been independently verified in this handoff.
- `HesStore.undo()` changes only the local event status; verify whether the server supports a corresponding undo/update operation and add sync if appropriate.
- Notification pings are currently deduplicated only in memory, and `syncPings()` is not a background service.
- Full-screen alarm notifications require Android-specific permissions/user approval and are subject to OS policy.
- The failure reason for Actions run 46474768236 is unknown until logs are inspected.
