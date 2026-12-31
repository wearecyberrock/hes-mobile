import 'triggers.dart';

/// SCHEDULED JOBS: something HES does by itself later ("at 5pm text Mom I'm on my way", "every weekday at 6 read me my
/// brief", "tonight at 9 post it"). Kept in `state.ext['jobs']`; Android wakes HES for them (HesJobs.kt).
///
/// The rules:
/// * Only the action types in [kinds] can be scheduled. Security, the Council and money never can.
/// * A job that reaches other people ([outward]) waits as "needs_ok" until the player has seen the exact words and said
///   yes once. After that it goes out by itself at its time. Changing the words asks again.
/// * A job never runs twice for the same time, and one that is too late to make sense is told, not done.
class Job {
  String id, title;

  /// The brain action to run, as JSON ({"type": "send_message", ...}).
  Map<String, dynamic> action;
  int at; // next run (ms)
  List<int> days; // repeats on these weekdays (1 = Mon); empty = once
  String status; // needs_ok | ready | done | failed | missed | off
  int lastRun; // the planned time it last ran for
  String result;
  int runs;
  int? wentAt;

  /// Waits for this instead of a time (engine/triggers.dart); [at] stays 0 until it happens. [always] = every time.
  Map<String, dynamic>? when;
  bool always;

  Job({required this.id, required this.title, required this.action, required this.at, this.days = const [], this.status = 'ready', this.lastRun = 0, this.result = '', this.runs = 0, this.wentAt, this.when, this.always = false});

  String get type => '${action['type'] ?? ''}';
  bool get open => status == 'ready' || status == 'needs_ok';

  Map<String, dynamic> toJson() => {
        'id': id, 'title': title, 'action': action, 'at': at, if (days.isNotEmpty) 'days': days, 'status': status, //
        if (lastRun > 0) 'lastRun': lastRun, if (result.isNotEmpty) 'result': result, if (runs > 0) 'runs': runs, if (wentAt != null) 'wentAt': wentAt, 'when': ?when, if (always) 'always': true,
      };

  factory Job.fromJson(Map j) => Job(
        id: '${j['id']}',
        title: '${j['title'] ?? 'Job'}',
        action: j['action'] is Map ? (j['action'] as Map).cast<String, dynamic>() : {},
        at: (j['at'] as num?)?.toInt() ?? 0,
        days: [for (final d in (j['days'] is List ? j['days'] as List : const [])) if (d is num && d >= 1 && d <= 7) d.toInt()],
        status: '${j['status'] ?? 'ready'}',
        lastRun: (j['lastRun'] as num?)?.toInt() ?? 0,
        result: '${j['result'] ?? ''}',
        runs: (j['runs'] as num?)?.toInt() ?? 0,
        wentAt: (j['wentAt'] as num?)?.toInt(),
        when: j['when'] is Map ? (j['when'] as Map).cast<String, dynamic>() : null,
        always: j['always'] == true,
      );
}

class Jobs {
  final Map<String, dynamic> ext;
  Jobs(this.ext);

  static const max = 60;

  /// What can be done later, and what reaches other people or changes something outside HES.
  static const kinds = {
    'send_message', 'voice_note', 'send_media', 'post', 'phone_task', 'run_script', 'tool', 'open_app', 'close_app', 'brief', 'stats', 'costs', //
    'set_phone_setting', 'research', 'laptop', 'quest', 'show_overlay', 'alert', 'plan', 'cloud', 'watch_haptic', 'mission', 'report',
  };
  static const outward = {'send_message', 'voice_note', 'send_media', 'post', 'phone_task', 'run_script', 'tool', 'laptop'};

  /// How late a job may still run. A text sent hours late says the wrong thing.
  static Duration grace(String type) => outward.contains(type) ? const Duration(minutes: 45) : const Duration(hours: 6);

  List<Job> get all => [
        for (final j in (ext['jobs'] is List ? ext['jobs'] as List : const []))
          if (j is Map) Job.fromJson(j),
      ];
  void _save(List<Job> l) => ext['jobs'] = [for (final j in l) j.toJson()];

  Job? byId(String id) => all.where((j) => j.id == id).firstOrNull;
  Job? find(String q) {
    final t = q.trim().toLowerCase();
    if (t.isEmpty) return null;
    return all.where((j) => j.id == t).firstOrNull ?? all.where((j) => j.open && j.title.toLowerCase().contains(t)).firstOrNull;
  }

  List<Job> get upcoming => all.where((j) => j.open).toList()..sort((a, b) => a.at.compareTo(b.at));

  void put(Job job) {
    final l = all;
    final i = l.indexWhere((x) => x.id == job.id);
    i < 0 ? l.add(job) : l[i] = job;
    _save(l);
  }

  bool remove(String id) {
    final l = all, n = l.length;
    l.removeWhere((j) => j.id == id);
    _save(l);
    return l.length < n;
  }

  /// A plain sentence for what a job does, with the exact words that will go out.
  static String describe(Map action) {
    String s(String k) => '${action[k] ?? ''}'.trim();
    return switch ('${action['type']}') {
      'send_message' => 'Send ${s('to')} on ${s('app').isEmpty ? 'WhatsApp' : s('app')}: "${s('text')}"',
      'voice_note' => 'Send ${s('to')} a voice note saying "${s('text')}"',
      'send_media' => 'Send ${s('to')} a file${s('caption').isEmpty ? '' : ' with "${s('caption')}"'}',
      'post' => 'Post on ${s('app')}${s('caption').isEmpty ? '' : ': "${s('caption')}"'}',
      'phone_task' => 'Do this on the phone: ${s('goal')}',
      'laptop' => 'Hand this to the laptop: ${s('task').isEmpty ? s('goal') : s('task')}',
      'run_script' => 'Run the script "${s('name').isEmpty ? s('id') : s('name')}"',
      'tool' => 'Run ${s('slug').toLowerCase().replaceAll('_', ' ')} ${action['args'] ?? ''}'.trim(),
      'brief' => 'Give you your brief',
      'research' => 'Research: ${s('topic').isEmpty ? s('query') : s('topic')}',
      'open_app' => 'Open ${s('app')}',
      'close_app' => 'Close ${s('app')}',
      'set_phone_setting' => 'Set ${s('setting')} to ${s('value')}',
      'quest' => 'Give you the quest "${s('title')}"',
      final t => t.replaceAll('_', ' '),
    };
  }

  /// Adds a job. Throws [ArgumentError] with a plain reason when it cannot be one.
  Job add(Map<String, dynamic> action, DateTime at, {List<int> days = const [], String title = '', bool approved = false, Map<String, dynamic>? when, bool always = false, required DateTime now}) {
    final type = '${action['type'] ?? ''}';
    if (!kinds.contains(type)) throw ArgumentError('I cannot schedule "$type".');
    if (type == 'send_message' && ('${action['to'] ?? ''}'.trim().isEmpty || '${action['text'] ?? ''}'.trim().isEmpty)) throw ArgumentError('Who should get it, and what should it say?');
    if (all.where((j) => j.open).length >= max) throw ArgumentError('There are already $max jobs waiting. Remove some on the Plan page.');
    var due = at;
    if (when != null) {
      due = DateTime.fromMillisecondsSinceEpoch(0);
    } else if (!due.isAfter(now.subtract(const Duration(minutes: 1)))) {
      if (days.isEmpty) throw ArgumentError('That time has passed.');
      due = nextOn(at, days, now)!;
    } else if (days.isNotEmpty && !days.contains(due.weekday)) {
      due = nextOn(at, days, now) ?? due;
    }
    final said = describe(action);
    final job = Job(
      id: 'job-${now.microsecondsSinceEpoch}',
      title: title.trim().isEmpty ? (said.length > 90 ? '${said.substring(0, 90)}…' : said) : title.trim(),
      action: action,
      at: due.millisecondsSinceEpoch,
      days: when == null ? days : const [],
      when: when,
      always: when != null && always,
      status: outward.contains(type) && !approved ? 'needs_ok' : 'ready',
    );
    put(job);
    _trim();
    return job;
  }

  void approve(String id) {
    final j = byId(id);
    if (j == null || j.status != 'needs_ok') return;
    put(j..status = 'ready');
  }

  /// The next time at [at]'s clock time on one of [days], after [now].
  static DateTime? nextOn(DateTime at, List<int> days, DateTime now) {
    for (var i = 0; i < 8; i++) {
      final d = DateTime(now.year, now.month, now.day + i, at.hour, at.minute);
      if (d.isAfter(now) && days.contains(d.weekday)) return d;
    }
    return null;
  }

  /// Jobs to run now, and the ones that are too late (or never got their yes): those move on without being done.
  ({List<Job> run, List<Job> missed}) due(DateTime now) {
    final ms = now.millisecondsSinceEpoch;
    final run = <Job>[], missed = <Job>[];
    for (final j in all) {
      if (!j.open || j.at <= 0 || j.at > ms || j.lastRun == j.at) continue;
      final late = ms - j.at > grace(j.type).inMilliseconds;
      if (late || j.status == 'needs_ok') {
        if (!late) continue; // still time to say yes
        missed.add(j);
      } else {
        run.add(j);
      }
    }
    return (run: run, missed: missed);
  }

  /// What [id] waited for happened at [at]: it is due now.
  void happened(String id, int at) {
    final j = byId(id);
    if (j != null && j.when != null && j.open) put(j..at = at);
  }

  /// Marks the run for its planned time before it starts, so a crash or a second tick can never do it twice.
  void start(String id) {
    final j = byId(id);
    if (j != null) put(j..lastRun = j.at);
  }

  /// Puts the outcome down and moves a repeating job to its next day.
  void finish(String id, String result, {required bool ok, required DateTime now, bool missed = false}) {
    final j = byId(id);
    if (j == null) return;
    j
      ..result = result.length > 300 ? result.substring(0, 300) : result
      ..lastRun = j.at;
    if (!missed) {
      j
        ..runs += 1
        ..wentAt = now.millisecondsSinceEpoch;
    }
    final next = j.days.isEmpty ? null : nextOn(DateTime.fromMillisecondsSinceEpoch(j.at), j.days, now);
    if (j.when != null && j.always) {
      j.at = 0; // back to waiting for the next time it happens
    } else if (next != null) {
      j.at = next.millisecondsSinceEpoch; // it keeps its yes: the same words, every time
    } else {
      j.status = missed ? 'missed' : (ok ? 'done' : 'failed');
    }
    put(j);
  }

  /// Runs it again in a few minutes (the phone was locked and the app needs the screen).
  void later(String id, int minutes, DateTime now) {
    final j = byId(id);
    if (j == null) return;
    put(j..at = now.add(Duration(minutes: minutes)).millisecondsSinceEpoch);
  }

  void _trim() {
    final l = all, closed = l.where((j) => !j.open).toList();
    if (closed.length <= 40) return;
    final drop = closed.take(closed.length - 40).map((j) => j.id).toSet();
    _save(l.where((j) => !drop.contains(j.id)).toList());
  }

  String brief(DateTime now) {
    final l = upcoming.take(8).toList();
    if (l.isEmpty) return '';
    return 'SCHEDULED: ${l.map((j) => '${j.id} ${j.when != null ? Trigger.label(j.when) : DateTime.fromMillisecondsSinceEpoch(j.at).toString().substring(0, 16)}${j.days.isEmpty ? '' : ' repeats ${j.days.join(',')}'}: ${j.title}${j.status == 'needs_ok' ? ' (waits for their yes)' : ''}').join(' | ')}';
  }
}
