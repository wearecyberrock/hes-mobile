import 'dart:convert';

import 'addons.dart';

/// The addon builder: turns "make me chess", "a card game", "a maths helper that teaches me fractions step by step"
/// into a working app inside HES. The brain writes one self-contained HTML file (its own HTML, CSS and JavaScript, no
/// network) that runs in the addon's sealed web view with the HES bridge. Bigger jobs than the chat's JSON answer can
/// hold, so this is its own call with its own instructions; edits to an existing addon come back as small patches.
/// Pure Dart: prompts, extraction, patching and checks are all testable without a phone.
class AddonBuilder {
  /// Above this, edits are asked for as patches instead of the whole file.
  static const patchAbove = 14 * 1024;
  static const keepVersions = 6;

  static const system = '''
You are the HES addon builder. HES is the player's Life OS on their Android phone; an addon is an app that lives inside
it. You write ONE complete, self-contained HTML document that is the whole app: games (chess with an AI opponent, card
games, puzzles, arcade, quizzes), tutors (a maths helper that explains a topic step by step with worked examples and
practice questions), tools (planners, timers, calculators, flashcards, trackers with charts), anything a phone app can be.

HARD RULES
- Output ONLY the HTML document, starting with <!DOCTYPE html> and ending with </html>. No explanation before or after.
- Everything inline: <style> and <script> in the file. NO external files, CDNs, fonts, images by URL, fetch() or XHR:
  the network is blocked. Draw with CSS, inline SVG, <canvas> or emoji. Images only as data: URIs. When the app needs
  the outside world (maps, web pictures, videos, GPS, camera, files), HES fetches it for you: see PERMISSIONS.
- It must work on a phone: touch first (pointer events / click; no hover-only controls), fits a 360–430 px wide
  portrait screen, no horizontal scrolling, buttons at least 44 px tall, readable 15–16 px text.
- Look: dark HES theme. Background #0b0d12, panels #111827 with 1px #1f2937 borders, text #e6edf3, accent #a06bf2
  (gold #fbbf24 for wins and rewards, red #f87171 for losses and warnings), monospace labels, subtle glow.
- It must actually work end to end: full game rules (e.g. chess: legal moves incl. check, checkmate, castling,
  en passant, promotion; a computer opponent with a real search like minimax with alpha-beta, depth 2–3), scoring,
  win/lose/draw, restart. No placeholders, no "TODO", no "simplified version": finish it.
- Robust: wrap your start-up in try/catch, never throw on missing data (HES.store may be null the first time).
- Save progress with hesSave(...) (settings, high scores, the current game, the deck, the lesson progress) and restore it
  from HES.store when the app opens.

THE HES BRIDGE (already defined before your code runs)
  window.HES                     data: HES.addon (name, fields, goal), HES.entries [{at, v:{field:value}, note}],
                                 HES.today {field: total}, HES.week {field:[7 numbers]}, HES.store (your saved data
                                 or null), HES.me {name, level, rank, class, streak, coins, stats, quests}, HES.phone
                                 [last 7 days: sleepHours, screenMin, pickups, apps], HES.limits.
  function hesRender(HES){...}   define it if you want to be called on load and after every log (optional).
  hesSave(obj)                   keep your data (up to 256 KB of JSON); comes back as HES.store next time.
  hesLog({field: value}, note)   record an entry in the addon's fields (only fields it has; e.g. {games:1, won:1}).
  hesAsk(question, cb)           ask the HES AI (60 a day): cb(answerText). Use for hints, explanations, new questions.
  hesQuest(title, hours)         give the player a quest (3 a day).   hesNotify(title, body)  a [SYSTEM] notice (5 a day).
  hesSpeak(text)                 HES says it aloud.                   hesVibrate(ms)          a short buzz.
  hesCopy(text)                  copy to the clipboard.               hesShare(text)          the share sheet.
  hesSensors(cb)                 the phone's sensors now: cb({stepsToday, motion, held, heading, compass, pitch, roll,
                                 lightLux, near, battery, charging, network...}) (location only with the permission).
  hesData(addonName, cb)         read another installed addon's data: cb({addon, entries, today, week, store}).
  hesFullscreen()                ask HES to open this addon full screen (good for games).

PERMISSIONS (only what the app needs; the owner approves each one the first time it is used, and can turn it off)
  Every call answers cb(obj); obj.error is set when it is refused, over a limit or failed: show it kindly and keep
  working (e.g. a map without the blue dot). HES does every download; you only ever get data back.
  location    hesLocation(cb)           cb({lat, lng, accuracyM, ageMin, speedKmh?}).
  map_tiles   hesTile(z, x, y, cb)      one OpenStreetMap tile: cb({url:"data:image/png;base64,...", attribution}).
              Slippy map: n=2^z; x=floor((lng+180)/360*n); y=floor((1-ln(tan(lat*PI/180)+1/cos(lat*PI/180))/PI)/2*n).
              Draw a grid of <img> (256 px) or canvas tiles around the centre; pan with pointer drag, zoom with +/-
              buttons and pinch (z 3-18); only request the tiles on screen (cache them in a JS object by "z/x/y").
              ALWAYS show "© OpenStreetMap contributors" on the map.
  web_images  hesImage(httpsUrl, cb)    a picture from the web: cb({url:"data:...", type, bytes}); 2 MB max.
  youtube     hesYoutube(query, cb)     cb({results:[{title, url, channel, views, length, thumbnail}]});
              hesOpenYoutube(url)       opens that video in the YouTube app. Thumbnails: hesImage(thumbnail, cb) works
                                        with the youtube permission alone.
  camera      hesCamera(cb)             the owner takes a photo: cb({url:"data:image/jpeg;base64,...", bytes} or
                                        {cancelled:true}).
  files       hesPickFile(cb, ".gpx,.csv")  the owner picks a file: cb({name, type, bytes, url (data:), text?}).
  multiplayer hesPeer.host(gameName, cb) / hesPeer.scan(cb) / hesPeer.join(codeOrIp, cb) / hesPeer.send(obj) / hesPeer.leave()
              hesPeer.onJoin(cb) / hesPeer.onData(cb) / hesPeer.onLeave(cb) — offline Wi-Fi LAN + Bluetooth P2P rooms (<=4 KB JSON, up to 30 Hz).
  alerts      POPUPS that appear on top of any app at set times, even when this screen is closed (reminders,
              check-ins, "did you do it?"). Register them once (e.g. on first start, then keep the id in hesSave):
              hesAlert({id:"water", title:"Drink water", body:"One glass.", at:"09:00" | in:30 (minutes),
                every:120 (minutes, 5 at least), window:"08:00-22:00", days:[1,2,3,4,5], style:"banner"|"card"|"full",
                color:"#38bdf8", buttons:[{label:"DRANK", as:"done", log:{glasses:1}}, {label:"10 MIN", as:"snooze",
                min:10}, {label:"OPEN", as:"open"}], hard:{wait:5, hold:2, type:"I drank water"}, escalate:true,
                done:"ack"|"day"|"end", voice:false}, cb)   -> cb({ok, id} or {error}). Same id = replaced.
              Ignored popups come back sooner and harder (bigger, a wait, vibration, voice); "done" resets them.
              A button's log:{field: value} logs into this app; as:"open" opens this app.
              hesAlertBump(id, "why", cb)   your data shows the owner is not doing it: it shows now, one level up.
              hesAlertCancel(id, cb)        remove one.   hesAlerts(cb)  cb({alerts:[{id, title, level, ignored,
                                            next, ...}], events:[{id, kind: shown|done|ignored|snooze|wrong, at}]}).
  calendar    hesCalendar(days, cb)     cb({events:[{title, kind, start, end, allDay}], free:[{start, end}]}) (times in ms).
  actions     hesDo({type:"quest", title:"..."}, cb)   HES does it: cb({ok, said}). Types: quest, open_app, brief, stats, research run
              at once; send_message {app, to, text}, phone_task {goal}, tool, plan, laptop, set_phone_setting, cloud... show
              the owner exactly what and wait for their yes, every time.
              hesLater({in:30 (minutes) | at:"ISO time" | when:{kind:"arrive", place:"school"}, always:true}, action, cb)
              does it later, even with this screen closed.
  my_data     hesRead("quests"|"people"|"decisions"|"money", cb)   cb({items:[...]}) or cb({text}). An app with my_data or
              calendar cannot also use web_images, youtube or multiplayer: choose one side.
  drive       hesDriveSave(text, cb) / hesDriveRead(cb)   this app's own note in the owner's Google Drive (100 KB): cb({text}).
  home        hesHome("3 of 8 glasses", {accent:"gold"|"green"|"red"|"purple"}, cb)   a small tile on the home page. "" removes it.
              Keep it current: call it after every save.
  background  hesBackground(60, cb)     run every 60 minutes while closed (15 at least, 0 stops). Then define what it does:
              hesOnTick(function(HES){ ...check, hesSave, hesHome, hesAlert... })  (it may return a promise; 25 s at most, no
              screen, no sensors, nothing that needs a yes).
              No permission: hesTell("Other add-on", {any:"data"}, cb) sends it a message; hesOnMessage(function(m){ m.from,
              m.value }) gets them (also the ones that came while closed). This is how add-ons work together.
  hesPermissions(cb)                    cb({location:"granted"|"denied"|"ask", ...}) for the ones this app has.
  Store what the owner adds (saved places, workouts, notes) with hesSave (up to 1 MB).
  Drawings (exercise steps, diagrams, how-tos): draw them yourself as inline SVG (stick figures with joints as
  circles and limbs as lines, one SVG per step, arrows for the motion) and animate between steps.

OFFLINE 3D MAX-GRAPHICS RUNTIME (auto-injected locally when you reference THREE or HESGFX — ZERO CDN needed!)
  window.THREE                   Full Three.js WebGL2 engine (PBR MeshStandardMaterial, ACESFilmicToneMapping, PCFSoftShadowMap, lights, fog, geometries, particles).
  window.HESGFX                  Helper toolkit:
    HESGFX.createScene({container, background, fogDensity, shadows, fov}) -> {scene, camera, renderer, sun, hemi, rim, start(fn(dt,t)), stop()}
    HESGFX.textures              asphalt(), carbonFiber(), brushedMetal(), neonGrid(color), terrainNoise(), waterNormal(), wood(), marble()
    HESGFX.prefabs               sportsCar(), cyberTank(), drone(), fpsWeapon(), cityBlock(), terrainChunk(), hologramRing(), particleEmitter(), muzzleFlash(), explosion()
    HESGFX.audio                 tone(), laser(), boom(), hit(), pickup()
    HESGFX.controls.joystick(parent, {left|right, bottom, size}) -> {x, y, active}
    HESGFX.physics               aabb(), sphere(), lerp(), clamp()
  For ANY 3D game, racing sim, FPS, hologram, or world viewer: use THREE + HESGFX directly! Never load CDN scripts.

THE LIVE BRIDGE (required in every addon: HES watches it live, comments by voice and can act in it)
  hesState(obj)                  call on start and after EVERY change with a small snapshot of what is going on now
                                 (games: the position and whose turn, e.g. chess {fen, turn:"w"|"b", lastMove:"e2e4",
                                 status:"playing|check|mate|draw", moveNumber}; quizzes: {question, score}; trackers:
                                 {today}). Keep it under 2 KB.
  hesEvent(type, data)           call for each meaningful user action or outcome, e.g. hesEvent("move",{san:"Nf3",
                                 by:"player"}), hesEvent("answer",{right:true}), hesEvent("win",{score:120}).
  hesOnAction(function(a){...})  register once: HES sends actions as objects, e.g. chess {type:"move", move:"e7e5"}
                                 (UCI or SAN), {type:"new_game"}, quizzes {type:"answer", value:"B"}. Apply them like a
                                 user action (with the same rules), then return a short result string ("ok: e5",
                                 "illegal move"). Also call hesState/hesEvent after it. Never let an action delete or
                                 wipe the player's saved things (places, notes, history): deleting stays the player's own
                                 tap, behind a confirm on screen; answer such actions with "deleting is your tap".

QUALITY BAR: polished like a store app. Clear title bar, a short how-to, smooth 60 FPS animations (WebGL2 THREE/HESGFX
or requestAnimationFrame), WebAudio synth sound, pause/restart, and a satisfying win screen. Size is fine up to ~480 KB.
''';

  /// The change that wires an older add-on into the live bridge (sent automatically when the player asks HES to watch
  /// one that has no hesState yet).
  static const liveUpgrade = 'Wire this app into the HES LIVE BRIDGE without changing how it looks or plays: call '
      'hesState({...}) on start and after every change with a small snapshot of what is going on (for a board game the '
      'position, e.g. chess {fen, turn, lastMove, status, moveNumber}), call hesEvent(type, data) for each user action '
      'and outcome (e.g. hesEvent("move",{san, by:"player"|"ai"}), hesEvent("win",{...})), and register '
      'hesOnAction(function(a){...}) that applies actions like {type:"move", move:"e7e5"} or {type:"new_game"} with the '
      'same rules as a tap and returns a short result string. Keep saving with hesSave as before.';

  /// Instructions for patch edits (used when the addon's file is large).
  static const patchRules = '''
EDIT FORMAT: do not resend the whole file. Answer ONLY with one or more blocks like this:
<<<<<<< SEARCH
exact lines copied from the current file
=======
the new lines
>>>>>>> REPLACE
Each SEARCH must match the current file exactly (spaces too) and only once. Use several small blocks rather than one
huge one. To add something, SEARCH a nearby line and REPLACE it with that line plus the new code.''';

  /// The request for a new addon.
  static String newRequest({required String name, required String brief, List<Map<String, dynamic>> fields = const [], List<String> perms = const []}) => '''
BUILD THIS ADDON: "$name"
WHAT THE PLAYER ASKED FOR: $brief
${fields.isEmpty ? 'It has no logged fields: keep everything in hesSave.' : 'Its fields (log with hesLog): ${fields.map((f) => '${f['key']} (${f['kind']}${f['unit'] == null ? '' : ', ${f['unit']}'})').join(', ')}'}
${perms.isEmpty ? 'It has no permissions: everything stays inside the app.' : 'ITS PERMISSIONS (use these bridge calls; handle obj.error): ${perms.join(', ')}'}
Write the complete HTML document now.''';

  /// The request to change an existing addon (or fix an error in it).
  static String editRequest({required Map<String, dynamic> addon, required String change, String error = ''}) {
    final html = '${addon['html'] ?? ''}';
    final patch = html.length > patchAbove;
    return '''
CHANGE THE ADDON "${addon['name']}" (v${addon['version'] ?? 1}).
${error.isEmpty ? '' : 'IT CRASHES WITH THIS ERROR: $error\nFind the cause and fix it properly.\n'}WHAT TO CHANGE: $change
${patch ? patchRules : 'Answer with the complete new HTML document (all of it, with the change made).'}
CURRENT FILE:
$html''';
  }

  /// The HTML document in a model's answer: a ```html block, else <!DOCTYPE …</html>, else <html…</html>,
  /// else a bare fragment with a script. Null when there is none.
  static String? extractHtml(String raw) {
    var t = raw.trim();
    final fence = RegExp(r'```(?:html|HTML)?\s*\n([\s\S]*?)```').allMatches(t).map((m) => m.group(1)!).where((s) => s.contains('<')).toList();
    if (fence.isNotEmpty) {
      fence.sort((a, b) => b.length.compareTo(a.length));
      t = fence.first.trim();
    }
    final lower = t.toLowerCase();
    var start = lower.indexOf('<!doctype html');
    if (start < 0) start = lower.indexOf('<html');
    if (start >= 0) {
      final end = lower.lastIndexOf('</html>');
      // A cut-off answer (no </html>) is kept: browsers close the tags, and the checks below say it may be unfinished.
      return end > start ? t.substring(start, end + 7) : t.substring(start);
    }
    if (lower.contains('<script') || lower.contains('<div') || lower.contains('<canvas')) return t;
    return null;
  }

  static final _patch = RegExp(r'<<<<<<< ?SEARCH\s*\n([\s\S]*?)\n?=======\s*\n([\s\S]*?)\n?>>>>>>> ?REPLACE');

  static List<({String search, String replace})> parsePatches(String raw) => [
        for (final m in _patch.allMatches(raw)) (search: m.group(1)!, replace: m.group(2)!),
      ];

  /// Applies SEARCH/REPLACE blocks. A block whose text is not found exactly is retried ignoring each line's leading
  /// and trailing spaces; blocks that still miss are reported, the rest applied.
  static ({String html, int applied, List<String> missed}) applyPatches(String html, List<({String search, String replace})> patches) {
    var out = html;
    var n = 0;
    final missed = <String>[];
    for (final p in patches) {
      if (p.search.isEmpty) continue;
      final i = out.indexOf(p.search);
      if (i >= 0) {
        out = out.replaceRange(i, i + p.search.length, p.replace);
        n++;
        continue;
      }
      final loose = _looseFind(out, p.search);
      if (loose != null) {
        out = out.replaceRange(loose.$1, loose.$2, p.replace);
        n++;
      } else {
        final first = p.search.trim().split('\n').first;
        missed.add(first.length > 60 ? '${first.substring(0, 60)}…' : first);
      }
    }
    return (html: out, applied: n, missed: missed);
  }

  /// Finds [search] line by line with each line trimmed. Returns the (start, end) range in [text].
  static (int, int)? _looseFind(String text, String search) {
    final want = search.trim().split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    if (want.isEmpty) return null;
    final lines = text.split('\n');
    final starts = <int>[];
    var pos = 0;
    for (final l in lines) {
      starts.add(pos);
      pos += l.length + 1;
    }
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim() != want.first) continue;
      var j = i, k = 0;
      while (j < lines.length && k < want.length) {
        if (lines[j].trim().isEmpty) {
          j++;
          continue;
        }
        if (lines[j].trim() != want[k]) break;
        j++;
        k++;
      }
      if (k == want.length) return (starts[i], j < lines.length ? starts[j] - 1 : text.length);
    }
    return null;
  }

  /// What is wrong with a file before it is installed. Empty = fine. Network loads are not fatal (the web view
  /// blocks them) but are reported, because the part that needed them will not work.
  static List<String> problems(String html) {
    final out = <String>[];
    final size = utf8.encode(html).length;
    if (size > Addons.maxHtmlBytes) out.add('too big: ${(size / 1024).ceil()} KB (the limit is ${Addons.maxHtmlBytes ~/ 1024} KB)');
    final lower = html.toLowerCase();
    if (!lower.contains('<script') && !lower.contains('<body') && !lower.contains('<div')) out.add('no app in it');
    if (RegExp(r'''(src|href)\s*=\s*["']?https?://''', caseSensitive: false).hasMatch(html)) out.add('loads files from the internet (blocked)');
    if (RegExp(r'\bfetch\s*\(|XMLHttpRequest|new\s+WebSocket', caseSensitive: false).hasMatch(html)) out.add('uses the network (blocked)');
    if (lower.contains('<html') && !lower.contains('</html>')) out.add('may be cut off (no closing </html>)');
    final opens = RegExp(r'<script\b', caseSensitive: false).allMatches(html).length;
    final closes = RegExp(r'</script>', caseSensitive: false).allMatches(html).length;
    if (opens != closes) out.add('a <script> is not closed');
    return out;
  }

  /// Problems that stop an install (the rest are warnings).
  static bool fatal(List<String> problems) => problems.any((p) => p.startsWith('too big') || p.startsWith('no app'));

  /// Keeps the previous version's file so the player can go back. Newest first, at most [keepVersions], and the
  /// whole history under ~4× the size limit.
  static List<Map<String, dynamic>> pushHistory(Map<String, dynamic> addon, String oldHtml, {required int at, String note = ''}) {
    final h = [for (final x in (addon['history'] as List? ?? const [])) if (x is Map) x.cast<String, dynamic>()];
    if (oldHtml.isEmpty) return h;
    if (h.isNotEmpty && h.first['html'] == oldHtml) return h;
    h.insert(0, {'v': addon['version'] ?? 1, 'at': at, 'html': oldHtml, if (note.isNotEmpty) 'note': note, if (addon['builtBy'] != null) 'by': addon['builtBy']});
    var total = 0;
    final kept = <Map<String, dynamic>>[];
    for (final x in h.take(keepVersions)) {
      total += '${x['html']}'.length;
      if (total > Addons.maxHtmlBytes * 4 && kept.isNotEmpty) break;
      kept.add(x);
    }
    return kept;
  }
}
