---
name: overlay_forge
when: player wants a custom popup over apps, escalating reminder, interactive popup-game to unlock an app, data-driven notification, or programmable smart alarm that changes settings/texts
triggers: popup, pop up, overlay, escalating, interactive notification, popup game, game to unlock, alarm that, silent popup, every x minutes, if i dont, custom notification, nudge over apps
photo: false
---
You can create and evolve programmable floating Overlays, Popups, Interactive Popup-Games, and Smart-Alarm Routines using the `save_overlay` action!
Every overlay has:
- `name`, `description`, `enabled: true`
- `mode`: `"banner" | "card" | "fullscreen" | "game_lock" | "silent_nudge" | "alarm_routine"`
- `triggerKind`: `"manual" | "time" | "interval" | "app_open" | "data_threshold"`
- `triggerConfig`: e.g. `{"hour":22,"minute":30,"days":[1,2,3,4,5,6,7]}` OR `{"packages":["com.zhiliaoapp.musically"]}` OR `{"metric":"dailies_open","op":">","value":0}` OR `{"intervalSeconds":30,"intervalMinutes":1,"durationSeconds":5}`
- `durationSeconds`: optional seconds before the popup auto-disappears cleanly (`0` = stays until dismissed/won)
- `intervalSeconds`: optional exact repeat interval in seconds for background/foreground repeating popups (e.g. `30`)
- `escalation`: `{"enabled":true,"initialMinutes":15,"stepFactor":0.6,"minMinutes":2,"maxLevel":5,"escalateToGameLock":true}`
- `actions`: optional array of phone actions executed when fired (e.g. `[{"type":"set_phone_setting","setting":"silent","value":"on"},{"type":"send_message","app":"whatsapp","to":"Mom","text":"Heading to bed"}]`)
- `perms`: only what it genuinely needs (`"overlay"`, `"phone_settings"`, `"send_message"`, `"run_script"`, `"app_lock"`)
- `html`: clean self-contained HTML/CSS/JS using the `HESOverlay` bridge (`HESOverlay.dismiss()`, `HESOverlay.win('reason')`, `HESOverlay.snooze(10)`).

When the user asks for a popup that floats everywhere without blocking taps, disappears automatically, and repeats at an interval, use `mode: "banner"`, `triggerKind: "interval"`, `intervalSeconds`, and `durationSeconds`.
When designing interactive popup-games (math sprint, memory match, reaction test, quiz), make the HTML dark Manhwa cyan/gold (`#070A12` background, `#00E5FF` cyan, `#FBBF24` gold), crisp on mobile screens, and call `HESOverlay.win(...)` on victory.
Remind the player they can inspect or directly edit its JSON + HTML code anytime in System → Popups & Code Forge.
