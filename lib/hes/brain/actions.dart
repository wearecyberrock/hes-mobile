import '../engine/addon_seeds.dart';
import '../engine/engine.dart';
import '../tools/links.dart';
import '../engine/models.dart';
import '../engine/real_class.dart';
import '../../hub/shadow_brain.dart';
import 'when.dart';

/// One thing the System should do. The instant parser and every AI brain (Assimilis, ChatGPT, API key,
/// local GGUF) produce the same JSON shape, so one executor runs them all:
///   {"reply": "...", "actions": [{"type": "log", ...}, ...]}
class BrainAction {
  final String type;
  final Map<String, dynamic> args;
  const BrainAction(this.type, [this.args = const {}]);

  String str(String k, [String d = '']) => args[k] == null ? d : '${args[k]}';
  int integer(String k, [int d = 0]) => args[k] is num ? (args[k] as num).toInt() : int.tryParse('${args[k]}') ?? d;
  double dbl(String k, [double d = 0]) => args[k] is num ? (args[k] as num).toDouble() : double.tryParse('${args[k]}') ?? d;

  Map<String, dynamic> toJson() => {'type': type, ...args};
  factory BrainAction.fromJson(Map<String, dynamic> j) =>
      BrainAction('${j['type'] ?? ''}', Map.of(j)..remove('type'));

  @override
  String toString() => 'BrainAction($type, $args)';

  /// Every action type the executor understands (also listed in the brain's system prompt).
  static const types = {
    'log', // {summary, stat, xp?, coins?, amount?}
    'meal', // {label, calories, protein?, carbs?, fat?}
    'quest', // {title, kind?, stat?, target?, unit?, hours?}
    'complete_quest', // {match}
    'daily', // {title, stat, target?, unit?}  adds a permanent daily
    'guard', // {app, minutes?, mode?, for?}  watch an app with the warning ladder; "for" minutes = closed that long, then as before
    'unguard', // {app}
    'alarm', // {hour, minute, days?, label?}
    'timer', // {minutes?, seconds?, label?}  the phone's own countdown
    'calendar', // {title, start (ISO), minutes?}
    'open_app', // {app}
    'close_app', // {app}
    'phone_task', // {goal}  hands a multi-step job to the phone agent
    'delegate', // {to: privatelm|pocketstrike|privateagent|auto, task, why?}  hands work to the shadow agent best at it
    'post_queue', // {do: post|check|captions, file?}  the Drive "Agentsar Posts" + "Post queue" Sheet
    'laptop', // {task, agent?: auto|claude|antigravity|codex}  a job on the laptop's Assimilis Delegation Board
    'upgrade', // {target, agent?: claude|agy|gemini|codex, goal?}  a shadow agent proposes a better add-on/skill; the owner approves the diff
    'brief', // {}  the morning brief chat object
    'stats', // {platform?, followers?, views?}  record or read follower / view numbers
    'costs', // {}  the cost watcher: bills due or failed
    'alert', // {title, body?, at|in, every?, window?, days?, style?, color?, buttons?, hard?, escalate?, done?, watch?, addon?}  a popup (engine/alerts.dart)
    'alert_cancel', // {id}
    'alert_bump', // {id, why}  the data shows it is not being done: show it now, one level harder
    'schedule', // {at: ISO, days?: [1-7], title?, do: {type, ...}}  HES does this later by itself (engine/jobs.dart)
    'unschedule', // {match | id}
    'keep_going', // {steps?}  carry on with the phone job that was not finished
    'research', // {question, deep?}  searches, reads the pages, writes it up with sources (tools/researcher.dart)
    'scam_check', // {text}  (engine/scam.dart)
    'watcher', // {do: add|remove|list, title, url|query|app, when, every?, then?}  (engine/watchers.dart)
    'place', // {do: save|find|here|go|time|leave_by|remove|follow|map, name?, query?, from?, to?, at?, km?, on?}
    'room', // {do: walk|stop|here|where|way|remove, name?, from?, to?}  learning a house by walking it
    'money', // {do: add|report|budget|rate|afford|subs|kind|remove|scan, amount?, currency?, who?, cat?, in?, months?}
    'vault', // {do: open|list}  never carries a value
    'team', // {do: list|ask|court|talk|on|off|undo|shift|exam|note, who?, question?, id?}  (engine/team.dart)
    'person', // {do: add|note|promise|kept|talked|remove|list, name, who?, born?, every?, like?, text?, by?}  (engine/life.dart)
    'decision', // {do: keep|judge|remove|list, what, why?, expect?, instead?, days?, private?, result?, lesson?}
    'letter', // {text, when: date|bad_day|rank_up}  a message to their future self
    'share', // {do?: receive, what?: file|addon|quests|card|hes, name?}  to another HES close by, over Bluetooth or Wi-Fi
    'tv', // {do: show|say|hide|find|mirror|play|pause|volup|voldown|mute|home|back|up|down|left|right|ok|off, text?, times?}
    'earbuds', // {on, part?: brief|popups|messages}
    'handoff', // {task?, agent?}  carry this talk over to the laptop
    'weather', // {place?, days?}
    'class_notes', // {}  opens the page that writes down a class or meeting
    'translate', // {to?}  opens the page for talking across two languages
    'calls', // {do: on|off|block|unblock|log|status, number?, unknown?: ring|silent|block}
    'client', // {do?: list|remove, name, what?, price?, stage?: lead|talking|won|done|lost, next?, by?, note?}  (engine/desk.dart)
    'idea', // {do?: find|script|list|lessons|remove, title?, about?, on?, hook?, stage?, views?}  content ideas and how they did
    'terminal', // {do: run|stop|status|pack, task, in?: folder, cli?: claude|agy|codex|gemini, pack?}  a whole job for an agent CLI in HES's own Linux
    'cloud_memory', // {do: on|off|now|inbox, folder?}  HES's memory files in Google Drive (sync/drive_memory.dart)
    'stat_test', // {id, value}  a measured test result (engine/stat_lab.dart)
    'stats_auto', // {on?} or {undo: true}
    'evening', // {good, hard, tomorrow}  the evening talk
    'rescue', // {}  today becomes the short list
    'review', // {what: week|patterns|old_new|now}
    'ask_why', // {on}  ask what they came for when a shielded app opens
    'mission', // {do: start|work|answer|stop|remove|list|step_done, goal, steps?, text?}  (engine/missions.dart)
    'quiet_hours', // {on?, from?: "22:30", to?: "06:30", per_day?}
    'sales', // {do: draft|approve|send|list|drop|approvers, handle?, platform?, note?, text?, names?}
    'watch', // {addon?, play?, stop?}  live commentary on an add-on the player is using (voice + chat)
    'addon_act', // {addon?, action:{...}}  act inside an open add-on through its live bridge
    'youtube', // {query}
    'web_search', // {query}
    'remember', // {fact}
    'addon', // {name, domain, description, fields, goal, views, log_words, skill, html?}  creates or evolves a tracker
    'track', // {addon, values:{field: value}, note?}  logs into an installed addon
    'block_site', // {site}
    'unblock_site', // {site}
    'read', // {addon, days} or {what: events|meals|quests|facts|sensors|notifications|security|location|wahgwan, days}: the brain asks to see data (handled in HesBrain.think)
    'messages', // {do: read|chat|aloud, from?, app?, count?, new?, when?: always|earbuds|off}  reads what people wrote (controller/inbox_glue.dart)
    'call', // {to, app?, video?}  the dialer opens with the number, or the call button in the chat app
    'open_link', // {url}  opens a web address on the phone
    'send_message', // {app: whatsapp|sms|telegram|<app>, to: name or number, text, send?: true}
    'social', // {app: youtube|instagram|tiktok|facebook|x|<app>, do: like|comment|subscribe|follow|share|search|open, target?, text?}
    'build', // {name, brief, fields?, fullscreen?, perms?, seed?}  the addon builder writes a whole app or game (its own HTML/JS)
    'edit_addon', // {addon, change}  the builder changes an existing addon's screen (or fixes it)
    'skill', // {name, when, triggers:[...], body}  saves a new playbook the Core will follow; {name, remove:true} drops one
    'auto_reply', // {apps?:[whatsapp], from?:"*"|"Mom", contains?, mode: fixed|ai, reply, when?: always|dnd|night|screen_off, off?:true, id?}
    'app_lock', // {app, lock: true|false}  or {app, seal_days: 7}  locks an app behind the HES PIN / seals it
    'lock_phone', // {}  locks the screen now
    'edit', // {what, match? | id?, set?:{...}, remove?:true, undo?:true}  changes or removes anything the player keeps (engine/editor.dart)
    'plan', // {do: mode|now|theme|block|lift|install|alarms|pause|resume|default_mode|season|rename_mode|undo, ...}  the player's timetable, modes, skills and gym (engine/plan.dart)
    'profile', // {name?, aim? (real-life aim: the class comes from it), class?, subclass?, title?, remove_title?, bio?, paths?, why?}  the player's own profile change
    'achievement', // {title, desc}  marks a real-life milestone the player reported (max 3 a day)
    'voice_note', // {to, text, app?: whatsapp}  says the text in the owner's Fish voice and sends it as a voice message
    'send_media', // {to, app?: whatsapp, path? | url? | photo: true, caption?}  sends a photo, video or file (photo: the one attached to this chat)
    'tool', // {slug, args:{...}}  runs a connected-app tool (Composio: Gmail, Calendar, Docs, Drive, Sheets, YouTube...) that changes something
    'post', // {app: youtube|tiktok|instagram, photo?:true | url? | path?, caption?, title?}  posts media from the phone (official API via "tool" when connected, else on screen)
    'auto_mode', // {kill: true}  the kill switch
    'protect', // {what: adult_sites|auto|auto_limit|undo_seconds|kill|pin|theft_word|login|api_key, on?, kind?, value?, perHour?, perDay?, gapSec?}  security changes, through the Council
    'council', // {do: agree|refuse|drop, why, minutes?}  the outcome of talking a guarded change through (engine/council.dart)
    'hes_setting', // {key, value}  HES changes one of its own settings (HesSelf.settingKeys)
    'hes_open', // {page}  HES opens one of its own screens
    'save_overlay', // {name, description?, mode?, triggerKind?, triggerConfig?, escalation?, actions?, html?, perms?}
    'show_overlay', // {name? | id?, title?, html?, fullscreen?}
    'save_script', // {name, description?, variables?, schedule?, steps:[...]}
    'run_script', // {name? | id?, vars?:{...}}
    'set_phone_setting', // {setting: silent|ringer|dnd|volume|brightness|flashlight|wifi|bluetooth|media|airplane, value}
    'ocr_screen', // {}  captures & OCRs the live screen offline
    'subagent', // {role, task, scope?: profile|memory|skills|scripts|overlays|all}  focused ICM subagent on unified Core model
    'connect_app', // {toolkit}  starts in-app Composio OAuth connection for Gmail, Drive, GitHub, Slack, Notion, etc.
    'start_raid', // {title?, mode: hr_zone|steps_unlock|cadence_sprint, minBpm?, maxBpm?, targetSeconds?, targetSteps?, unlockAppName?, unlockPackage?, unlockMinutes?}
    'watch_haptic', // {pattern: gentle|escalate|urgent|victory, title?, body?}  sends silent wrist haptic to paired Galaxy Watch / Wear OS
    'wake_word', // {on: true|false}  enables or stops offline "Hey HES" wake-word listener
    'cloud', // {title, text} or {path, title?}  saves a note or a file in the Drive folder shared with HES on the laptop
    'mcp_tool', // {name, args?:{...}}  invokes a tool on a connected external MCP server
    'generate_image', // {prompt, style?, aspect?, size?}  generates an image via cloud API -> on-device SD -> offline graphic forge
    'diagnose_self', // {query?}  collects redacted on-phone self-diagnostics (error vault, logcat, shell count, health)
  };
}

class BrainResult {
  final String reply;
  final List<BrainAction> actions;
  final String source; // instant | assimilis | chatgpt | api | local | offline
  /// Things to draw under the reply: `{"template": "food|workout|panel|object", "title": ..., "data"/"sections"/"html": ...}`.
  final List<Map<String, dynamic>> cards;
  /// Action names that do not exist: told back to the brain, so nothing is silently not done.
  final List<String> unknown;
  const BrainResult(this.reply, this.actions, this.source, {this.cards = const [], this.unknown = const []});

  /// Names a brain makes up for things HES can do.
  static const _alias = {
    'message': 'send_message', 'text': 'send_message', 'sms': 'send_message', 'whatsapp': 'send_message', 'send_text': 'send_message', 'send_whatsapp': 'send_message', 'reply': 'send_message', //
    'read_messages': 'messages', 'read_message': 'messages', 'get_messages': 'messages', 'check_messages': 'messages', 'read_inbox': 'messages', 'inbox': 'messages', //
    'phone_call': 'call', 'dial': 'call', 'make_call': 'call', 'open_url': 'open_link', 'url': 'open_link', 'browse': 'open_link', 'open_website': 'open_link', //
    'reminder': 'alert', 'remind': 'alert', 'set_reminder': 'alert', 'popup': 'alert', 'set_alarm': 'alarm', 'launch_app': 'open_app', 'phone': 'phone_task', 'phone_agent': 'phone_task', 'task': 'phone_task', 'screen': 'phone_task', //
    'search': 'web_search', 'google': 'web_search', 'youtube_search': 'youtube', 'memory': 'remember', 'create_calendar_event': 'calendar', 'event': 'calendar', 'setting': 'set_phone_setting', 'phone_setting': 'set_phone_setting', //
  };

  static final _fence = RegExp(r'```(?:json|hes)?\s*([\s\S]*?)```');

  /// Pulls `{"reply":..., "actions":[...]}` out of a model answer. Models often wrap JSON in prose or code fences,
  /// or answer in plain text; plain text becomes a reply with no actions.
  /// [types] = the action types to keep (the chat actions by default; the Game Master has its own).
  static BrainResult parse(String raw, String source, Map<String, dynamic> Function(String) decode, {Set<String> types = BrainAction.types}) {
    final text = raw.trim();
    final candidates = <String>[];
    for (final m in _fence.allMatches(text)) {
      candidates.add(m.group(1)!.trim());
    }
    final first = text.indexOf('{');
    final last = text.lastIndexOf('}');
    if (first >= 0 && last > first) candidates.add(text.substring(first, last + 1));
    for (final c in candidates) {
      try {
        final j = decode(c);
        final unknown = <String>[], actions = <BrainAction>[];
        for (final m in (j['actions'] is List ? j['actions'] as List : j['actions'] is Map ? [j['actions']] : const []).whereType<Map>()) {
          final a = BrainAction.fromJson({...m.cast<String, dynamic>(), if (m['type'] == null && m['action'] is String) 'type': m['action']});
          final other = _alias[a.type.toLowerCase()];
          if (types.contains(a.type)) {
            actions.add(a);
          } else if (other != null && types.contains(other)) {
            actions.add(BrainAction(other, a.args));
          } else if (a.type.isNotEmpty) {
            unknown.add(a.type);
          }
        }
        final cards = ((j['cards'] as List?) ?? const [])
            .whereType<Map>()
            .map((m) => m.cast<String, dynamic>())
            .where((m) => m['template'] is String)
            .take(4)
            .toList();
        // The likely answers to a question it asks: one tap each under the message (ui/core_tab.dart).
        final answers = {
          for (final x in j['answers'] is List ? j['answers'] as List : const [])
            if (x is String || x is num) '$x'.replaceAll(RegExp(r'\s+'), ' ').trim(),
        }.where((x) => x.isNotEmpty && x.length <= 60).take(4).toList();
        if (answers.isNotEmpty) cards.add({'template': 'answers', 'items': answers});
        var reply = '${j['reply'] ?? ''}'.trim();
        if (reply.isEmpty) {
          final outside = text.replaceAll(_fence, '').replaceAll(c, '').trim();
          reply = outside.isNotEmpty ? outside : (actions.isEmpty && cards.isEmpty ? '' : answers.isNotEmpty && actions.isEmpty ? 'Which one?' : 'Done.');
        }
        return BrainResult(reply, actions, source, cards: cards, unknown: unknown);
      } catch (_) {}
    }
    // An answer that was cut off: its words, never the bare code.
    final cut = first < 0 ? null : RegExp(r'"reply"\s*:\s*"((?:[^"\\]|\\.)*)').firstMatch(text);
    if (cut != null && cut[1]!.trim().isNotEmpty) return BrainResult(cut[1]!.replaceAll(r'\n', '\n').replaceAll(r'\"', '"').trim(), const [], source);
    return BrainResult(text, const [], source);
  }
}

/// Instant, model-free understanding of common commands. Returns null for anything conversational
/// ("how are you") so it goes to the AI brain instead of being logged as XP.
class InstantParser {
  static const appAliases = {
    'tiktok': 'com.zhiliaoapp.musically',
    'tik tok': 'com.zhiliaoapp.musically',
    'instagram': 'com.instagram.android',
    'insta': 'com.instagram.android',
    'ig': 'com.instagram.android',
    'youtube': 'com.google.android.youtube',
    'yt': 'com.google.android.youtube',
    'twitter': 'com.twitter.android',
    'x': 'com.twitter.android',
    'snapchat': 'com.snapchat.android',
    'snap': 'com.snapchat.android',
    'facebook': 'com.facebook.katana',
    'reddit': 'com.reddit.frontpage',
    'netflix': 'com.netflix.mediaclient',
    'whatsapp': 'com.whatsapp',
    'spotify': 'com.spotify.music',
    'chrome': 'com.android.chrome',
    'discord': 'com.discord',
    'twitch': 'tv.twitch.android.app',
  };

  static final _stopWords = RegExp(r'\b(the|app|please|for me|now)\b');

  static String cleanApp(String raw) =>
      raw.toLowerCase().replaceFirst(RegExp(r'^(?:(?:the|an?|my) )?(?:app|game|application) (?:called|named) '), '').replaceAll(_stopWords, ' ').replaceAll(RegExp(r'[^a-z0-9 .]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  static StatId? statForText(String t) {
    final l = t.toLowerCase();
    if (RegExp(r'push.?ups?|pull.?ups?|squats?|gym|lift|workout|worked out|train|run|ran|plank|cardio|deadlift|bench|calisthenics|sets?\b|reps?\b').hasMatch(l)) {
      return StatId.STR;
    }
    if (RegExp(r'sleep|slept|nap|water|hydrat|walk|stretch|steps|meditat').hasMatch(l)) return StatId.VIT;
    if (RegExp(r'stud|read|code|coding|program|anki|class|lecture|exam|math|assignment|course|learn|homework|revis').hasMatch(l)) {
      return StatId.INT;
    }
    if (RegExp(r'skin|groom|posture|social|talked|conversation|voice|style|outfit|haircut|shower|teeth|mewing|date').hasMatch(l)) {
      return StatId.CHA;
    }
    if (RegExp(r'journal|budget|money|saved|invest|spent|income|plan|reflect|sold|client|business').hasMatch(l)) return StatId.WIS;
    if (RegExp(r'focus|no phone|deep work|screen|resisted|clean day|no social').hasMatch(l)) return StatId.DSC;
    return null;
  }

  /// "at 5pm text mom I'm on my way", "text mom at 5pm: I'm outside".
  static BrainResult? _later(String raw, String l, DateTime t) {
    BrainResult r(String reply, List<BrainAction> a) => BrainResult(reply, a, 'instant');
    const verb = r'(text|sms|whatsapp|message|telegram)', clock = r'(\d{1,2}(?:[:.]\d{2})? ?(?:am|pm)?)';
    const dayOf = r'(every day|daily|every weekday|weekdays|on weekdays|every weekend|today|tonight|tomorrow(?: morning| afternoon| evening| night)?|(?:(?:on|next|this|every) )?(?:mon|tues|wednes|thurs|fri|satur|sun)day|(?:on )?(?:the )?(?:january|february|march|april|may|june|july|august|september|october|november|december) \d{1,2}(?:st|nd|rd|th)?)';
    const who = r"((?:my )?[^\s:,]+|.+?(?= (?:saying|that)|:))";
    final a = RegExp('^(?:$dayOf )?at $clock(?: $dayOf)?,? $verb $who(?: saying| that|:|,)? (.+)\$').firstMatch(l);
    final b = RegExp('^$verb (.+?) (?:$dayOf )?at $clock(?: $dayOf)?(?: saying| that|:|,)? (.+)\$').firstMatch(l);
    if (a == null && b == null) return null;
    final (day, at, app, to, text) = a != null
        ? (a.group(1) ?? a.group(3), a.group(2)!, a.group(4)!, a.group(5)!, a.group(6)!)
        : (b!.group(3) ?? b.group(5), b.group(4)!, b.group(1)!, b.group(2)!, b.group(6)!);
    final time = When.find('${day ?? ''} at $at'.trim(), t);
    if (time == null || to.split(' ').length > 4) return null;
    final days = time.days.isNotEmpty ? time.days : time.every == 1440 ? const [1, 2, 3, 4, 5, 6, 7] : const <int>[];
    return r('Set ${time.label(t)}.', [
      BrainAction('schedule', {
        'at': time.at.toIso8601String(),
        if (days.isNotEmpty) 'days': days,
        'do': {'type': 'send_message', 'app': app == 'whatsapp' ? 'whatsapp' : (app == 'telegram' ? 'telegram' : (app == 'message' ? 'whatsapp' : 'sms')), 'to': _words(raw, to.replaceFirst(RegExp(r'^my '), '')), 'text': raw.substring(l.lastIndexOf(text)).trim()},
      }),
    ]);
  }

  static const reminderButtons = [
    {'label': 'DONE', 'as': 'done'},
    {'label': '10 MIN', 'as': 'snooze', 'min': 10},
  ];

  /// Parses times like "6", "6:30", "6.30am", "18:45", "7 pm".
  static (int, int)? parseTime(String raw) {
    final m = RegExp(r'(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)?', caseSensitive: false).firstMatch(raw.trim());
    if (m == null) return null;
    var h = int.parse(m.group(1)!);
    final min = int.tryParse(m.group(2) ?? '0') ?? 0;
    final ap = (m.group(3) ?? '').toLowerCase().replaceAll('.', '');
    if (ap == 'pm' && h < 12) h += 12;
    if (ap == 'am' && h == 12) h = 0;
    if (h > 23 || min > 59) return null;
    return (h, min);
  }

  static List<int> parseDays(String l) {
    if (RegExp(r'every ?day|daily|each day').hasMatch(l)) return [1, 2, 3, 4, 5, 6, 7];
    if (RegExp(r'weekdays?|mon(day)?s? ?(to|-) ?fri').hasMatch(l)) return [1, 2, 3, 4, 5];
    if (RegExp(r'weekends?').hasMatch(l)) return [6, 7];
    return const [];
  }

  /// An hour as people say it. "at 5" in the afternoon is 5 in the afternoon, never 5 tomorrow morning.
  static (int, int)? saidTime(String words, DateTime now, {String? day}) {
    final t = parseTime(words);
    if (t == null || RegExp(r'[ap]\.?m\b|\b0\d').hasMatch(words.toLowerCase()) || t.$1 > 12 || t.$1 == 0) return t;
    final (h, m) = (t.$1 % 12, t.$2);
    if (RegExp(r'morning').hasMatch(words)) return (h, m);
    if (RegExp(r'evening|afternoon|night').hasMatch(words)) return (h + 12, m);
    if (day == 'tomorrow' || day == 'daily') return h < 7 ? (h + 12, m) : (h, m);
    // The next one of the two that comes round, but nobody means the middle of the night.
    for (final x in [h, h + 12]) {
      if ((x >= 6 || now.hour < 5) && (x > now.hour || (x == now.hour && m > now.minute))) return (x, m);
    }
    return h < 7 ? (h + 12, m) : (h, m);
  }

  static int _span(String n, String unit) {
    final v = switch (n.trim()) { 'a' || 'an' || 'one' => 1.0, 'half an' || 'half a' => 0.5, final x => double.tryParse(x) ?? 0 };
    return (v * (unit.startsWith('h') ? 3600 : unit.startsWith('s') ? 1 : 60)).round();
  }

  static const _spanOf = r'(\d+(?:\.\d+)?|an?|one|half an?)[ -]?(seconds?|secs?|minutes?|mins?|hours?|hrs?)';

  /// "set a timer for 10 minutes", "10 minute timer".
  static BrainResult? _timer(String raw, String l) {
    final m = RegExp('^(?:(?:set|start|give me|put on)(?: me)? )?(?:an? |the )?(?:(.+?) )?timer (?:for |of )?$_spanOf(?: (?:for|to) (.+))?\$').firstMatch(l);
    final n = m ?? RegExp('^(?:(?:set|start|give me|put on)(?: me)? )?(?:an? )?$_spanOf (?:(.+?) )?timer(?: (?:for|to) (.+))?\$').firstMatch(l);
    if (n == null) return null;
    final sec = m != null ? _span(m[2]!, m[3]!) : _span(n[1]!, n[2]!), label = (m != null ? m[1] ?? m[4] : n[3] ?? n[4]) ?? '';
    if (sec <= 0) return null;
    final said = sec % 3600 == 0 ? '${sec ~/ 3600} hour${sec == 3600 ? '' : 's'}' : sec % 60 == 0 ? '${sec ~/ 60} minute${sec == 60 ? '' : 's'}' : '$sec seconds';
    return BrainResult('Timer: $said.', [BrainAction('timer', {'seconds': sec, if (label.isNotEmpty) 'label': _words(raw, label)})], 'instant');
  }

  static String _plain(String x) => x
      .replaceFirst(RegExp(r'^(?:(?:to|that i (?:need|have) to|that i should|that|about|of|for|saying|called|and|then)\s+)+', caseSensitive: false), '')
      .replaceFirst(RegExp(r'(?:^|\s+)(?:by|on|at|in|for|to|and|from now)$', caseSensitive: false), '')
      .replaceAll(RegExp(r'^[\s,.;:!?-]+|[\s,.;:!?-]+$'), '');

  /// "remind me every day at 8am to drink water", "set a reminder for 6:30 pm to study", "don't let me forget the dentist on January 15".
  static BrainResult? _reminder(String said0, DateTime now) {
    var raw = said0;
    // The time first: "every monday at 9 remind me take out the garbage".
    if (RegExp(r'^(.{3,50}?),? remind me (.+)$', caseSensitive: false).firstMatch(raw) case final f?) {
      if (When.find(f[1]!, now)?.rest.trim().isEmpty ?? false) raw = 'remind me ${f[1]} to ${f[2]!.replaceFirst(RegExp(r'^to ', caseSensitive: false), '')}';
    }
    final m = RegExp(r"^(?:remind me|(?:set|make|create|add)(?: me)?(?: an?| the)? reminder|(?:do not|don'?t|don’t) let me forget)\b(.+)$", caseSensitive: false).firstMatch(raw);
    if (m == null) return null;
    // With a place, a person or an event in it ("when I get home", "before my exam") the brain sets it: no clock time is meant.
    if (RegExp(r'\b(?:when(?:ever)?|once i|if|unless|until|before|after (?:i|my|the|school|work|class|lunch|dinner))\b', caseSensitive: false).hasMatch(m[1]!)) return null;
    final actions = <BrainAction>[], said = <String>[];
    final all = When.each(m[1]!.replaceFirst(RegExp(r'^\s+for (?=\d)', caseSensitive: false), ' at '));
    for (final words in all) {
      final t = When.find(words, now);
      if (t == null) return null;
      final what = _plain(t.rest);
      if (what.length < 2) return null; // no words for it: the brain asks what it is about
      final title = what[0].toUpperCase() + what.substring(1);
      // Its own name by time: "take my pills at 9" and later "take my pills at 5" are two reminders, the same one twice is one.
      final when = '${t.every > 0 ? '' : '${t.at.month}-${t.at.day} '}${t.at.hour}-${t.at.minute}';
      said.add(t.label(now));
      // A time on the clock also stands in the calendar, as before.
      if (all.length == 1 && t.every == 0 && t.exact && !t.span) actions.add(BrainAction('calendar', {'title': what, 'start': t.at.toIso8601String(), 'minutes': 30}));
      actions.add(BrainAction('alert', {
        'id': '${title.length > 40 ? title.substring(0, 40) : title} $when',
        'title': title,
        'at': t.at.toIso8601String(),
        if (t.every > 0) 'every': t.every,
        if (t.days.isNotEmpty) 'days': t.days,
        if (t.monthDay > 0) 'monthDay': t.monthDay,
        'buttons': reminderButtons,
      }));
    }
    return BrainResult('I will remind you ${said.join(', and ')}${actions.first.type == 'calendar' ? '. It is in your calendar too' : ''}.', actions, 'instant');
  }

  /// "add my math exam to my calendar on tuesday at 9", "put gym in my calendar tomorrow at 6".
  static BrainResult? _calendar(String raw, DateTime now) {
    final m = RegExp(r'^(?:add|put|schedule|book) (.+)$', caseSensitive: false).firstMatch(raw), cal = RegExp(r'\s*\b(?:to|in|on|into) (?:my |the )?(?:calendar|agenda)\b', caseSensitive: false);
    if (m == null || !cal.hasMatch(m[1]!)) return null;
    final t = When.find(m[1]!.replaceFirst(cal, ' '), now);
    if (t == null || !t.exact || t.every > 0) return null; // no hour, or again and again: the brain asks or does it
    final what = _plain(t.rest);
    if (what.length < 2) return null;
    return BrainResult('Added "$what" to your calendar as a timed dungeon, ${t.label(now)}.', [BrainAction('calendar', {'title': what, 'start': t.at.toIso8601String(), 'minutes': 30})], 'instant');
  }

  static final _polite = RegExp(r'^(?:(?:hey |ok(?:ay)? |yo )?hes[,!.]? +|(?:hey|ok(?:ay)?|yo|so|um+|uh+),? +(?=\S+ )|please,? +|(?:can|could|would|will) you (?:please |just )?(?=\w)|(?:i want|i need|i.d like) you to )+', caseSensitive: false);
  static final _politeEnd = RegExp(r'(?:,? (?:please|for me|thanks|thank you|right now))+[.!?]*$', caseSensitive: false);

  /// Words that only end what is going on: they never wait their turn behind the answer they want to end.
  static bool isStop(String t) => RegExp(r"^(?:(?:hey )?hes,? )?(?:(?:ok(?:ay)?|no),? )?(?:stop(?: (?:it|that|now|talking|speaking|reading|please))?|shut up|be quiet|quiet|hush|enough|cancel(?: (?:that|it))?|never ?mind)[.!]*$", caseSensitive: false).hasMatch(t.trim());

  static BrainResult? parse(String input, {DateTime? now}) {
    var raw = input.trim();
    // "Hey HES, can you please open TikTok for me" is the same order as "open TikTok".
    final bare = raw.replaceFirst(_polite, '').replaceFirst(_politeEnd, '').trim();
    if (bare.isNotEmpty) raw = bare;
    if (raw.isEmpty) return null;
    final l = raw.toLowerCase();
    final t = now ?? DateTime.now();
    BrainResult r(String reply, List<BrainAction> a) => BrainResult(reply, a, 'instant');

    // Everyday tools from the forge seeds: "make me a calculator", "I need a unit converter", "build a notes pad".
    final seed = AddonSeeds.fromRequest(raw);
    if (seed != null) {
      return r('Making ${seed.name}.', [BrainAction('build', {'name': seed.name, 'brief': seed.description, 'seed': seed.id})]);
    }

    // A link belongs to the words around it: only "open <link>" is a command by itself.
    final go = RegExp(r'^(?:hes,? )?(?:open|launch|go to|visit|take me to|show me) (\S+)$', caseSensitive: false).firstMatch(raw), link = go == null ? null : Links.one(go[1]!);
    if (link != null) return r('Opening it.', [BrainAction('open_link', {'url': link})]);
    if (RegExp(r'https?://|\bwww\.').hasMatch(l) && !RegExp(r'^(?:hes,? )?(?:un)?block\b').hasMatch(l)) return null;

    final later = _later(raw, l, t) ?? _timer(raw, l) ?? _reminder(raw, t) ?? _calendar(raw, t);
    if (later != null) return later;

    final mail = _messages(raw, l);
    if (mail != null) return mail;

    // Alarm: "alarm 6:30", "set an alarm for 7am weekdays", "wake me up at 5:45"
    final alarm = RegExp(r'^(?:set (?:an? )?)?(?:alarm|wake me(?: up)?)(?: (?:for|at))? (.+)$').firstMatch(l);
    if (alarm != null) {
      // "alarm in 20 minutes", "for 30 minutes": that long from now, not 20 o'clock.
      final span = RegExp('^(?:(?:for|in) )?$_spanOf(?: from now)?\$').firstMatch(alarm.group(1)!.trim());
      final at = span == null ? null : t.add(Duration(seconds: _span(span[1]!, span[2]!) + 59));
      final time = at == null ? parseTime(alarm.group(1)!) : (at.hour, at.minute);
      if (time != null) {
        final days = parseDays(l);
        final label = RegExp(r'(?:called|label(?:ed)?|for) "?([a-z][^"]+)"?$').firstMatch(alarm.group(1)!)?.group(1);
        return r('Alarm set for ${time.$1.toString().padLeft(2, '0')}:${time.$2.toString().padLeft(2, '0')}. Rise on time to clear your wake quest.', [
          BrainAction('alarm', {'hour': time.$1, 'minute': time.$2, 'days': days, if (label != null) 'label': label}),
        ]);
      }
    }

    // Closed for a while, then as it was: "block tiktok for 2 hours"
    final closed = RegExp('^(?:lock|block|shield|close) (.+?) for (?:the next )?$_spanOf\$').firstMatch(l);
    if (closed != null && RegExp(r'^(?:lock|block|shield)').hasMatch(l)) {
      final site = _site(closed[1]!), min = (_span(closed[2]!, closed[3]!) / 60).ceil(), app = cleanApp(closed[1]!);
      if (site != null || min <= 0 || !_appish(app)) return null;
      return r('${_title(app)} is closed for ${min % 60 == 0 ? '${min ~/ 60} hour${min == 60 ? '' : 's'}' : '$min minutes'}.', [BrainAction('guard', {'app': app, 'mode': GuardMode.always.name, 'for': min})]);
    }

    // Guard: "lock tiktok", "block instagram after 20 min", "limit youtube to 30 minutes"
    final guard = RegExp(r'^(?:lock|block|restrict|limit|shield|guard) (.+?)(?: (?:after|to|for|at) (\d+) ?(?:m|min|mins|minutes))?$').firstMatch(l);
    // "block the website reddit.com" is a site, not an app of that name
    final site = guard != null && guard.group(2) == null ? _site(guard.group(1)!) : null;
    if (site != null) return r('Blocking the website $site.', [BrainAction('block_site', {'site': site})]);
    if (guard != null) {
      final app = cleanApp(guard.group(1)!);
      if (!_appish(app)) return null; // a number, a person, the phone itself: the brain knows better
      final minutes = int.tryParse(guard.group(2) ?? '');
      final immediate = l.startsWith('lock') || l.startsWith('block');
      return r(
          minutes != null
              ? 'Focus Shield on ${_title(app)}: warnings start before $minutes min, then it closes.'
              : immediate
                  ? 'Focus Shield on ${_title(app)}: locked until your daily quests are cleared.'
                  : 'Focus Shield on ${_title(app)}.',
          [
            BrainAction('guard', {
              'app': app,
              if (minutes != null) 'minutes': minutes,
              'mode': minutes != null ? GuardMode.dailyLimit.name : (immediate ? GuardMode.untilQuestsDone.name : GuardMode.dailyLimit.name),
            })
          ]);
    }
    final unguard = RegExp(r'^(?:unlock|unblock|unshield|stop (?:blocking|guarding)) (.+)$').firstMatch(l);
    // With a reason in the same breath, the brain weighs it with them instead.
    if (unguard != null && !RegExp(r"[.!?,;]\s+\S|\b(?:because|cause|cuz|since|so i|i (?:am|need|want)|i'm|for \d+)\b").hasMatch(unguard.group(1)!)) {
      final site = _site(unguard.group(1)!);
      if (site != null) return r('Requesting to unblock $site.', [BrainAction('unblock_site', {'site': site})]);
      final app = cleanApp(unguard.group(1)!);
      // "Unlock my neighbour's wifi" is not an app behind the shield: the brain answers that.
      if (!_appish(app) || RegExp(r'\b(?:wi ?fi|network|hotspot|router|car|house|laptop|computer|pc)\b').hasMatch(app)) return null;
      return r('Requesting to lift the shield on ${_title(app)}.', [BrainAction('unguard', {'app': app})]);
    }

    // Auto mode kill switch: "kill switch", "stop all auto", "stop everything"
    if (RegExp(r'^(?:hes,? )?(?:kill switch|(?:hit|pull|turn on) the kill switch|stop (?:all )?auto(?: ?mode| actions)?|stop everything)[.!]*$').hasMatch(l)) {
      return r('Kill switch on.', [const BrainAction('auto_mode', {'kill': true})]);
    }

    // Voice note: "send mom a voice note saying I'm on my way", "voice note Dana: see you at 8"
    final vn = RegExp(r'^(?:send|voice ?note) (.+?)(?: a)? voice (?:note|message|memo) (?:on whatsapp )?(?:saying|that says|:)\s*(.+)$').firstMatch(l) ??
        RegExp(r'^voice ?note (?:to )?(.+?)(?: on whatsapp)?\s*[:,-]\s*(.+)$').firstMatch(l);
    if (vn != null) {
      final to = _words(raw, vn.group(1)!.replaceFirst(RegExp(r'^to '), ''));
      final text = raw.substring(l.lastIndexOf(vn.group(2)!)).trim();
      return r('Recording a voice note for $to in your voice.', [BrainAction('voice_note', {'to': to, 'text': text, 'app': 'whatsapp'})]);
    }

    // Business: morning brief, stats, bills, laptop jobs, sales DMs
    if (RegExp(r"^(?:hes,? )?(?:(?:give me |show me |what'?s )?(?:my |the )?morning brief(?:ing)?|brief me|daily brief)[.!?]*$").hasMatch(l)) {
      return r('Your morning brief.', [BrainAction('brief', {})]);
    }
    if (RegExp(r"^(?:hes,? )?(?:update|refresh|check|read) (?:my )?(?:stats|numbers|followers|views)(?: on (youtube|tiktok|instagram))?[.!?]*$").hasMatch(l)) {
      final p = RegExp(r'(youtube|tiktok|instagram)').firstMatch(l)?.group(1);
      return r('Reading your numbers.', [BrainAction('stats', {if (p != null) 'platform': p})]);
    }
    if (RegExp(r"^(?:hes,? )?(?:check|watch|show|any) (?:my )?(?:bills|renewals|subscriptions|costs|payments due)[.!?]*$|^(?:hes,? )?cost watch(?:er)?[.!?]*$").hasMatch(l)) {
      return r('Checking your bills.', [BrainAction('costs', {})]);
    }
    // "have Claude Code upgrade my Calculator (so it …)", "ask Codex to improve /gym_coach".
    final up = RegExp(r"^(?:hes,? )?(?:have|ask|let|get) (claude(?: code)?|codex|antigravity|agy|gemini(?: cli)?) (?:to )?(?:upgrade|improve|polish|evolve) (?:my |the )?(.+?)(?:\s+(?:so (?:that )?|to |by |with )(.+?))?[.!]?$", caseSensitive: false)
        .firstMatch(raw);
    if (up != null && !l.contains("laptop")) {
      final agent = switch (up.group(1)!.toLowerCase().split(' ').first) { 'codex' => 'codex', 'antigravity' || 'agy' => 'agy', 'gemini' => 'gemini', _ => 'claude' };
      final target = up.group(2)!.trim();
      return r('Asking ${const {'codex': 'Codex', 'agy': 'Antigravity', 'gemini': 'Gemini CLI'}[agent] ?? 'Claude Code'} for an upgrade.', [
        BrainAction('upgrade', {'target': target, 'agent': agent, 'goal': up.group(3) ?? ''})
      ]);
    }
    final lap = RegExp(r"^(?:hes,? )?(?:on my laptop,? |(?:use|ask|have) my laptop'?s? (claude(?: code)?|antigravity|codex)(?: to)? |(?:tell|ask|get) (?:the |my )?laptop to )(.+)$").firstMatch(l);
    if (lap != null) {
      final task = raw.substring(raw.toLowerCase().lastIndexOf(lap.group(2)!)).trim();
      final agent = switch (lap.group(1)?.split(' ').first) { 'claude' => 'claude', 'antigravity' => 'antigravity', 'codex' => 'codex', _ => 'auto' };
      return r('Sending it to your laptop.', [BrainAction('laptop', {'task': task, 'agent': agent})]);
    }
    final render = RegExp(r"^(?:hes,? )?render (.+?) (?:in|with|on) carmic[.!]*$").firstMatch(l);
    if (render != null) {
      return r('Sending the render to your laptop.', [BrainAction('laptop', {'task': 'Render ${raw.substring(l.indexOf(render.group(1)!), l.indexOf(render.group(1)!) + render.group(1)!.length)} in Carmic', 'agent': 'auto'})]);
    }
    final dm = RegExp(r"^(?:hes,? )?(?:draft|write) (?:a )?(?:free )?(?:teardown )?dm (?:to|for) @?([\w.]+)(?: on (instagram|tiktok|whatsapp))?(?:[,:]? (.+))?$").firstMatch(l);
    if (dm != null) {
      return r('Drafting the teardown DM.', [BrainAction('sales', {'do': 'draft', 'handle': '@${dm.group(1)}', 'platform': dm.group(2) ?? 'instagram', if (dm.group(3) != null) 'note': raw.substring(raw.length - dm.group(3)!.length)})]);
    }
    final dmAct = RegExp(r"^(?:hes,? )?(approve|send|drop) the dm (?:to|for) @?([\w.]+)[.!]*$").firstMatch(l);
    if (dmAct != null) {
      return r('On it.', [BrainAction('sales', {'do': dmAct.group(1)!, 'handle': dmAct.group(2)!})]);
    }
    final appr = RegExp(r"^(?:hes,? )?(?:set|make|let) (?:the |my )?(?:sales |dm )?approvers?(?: to| be)? (.+?)(?: approve (?:the |my )?dms)?[.!]*$").firstMatch(l);
    if (appr != null) {
      final names = raw.substring(l.indexOf(appr.group(1)!), l.indexOf(appr.group(1)!) + appr.group(1)!.length).replaceAll(RegExp(r'\s+and\s+', caseSensitive: false), ', ');
      return r('Setting who can approve DMs.', [BrainAction('sales', {'do': 'approvers', 'names': RegExp(r'^(?:nobody|none|no one|only me)$').hasMatch(appr.group(1)!) ? '' : names})]);
    }
    if (RegExp(r"^(?:hes,? )?(?:show )?(?:my |the )?(?:sales )?pipeline[.!?]*$|^(?:hes,? )?(?:show )?(?:my )?(?:leads|dms)[.!?]*$").hasMatch(l)) {
      return r('Your pipeline.', [BrainAction('sales', {'do': 'list'})]);
    }

    // The post queue: "post this week's shorts", "post what's due", "check the post queue", "write captions for the queue"
    if (RegExp(r"^(?:hes,? )?(?:check|show|how is|what's in|whats in)(?: on)? (?:the |my )?post(?:ing)? queue\??[.!]*$").hasMatch(l) ||
        RegExp(r"^(?:hes,? )?(?:how (?:did|are) my (?:posts|shorts|videos) (?:do(?:ing)?|perform(?:ing)?)|content report|(?:show )?(?:my )?content (?:this week|numbers))\??[.!]*$").hasMatch(l)) {
      return r('Checking the post queue.', [BrainAction('post_queue', {'do': 'check'})]);
    }
    if (RegExp(r"^(?:hes,? )?(?:write|fill(?: in)?|draft) (?:the )?captions? (?:for|in) (?:the |my )?(?:post )?queue[.!]*$").hasMatch(l)) {
      return r('Writing captions for the queue.', [BrainAction('post_queue', {'do': 'captions'})]);
    }
    if (RegExp(r"^(?:hes,? )?(?:post (?:this week'?s (?:shorts|videos|posts)|what'?s due|the queue|from the queue|my shorts)|run the post queue)[.!]*$").hasMatch(l)) {
      return r('Working through the post queue.', [BrainAction('post_queue', {'do': 'post'})]);
    }

    // Live add-on watching: "watch me", "talk while I play chess", "play against me", "stop watching"
    if (RegExp(r'^(?:hes,? )?(?:stop watching|stop commenting|stop (?:the )?commentary|stop talking while i play|you can stop watching)[.!]*$').hasMatch(l)) {
      return r('Stopped watching.', [BrainAction('watch', {'stop': true})]);
    }
    final wm = RegExp(r'^(?:hes,? )?(?:watch me(?: play| use)?|talk (?:to me )?while i (?:play|use)|commentate(?: on)?(?: me)?(?: playing)?|play (?:against|with) me(?: in| at)?)(?: (?:my |the |some )?(.+?))?(?: (?:and|while) .*)?[.!]*$').firstMatch(l);
    if (wm != null) {
      final what = (wm.group(1) ?? '').replaceFirst(RegExp(r'^(?:it|this|now|please)$'), '');
      return r('Watching.', [BrainAction('watch', {'addon': what.isEmpty ? '' : _words(raw, what), 'play': l.contains('play against') || l.contains('play with')})]);
    }

    // Delegation: "ask PocketStrike to summarize this pdf", "have PrivateAgent turn on wifi"
    final dg = RegExp(r'^(?:ask|tell|have|let|get) (pocket ?strike|private ?lm|private ?agent) (?:to )?(.+)$').firstMatch(l);
    if (dg != null) {
      final to = dg.group(1)!.replaceAll(' ', '');
      final task = raw.substring(l.indexOf(dg.group(2)!)).trim();
      return r('Handing that to ${ShadowBrain.byId(to)?.name ?? to}.', [BrainAction('delegate', {'to': to, 'task': task})]);
    }

    if (RegExp(r'^(?:hes,? )?(?:undo (?:that|it|the last (?:edit|change))|put (?:that|it) back)[.!]*$').hasMatch(l)) return r('', [const BrainAction('edit', {'undo': true})]);

    // The plan: "school mode", "today is a work day", "things went wrong", "what should I do now"
    if (RegExp(r"^(?:hes,? )?(?:what (?:should|do) i (?:be doing|do) (?:right )?now|what'?s next|what is next|what'?s now|my plan(?: today| for today)?|what'?s (?:on )?my (?:plan|timetable)(?: today)?)\??[.!]*$").hasMatch(l)) {
      return r('', [const BrainAction('plan', {'do': 'now'})]);
    }
    if (RegExp(r'^(?:hes,? )?(?:things (?:go|went|have gone|are going) wrong|today (?:went|is going) wrong|today fell apart|i(?: have|.ve)? (?:over ?slept|woke up late|got up late)|(?:rescue|bad day) mode)[.!]*$').hasMatch(l)) {
      return r('It happens. Keep these today and restart tomorrow.', [const BrainAction('plan', {'do': 'mode', 'mode': 'wrong'})]);
    }
    final pm = RegExp(r'^(?:hes,? )?(?:(?:switch|change|set)(?: (?:me|today|it))? to |today(?: is|.s) (?:an? )?|it(?: is|.s) an? |use )?(normal|school|work) (?:mode|day)(?: today)?[.!]*$').firstMatch(l) ??
        RegExp(r'^(?:hes,? )?(?:switch|change|set) (?:my )?plan to (.+?)(?: mode)?[.!]*$').firstMatch(l);
    if (RegExp(r'^(?:undo my plan|(?:bring|get) back my (?:old|earlier) plan)[.!]*$').hasMatch(l)) return r('', [const BrainAction('plan', {'do': 'undo'})]);
    if (pm != null) return r('', [BrainAction('plan', {'do': 'mode', 'mode': pm.group(1)!})]);
    // "bench press 40kg 12 10 9": one exercise, the weight and the reps of each set
    final lift = RegExp(r'^(?:log )?([a-z][a-z \-]{2,40}?) (\d{1,3}(?:\.\d)?) ?kg ?(?:x |for |: ?)?(\d{1,3}(?:(?:, ?| )\d{1,3}){1,11})[.!]*$').firstMatch(l);
    if (lift != null) {
      return r('', [
        BrainAction('plan', {
          'do': 'lift',
          'exercise': _title(lift.group(1)!.trim()),
          'kg': double.parse(lift.group(2)!),
          'reps': [for (final x in lift.group(3)!.split(RegExp(r'[, ]+'))) int.parse(x)],
        }),
      ]);
    }

    // A real-life aim gives the class: "I want to be a doctor", "my aim is cybersecurity and art"
    final aim = RegExp(r"^(?:hes,? )?my (?:aim|goal|dream)(?: in life)? is (?:to )?(?:be(?:come)? )?(.+?)[.!]*$").firstMatch(l) ??
        RegExp(r"^(?:hes,? )?i(?: want to|'m aiming to| am aiming to|'m studying to| am studying to|'m training to| am training to) (?:be|become) (.+?)[.!]*$").firstMatch(l);
    if (aim != null && RealClass.known(aim.group(1)!)) {
      final c = RealClass.of(aim.group(1)!)!;
      return r('Class assigned: ${c.$1.name}${c.$2 == null ? '' : ' / ${c.$2!.name}'}.', [BrainAction('profile', {'aim': _words(raw, aim.group(1)!)})]);
    }

    // Profile: "change my class to Shadow Monarch", "set my title to Iron Will", "call me Shak", "class auto"
    final cls = RegExp(r'^(?:change|set|make|update) my (?:main )?class (?:to|as) (.+?)(?: with (?:sub ?class|subclass) (.+))?$').firstMatch(l) ??
        RegExp(r'^my class (?:is|should be) (.+?)(?: with (?:sub ?class|subclass) (.+))?$').firstMatch(l);
    if (cls != null) {
      final main = _words(raw, cls.group(1)!);
      final sub = cls.group(2) == null ? '' : _words(raw, cls.group(2)!);
      final auto = RegExp(r'^(auto|automatic|my stats|whatever my stats say)$').hasMatch(cls.group(1)!.trim());
      return r(auto ? 'Your class will follow your aim or your stats again.' : 'Class set: $main${sub.isEmpty ? '' : ' / $sub'}.', [
        BrainAction('profile', {'class': auto ? 'auto' : main, if (sub.isNotEmpty) 'subclass': sub}),
      ]);
    }
    final title = RegExp(r'^(?:change|set|make|update) my (?:active )?title (?:to|as) (.+)$').firstMatch(l) ?? RegExp(r'^(?:wear|equip) (?:the )?title (.+)$').firstMatch(l);
    if (title != null) {
      final t = _words(raw, title.group(1)!).replaceAll(RegExp(r'^[\["]+|[\]"]+$'), '');
      return r('Title equipped: [$t].', [BrainAction('profile', {'title': t})]);
    }
    final name = RegExp(r'^(?:call me|my name is|change my name to|set my name to) ([a-z][a-z .\-]{0,30})$').firstMatch(l);
    if (name != null && !RegExp(r'^(?:when|once|back|later|if|at|in|on|an?|after|before|tomorrow|tonight|today|every|as soon|again|from|by|next)\b').hasMatch(name.group(1)!)) {
      final n = _words(raw, name.group(1)!);
      return r('Understood, $n.', [BrainAction('profile', {'name': n})]);
    }

    // Biometric Boss Raids & Step-to-Unlock Gates: "walk 200 steps to unlock instagram", "start zone 2 boss raid"
    final stepGate = RegExp(r'^(?:hes,? )?(?:walk|do) (\d{2,5}) (?:live )?steps? (?:to unlock|for) ([a-z0-9 _-]{2,30}?)(?: for (\d{1,3}) ?(?:m|min|mins|minutes))?[.!]*$').firstMatch(l);
    if (stepGate != null) {
      final steps = int.tryParse(stepGate.group(1)!) ?? 200;
      final app = _title(stepGate.group(2)!.trim());
      final mins = int.tryParse(stepGate.group(3) ?? '') ?? 15;
      return r('Step-Unlock Gate armed: walk $steps live steps to earn $mins min on $app.', [
        BrainAction('start_raid', {
          'title': '$steps-STEP ${app.toUpperCase()} UNLOCK GATE',
          'mode': 'steps_unlock',
          'stat': 'DSC',
          'targetSteps': steps,
          'unlockAppName': app,
          'unlockMinutes': mins,
        }),
      ]);
    }
    if (RegExp(r'^(?:hes,? )?(?:start|launch|begin) (?:a )?(?:zone ?2|heart ?rate|biometric|vit) (?:boss )?raid[.!]*$').hasMatch(l)) {
      return r('Zone-2 VIT Boss Raid started: hold 130–150 BPM for 20 minutes.', [
        const BrainAction('start_raid', {
          'title': 'IRON HEART · ZONE-2 VIT BOSS',
          'mode': 'hr_zone',
          'stat': 'VIT',
          'minBpm': 130,
          'maxBpm': 150,
          'targetSeconds': 1200,
        }),
      ]);
    }
    final ww = RegExp(r'^(?:turn |switch )?(on|off) (?:hey hes|wake ?word)$|^(?:hey hes|wake ?word) (on|off)$').firstMatch(l);
    if (ww != null) {
      final on = (ww.group(1) ?? ww.group(2)) == 'on';
      return r(on ? 'Enabling offline "Hey HES" wake-word listener.' : 'Stopping wake-word listener.', [BrainAction('wake_word', {'on': on})]);
    }
    if (RegExp(r'^(?:buzz|ping|vibrate|nudge) (?:my )?watch$|^watch haptic(?:s)?(?: test)?$').hasMatch(l)) {
      return r('Sending a silent haptic pulse to your watch.', [
        const BrainAction('watch_haptic', {'pattern': 'escalate', 'title': '[ HES WRIST PING ]', 'body': 'Watch haptic bridge online.'}),
      ]);
    }
    final torch = RegExp(r'^(?:hes,? )?(?:turn |switch )?(on|off) (?:the |my )?(?:flashlight|torch)$|^(?:hes,? )?(?:flashlight|torch) (on|off)$').firstMatch(l);
    if (torch != null) {
      final v = (torch.group(1) ?? torch.group(2)) == 'on' ? 'on' : 'off';
      return r('Flashlight $v.', [BrainAction('set_phone_setting', {'setting': 'flashlight', 'value': v})]);
    }
    if (RegExp(r'^(?:hes,? )?(?:run )?(?:self[- ]?diagnos(?:tics|e)|self[- ]?debug|check (?:hes )?errors|show error vault)[.!?]*$').hasMatch(l)) {
      return r('Running on-phone self-diagnostics.', [const BrainAction('diagnose_self', {})]);
    }

    // Repeating auto-disappearing floating popup everywhere:
    // "make a popup that pops up everywhere every 30 seconds and disappears after 5 seconds"
    if (RegExp(r'\bpop ?ups?\b|\boverlay\b').hasMatch(l) && RegExp(r'\bevery\b|\binterval\b|\bdisappear|\bauto ?(?:hide|close|dismiss)|\beverywhere\b').hasMatch(l)) {
      final everyMatch = RegExp(r'every\s+(\d{1,3})\s*(s|sec|secs|seconds?|m|min|mins|minutes?)').firstMatch(l);
      final hideMatch = RegExp(r'(?:disappears?|hides?|dismiss(?:es)?|closes?|lasts?|vanish(?:es)?|stays?(?:\s+up)?|for)\s*(?:after|for)?\s*(\d{1,3})\s*(s|sec|secs|seconds?|m|min|mins|minutes?)').firstMatch(l);
      final n = int.tryParse(everyMatch?.group(1) ?? '') ?? 30;
      final unit = everyMatch?.group(2) ?? 's';
      final intSec = unit.startsWith('m') ? (n * 60) : n;
      final hideN = int.tryParse(hideMatch?.group(1) ?? '') ?? 6;
      final hideUnit = hideMatch?.group(2) ?? 's';
      final durSec = hideUnit.startsWith('m') ? (hideN * 60) : hideN;
      final msg = raw.replaceAll(RegExp(r'^(?:hes,?\s*)?(?:make|create|show|give|build|set)(?:\s+me)?\s+(?:a\s+)?', caseSensitive: false), '').trim();
      return r('Live floating banner armed: pops up everywhere every ${intSec}s and auto-hides after ${durSec}s.', [
        BrainAction('save_overlay', {
          'name': 'Live Interval Nudge',
          'description': msg,
          'mode': 'banner',
          'triggerKind': 'interval',
          'intervalSeconds': intSec.clamp(5, 86400),
          'durationSeconds': durSec.clamp(2, 300),
          'triggerConfig': {
            'intervalSeconds': intSec.clamp(5, 86400),
            if (intSec >= 60) 'intervalMinutes': (intSec / 60).round().clamp(1, 1440),
            'durationSeconds': durSec.clamp(2, 300),
          },
          'perms': ['overlay'],
          'html': '<div style="text-align:center"><div style="color:#00E5FF;font-weight:800;font-size:15px">[ SYSTEM PULSE ]</div><p style="margin:6px 0 0;color:#E6F4F1;font-size:13px">${msg.replaceAll('<', '&lt;')}</p></div>',
        }),
      ]);
    }

    // Phone control
    final open = RegExp(r'^(?:open|launch|start) (.+)$').firstMatch(l);
    if (open != null && !RegExp(r'dungeon|timer|focus|raid|boss|wake').hasMatch(l)) {
      final app = cleanApp(open.group(1)!);
      // "open WhatsApp and read my messages" is a whole job; "start my workout" is not an app.
      if (!_appish(app) || (l.startsWith('start') && !appAliases.containsKey(app))) return null;
      return r('Opening ${_title(app)}.', [BrainAction('open_app', {'app': app})]);
    }
    final close = RegExp(r'^(?:close|kill|exit|shut) (.+)$').firstMatch(l);
    if (close != null) {
      final app = cleanApp(close.group(1)!);
      if (!_appish(app) || RegExp(r'^(?:up|down|off|all|tabs?|windows?|music|song|video|sound|noise|doors?|lights?|screen|everything|page|popups?)\b').hasMatch(app)) return null;
      return r('Closing ${_title(app)}.', [BrainAction('close_app', {'app': app})]);
    }

    // Video / web search
    final yt = RegExp(r'^(?:search |find |look up )?(?:youtube|yt)(?: for| videos? (?:on|about|for))? (.+)$').firstMatch(l) ??
        RegExp(r'^(?:find|search|show me) (?:a |some )?videos? (?:on|about|for) (.+)$').firstMatch(l);
    if (yt != null) {
      final q = yt.group(1)!.trim();
      return r('Searching YouTube for "$q".', [BrainAction('youtube', {'query': q})]);
    }
    final web = RegExp(r'^(?:search|google|look up)(?: the web)?(?: for)? (.+)$').firstMatch(l);
    // Their own things, a person's number and "search Instagram for" are not on the web page HES would open.
    if (web != null && !RegExp(r"\b(?:my|our)\b|^(?:in |on |inside )|\b(?:messages?|chats?|contacts?|notes?|files?|photos?|e-?mails?) (?:from|for|about|with)\b|'s (?:number|phone|address|birthday|message|chat)|^(?:drive|docs|maps|photos|calendar|play|sheets|keep|gmail)\b").hasMatch(web.group(1)!) && !RegExp('^(?:${appAliases.keys.join('|')}|gmail|play store|amazon|telegram|google maps) for ').hasMatch(web.group(1)!)) {
      return r('Searching the web.', [BrainAction('web_search', {'query': _typed(raw, web.group(1)!)})]);
    }

    // Meals: "ate chicken and rice 650 cal 45g protein", "breakfast 400 kcal"
    final kcal = RegExp(r'(\d{2,4})\s*(?:kcal|cal|calories)\b').firstMatch(l);
    if (kcal != null && RegExp(r'\b(ate|eat|had|meal|breakfast|lunch|dinner|snack|shake|drank|food)\b').hasMatch(l) || (kcal != null && l.split(' ').length <= 6)) {
      final calories = int.parse(kcal.group(1)!);
      int grams(String what) => int.tryParse(RegExp('(\\d{1,3})\\s*g\\s*(?:of )?$what').firstMatch(l)?.group(1) ?? '') ?? 0;
      final protein = grams('protein');
      final label = raw.replaceAll(RegExp(r'\d+\s*(kcal|cal|calories|g\s*(of )?(protein|carbs?|fat))', caseSensitive: false), '').replaceAll(RegExp(r'^\s*(ate|had)\s+', caseSensitive: false), '').replaceAll(RegExp(r'\s+'), ' ').trim();
      return r('Meal logged: $calories kcal${protein > 0 ? ' · ${protein}g protein' : ''}.', [
        BrainAction('meal', {'label': label.isEmpty ? 'Meal' : label, 'calories': calories, 'protein': protein, 'carbs': grams('carbs?'), 'fat': grams('fat')}),
      ]);
    }

    // Offline reflex commands (<50ms, zero AI tokens): silent/DND, screen OCR, run saved script.
    // Must run before generic activity verbs ("read", "run") so "read my screen" triggers OCR instead of logging XP.
    if (RegExp(r'^(?:put|set|turn)\s+(?:my\s+)?phone\s+(?:on|to)\s+silent$|^silent\s+mode(?:\s+on)?$').hasMatch(l)) {
      return r('Phone set to silent.', [const BrainAction('set_phone_setting', {'setting': 'silent', 'value': 'on'})]);
    }
    if (RegExp(r'^(?:turn\s+off\s+silent|unmute\s+phone|ringer\s+normal)$').hasMatch(l)) {
      return r('Ringer back to normal.', [const BrainAction('set_phone_setting', {'setting': 'ringer', 'value': 'normal'})]);
    }
    final dnd = RegExp(r'^(?:turn\s+)?(on|off)\s+(?:dnd|do not disturb)$|^(?:dnd|do not disturb)\s+(on|off)$').firstMatch(l);
    if (dnd != null) {
      final v = (dnd.group(1) ?? dnd.group(2) ?? 'on').toLowerCase();
      return r('Do Not Disturb $v.', [BrainAction('set_phone_setting', {'setting': 'dnd', 'value': v})]);
    }
    if (RegExp(r'^(?:read|ocr|scan)\s+(?:my\s+|the\s+)?screen$').hasMatch(l)) {
      return r('Reading your screen offline…', [const BrainAction('ocr_screen')]);
    }
    final runSc = RegExp(r'^run\s+script\s+(.+)$').firstMatch(l);
    if (runSc != null) {
      final name = runSc.group(1)!.trim();
      return r('Running script "$name"…', [BrainAction('run_script', {'name': name})]);
    }

    // Activity logs: must read as a report of something done, e.g. "did 50 push-ups", "studied 2 hours", "40 pushups".
    final reportVerb = RegExp(r'^(?:i )?(did|done|finished|completed|trained|studied|read|ran|walked|worked out|meditated|slept|journaled|coded|practiced|saved|logged|hit|skincare|showered)\b');
    final numberFirst = RegExp(r'^(\d+(?:\.\d+)?)\s*(push.?ups?|pull.?ups?|squats?|min(?:ute)?s?|hours?|hrs?|km|miles?|pages?|reps?|steps)\b');
    // "Read the note and tell me..." is an order; "read 20 pages" and "I read my book" are reports.
    final order = RegExp(r'^read\b').hasMatch(l) && (!RegExp(r'\d').hasMatch(l) || RegExp(r'\b(?:tell me|to me|for me|notes?|folder|messages?|emails?|files?)\b').hasMatch(l));
    // A question or a wish is no report: "did mom text me", "2 hours until my exam, what should I revise".
    final asks = RegExp(r"\?|\b(?:what|how|should|can i|why|when|where|which|who|until|till|left|with me|help)\b|^did (?:i|you|we|they|he|she|it|any|my (?:mom|mum|dad|boss|teacher|lecturer|friend|sister|brother|package|order|money|pay))\b|^did (?:\w+ ){1,2}(?:text|call|say|said|reply|answer|send|message|email|pay|win|come|leave|post|read my|arrive|open|start|close|work|happen)\b").hasMatch(l);
    if (!order && !asks && (reportVerb.hasMatch(l) || numberFirst.hasMatch(l))) {
      final stat = statForText(l) ?? StatId.DSC;
      // "at 5", "chapter 3" and money are no effort; 50 push-ups and 20 pages are.
      final n = l.startsWith(RegExp('(?:i )?saved')) ? 0.0 : double.tryParse(RegExp(r'(\d+(?:\.\d+)?)').firstMatch(l.replaceAll(RegExp(r'\b(?:at|chapter|level|unit|week|day|page|question|number|section) \d+(?::\d+)?'), ''))?.group(1) ?? '') ?? 0;
      var minutes = 0.0;
      final hours = RegExp(r'(\d+(?:\.\d+)?)\s*(?:hours?|hrs?|h)\b').firstMatch(l);
      final mins = RegExp(r'(\d+)\s*(?:min(?:ute)?s?|m)\b').firstMatch(l);
      if (hours != null) minutes += double.parse(hours.group(1)!) * 60;
      if (mins != null) minutes += double.parse(mins.group(1)!);
      if (RegExp(r'\bhalf an hour\b').hasMatch(l)) {
        minutes += 30;
      } else if (RegExp(r'\b(?:an|one) hour\b').hasMatch(l)) {
        minutes += RegExp(r'hour and a half').hasMatch(l) ? 90 : 60;
      }
      final effort = minutes > 0 ? minutes / 10 : n / 10;
      final xp = (15 + effort * 4).clamp(15, 90).round();
      return r('Logged to ${stat.name}: "$raw".', [
        BrainAction('log', {'summary': raw, 'stat': stat.name, 'xp': xp, 'coins': (xp / 2).round(), 'amount': minutes > 0 ? minutes : n}),
      ]);
    }

    return null;
  }

  static const _msgApp = r'(?:whats ?app|sms|text|e-?mail|g?mail|telegram|insta(?:gram)?|messenger|signal|discord|snapchat)';
  static const _msgs = r'(?:messages?|texts?|e-?mails?|g?mails?|dms?|chats?|inbox)';

  /// Reading what people wrote: "read my latest whatsapp messages", "what did Mom say", "read the chat with Sam",
  /// "read my messages out when they come in".
  static BrainResult? _messages(String raw, String lower) {
    final l = lower.replaceFirst(RegExp(r'^(?:(?:hey )?hes,? |please |can you |could you |will you |i want you to |go (?:on|to) whats ?app and (?=read))+'), '').replaceAll(RegExp(r'(?:,? please|,? for me|,? to me|,? out loud|,? aloud)*[.!?]*$'), '').trim();
    String app(String? x) => x == null ? '' : RegExp('mail').hasMatch(x) ? 'gmail' : x.startsWith('insta') ? 'instagram' : x == 'text' ? 'sms' : x.replaceAll(' ', '');
    String name(String x) => _words(raw, x.trim()).replaceFirst(RegExp(r"['’]s?$"), '');
    BrainResult act(Map<String, dynamic> a) => BrainResult('', [BrainAction('messages', {for (final x in a.entries) if (x.value != '') x.key: x.value})], 'instant');

    // By itself, from now on, or no more.
    if (RegExp('^(?:stop|don.?t|do not|never|quit) (?:reading|read|saying|announcing)(?: me)?(?: out)? (?:my |the |new |incoming |any )*$_msgApp? ?$_msgs(?: (?:out|anymore|any more|by yourself).*)?\$').hasMatch(l)) return act({'do': 'aloud', 'when': 'off'});
    final auto = RegExp('^(?:always )?(?:read|say|announce)(?: me)?(?: out)? (?:my |the |all |every |new |incoming )*($_msgApp)? ?$_msgs(?: from ([a-z][a-z .\'-]{0,30}?))?(?: out(?: loud)?| aloud| to me)?,? (?:when(?:ever)?|as|every time|each time|once|the moment) (?:they|it|one|i|a|new|messages?)\\b.*\$').firstMatch(l);
    if (auto != null) return act({'do': 'aloud', 'when': RegExp(r'ear ?(?:buds?|phones?)|airpods?|airbuds?|headphones?').hasMatch(l) ? 'earbuds' : 'always', 'app': app(auto[1]), 'from': auto[2] == null ? '' : name(auto[2]!)});

    // Back in one chat.
    final on = '(?: (?:on|in|from) ($_msgApp))?';
    final chat = RegExp('^read(?: me)?(?: back)? (?:my |the |our )?(?:(?:previous|old|older|past|whole|last|recent|latest) )?($_msgApp)? ?(?:chats?|conversations?|convo|thread) (?:with|from|between me and) ([a-z][a-z .\'-]{0,30}?)$on\$').firstMatch(l) ??
        RegExp('^read(?: me)?(?: back)? (?:my |the )?(?:previous|old|older|past|earlier) ($_msgApp)? ?(?:messages?|texts?) (?:from|with|by|of) ([a-z][a-z .\'-]{0,30}?)$on\$').firstMatch(l);
    if (chat != null) return act({'do': 'chat', 'from': name(chat[2]!), 'app': app(chat[1] ?? chat[3])});
    final theirs = RegExp('^read(?: me)? (?!my |the |all |new )([a-z][a-z .-]{0,30}?)[\'’]s? (previous|old|past|earlier|last|latest|new|recent)? ?($_msgApp)? ?(?:messages?|texts?|e-?mails?|chat)$on\$').firstMatch(l);
    if (theirs != null) {
      return act({'do': RegExp(r'previous|old|past|earlier').hasMatch(theirs[2] ?? '') || l.contains('chat') ? 'chat' : 'read', 'from': name(theirs[1]!), 'app': app(theirs[3] ?? theirs[4])});
    }

    // What came in.
    final read = RegExp('^(?:read|check|show|tell)(?: me)?(?: out)? (?:my |the |all |any )*(?:(latest|last|new|newest|recent|unread) )?(?:(\\d{1,2}|two|three|five|ten) )?($_msgApp)? ?$_msgs(?: from ([a-z][a-z .\'-]{0,30}?))?$on\$').firstMatch(l);
    if (read != null) {
      const n = {'two': 2, 'three': 3, 'five': 5, 'ten': 10};
      final mail = app(read[3] ?? read[5]), who = read[4] ?? '', isApp = RegExp('^$_msgApp\$').hasMatch(who);
      return act({
        'from': who.isEmpty || isApp ? '' : name(who),
        'app': mail.isNotEmpty ? mail : isApp ? app(who) : RegExp('mail').hasMatch(l) ? 'gmail' : '',
        if (const {'new', 'unread'}.contains(read[1])) 'new': true,
        if (read[2] != null) 'count': n[read[2]] ?? int.parse(read[2]!)
        // "My last message" is one, "my last messages" are a few.
        else if (const {'last', 'latest', 'newest'}.contains(read[1]) && RegExp(r'\b(?:message|text|e-?mail|g?mail|dm)\b').hasMatch(l)) 'count': 1,
      });
    }
    final any = RegExp('^(?:do i have|have i got|did i get|are there|is there|got) (?:any )?(?:new |unread )?($_msgApp)? ?$_msgs(?: from ([a-z][a-z .\'-]{0,30}?))?$on\$').firstMatch(l);
    if (any != null) return act({'new': any[2] == null, 'app': app(any[1] ?? any[3]).isEmpty && l.contains('mail') ? 'gmail' : app(any[1] ?? any[3]), 'from': any[2] == null ? '' : name(any[2]!)});
    final said = RegExp('^what (?:did|has) (?!i |you |we |they |he |she |it |hes )([a-z][a-z .\'-]{0,30}?) (?:just )?(?:say|said|text|texted|write|written|send|sent|message|messaged)(?: me)?$on\$').firstMatch(l);
    if (said != null) return act({'from': name(said[1]!), 'app': app(said[2])});
    if (RegExp(r'^(?:who (?:texted|messaged|wrote(?: to)?|emailed) me|what did i miss)$').hasMatch(l)) return act({'new': true});
    return null;
  }

  static String? _site(String words) => HesEngine.siteOf(words
      .trim()
      .replaceFirst(RegExp(r'^(?:(?:the|my|this) )?(?:(?:web ?site|site|web ?page|page) )?'), '')
      .replaceFirst(RegExp(r' (?:web ?site|site|page)$'), '')
      .replaceFirst(RegExp(r'[.!?]+$'), ''));

  /// Could be the name of one app, and nothing more.
  static bool _appish(String app) =>
      app.isNotEmpty && app.split(' ').length <= 4 && !RegExp(r"^(?:my|a|an|this|that|it|his|her|their|up|all|phone|screen|door)\b|\b(?:and|then|to|for|with|so|if|when|number|account|until|except)\b| s ").hasMatch(app);

  static String _typed(String raw, String lower) {
    final i = raw.toLowerCase().indexOf(lower);
    return (i < 0 ? lower : raw.substring(i, i + lower.length)).trim();
  }

  static String _title(String app) => app.isEmpty ? app : app[0].toUpperCase() + app.substring(1);

  /// The words of [lower] as the player typed them (keeps "Shadow Monarch" capitalised); title-cased if typed in lower case.
  static String _words(String raw, String lower) {
    final i = raw.toLowerCase().indexOf(lower);
    final w = (i < 0 ? lower : raw.substring(i, i + lower.length)).trim().replaceAll(RegExp(r'[.!]+$'), '');
    if (w != w.toLowerCase()) return w;
    return w.split(RegExp(r'\s+')).map(_title).join(' ');
  }
}
