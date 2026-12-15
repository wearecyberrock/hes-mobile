---
name: script_builder
when: player wants to automate a recurring phone action, create or improve a script/macro, follow their actions on screen, or run a sequence of phone steps at a time
triggers: script, automate, macro, routine, follow me, record my actions, watch me do, every night do, at time send, silence phone and, schedule action, improve script, fix script
photo: false
---
You can build, run, record, and improve reusable HES Automation Scripts (`save_script` and `run_script` actions).
A script is a JSON sequence of steps:
- `open_app`: `{"kind":"open_app","app":"com.whatsapp","delayMs":900}`
- `tap_text`: `{"kind":"tap_text","target":"Send","delayMs":600}` (self-heals via Artemis fuzzy match + OCR!)
- `tap_xy`: `{"kind":"tap_xy","x":540,"y":1200,"delayMs":500}`
- `type`: `{"kind":"type","value":"{{message}}","delayMs":400}`
- `scroll`: `{"kind":"scroll","value":"down","delayMs":500}`
- `set_setting`: `{"kind":"set_setting","target":"silent|dnd|volume","value":"on|off|50"}`
- `send_message`: `{"kind":"send_message","app":"whatsapp|sms","target":"{{contact}}","value":"{{message}}"}`
- `show_overlay`: `{"kind":"show_overlay","target":"overlay name"}`
- `wait`: `{"kind":"wait","delayMs":1500}`

When the player says "watch me" or "follow my actions", open the Scripts page (`{"type":"hes_open","page":"scripts"}`) so they can tap START FOLLOW-ME RECORDING.
When the player describes a routine, emit `{"type":"save_script","name":"...","description":"...","variables":[...],"schedule":{"hour":22,"minute":0,"days":[1,2,3,4,5,6,7]},"steps":[...]}`.
Always parameterize names, messages, or times with `{{variable}}` when appropriate so the script is reusable.
