import 'dart:convert';

import '../../assimilis/links/hermes_link.dart';

/// PHONE-TO-LAPTOP JOBS: "render this in Carmic", "use my laptop's Claude Code to fix the site". HES puts a card on
/// Assimilis's Delegation Board over Tailscale (non-blocking), checks it every minute, and pings when it is done.
/// The laptop's own Claude Code / Antigravity / Codex run there, signed in by the owner on the laptop.
class LaptopJobs {
  final Map<String, dynamic> ext;
  LaptopJobs(this.ext);

  static const agents = {'auto', 'coder', 'claude', 'antigravity', 'codex', 'hermes'};

  /// Board calls (replaceable in tests).
  static Future<Map<String, dynamic>> Function(String title, String agent) add = HermesLink.instance.boardAdd;
  static Future<List<Map<String, dynamic>>> Function() board = HermesLink.instance.boardTasks;

  List<Map<String, dynamic>> get jobs {
    final v = ext['laptopJobs'];
    if (v is List) return v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    return [];
  }

  set jobs(List<Map<String, dynamic>> v) => ext['laptopJobs'] = v.length > 40 ? v.sublist(v.length - 40) : v;

  List<Map<String, dynamic>> get open => jobs.where((j) => const {'todo', 'running', 'review'}.contains(j['status'])).toList();

  /// Which laptop agent a request names: "Claude Code" → claude, "Antigravity" → antigravity, "Codex" → codex.
  static String agentFor(String text) {
    final t = text.toLowerCase();
    if (RegExp(r'\bclaude\b').hasMatch(t)) return 'claude';
    if (RegExp(r'\b(antigravity|agy)\b').hasMatch(t)) return 'antigravity';
    if (RegExp(r'\bcodex\b').hasMatch(t)) return 'codex';
    return 'auto';
  }

  Future<String> start(String task, {String agent = 'auto', int? now}) async {
    final t = task.trim();
    if (t.isEmpty) return 'What should the laptop do?';
    final a = agents.contains(agent) ? agent : 'auto';
    final Map<String, dynamic> card;
    try {
      card = await add(t, a);
    } catch (e) {
      return 'The laptop did not take it: ${'$e'.replaceFirst('Exception: ', '')}. Is Assimilis running and linked (Brain settings)?';
    }
    jobs = [
      ...jobs,
      {
        'id': card['id'] ?? '',
        'task': t,
        'agent': card['agent'] ?? a,
        'status': card['status'] ?? 'todo',
        'at': now ?? DateTime.now().millisecondsSinceEpoch,
      }
    ];
    final who = a == 'auto' ? 'the laptop' : 'the laptop\'s ${a == 'claude' ? 'Claude Code' : a[0].toUpperCase() + a.substring(1)}';
    return 'Sent to $who (Assimilis Delegation Board). I will ping you when it is done.';
  }

  /// Checks open jobs against the board. Returns one line per job that finished (done, review or failed).
  Future<List<String>> poll() async {
    if (open.isEmpty) return const [];
    final List<Map<String, dynamic>> cards;
    try {
      cards = await board();
    } catch (_) {
      return const []; // laptop asleep or off Tailscale: try again next minute
    }
    final byId = {for (final c in cards) '${c['id']}': c};
    final done = <String>[];
    final next = <Map<String, dynamic>>[];
    for (final j in jobs) {
      final c = byId['${j['id']}'];
      if (c != null && const {'todo', 'running', 'review'}.contains(j['status'])) {
        final s = '${c['status'] ?? j['status']}';
        if (s != j['status'] && const {'done', 'failed', 'review'}.contains(s)) {
          final summary = '${c['summary'] ?? c['error'] ?? ''}'.trim();
          done.add('${s == 'failed' ? 'Laptop job failed' : 'Laptop job done'}: ${j['task']}'
              '${summary.isEmpty ? '' : ' → ${summary.length > 300 ? '${summary.substring(0, 300)}…' : summary}'}');
        }
        next.add({...j, 'status': s, 'summary': c['summary'] ?? '', 'error': c['error'] ?? ''});
      } else {
        next.add(j);
      }
    }
    jobs = next;
    return done;
  }

  /// Flattens the board's columns into one list of cards.
  static List<Map<String, dynamic>> cardsFrom(String body) {
    final j = jsonDecode(body);
    final cols = j is Map ? j['columns'] : null;
    if (cols is! Map) return const [];
    return [
      for (final col in cols.values)
        if (col is List)
          for (final c in col)
            if (c is Map) c.cast<String, dynamic>()
    ];
  }
}
