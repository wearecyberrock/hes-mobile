import 'dart:convert';

/// One part of a phone job, with what the screen shows when it is done.
class TaskPart {
  final String what, check;
  const TaskPart(this.what, this.check);
}

/// A phone job split into parts before the first tap, so a long job is not lost halfway. The agent works on one part at
/// a time and must name words on the screen that prove it is done.
class TaskPlan {
  List<TaskPart> parts;
  int at = 0;
  int replans = 0;

  /// Ways already tried that did not work, for the next plan.
  final List<String> failed = [];
  TaskPlan(this.parts);

  static const maxParts = 12, maxReplans = 3;

  bool get last => at >= parts.length - 1;
  TaskPart? get now => at < parts.length ? parts[at] : null;

  /// A short single job ("open WhatsApp", "turn on the torch") needs no plan.
  static bool worthIt(String goal) {
    final g = goal.toLowerCase();
    return g.split(RegExp(r'\s+')).length > 9 || RegExp(r'\b(and|then|after|each|every|all|find|compare|until|first)\b|[,;\n]').hasMatch(g);
  }

  static const system = '''
You plan a job on an Android phone for an agent that can tap, type, scroll and open apps. Split it into the FEWEST parts that can each be checked on the screen (1 to 8, at most 12).
Answer ONLY JSON: {"parts":[{"do":"open the chat with Dana in WhatsApp","check":"the chat with Dana is open"}]}
- "do" is a result, not a tap. "check" is what the screen shows when it is done.
- Only what was asked. Never add extras (no liking, following, buying, posting, changing settings that were not asked for).
- Anything that cannot be taken back (send, post, pay, delete) is its own LAST part, after a part that checks the words, person and amount.''';

  static TaskPlan? parse(String raw) {
    final a = raw.indexOf('{'), b = raw.lastIndexOf('}');
    if (a < 0 || b <= a) return null;
    try {
      final j = jsonDecode(raw.substring(a, b + 1));
      final l = j is Map && j['parts'] is List ? j['parts'] as List : const [];
      String cut(Object? v) {
        final t = '${v ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
        return t.length > 200 ? t.substring(0, 200) : t;
      }

      final parts = [
        for (final p in l.take(maxParts))
          if (p is Map && cut(p['do']).isNotEmpty) TaskPart(cut(p['do']), cut(p['check'])) else if (p is String && cut(p).isNotEmpty) TaskPart(cut(p), ''),
      ];
      return parts.isEmpty ? null : TaskPlan(parts);
    } catch (_) {
      return null;
    }
  }

  /// The parts that are left get a new way in. Finished parts stay finished.
  void retry(TaskPlan next) {
    parts = [...parts.take(at), ...next.parts].take(maxParts + at).toList();
    replans++;
  }

  String render() => [
        'PLAN (do the part marked NOW; when it is done set "part_done": true and put words you can see on the screen that prove it in "proof"):',
        for (final (i, p) in parts.indexed) '${i < at ? '[done]' : i == at ? '[NOW] ' : '[ ]   '} ${i + 1}. ${p.what}${i == at && p.check.isNotEmpty ? ' (done when: ${p.check})' : ''}',
      ].join('\n');

  /// What was finished and where it stopped, in words for the player.
  String progress() {
    final done = parts.take(at).map((p) => p.what).toList();
    return '${done.isEmpty ? 'I did not get past the first part' : 'Done: ${done.join('; ')}'}. ${now == null ? '' : 'Stopped at: ${now!.what}.'}';
  }

  static final _norm = RegExp(r'[^a-z0-9]+');

  /// Whether the words the agent gives as proof are really on the screen.
  static bool proven(String proof, String screen) {
    final p = proof.toLowerCase().replaceAll(_norm, ' ').trim();
    if (p.isEmpty) return false;
    final s = ' ${screen.toLowerCase().replaceAll(_norm, ' ')} ';
    if (s.contains(p)) return true;
    final words = p.split(' ').where((w) => w.length > 2).toList();
    return words.isNotEmpty && words.where((w) => s.contains(' $w ')).length / words.length >= 0.7;
  }

  static final _final = RegExp(r'^\W*(send|post|share|publish|submit|upload|tweet|reply|comment|pay|buy|order|place order|checkout|confirm|book|transfer|delete|remove|unsubscribe|call|enviar)\b', caseSensitive: false);

  /// A tap that may have reached someone or cannot be taken back. After one, a stuck job is looked at, never redone.
  static bool isFinal(String label) => _final.hasMatch(label.trim());

  /// Safe to repeat without looking: the saved way types only words that are in this job.
  static bool sameWords(Iterable<String> typed, String goal) {
    final g = goal.toLowerCase();
    return typed.every((t) => t.trim().isEmpty || g.contains(t.trim().toLowerCase()));
  }
}

/// What the last job left behind, so "keep going" can carry on and lessons can be kept.
class TaskReport {
  final String goal, app;
  final bool ok, sent;
  final int steps, replans;
  final String left, trouble, worked;
  const TaskReport(this.goal, {this.app = '', this.ok = false, this.sent = false, this.steps = 0, this.replans = 0, this.left = '', this.trouble = '', this.worked = ''});
}
