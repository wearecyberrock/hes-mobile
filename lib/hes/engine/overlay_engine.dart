import 'dart:convert';
import 'dart:math';

import 'models.dart';

/// Escalation curve for repeating popups / notifications / alarms:
/// as time passes without completion, the interval shrinks (e.g. 20m -> 12m -> 7m -> 3m) and can escalate to a game-lock.
class EscalationCurve {
  bool enabled;
  int initialMinutes;
  double stepFactor; // e.g. 0.65 shrinks interval each miss
  int minMinutes;
  int maxLevel;
  bool escalateToGameLock;

  EscalationCurve({
    this.enabled = false,
    this.initialMinutes = 20,
    this.stepFactor = 0.65,
    this.minMinutes = 2,
    this.maxLevel = 5,
    this.escalateToGameLock = false,
  });

  /// Computes the next wait interval in minutes after [misses] ignored alerts.
  int intervalForMisses(int misses) {
    if (!enabled || misses <= 0) return initialMinutes.clamp(1, 1440);
    final lvl = misses.clamp(0, maxLevel);
    final scaled = (initialMinutes * pow(stepFactor.clamp(0.25, 0.95), lvl)).round();
    return scaled.clamp(minMinutes.clamp(1, 120), 1440);
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'initialMinutes': initialMinutes,
        'stepFactor': stepFactor,
        'minMinutes': minMinutes,
        'maxLevel': maxLevel,
        'escalateToGameLock': escalateToGameLock,
      };

  factory EscalationCurve.fromJson(Map<String, dynamic>? j) {
    if (j == null) return EscalationCurve();
    return EscalationCurve(
      enabled: j['enabled'] == true,
      initialMinutes: (j['initialMinutes'] as num?)?.toInt() ?? 20,
      stepFactor: (j['stepFactor'] as num?)?.toDouble() ?? 0.65,
      minMinutes: (j['minMinutes'] as num?)?.toInt() ?? 2,
      maxLevel: (j['maxLevel'] as num?)?.toInt() ?? 5,
      escalateToGameLock: j['escalateToGameLock'] == true,
    );
  }
}

/// One programmable HES Overlay / Popup / Notification / Smart Alarm Blueprint stored in `state.ext['overlays']`.
/// Fully inspectable, editable as raw JSON/HTML, versioned with rollback, and permission-gated.
class HesOverlayRule {
  String id;
  String name;
  String description;
  bool enabled;
  /// banner | card | fullscreen | game_lock | silent_nudge | alarm_routine
  String mode;
  /// manual | time | interval | app_open | data_threshold
  String triggerKind;
  Map<String, dynamic> triggerConfig;
  EscalationCurve escalation;
  /// Actions executed when triggered: [{type: "set_phone_setting"|"send_message"|"run_script"|"guard"|"speak"|"show_overlay", ...}]
  List<Map<String, dynamic>> actions;
  String html;
  /// Optional auto-disappear duration in seconds (0 = stays open until dismissed/won).
  int durationSeconds;
  /// Optional repeat interval in seconds (when > 0, overrides intervalMinutes for sub-minute intervals).
  int intervalSeconds;
  List<String> perms;
  List<String> grants;
  int missCount;
  int lastFiredAt;
  int snoozedUntil;
  List<Map<String, dynamic>> history;

  HesOverlayRule({
    required this.id,
    required this.name,
    this.description = '',
    this.enabled = true,
    this.mode = 'card',
    this.triggerKind = 'manual',
    this.triggerConfig = const {},
    EscalationCurve? escalation,
    this.actions = const [],
    this.html = '',
    this.durationSeconds = 0,
    this.intervalSeconds = 0,
    this.perms = const [],
    this.grants = const [],
    this.missCount = 0,
    this.lastFiredAt = 0,
    this.snoozedUntil = 0,
    this.history = const [],
  }) : escalation = escalation ?? EscalationCurve();

  static const allowedPerms = [
    'overlay', 'phone_settings', 'send_message', 'run_script', 'sensors', 'notifications', 'app_lock', //
    'calendar', 'phone_tasks', 'connected_apps', 'data', 'web', 'places',
  ];

  /// What each permission lets a popup do, in plain words.
  static const permText = {
    'overlay': 'show on top of other apps',
    'phone_settings': 'change phone settings (sound, brightness, wifi)',
    'send_message': 'send messages',
    'run_script': 'run your scripts',
    'sensors': 'read steps and sensors',
    'notifications': 'read notifications',
    'app_lock': 'lock and shield apps',
    'calendar': 'add calendar events, reminders and scheduled jobs',
    'phone_tasks': 'work the phone screen for you',
    'connected_apps': 'use your connected apps (Gmail, Drive...)',
    'data': 'write in HES (quests, trackers, people, notes)',
    'web': 'search the web',
    'places': 'know when you arrive at or leave your places',
  };

  /// Which permission an action needs. '' = harmless (it only talks to the player). Null = popups can never do it.
  static String? permFor(String type) => switch (type) {
        'speak' || 'hes_open' || 'show_overlay' || 'open_app' || 'brief' || 'watch_haptic' || 'youtube' => '',
        'set_phone_setting' => 'phone_settings',
        'send_message' || 'voice_note' || 'send_media' => 'send_message',
        'run_script' => 'run_script',
        'guard' || 'app_lock' || 'lock_phone' || 'close_app' || 'block_site' => 'app_lock',
        'calendar' || 'alert' || 'alert_cancel' || 'alarm' || 'schedule' => 'calendar',
        'phone_task' || 'social' || 'post' => 'phone_tasks',
        'tool' || 'mcp_tool' || 'cloud' || 'laptop' => 'connected_apps',
        'log' || 'track' || 'meal' || 'quest' || 'complete_quest' || 'daily' || 'person' || 'decision' || 'money' || 'mission' || 'past_me' => 'data',
        'web_search' || 'research' => 'web',
        _ => null,
      };

  /// Everything this popup has to be allowed, also when its author forgot to say so.
  List<String> get neededPerms => {
        ...perms,
        for (final a in actions)
          if ((permFor('${a['type'] ?? ''}') ?? '').isNotEmpty) permFor('${a['type']}')!,
        if (triggerKind == 'place') 'places',
        if (triggerKind == 'notification') 'notifications',
      }.toList();

  bool get needsApproval => neededPerms.any((p) => !grants.contains(p));

  /// Why this popup may not run [type] now, or null when it may.
  String? refuses(String type) {
    final p = permFor(type);
    if (p == null) return 'Popups can never do "$type".';
    if (p.isEmpty || grants.contains(p)) return null;
    return '"$name" is not allowed to ${permText[p]} yet. Open System → Popups & Code Forge and tap ALLOW.';
  }

  int get effectiveDurationSeconds =>
      durationSeconds > 0 ? durationSeconds : ((triggerConfig['durationSeconds'] as num?)?.toInt() ?? 0);

  int get effectiveIntervalSeconds {
    if (intervalSeconds > 0) return intervalSeconds;
    final fromCfg = (triggerConfig['intervalSeconds'] as num?)?.toInt() ?? 0;
    if (fromCfg > 0) return fromCfg;
    return 0;
  }

  /// Evaluates whether a `data_threshold` or `time`/`interval` trigger should fire right now given live [metrics].
  /// Pure and deterministic for unit tests.
  bool shouldFire(DateTime now, {Map<String, num> metrics = const {}, String foregroundPackage = ''}) {
    if (!enabled) return false;
    final nowMs = now.millisecondsSinceEpoch;
    if (snoozedUntil > nowMs) return false;

    final waitMin = escalation.enabled ? escalation.intervalForMisses(missCount) : ((triggerConfig['intervalMinutes'] as num?)?.toInt() ?? 30);
    final elapsedMs = lastFiredAt == 0 ? 999999999 : (nowMs - lastFiredAt);
    final elapsedMin = (elapsedMs / 60000).floor();

    switch (triggerKind) {
      case 'time':
        final h = (triggerConfig['hour'] as num?)?.toInt();
        final m = (triggerConfig['minute'] as num?)?.toInt() ?? 0;
        if (h == null) return false;
        final days = [for (final d in (triggerConfig['days'] as List? ?? const [])) (d as num).toInt()];
        if (days.isNotEmpty && !days.contains(now.weekday)) return false;
        final exactMatch = now.hour == h && now.minute == m;
        if (exactMatch && elapsedMin >= 2) return true;
        // If escalation is enabled and the alarm was missed earlier today, fire again at shrinking intervals.
        if (escalation.enabled && missCount > 0 && elapsedMin >= waitMin) return true;
        return false;
      case 'interval':
        final sec = effectiveIntervalSeconds;
        if (sec > 0 && !escalation.enabled) {
          final durMs = effectiveDurationSeconds * 1000;
          return elapsedMs >= (sec * 1000 + durMs);
        }
        return elapsedMin >= waitMin;
      case 'app_open':
        final pkgs = [for (final p in (triggerConfig['packages'] as List? ?? const [])) '$p'.toLowerCase()];
        if (foregroundPackage.isEmpty || !pkgs.any((p) => foregroundPackage.toLowerCase().contains(p))) return false;
        return elapsedMin >= (escalation.enabled ? waitMin : ((triggerConfig['cooldownMinutes'] as num?)?.toInt() ?? 5));
      case 'data_threshold':
        final metric = '${triggerConfig['metric'] ?? ''}';
        final op = '${triggerConfig['op'] ?? '>'}';
        final threshold = (triggerConfig['value'] as num?)?.toDouble();
        final actual = metrics[metric]?.toDouble();
        if (metric.isEmpty || threshold == null || actual == null) return false;
        final hit = switch (op) {
          '>' => actual > threshold,
          '>=' => actual >= threshold,
          '<' => actual < threshold,
          '<=' => actual <= threshold,
          '==' => (actual - threshold).abs() < 0.001,
          _ => false,
        };
        if (!hit) return false;
        return elapsedMin >= waitMin;
      default:
        return false;
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'enabled': enabled,
        'mode': mode,
        'triggerKind': triggerKind,
        'triggerConfig': triggerConfig,
        'escalation': escalation.toJson(),
        'actions': actions,
        'html': html,
        if (effectiveDurationSeconds > 0) 'durationSeconds': effectiveDurationSeconds,
        if (effectiveIntervalSeconds > 0) 'intervalSeconds': effectiveIntervalSeconds,
        'perms': perms,
        'grants': grants,
        'missCount': missCount,
        'lastFiredAt': lastFiredAt,
        'snoozedUntil': snoozedUntil,
        if (history.isNotEmpty) 'history': history,
      };

  factory HesOverlayRule.fromJson(Map<String, dynamic> j) => HesOverlayRule(
        id: '${j['id'] ?? 'ov_${DateTime.now().microsecondsSinceEpoch}'}',
        name: '${j['name'] ?? 'Custom Overlay'}'.trim(),
        description: '${j['description'] ?? ''}',
        enabled: j['enabled'] != false,
        mode: '${j['mode'] ?? 'card'}',
        triggerKind: '${j['triggerKind'] ?? j['trigger']?['kind'] ?? 'manual'}',
        triggerConfig: (j['triggerConfig'] is Map)
            ? (j['triggerConfig'] as Map).cast<String, dynamic>()
            : (j['trigger'] is Map ? (j['trigger'] as Map).cast<String, dynamic>() : const {}),
        escalation: EscalationCurve.fromJson(j['escalation'] is Map ? (j['escalation'] as Map).cast<String, dynamic>() : null),
        actions: [for (final a in (j['actions'] as List? ?? const [])) if (a is Map) a.cast<String, dynamic>()],
        html: '${j['html'] ?? ''}',
        durationSeconds: (j['durationSeconds'] as num?)?.toInt() ??
            (j['autoDismissSeconds'] as num?)?.toInt() ??
            (j['duration'] as num?)?.toInt() ??
            0,
        intervalSeconds: (j['intervalSeconds'] as num?)?.toInt() ?? 0,
        perms: [for (final p in (j['perms'] as List? ?? const [])) if (allowedPerms.contains('$p')) '$p'],
        grants: [for (final g in (j['grants'] as List? ?? const [])) if (allowedPerms.contains('$g')) '$g'],
        missCount: (j['missCount'] as num?)?.toInt() ?? 0,
        lastFiredAt: (j['lastFiredAt'] as num?)?.toInt() ?? 0,
        snoozedUntil: (j['snoozedUntil'] as num?)?.toInt() ?? 0,
        history: [for (final h in (j['history'] as List? ?? const [])) if (h is Map) h.cast<String, dynamic>()],
      );
}

/// Manages all programmable overlays, escalating notifications, interactive popup-games, and alarm routines in `state.ext['overlays']`.
class OverlayEngine {
  final Map<String, dynamic> ext;
  OverlayEngine(this.ext);

  List<HesOverlayRule> get all => [
        for (final o in (ext['overlays'] as List? ?? const []))
          if (o is Map) HesOverlayRule.fromJson(o.cast<String, dynamic>()),
      ];

  void _save(List<HesOverlayRule> list) {
    ext['overlays'] = [for (final o in list) o.toJson()];
  }

  HesOverlayRule? byId(String id) => all.where((o) => o.id == id).firstOrNull;
  HesOverlayRule? byName(String name) => all.where((o) => o.name.toLowerCase() == name.trim().toLowerCase()).firstOrNull;

  /// Saves or updates an overlay rule, keeping up to 6 prior versions in `history` for instant rollback.
  /// Pass [recordHistory] false for simple enable/disable toggles so they do not bloat the code UNDO stack.
  HesOverlayRule upsert(HesOverlayRule rule, {bool preserveGrants = true, bool recordHistory = true}) {
    final list = all;
    final idx = list.indexWhere((o) => o.id == rule.id || o.name.toLowerCase() == rule.name.toLowerCase());
    if (idx >= 0) {
      final prev = list[idx];
      rule.id = prev.id;
      if (recordHistory) {
        final snap = prev.toJson()..remove('history');
        rule.history = [snap, ...prev.history].take(6).toList();
      } else {
        rule.history = prev.history;
      }
      if (preserveGrants) {
        rule.grants = prev.grants.where((g) => rule.neededPerms.contains(g)).toList();
      }
      list[idx] = rule;
    } else {
      list.add(rule);
    }
    _save(list);
    return rule;
  }

  bool delete(String id) {
    final list = all;
    final before = list.length;
    list.removeWhere((o) => o.id == id);
    if (list.length == before) return false;
    _save(list);
    return true;
  }

  bool rollback(String id, [int index = 0]) {
    final list = all;
    final idx = list.indexWhere((o) => o.id == id);
    if (idx < 0) return false;
    final cur = list[idx];
    if (index < 0 || index >= cur.history.length) return false;
    final restored = HesOverlayRule.fromJson(cur.history[index]);
    restored.id = cur.id;
    restored.grants = cur.grants;
    final remaining = [...cur.history]..removeAt(index);
    restored.history = remaining;
    list[idx] = restored;
    _save(list);
    return true;
  }

  void grantAll(String id) {
    final list = all;
    final idx = list.indexWhere((o) => o.id == id);
    if (idx < 0) return;
    list[idx].perms = list[idx].neededPerms;
    list[idx].grants = [...list[idx].perms];
    _save(list);
  }

  void revokeAll(String id) {
    final list = all;
    final idx = list.indexWhere((o) => o.id == id);
    if (idx < 0) return;
    list[idx].grants = const [];
    _save(list);
  }

  void recordFire(String id, {bool completed = false}) {
    final list = all;
    final idx = list.indexWhere((o) => o.id == id);
    if (idx < 0) return;
    final r = list[idx];
    r.lastFiredAt = DateTime.now().millisecondsSinceEpoch;
    r.missCount = completed ? 0 : (r.missCount + 1);
    _save(list);
  }

  void snooze(String id, int minutes) {
    final list = all;
    final idx = list.indexWhere((o) => o.id == id);
    if (idx < 0) return;
    list[idx].snoozedUntil = DateTime.now().add(Duration(minutes: minutes.clamp(1, 240))).millisecondsSinceEpoch;
    _save(list);
  }

  /// Evaluates all enabled rules against current live metrics & foreground package.
  List<HesOverlayRule> dueNow(DateTime now, {Map<String, num> metrics = const {}, String foregroundPackage = ''}) =>
      all.where((r) => r.shouldFire(now, metrics: metrics, foregroundPackage: foregroundPackage)).toList();

  /// Starter blueprints the player can clone, inspect, edit, or evolve.
  static List<HesOverlayRule> get templates => [
        HesOverlayRule(
          id: 'tpl_math_game_lock',
          name: 'Math Sprint Unlock Game',
          description: 'Interactive popup-game over distracting apps: solve 3 quick math problems to earn 10 minutes.',
          mode: 'game_lock',
          triggerKind: 'app_open',
          triggerConfig: const {'packages': ['com.zhiliaoapp.musically', 'com.instagram.android'], 'cooldownMinutes': 10},
          escalation: EscalationCurve(enabled: true, initialMinutes: 15, stepFactor: 0.6, minMinutes: 3, escalateToGameLock: true),
          perms: const ['overlay'],
          html: '''
<div style="text-align:center">
  <h3 style="color:#00E5FF;letter-spacing:2px;margin:4px 0">[ FOCUS GATE · SOLVE 3 ]</h3>
  <p id="prog" style="color:#94A3B8;font-size:12px">0 / 3 solved</p>
  <div id="q" style="font-size:28px;font-weight:800;margin:18px 0;color:#FBBF24"></div>
  <input id="ans" type="number" inputmode="numeric" style="width:120px;font-size:22px;text-align:center;background:#0F172A;color:#fff;border:1px solid #00E5FF;border-radius:6px;padding:8px" />
  <div style="margin-top:14px;display:flex;gap:8px;justify-content:center">
    <button onclick="check()">SUBMIT</button>
    <button style="background:#334155;color:#fff" onclick="HESOverlay.dismiss()">CLOSE APP</button>
  </div>
</div>
<script>
let solved=0, a=0, b=0;
function next(){ a=Math.floor(Math.random()*19)+6; b=Math.floor(Math.random()*14)+4; document.getElementById('q').textContent=a+' + '+b+' = ?'; document.getElementById('ans').value=''; document.getElementById('ans').focus(); }
function check(){
  if(parseInt(document.getElementById('ans').value,10)===a+b){
    solved++; document.getElementById('prog').textContent=solved+' / 3 solved';
    if(solved>=3){ HESOverlay.win('math_sprint_cleared'); return; }
    next();
  } else { document.getElementById('prog').textContent='Wrong — try again ('+solved+'/3)'; }
}
next();
</script>''',
        ),
        HesOverlayRule(
          id: 'tpl_escalating_nudge',
          name: 'Escalating Deep-Work Nudge',
          description: 'Silent overlay that fires every 20m and ramps up faster if daily quests remain open past 6pm.',
          mode: 'silent_nudge',
          triggerKind: 'data_threshold',
          triggerConfig: const {'metric': 'dailies_open', 'op': '>', 'value': 0},
          escalation: EscalationCurve(enabled: true, initialMinutes: 20, stepFactor: 0.65, minMinutes: 3, maxLevel: 5),
          perms: const ['overlay'],
          html: '''
<div style="text-align:center">
  <h3 style="color:#FBBF24;margin:6px 0">[ SYSTEM REMINDER ]</h3>
  <p style="font-size:14px;color:#E2E8F0">Daily quests are still incomplete. Delaying increases alert frequency.</p>
  <div style="margin-top:16px;display:flex;gap:8px;justify-content:center">
    <button onclick="HESOverlay.win('acknowledged')">ON IT NOW</button>
    <button style="background:#1E293B;color:#94A3B8" onclick="HESOverlay.snooze(10)">SNOOZE 10M</button>
  </div>
</div>''',
        ),
        HesOverlayRule(
          id: 'tpl_night_lockdown',
          name: 'Bedtime Silent + Lockdown Routine',
          description: 'At 22:30 puts phone in silent/DND, reminds you to wind down, and escalates every 5m if ignored.',
          mode: 'alarm_routine',
          triggerKind: 'time',
          triggerConfig: const {'hour': 22, 'minute': 30, 'days': [1, 2, 3, 4, 5, 6, 7]},
          escalation: EscalationCurve(enabled: true, initialMinutes: 10, stepFactor: 0.5, minMinutes: 3),
          actions: const [
            {'type': 'set_phone_setting', 'setting': 'silent', 'value': 'on'},
            {'type': 'speak', 'text': 'Bedtime protocol engaged. Phone silenced.'},
          ],
          perms: const ['overlay', 'phone_settings'],
          html: '''
<div style="text-align:center">
  <h3 style="color:#C084FC">[ BEDTIME PROTOCOL ]</h3>
  <p style="font-size:14px">Phone set to silent. Put the screen down to protect tomorrow's VIT and DSC.</p>
  <button onclick="HESOverlay.win('sleep_ready')">GOING TO SLEEP</button>
</div>''',
        ),
      ];
}

/// Universal Paste-to-Install parser: paste raw code from Claude/GPT/Gemini/Antigravity and HES auto-detects
/// whether it's an Overlay/Popup/Alarm Rule, an Automation Script, an ICM Skill, or an HTML Addon App.
class UniversalBlueprint {
  final String kind; // overlay | script | skill | addon
  final String name;
  final String summary;
  final List<String> perms;
  final Map<String, dynamic> payload;
  const UniversalBlueprint({required this.kind, required this.name, required this.summary, required this.perms, required this.payload});

  /// Parses pasted text (code fences stripped automatically). Throws FormatException with a clear hint on bad input.
  static UniversalBlueprint parse(String raw) {
    var text = raw.trim();
    if (text.isEmpty) throw const FormatException('Paste JSON, HTML, or Skill Markdown first.');
    final fence = RegExp(r'^```[a-zA-Z0-9_-]*\s*\n([\s\S]*?)\n```$').firstMatch(text);
    if (fence != null) text = fence.group(1)!.trim();

    // 1. Markdown Skill (YAML frontmatter `---`)
    if (text.startsWith('---')) {
      final m = RegExp(r'^---\s*\n([\s\S]*?)\n---\s*\n([\s\S]*)$').firstMatch(text);
      if (m == null) throw const FormatException('Skill markdown needs closing --- after header.');
      final head = <String, String>{};
      for (final line in m.group(1)!.split('\n')) {
        final i = line.indexOf(':');
        if (i > 0) head[line.substring(0, i).trim().toLowerCase()] = line.substring(i + 1).trim();
      }
      final name = head['name'] ?? 'custom_skill';
      final triggers = (head['triggers'] ?? '').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      return UniversalBlueprint(
        kind: 'skill',
        name: name,
        summary: 'Custom Skill /$name (${triggers.length} triggers)',
        perms: const [],
        payload: {'name': name, 'when': head['when'] ?? '', 'triggers': triggers, 'body': m.group(2)!.trim()},
      );
    }

    // 2. Standalone HTML app or popup
    if (text.toLowerCase().startsWith('<!doctype') || text.toLowerCase().startsWith('<html') || text.startsWith('<div')) {
      final titleMatch = RegExp(r'<title>(.*?)</title>', caseSensitive: false).firstMatch(text);
      final name = titleMatch?.group(1)?.trim() ?? 'Pasted App ${DateTime.now().minute}';
      final isOverlay = text.contains('HESOverlay');
      return UniversalBlueprint(
        kind: isOverlay ? 'overlay' : 'addon',
        name: name,
        summary: isOverlay ? 'Interactive Floating Overlay "$name" (${text.length} chars)' : 'HTML Addon App "$name" (${text.length} chars)',
        perms: isOverlay ? const ['overlay'] : const [],
        payload: isOverlay
            ? {'name': name, 'mode': 'card', 'triggerKind': 'manual', 'html': text, 'perms': ['overlay']}
            : {'name': name, 'kind': 'app', 'html': text, 'fullscreen': true},
      );
    }

    // 3. JSON Blueprint (overlay, script, or addon)
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) {
      final decoded = jsonDecode(text.substring(start, end + 1));
      if (decoded is! Map) throw const FormatException('Expected a JSON object.');
      final m = decoded.cast<String, dynamic>();
      // Strip pre-baked grants so pasted code always asks the owner for permission once.
      m.remove('grants');
      if (m['steps'] is List) {
        final name = '${m['name'] ?? 'Pasted Script'}';
        final steps = (m['steps'] as List).length;
        return UniversalBlueprint(
          kind: 'script',
          name: name,
          summary: 'Automation Script "$name" ($steps step${steps == 1 ? '' : 's'})',
          perms: const ['phone_control'],
          payload: m,
        );
      }
      if (m.containsKey('triggerKind') || m.containsKey('trigger') || m.containsKey('escalation') || m['mode'] == 'game_lock' || m['mode'] == 'alarm_routine') {
        final rule = HesOverlayRule.fromJson(m);
        return UniversalBlueprint(
          kind: 'overlay',
          name: rule.name,
          summary: 'Programmable Overlay/Alarm "${rule.name}" (${rule.mode}, trigger: ${rule.triggerKind})',
          perms: rule.perms,
          payload: rule.toJson()..['grants'] = const <String>[],
        );
      }
      if (m.containsKey('html') || m.containsKey('fields')) {
        final name = '${m['name'] ?? 'Pasted Addon'}';
        return UniversalBlueprint(
          kind: 'addon',
          name: name,
          summary: 'Addon Blueprint "$name"',
          perms: [for (final p in (m['perms'] as List? ?? const [])) '$p'],
          payload: m,
        );
      }
    }
    throw const FormatException('Could not recognize pasted format. Supported: Overlay/Alarm JSON, Script JSON (with "steps"), HTML App/Overlay, or Skill Markdown (with ---).');
  }
}

/// Pure helper computing live metrics map for OverlayEngine data triggers.
Map<String, num> overlayMetricsFromState(HesState s, {int stepsToday = 0, int screenMinutesToday = 0}) {
  final openDailies = s.quests.where((q) => q.kind == QuestKind.daily && !q.completed).length;
  final now = DateTime.now();
  return {
    'steps': stepsToday,
    'screen_min': screenMinutesToday,
    'dailies_open': openDailies,
    'coins': s.coins,
    'streak': s.streak,
    'hour': now.hour,
    'minute': now.minute,
  };
}
