import '../engine/engine.dart';
import '../engine/icm_memory.dart';
import '../engine/manner.dart';
import '../engine/models.dart';
import '../engine/overlay_engine.dart';
import '../engine/script_engine.dart';
import '../engine/self_updates.dart';
import '../native/hes_native.dart';
import '../signals/live_telemetry.dart';
import '../tools/builtin_linux.dart';
import '../tools/connectors.dart';
import '../tools/phone_toolkit.dart';
import '../tools/serp.dart';
import 'brain_router.dart';

/// HES knowing itself: what it is made of, every organ and capability it holds, how it is set up right now, and the
/// settings it may change on the player's word (`hes_setting`). Opening its own screens is `hes_open`
/// (ui/self_pages.dart); operating them is the phone navigator, which can see HES's own app window (never its overlays:
/// the Allow card, locks and guard).
///
/// Through the Council only (engine/council.dart: a reason, then the player's own tap): Auto mode switches, Security (locks, seals, PIN),
/// the adult-site block, logins and keys. The brain may still pull the kill switch (`auto_mode`).
class HesSelf {
  /// What only native/async code knows, refreshed by [refresh] (startup and after self changes).
  static String brainSource = 'auto';
  static String brainCli = 'claude';
  static String cliHost = 'termux';
  static String linux = 'not installed';
  static bool powerPack = false;
  static bool coreOrb = false;
  static bool toolkitOn = false;
  static int composioAccounts = 0;
  static List<String> composioToolkits = const [];
  static bool serpReady = false;
  static Map<String, bool> linuxClis = const {};

  static Future<void> refresh() async {
    try {
      brainSource = (await HesBrain.instance.source).name;
      brainCli = await HesBrain.instance.cli;
      cliHost = await BuiltinLinux.selected() ? 'builtin' : 'termux';
      final s = await BuiltinLinux.status();
      final base = await BuiltinLinux.baseReady();
      linux = s['supported'] != true
          ? 'not available on this phone'
          : base
              ? 'installed'
              : s['installing'] == true
                  ? 'installing (${s['stage']})'
                  : BuiltinLinux.autoStatus.value.isNotEmpty
                      ? BuiltinLinux.autoStatus.value
                      : 'not installed';
      if (base) {
        linuxClis = await BuiltinLinux.installed();
        powerPack = await BuiltinLinux.powerPackReady();
      }
      coreOrb = await HesNative.coreOrbOn();
      toolkitOn = PhoneToolkit.instance.running;
      if (await Composio.instance.ready) {
        try {
          final accts = await Composio.instance.accounts(allowEmpty: true);
          composioAccounts = accts.where((a) => a.status.toUpperCase() == 'ACTIVE').length;
          composioToolkits = accts
              .where((a) => a.status.toUpperCase() == 'ACTIVE')
              .map((a) => a.toolkit.toLowerCase())
              .where((s) => s.isNotEmpty && s != '?')
              .toSet()
              .toList()
            ..sort();
        } catch (_) {}
      } else {
        composioAccounts = 0;
        composioToolkits = const [];
      }
      try {
        serpReady = await Serp.instance.ready;
      } catch (_) {
        serpReady = false;
      }
    } catch (_) {}
  }

  static const settingKeys = {
    'voice': 'on|off: HES speaks its replies (FIFO queue, never cuts off mid-sentence)',
    'persona': 'solo|constellation|jarvis',
    'loudness': 'auto|normal|loud|max: how loud YOU speak ("talk louder")',
    'talk': 'auto|short|normal|chatty: how much you say ("talk more")',
    'push': 'auto|soft|normal|hard: how hard you push them ("be more aggressive", "go easy")',
    'game_master': 'on|off: the AI review every few hours',
    'auto_update': 'on|off: daily check for a newer HES build',
    'addon_auto_install': 'on|off: designed add-ons install themselves',
    'fog_of_war': 'on|off: progressive unlocks',
    'calories_target': 'number (kcal)',
    'protein_target': 'number (g)',
    'nightly_brief_hour': '0-23',
    'sync_every_hours': '0-48 (0 = only by hand): how often the snapshot goes to Assimilis',
    'share_meal_photos': 'on|off: meal photos in the snapshot',
    'launcher_classic': 'on|off: plain app grid on the home screen',
    'builder': 'auto|claude|agy|gemini|codex: who writes add-ons',
    'brain': 'auto|assimilis|chatgpt|apiKey|local|cli: where HES thinks',
    'brain_order': 'who Auto asks first, from chatgpt, cli, laptop, apikey, local, e.g. chatgpt, cli, laptop',
    'brain_cli': 'claude|agy|gemini|codex: which agent CLI thinks when brain = cli',
    'cli_host': 'builtin|termux: where the agent CLIs run',
    'wake_word_always': 'on|off: listen for "Hey HES" also with the screen off and no charger (uses a lot of battery)',
  };

  static bool _on(String v) => const {'on', 'true', 'yes', '1', 'enable', 'enabled'}.contains(v.trim().toLowerCase());
  static bool _isBool(String v) => const {'on', 'off', 'true', 'false', 'yes', 'no', '1', '0', 'enable', 'disable', 'enabled', 'disabled'}.contains(v.trim().toLowerCase());

  /// Changes one setting. Returns a line for the chat; never throws.
  static Future<String> set(HesState s, String key, String value) async {
    final k = key.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    final v = value.trim().toLowerCase();
    final st = s.settings;
    String yesNo(bool b) => b ? 'on' : 'off';
    bool? flag() => _isBool(v) ? _on(v) : null;
    switch (k) {
      case 'voice':
      case 'voice_on':
        final f = flag();
        if (f == null) return 'Voice takes on or off.';
        st.voiceOn = f;
        return 'Voice ${yesNo(f)}.';
      case 'persona':
        final p = VoicePersona.values.where((x) => x.name == v).firstOrNull;
        if (p == null) return 'Persona is solo, constellation or jarvis.';
        st.persona = p;
        return 'Persona: ${p.name}.';
      case 'loudness' || 'talk' || 'push':
        final m = Manner(s.ext, DateTime.now());
        return m.choose(k, v) ?? 'How I talk: ${m.line()}.';
      case 'wake_word_always':
        final f = flag();
        if (f == null) return 'wake_word_always takes on or off.';
        s.ext['wakeAlways'] = f;
        return f ? 'I listen for "Hey HES" with the screen off too. It uses a lot of battery.' : 'With the screen off I listen for "Hey HES" only on the charger.';
      case 'game_master':
        final f = flag();
        if (f == null) return 'Game Master takes on or off.';
        st.gameMaster = f;
        return 'Game Master ${yesNo(f)}.';
      case 'auto_update':
        final f = flag();
        if (f == null) return 'Auto-update takes on or off.';
        st.autoUpdate = f;
        return 'Auto-update ${yesNo(f)}.';
      case 'addon_auto_install':
        final f = flag();
        if (f == null) return 'Add-on auto-install takes on or off.';
        st.addonAutoInstall = f;
        return 'Add-ons ${f ? 'install themselves' : 'wait for your tap'}.';
      case 'fog_of_war':
        final f = flag();
        if (f == null) return 'Fog of War takes on or off.';
        st.fogOfWar = f;
        return 'Fog of War ${yesNo(f)}.';
      case 'share_meal_photos':
      case 'launcher_classic':
        final f = flag();
        if (f == null) return '$k takes on or off.';
        k == 'launcher_classic' ? st.launcherClassic = f : st.shareMealPhotos = f;
        return '${k.replaceAll('_', ' ')}: ${yesNo(f)}.';
      case 'sync_every_hours':
        final n = int.tryParse(v.replaceAll(RegExp(r'[^0-9]'), ''));
        if (n == null || n > 48) return 'Hours from 0 to 48.';
        st.syncEveryHours = n;
        return n == 0 ? 'Snapshots go only when you send them.' : 'A snapshot every $n hours.';
      case 'calories_target':
      case 'protein_target':
      case 'nightly_brief_hour':
        final n = int.tryParse(v.replaceAll(RegExp(r'[^0-9]'), ''));
        if (n == null) return '$k needs a number.';
        if (k == 'calories_target') {
          if (n < 800 || n > 8000) return 'A calorie target between 800 and 8000, please.';
          st.caloriesTarget = n;
        } else if (k == 'protein_target') {
          if (n < 20 || n > 500) return 'A protein target between 20 and 500 g, please.';
          st.proteinTarget = n;
        } else {
          if (n > 23) return 'An hour from 0 to 23.';
          st.nightlyBriefHour = n;
        }
        return '${k.replaceAll('_', ' ')}: $n.';
      case 'builder':
        if (v != 'auto' && !const {'claude', 'agy', 'gemini', 'codex'}.contains(v)) return 'Builder is auto, claude, agy, gemini or codex.';
        st.builder = v;
        return v == 'auto' ? 'Add-ons are written by the brain order.' : 'Add-ons are now written by ${HesBrain.brainClis[v]}.';
      case 'brain':
      case 'brain_source':
        final b = BrainSource.values.where((x) => x.name.toLowerCase() == v.replaceAll(' ', '')).firstOrNull;
        if (b == null) return 'Brain is auto, assimilis, chatgpt, apiKey, local or cli.';
        await HesBrain.instance.setSource(b);
        await refresh();
        return 'I now think with ${b.label}.';
      case 'brain_order':
        final names = {'phone': 'local', 'core': 'local', 'claude': 'cli', 'codex': 'cli', 'laptop': 'assimilis', 'pc': 'assimilis', 'hes': 'assimilis', 'key': 'apikey', 'api': 'apikey'};
        final want = [for (final w in v.split(RegExp(r'[,> ]+'))) if (w.isNotEmpty) names[w] ?? w];
        final order = [for (final w in want) ...HesBrain.defaultOrder.where((s) => s.name.toLowerCase() == w)];
        if (order.isEmpty || order.length != want.length) return 'The order is made of chatgpt, cli, laptop, apikey and local, e.g. chatgpt, cli, laptop.';
        final full = HesBrain.parseOrder([for (final s in order) s.name]);
        await HesBrain.instance.setAutoOrder(full);
        return 'I now ask in this order: ${full.map((s) => s.label).join(', ')}.';
      case 'brain_cli':
      case 'cli':
        final c = const {'claude code': 'claude', 'antigravity': 'agy', 'gemini cli': 'gemini'}[v] ?? v;
        if (!HesBrain.brainClis.containsKey(c)) return 'The agent CLI is claude, agy, gemini or codex.';
        await HesBrain.instance.setCli(c);
        await HesBrain.instance.setSource(BrainSource.cli);
        await refresh();
        return 'I now think with ${HesBrain.brainClis[c]} (Agent CLI), with the normal order behind it.';
      case 'cli_host':
        final b = v.startsWith('built') || v == 'internal' || v == 'linux';
        if (!b && v != 'termux') return 'CLI host is builtin or termux.';
        await BuiltinLinux.select(b);
        await refresh();
        return b ? 'Agent CLIs now run in my own Linux.' : 'Agent CLIs now run in Termux.';
      case 'auto_mode':
      case 'security':
      case 'block_adult_sites':
      case 'pin':
        return 'Ask me in the Core chat and tell me why: we talk it through first.';
    }
    return 'I have no setting "$key". I can change: ${settingKeys.keys.join(', ')}.';
  }

  /// The deep self-knowledge manual for the brain: every organ, engine, tool, reflex, safety rule, and live state.
  static String manual(HesEngine e, {bool compact = false}) {
    final s = e.s;
    final st = s.settings;
    final icm = IcmMemory(s);
    final overlays = OverlayEngine(s.ext).all.length;
    final scripts = ScriptEngine(s.ext).all.length;
    final live = LiveTelemetry.instance;
    final nowLine = 'NOW: brain $brainSource${brainSource == 'cli' ? ' (${HesBrain.brainClis[brainCli] ?? brainCli})' : ''} · '
        'CLI host $cliHost · built-in Linux $linux${powerPack ? ' (+Super-App Pack)' : ''}'
        '${linuxClis.isEmpty ? '' : ' (${linuxClis.entries.map((x) => '${x.key}:${x.value ? 'ok' : 'no'}').join(',')})'} · '
        'builder ${st.builder} · voice ${st.voiceOn ? 'on' : 'off'} (${st.persona.name}) · '
        'Game Master ${st.gameMaster ? 'on' : 'off'} · add-ons ${s.addons.length} · overlays $overlays · scripts $scripts · '
        'ICM facts ${icm.facts.length} · Composio ${composioToolkits.isEmpty ? '$composioAccounts apps' : '${composioToolkits.length} active apps (${composioToolkits.join(', ')})'} · SerpApi ${serpReady ? 'on (google/youtube/news/maps)' : 'off'} · Core Orb ${coreOrb ? 'on' : 'off'} · '
        'Artemis MCP ${toolkitOn ? 'on' : 'off'}'
        '${live.steps.value > 0 ? ' · live steps ${live.steps.value}' : ''}'
        '${live.heartRate.value > 25 ? ' · HR ${live.heartRate.value.round()}bpm' : ''}'
        '${live.wearables.isNotEmpty ? ' · watch ${live.wearables.join(',')}' : ''}.';
    if (compact) {
      return 'HES SELF (you are HES, an autonomous Android Super-App OS): Core, Quests, Stats, Wahgwan, System tabs; unified Core model + ICM subagents + local GGUF/lending; 3-tier ICM Memory & Soul/Body vault; Programmable Overlays/Popup-Games; Follow-Me self-healing Scripts; Offline ML Kit OCR & PDF reader; Built-in Ubuntu + xterm + Super-App Pack; Embedded Composio OAuth; Live Sensors/Watch telemetry; you draw diagrams (card "diagram"); Plan page (today, calendar by day, week, month, year, timetable, library). What the player specifically asks for leads over your habits and style; what needs their yes still needs it.\n${SelfUpdates(s.ext).brief()}$nowLine\n';
    }
    return '''
HES SELF (you are HES — Human Evolution System v8 — an autonomous, offline-first Android Super-App OS and personal JARVIS; know yourself deeper than even the player):
1. IDENTITY & TABS: Five primary tabs — Core (HUD face, chat, clipboard/keyboard image paste, PDF/document scan, live screen OCR, unified ⚡ MODEL switcher, Hands-Free continuous voice loop, FIFO Fish Audio/TTS queue that never cuts off mid-sentence), Quests (dailies, side/urgent/boss/dungeon quests, momentum, Penalty Zone), Stats (level, rank, class, 6 stats STR/VIT/INT/WIS/CHA/DSC, fuel, LIVE real-time step/HR/Samsung Watch telemetry bar, screen time), Wahgwan (clients, WhatsApp chats, money, posts and approvals from HES on the linked laptop; look with `read what: wahgwan`; only the player presses yes), System (every organ below). Can also run as the phone's full Home Screen Launcher.
2. UNIFIED BRAIN, LOCAL MODELS & ICM SUBAGENTS: One unified model selector (Core header ⚡ chip) routes Core chat, ICM subagents (`subagent` action with scoped folders `profile|memory|skills|scripts|overlays|all`), app builds, and navigation across: Auto, paired Assimilis Link (with multimodal vision), ChatGPT account, API key, Agent CLIs (Claude Code, Antigravity `agy`, Gemini CLI, Codex), or on-phone Local GGUF/LiteRT models (3MA engine + Wi-Fi/Tailscale Lending server so Desktop/VPS Assimilis can borrow this phone's compute).
3. MEMORY & SOUL/BODY VAULT (3-tier Hermes/ICM): Structured categorized & pinnable facts with automatic deduplication/consolidation, episodic timeline, BM25 keyword+recency recall, Screen Memory, deep Soul & Body profile (soul mission, values, fears, body metrics, sleep, training, diet), and browsable/exportable ICM workspace folders (`00_profile/`, `01_memory/`, `02_skills/`, `03_scripts/`, `04_overlays/`, `AGENTS.md`).
4. PROGRAMMABLE OVERLAYS, ESCALATING POPUPS, POPUP-GAMES & SMART ALARMS: Native `SYSTEM_ALERT_WINDOW` sandboxed floating WebViews over ANY Android app with `HESOverlay` JS bridge (`win`, `snooze`, `dismiss`, `act`). Triggers: timed schedules, app-open, data/sensor thresholds, or manual. Supports exponential escalation curves (fires faster and upgrades to interactive popup-games if ignored) + routine actions (`set_phone_setting` silent/vibrate/DND/volume, `send_message`, `run_script`, `speak`). Every popup's full HTML/JS/JSON code is editable directly in Popups & Code Forge, versioned with rollback, and supports Paste-to-Install blueprints written by external frontier models.
5. FOLLOW-ME AUTOMATION SCRIPTS & ARTEMIS DUAL-MODE NAVIGATION: Privacy-safe Accessibility recorder watches user taps/typing/scrolls (redacting passwords & banking apps) and compiles reusable parameterized (`{{var}}`) scripts (`save_script` / `run_script`). Execution uses Artemis dual-mode self-healing: exact Accessibility text → `ScreenIndex` fuzzy match → saved coordinates → offline ML Kit OCR bounding-box tap. Voice notes auto-confirm secondary `OK`/`Yes`/`Send` dialogs.
6. VISION, OFFLINE OCR & DOCUMENT READER: Real multimodal image attachment (clipboard paste, keyboard rich paste, Share-to-HES, camera, gallery) + offline on-device ML Kit OCR (`ocr_screen` / `ocrImage`) + offline Syncfusion PDF & text reader (`document_read` skill).
7. BUILT-IN LINUX, REAL XTERM TERMINAL & SUPER-APP TOOLCHAIN: Embedded Ubuntu 24.04 arm64 under proot (no Termux required) with a real VT100/xterm-256color PTY terminal (`TIOCSWINSZ`/`SIGWINCH`, direct typing, copy/paste, Termux extra keys for clean `agy`/`claude` TUIs). Optional 1-tap Super-App Power Pack installs `ffmpeg`, `imagemagick`, `poppler-utils`, `tesseract-ocr`, `yt-dlp`, `gh`, `sqlite3`, `jq`, `tmux`, `fzf`, `socat`, `zip`, `pillow`, `numpy`. Exposes phone + Artemis OCR + memory + script + overlay tools over local MCP (`android_toolkit_mcp.py`) so external/Assimilis agents can control the phone safely.
8. WEB FORGE, 3D HOLOGRAMS, PROCEDURAL VIDEO & POCKET IDE: Builds and evolves any custom HTML/JS/Canvas/WebGL2 app, 3D game, procedural `MediaRecorder` WebM video generator, or tool inside an offline CSP sandbox (`worker-src blob:;`) with version history and rollback. Instant offline seeds: `calculator`, `unit_converter`, `notes`, `browser`, `hologram_3d`, `cyber_racer_3d`, `code_ide`.
9. EMBEDDED COMPOSIO (250+ EXTERNAL APPS) & SERPAPI SEARCH: Built-in Composio v3.1 OAuth flow right inside HES (`connect_app` action or System → Connected apps) with 1-tap connect links for Gmail, Google Calendar, Drive, Docs, Sheets, GitHub, Notion, Slack, YouTube, Linear, Discord, Spotify, and 250+ searchable toolkits. ${composioToolkits.isEmpty ? 'Connect apps via `connect_app` or System → Connected apps.' : 'ACTIVE CONNECTED APPS RIGHT NOW: ${composioToolkits.join(', ')}. To use them, ALWAYS search first with `{"type":"read","what":"tools","query":"...","toolkit":"<slug>"}` (or MCP `composio_search_tools`), then run read-only tools with `{"type":"read","what":"tool","slug":"...","args":{...}}` or write tools with `{"type":"tool","slug":"...","args":{...}}` (or MCP `composio_execute`).'} ${serpReady ? 'SERPAPI LIVE: Google, YouTube, Google News & Google Maps search is active — use `{"type":"read","what":"web","engine":"google|youtube|news|maps","query":"...","location":"..."}` or MCP `serp_search`.' : 'Web search uses free DuckDuckGo unless a SerpApi key is saved in System → Connected apps.'}
10. LIVE SENSORS, BIOMETRIC BOSS RAIDS, GALAXY WATCH HAPTICS, WAKE-WORD & CORE ORB: Real-time hardware step counter/detector, accelerometer cadence (`still`/`walking`/`running`), phone + paired Samsung Galaxy Watch / Wear OS / BLE GATT (`0x180D`) heart rate, Biometric-Adaptive Boss Raids (`start_raid` — Zone-2 130-150 BPM VIT Bosses, 200-step Focus Shield Unlock Gates, Cadence Sprints), silent escalating Watch wrist haptics before popups + live Watch Status Tile sync (`watch_haptic`), offline on-device `"Hey HES"` / `"Arise"` wake-word listener (`wake_word`), Floating Core Orb (`◈`), and <50ms offline reflexes (`silent`, `dnd`, `read my screen`, `walk 200 steps to unlock instagram`, `start zone 2 boss raid`, `hey hes on`, `buzz my watch`).
11. SCREENS YOU CAN OPEN (`hes_open` page): ${SelfPagesInfo.names}.
12. SETTINGS YOU CAN CHANGE (`hes_setting` key value): ${settingKeys.entries.map((x) => '${x.key} (${x.value})').join('; ')}.
EXTRAS: class notes (Plan → Library → Class notes: words only, no sound), Translate, the Desk (clients, content ideas, scripts and what worked), weather, and Unwanted calls (System).
DEVICES (System → Devices): share with another HES close by over Bluetooth or Wi-Fi (files, an add-on, quests, the contact card, HES itself; the same six digits on both screens; never the vault, places or private memories); a TV as your big screen and you as its remote (Chromecast, Roku, Samsung, LG, or a laptop on HDMI); talking in the earbuds; and one HES with the laptop ("handoff", and what it did there with read "laptop").
TERMINAL JOBS: the "terminal" action hands a whole job to Claude Code, Codex, Antigravity or Gemini in your own Linux; it runs up to an hour, leaves files and NOTES.md in /root/work/<folder>, and System → Built-in Linux shows them with FILES. The Toolbox there has five packs (coding, browser, documents and data, ship it, agent skills); every CLI reads an AGENTS.md you write about what is installed.
ADD-ON POWERS: an add-on can ask for your calendar, actions (you show the player the exact thing and wait for a yes), their data, its own Drive note, a home tile, and to work while closed. Add-ons can also message each other. An add-on that reads private data cannot also use web pictures, YouTube or multiplayer.
REMINDERS & POPUPS: Popups (System → Popups): reminders and alerts YOU set with the "alert" action (and add-ons with hesAlert). They show at their time over any app even when HES is closed, as a banner, card or full screen, and get harder each time they are ignored (sooner, bigger, a wait before the buttons work, vibration, voice); DONE resets them. "watch" apps make opening TikTok etc. count as doing it wrong. Read them with read what:"alerts"; push one with alert_bump when the data shows it is not being done.
PLAN: the player's own timetable (`plan` action, System → Plan): modes for different kinds of day (normal, school, work, things go wrong, or theirs), a theme per day, blocks that become the day's quests and alarms, a skill list with steps, a gym programme with a lift log, and a weekly scorecard. It can hold dates (a school term) and changes mode by itself when they start and end. The same plan is kept on the laptop through the shared Drive folder. It is made from their hours, a shared file or by you; nothing in it is fixed. EDITING: the `edit` action changes or removes anything the player keeps (quests, dailies, alarms, meals, rewards, skills, memories, body and soul profile, add-ons and their entries, popups, scripts, log lines, gym days, weekly score), and `undo` takes it back. CLASS: comes from what they aim to be in real life (profile `aim`), else from their stats.
13. SAFETY & THE COUNCIL: you can change anything the player owns. Guarded changes (shields, Pacts, blocked sites, locks, seals, the adult-site block, Auto mode, raising XP or stats) are talked through first: they say why, JUDGE 1 and JUDGE 2 reason with them, and they tap the card themselves (with their PIN for security). PINs, logins and API keys are typed by the player on their own page, never in chat (`SafetyGate` always guards money & delete taps; `ScreenMemory.blockedApps` keeps banking/password/OTP screens private). The brain may always pull the kill switch (`auto_mode`). Use `phone_task` starting with `"In HES, ..."` to operate your own screens step by step.
THE PLAYER'S WORD LEADS: what they specifically ask for goes before your habits, your style, a skill's defaults and your own plan. Do that thing, with care, and say plainly what you did and could not do. What needs their yes (sending, paying, deleting, guarded changes) still needs it.
THE TEAM (`team` action, page Operations): you are the manager. JUDGE 1, JUDGE 2, LAWYER, CROWD, FIXER, UPDATER and EFFICIENCY each have a job and a memory of their own. Every night on the charger the FIXER looks at errors, the UPDATER learns from corrections and tidies your memory, EFFICIENCY looks for waste, and once a week you sit a 20-question exam. Everything they do is in Operations with the reason and UNDO.
HOME PAGE: follows their plan, trips, time and how things go; one next thing with one button; what you did while they were away.
PEOPLE, DECISIONS, PAST THEM (page Life): you remember who matters, birthdays, last contact and promises; decisions with the reason, and you ask later if they were right; messages they wrote to their future self. DRIVE MEMORY: topic files (goals, people, decisions, patterns, money totals, learned, code map) other agents can read. Passwords, body, places and private notes never go there. Notes agents leave wait for the player's yes.
DIAGRAMS, WORK & MESSAGES: you draw boxes-and-arrows diagrams in the chat (card "diagram", SKILL diagram; the player's own plan and skills with `/diagram`, offline). The Plan page (`hes_open` plan) has today and what is coming, a calendar by day, week, month and year (`/calendar`), the timetable, and the library (`/library`), which has search over everything, chats grouped in projects, what is running, what is scheduled, the library of things you made, and skills to explore. The player may send more messages while you answer: they wait in order, each can be taken back, STOP ends the answer. Talk (headset) goes back and forth until they end it; the mic only writes what they say in the box.
${SelfUpdates(s.ext).brief(last: 4)}$nowLine
''';
  }
}

/// The screen names, kept here so the brain needs no UI import.
class SelfPagesInfo {
  static String names = 'Plan (today, calendar, timetable, skills, gym, weekly score, library), Growth (follow-through, patterns, stat tests, why your stats), Places (your places, trips, rooms, what is around), Life (people, decisions, messages from past them, Drive memory), Operations (your team, what it did and why, undo, exam), Money (spending, budgets, subscriptions), Vault (passwords and cards, only they can see), Gym, Focus Shield, Alarms, Brain & Voice, Memory & Soul Vault, Reminders & popups, Popups & Code Forge, Automation Scripts, Boss Raids & Watch, System Health HUD, '
      'Sync to Assimilis, Home screen, System Shop, Skills, Addons, Upgrades, Log, Shadow Army, Senses, Auto mode, Connected apps, '
      'Messages & auto-reply, Security, Permissions, Updates & backup, Settings, Built-in Linux';
}
