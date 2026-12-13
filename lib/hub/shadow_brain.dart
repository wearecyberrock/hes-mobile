import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Where a shadow agent thinks.
/// * [core]: the same brain HES's core uses (your Assimilis, ChatGPT login, API key or the on-phone Core), with no
///   setup of its own. This is the default, so a fresh install works as soon as the core works.
/// * [own]: the agent's own model or system, exactly as before (PrivateLM's local/cloud model, PocketStrike's
///   providers, PrivateAgent's API key).
/// * [cli]: one of the owner's agent CLIs in Termux (Claude Code, Gemini CLI, Codex), logged in by the owner, with the
///   HES Android toolkit as its tools (see TermuxCli).
/// Only the model source changes: each agent keeps its own prompts, tools and pipelines.
enum ShadowSource { core, own, cli }

/// One of the three shadow agents, and what it is best at (used to route delegated work).
class ShadowAgent {
  final String id;
  final String name;
  final String best;
  final List<String> words;
  const ShadowAgent(this.id, this.name, this.best, this.words);
}

/// The model source of each shadow agent, delegation between HES and the agents, and the log of who did what.
class ShadowBrain {
  static const privateLM = ShadowAgent('privatelm', 'PrivateLM',
      'private and offline answers on the on-phone model, and image generation', [
    'private', 'privately', 'offline', 'on-device', 'on device', 'local model', 'no internet', 'without internet',
    'image', 'picture', 'photo of', 'draw', 'paint', 'illustration', 'wallpaper', 'secret',
  ]);
  static const pocketStrike = ShadowAgent('pocketstrike', 'PocketStrike',
      'multi-step research and tool work: files, documents, calculations, MCP tools, scheduled jobs', [
    'research', 'file', 'files', 'folder', 'document', 'pdf', 'calculate', 'compute', 'spreadsheet', 'csv',
    'summarize', 'summarise', 'schedule', 'cron', 'every day at', 'mcp', 'tool', 'code', 'script', 'analyze',
    'analyse', 'compare', 'look up', 'find out', 'report',
  ]);
  static const privateAgent = ShadowAgent('privateagent', 'PrivateAgent',
      'doing things on the phone screen: opening apps, tapping, typing, scrolling, changing settings', [
    'open ', 'tap', 'click', 'scroll', 'swipe', 'screen', 'app', 'settings', 'wifi', 'wi-fi', 'bluetooth',
    'whatsapp', 'instagram', 'tiktok', 'youtube', 'play store', 'install', 'navigate', 'turn on', 'turn off',
    'on my phone', 'in the app',
  ]);
  static const agents = [privateLM, pocketStrike, privateAgent];

  /// The HES core brain (set by HesController at start-up). Null only before HES has started.
  static Future<String> Function(String system, List<Map<String, String>> messages)? core;

  /// Runs delegated work on an agent (set by HesController: it knows how to start each agent headless).
  static Future<String> Function(ShadowAgent to, String task, String from)? runner;

  /// Asks an agent CLI in Termux (set by HesController to TermuxCli.run).
  static Future<String> Function(String cli, String system, List<Map<String, String>> messages)? cliRunner;

  static final Map<String, ShadowSource> _src = {};
  static final Map<String, String> _cli = {};
  static const _kLog = 'shadow_delegations';
  static final List<Map<String, dynamic>> log = [];
  static int _depth = 0;

  static String _key(String id) => 'shadow_src_$id';

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    for (final a in agents) {
      final v = p.getString(_key(a.id));
      _src[a.id] = switch (v) { 'own' => ShadowSource.own, 'cli' => ShadowSource.cli, _ => ShadowSource.core };
      _cli[a.id] = p.getString('shadow_cli_${a.id}') ?? 'claude';
    }
    log
      ..clear()
      ..addAll(_decode(p.getString(_kLog)));
  }

  static List<Map<String, dynamic>> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    } catch (_) {
      return const [];
    }
  }

  static ShadowSource sourceOf(String id) => _src[id] ?? ShadowSource.core;

  static Future<void> setSource(String id, ShadowSource s) async {
    _src[id] = s;
    await (await SharedPreferences.getInstance()).setString(_key(id), s.name);
  }

  /// Which CLI an agent uses when its source is [ShadowSource.cli]: claude (default), gemini or codex.
  static String cliOf(String id) => _cli[id] ?? 'claude';

  static Future<void> setCli(String id, String cli) async {
    _cli[id] = cli;
    await (await SharedPreferences.getInstance()).setString('shadow_cli_$id', cli);
  }

  /// True when [id] thinks through HES right now: the core brain, or its agent CLI in Termux. False = its own model.
  static bool usesCore(String id) => switch (sourceOf(id)) {
        ShadowSource.core => core != null,
        ShadowSource.cli => cliRunner != null,
        ShadowSource.own => false,
      };

  /// Think on behalf of [agent] with its own system prompt: through its CLI when its source is CLI, else the core.
  static Future<String> think(String system, List<Map<String, String>> messages, {String? agent}) async {
    final r = cliRunner;
    if (agent != null && sourceOf(agent) == ShadowSource.cli && r != null) return r(cliOf(agent), system, messages);
    final c = core;
    if (c == null) throw StateError('The HES core brain has not started yet.');
    return c(system, messages);
  }

  static ShadowAgent? byId(String? id) {
    final s = (id ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (s.isEmpty || s == 'auto') return null;
    for (final a in agents) {
      if (a.id == s || a.name.toLowerCase() == s) return a;
    }
    if (s.contains('lm') || s.contains('local')) return privateLM;
    if (s.contains('strike') || s.contains('workstation') || s.contains('pocket')) return pocketStrike;
    if (s.contains('phone') || s.contains('agent')) return privateAgent;
    return null;
  }

  /// Pick the agent best at [task]: the one whose strength words match most. PocketStrike on a tie or no match.
  static ShadowAgent route(String task) {
    final t = ' ${task.toLowerCase()} ';
    ShadowAgent best = pocketStrike;
    var top = 0;
    for (final a in agents) {
      final n = a.words.where(t.contains).length;
      if (n > top) {
        top = n;
        best = a;
      }
    }
    return best;
  }

  /// One line per agent for the core's prompt, so it knows who to delegate to.
  static String brief() => agents.map((a) => '- ${a.id}: ${a.best}').join('\n');

  /// Hand [task] to agent [to] (an id, a name or "auto"), from [from] ("core" or an agent id).
  /// Records who handled what. Refuses delegation chains deeper than 2, so agents can't bounce work forever.
  static Future<({ShadowAgent agent, String result, bool ok})> delegate(String task,
      {String? to, String from = 'core'}) async {
    final agent = byId(to) ?? route(task);
    final entry = <String, dynamic>{
      'at': DateTime.now().toIso8601String(),
      'from': from,
      'to': agent.id,
      'task': _cut(task, 200),
    };
    String result;
    var ok = false;
    if (agent.id == from) {
      result = 'An agent cannot delegate to itself.';
    } else if (_depth >= 2) {
      result = 'Too many hand-offs in a row; answer this one yourself.';
    } else if (runner == null) {
      result = 'Delegation is not ready yet (HES has not started).';
    } else {
      _depth++;
      try {
        result = await runner!(agent, task, from);
        ok = true;
      } catch (e) {
        result = 'Failed: ${e.toString().replaceFirst('Exception: ', '')}';
      } finally {
        _depth--;
      }
    }
    entry['ok'] = ok;
    entry['result'] = _cut(result, 300);
    log.insert(0, entry);
    if (log.length > 100) log.removeRange(100, log.length);
    try {
      await (await SharedPreferences.getInstance()).setString(_kLog, jsonEncode(log));
    } catch (_) {}
    return (agent: agent, result: result, ok: ok);
  }

  static String _cut(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';

  /// For tests.
  static void reset() {
    _src.clear();
    _cli.clear();
    cliRunner = null;
    log.clear();
    core = null;
    runner = null;
    _depth = 0;
  }
}
