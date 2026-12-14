import '../engine/engine.dart';
import '../engine/models.dart';
import '../tools/builtin_linux.dart';
import 'brain_router.dart';

/// HES knowing itself: what it is made of, how it is set up right now, and the settings it may change on the
/// player's word (`hes_setting`). Opening its own screens is `hes_open` (ui/self_pages.dart); operating them is the
/// phone navigator, which can see HES's own app window (never its overlays: the Allow card, locks and guard).
///
/// Never changeable from chat (only by the player's own taps): Auto mode switches, Security (locks, seals, PIN),
/// the adult-site block, logins and keys. The brain may still pull the kill switch (`auto_mode`).
class HesSelf {
  /// What only native/async code knows, refreshed by [refresh] (startup and after self changes).
  static String brainSource = 'auto';
  static String brainCli = 'claude';
  static String cliHost = 'termux';
  static String linux = 'not installed';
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
      if (base) linuxClis = await BuiltinLinux.installed();
    } catch (_) {}
  }

  static const settingKeys = {
    'voice': 'on|off: HES speaks its replies',
    'persona': 'solo|constellation|jarvis',
    'game_master': 'on|off: the AI review every few hours',
    'auto_update': 'on|off: daily check for a newer HES build',
    'addon_auto_install': 'on|off: designed add-ons install themselves',
    'fog_of_war': 'on|off: progressive unlocks',
    'calories_target': 'number (kcal)',
    'protein_target': 'number (g)',
    'nightly_brief_hour': '0-23',
    'builder': 'auto|claude|agy|gemini|codex: who writes add-ons',
    'brain': 'auto|assimilis|chatgpt|apiKey|local|cli: where HES thinks',
    'brain_cli': 'claude|agy|gemini|codex: which agent CLI thinks when brain = cli',
    'cli_host': 'builtin|termux: where the agent CLIs run',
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
        return 'Only you can change that, with your own taps in System.';
    }
    return 'I have no setting "$key". I can change: ${settingKeys.keys.join(', ')}.';
  }

  /// The self manual for the brain: what HES is, its screens, and its current setup.
  static String manual(HesEngine e) {
    final s = e.s;
    final st = s.settings;
    return '''
HES SELF (you are HES; this is your own system, describe and change it confidently):
- Core: the HUD face and chat (Core tab). Tabs: Core, Quests, Stats, System. Brain sources: Auto (Assimilis → ChatGPT → API key → on-phone Core model) or an Agent CLI.
- Agent CLIs: Claude Code, Antigravity (agy), Gemini CLI, Codex. They run in your own built-in Linux (Ubuntu under proot, no Termux) or in Termux. They think for Core chat and builds, write add-ons (Builder), are shadow-agent brains, and propose upgrades. Through the HES toolkit they drive the phone (phone_*) and your core (hes_core_state / hes_core_action).
- Popups (System → Popups): reminders and alerts YOU set with the "alert" action (and add-ons with hesAlert). They show at their time over any app even when HES is closed, as a banner, card or full screen, and get harder each time they are ignored (sooner, bigger, a wait before the buttons work, vibration, voice); DONE resets them. "watch" apps make opening TikTok etc. count as doing it wrong. Read them with read what:"alerts"; push one with alert_bump when the data shows it is not being done.
- Screens you can open (hes_open page): ${SelfPagesInfo.names}.
- Settings you can change on the player's word (hes_setting key value): ${settingKeys.entries.map((x) => '${x.key} (${x.value})').join('; ')}.
- Only the player's own taps change: Auto mode switches, Security (locks, seals, PIN), the adult-site block, logins and API keys. Say where to tap.
- To operate one of your own screens step by step (scroll, toggle, read it), use phone_task with a goal that starts "In HES, ...": the navigator sees your app window (never the Allow card, locks or overlays).
NOW: brain $brainSource${brainSource == 'cli' ? ' (${HesBrain.brainClis[brainCli] ?? brainCli})' : ''} · agent CLI host $cliHost · built-in Linux $linux${linuxClis.isEmpty ? '' : ' (${linuxClis.entries.map((x) => '${x.key} ${x.value ? 'installed' : 'missing'}').join(', ')})'} · builder ${st.builder} · voice ${st.voiceOn ? 'on' : 'off'} (${st.persona.name}) · Game Master ${st.gameMaster ? 'on' : 'off'} · auto-update ${st.autoUpdate ? 'on' : 'off'} · add-ons ${s.addons.length}.
''';
  }
}

/// The screen names, kept here so the brain needs no UI import.
class SelfPagesInfo {
  static String names = 'Focus Shield, Alarms, Brain & Voice, Sync to Assimilis, Home screen, System Shop, Skills, Addons, Upgrades, Log, '
      'Shadow Army, Senses, Auto mode, Connected apps, Messages & auto-reply, Security, Permissions, Updates & backup, Settings, Built-in Linux, Popups';
}
