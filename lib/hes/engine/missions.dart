import 'dart:math';

/// One big goal HES works on over days, one step at a time.
class Mission {
  final Map<String, dynamic> m;
  Mission(this.m);
  String get id => '${m['id']}';
  String get goal => '${m['goal']}';
  String get status => '${m['status']}'; // going | waiting | done | stopped
  String get question => '${m['question'] ?? ''}';
  int get every => (m['every'] as num?)?.toInt() ?? 360;
  int get last => (m['last'] as num?)?.toInt() ?? 0;
  int get runs => (m['runs'] as num?)?.toInt() ?? 0;
  int get fails => (m['fails'] as num?)?.toInt() ?? 0;
  List<Map<String, dynamic>> get steps => [for (final x in (m['steps'] is List ? m['steps'] as List : const [])) if (x is Map) x.cast<String, dynamic>()];
  List<String> get log => [for (final x in (m['log'] is List ? m['log'] as List : const [])) '$x'];
  int get done => steps.where((s) => s['done'] == true).length;
  Map<String, dynamic>? get next => steps.where((s) => s['done'] != true).firstOrNull;
}

/// MISSIONS: "get my driver's licence", "grow Agentsar to 10 clients". HES splits it into steps, does the ones it can
/// (research, writing, reminders, phone work), and asks for the ones only the player can do. `state.ext['missions']`.
class Missions {
  final Map<String, dynamic> ext;
  Missions(this.ext);
  static const max = 8, maxRuns = 200, maxFails = 4;

  List<Mission> get all => [for (final x in (ext['missions'] is List ? ext['missions'] as List : const [])) if (x is Map) Mission(x.cast<String, dynamic>())];
  void _save(List<Mission> l) => ext['missions'] = [for (final x in l) x.m];
  Mission? byId(String id) => all.where((x) => x.id == id).firstOrNull;
  Mission? find(String q) {
    final t = q.trim().toLowerCase(), open = all.where((x) => x.status == 'going' || x.status == 'waiting').toList();
    if (t.isEmpty) return open.length == 1 ? open.single : null;
    return byId(q) ?? all.where((x) => x.goal.toLowerCase().contains(t)).firstOrNull;
  }

  Mission add(String goal, {int every = 360, required int now}) {
    if (goal.trim().isEmpty) throw ArgumentError('What is the mission?');
    if (all.where((x) => x.status != 'done' && x.status != 'stopped').length >= max) throw ArgumentError('$max missions are running. Finish or stop one first.');
    final x = Mission({'id': 'm${now.toRadixString(36)}${Random().nextInt(1296).toRadixString(36)}', 'goal': goal.trim(), 'status': 'going', 'steps': [], 'log': [], 'every': every.clamp(30, 10080), 'at': now, 'last': 0});
    _save([...all, x]);
    return x;
  }

  void change(String id, Map<String, dynamic> by) => _save([for (final x in all) x.id == id ? Mission({...x.m, ...by}) : x]);
  void remove(String id) => _save(all.where((x) => x.id != id).toList());

  void setSteps(String id, List<Object?> raw) {
    final old = byId(id)?.steps.where((s) => s['done'] == true).toList() ?? const [];
    final next = [
      for (final s in raw.take(20))
        if (s is Map && '${s['do'] ?? ''}'.trim().isNotEmpty) {'do': _cut('${s['do']}', 240), 'who': s['who'] == 'you' ? 'you' : 'hes'} else if (s is String && s.trim().isNotEmpty) {'do': _cut(s, 240), 'who': 'hes'},
    ];
    if (next.isNotEmpty) change(id, {'steps': [...old, ...next]});
  }

  static String _cut(String t, int n) => t.length > n ? t.substring(0, n) : t;

  /// What came out of a run.
  void note(String id, String what, int now, {bool stepDone = false, bool failed = false}) {
    final x = byId(id);
    if (x == null) return;
    var first = true;
    final steps = [
      for (final s in x.steps)
        if (stepDone && first && s['done'] != true) () {
          first = false;
          return {...s, 'done': true, 'result': _cut(what, 400), 'at': now};
        }() else s,
    ];
    final log = [...x.log, _cut(what, 400)], fails = failed ? x.fails + 1 : 0;
    final over = steps.isNotEmpty && steps.every((s) => s['done'] == true);
    change(id, {
      'steps': steps,
      'log': log.length > 40 ? log.sublist(log.length - 40) : log,
      'last': now,
      'runs': x.runs + 1,
      'fails': fails,
      if (over) 'status': 'done' else if (fails >= maxFails) ...{'status': 'waiting', 'question': 'I tried this step $fails times and it did not work: "${steps.firstWhere((s) => s['done'] != true, orElse: () => {'do': x.goal})['do']}". How should I go on?'} else if (x.runs + 1 >= maxRuns) ...{'status': 'waiting', 'question': 'I have worked on this $maxRuns times. Should I keep going?'},
    });
  }

  void ask(String id, String question, int now) => change(id, {'status': 'waiting', 'question': _cut(question, 300), 'last': now});

  /// The player answered or did their part.
  void answer(String id, String said, int now) {
    final x = byId(id);
    if (x == null) return;
    change(id, {'status': 'going', 'question': '', 'fails': 0, 'last': 0, 'log': [...x.log, 'They said: ${_cut(said, 300)}']});
  }

  /// The next mission to work on, or null. One at a time, longest waiting first.
  Mission? due(int now) => (all.where((x) => x.status == 'going' && now - x.last >= x.every * 60000).toList()..sort((a, b) => a.last.compareTo(b.last))).firstOrNull;

  String brief() {
    final l = all.where((x) => x.status == 'going' || x.status == 'waiting').toList();
    if (l.isEmpty) return '';
    return 'MISSIONS: ${l.map((x) => '${x.goal} (${x.done}/${x.steps.length}${x.status == 'waiting' ? ', WAITS FOR THEM: ${x.question}' : x.next == null ? '' : ', next: ${x.next!['do']}'})').join(' | ')}';
  }
}
