part of '../hes_controller.dart';

/// Whole jobs for an agent CLI in HES's own Linux: "in the terminal, build me …".
extension HesTerminalGlue on HesController {
  TerminalJobs get terminal => TerminalJobs(state.ext);

  Future<String?> _runTerminal(BrainAction a) async {
    if (a.type != 'terminal') return _runDevices(a);
    final t = terminal, run = t.running;
    switch (a.str('do', 'run').toLowerCase()) {
      case 'stop':
        if (run == null) return 'Nothing is running in the terminal.';
        await BuiltinLinux.stopJob();
        return 'I told it to stop.';
      case 'status' || 'list':
        final l = t.all.reversed.take(6);
        return l.isEmpty ? 'No terminal jobs yet.' : l.map((j) => '• ${j['task']}: ${j['status']}${j['result'] == null ? '' : '. ${'${j['result']}'.split('\n').first}'}').join('\n');
      case 'pack':
        final p = LinuxPacks.byId(a.str('pack', a.str('id')));
        if (p == null) return 'I have these packs: ${LinuxPacks.all.map((p) => '${p.id} (${p.what})').join('; ')}.';
        if (!await askYes('Install "${p.name}"?', '${p.what}. It downloads about ${p.mb} MB into my own Linux.', yes: 'INSTALL')) return 'Not installed.';
        unawaited(BuiltinLinux.installPack(p.id).then(_terminalSays, onError: (Object err) => _terminalSays(HesController._plainError(err))));
        return 'Installing ${p.name}. I tell you when it is in.';
    }
    if (run != null) return 'The terminal is busy with "${run['task']}". Say "stop the terminal job" to end it.';
    final task = a.str('task', a.str('goal')).trim();
    if (task.isEmpty) return 'What should they do in the terminal?';
    if (!await BuiltinLinux.baseReady()) return 'My Linux is not set up yet: System → Built-in Linux → SET UP.';
    final have = await BuiltinLinux.installed(), want = a.str('cli').toLowerCase();
    final cli = have[want] == true ? want : [await HesBrain.instance.cli, 'claude', 'agy', 'codex', 'gemini'].where((c) => have[c] == true).firstOrNull;
    if (cli == null) return 'No agent CLI is installed yet: System → Built-in Linux.';
    final folder = TerminalJobs.folder(a.str('in').isEmpty ? task : a.str('in'));
    if (!await askYes('Give this to ${HesBrain.brainClis[cli]}?', '$task\n\nIt works by itself in my own Linux (folder "$folder") for up to an hour: it can run commands, write files there and use the internet.', yes: 'START')) return 'Not started.';
    final j = t.start(task, cli, folder: folder, now: _ms);
    e.event('system', 'Terminal job: $task', meta: {'cli': cli});
    changed();
    unawaited(_terminalJob(j));
    return 'Started. ${HesBrain.brainClis[cli]} works on it. I tell you when it is done.';
  }

  Future<void> _terminalJob(Map<String, dynamic> j) async {
    String said, status;
    try {
      said = await BuiltinLinux.job('${j['cli']}', '${j['task']}', '${j['folder']}');
      status = 'done';
    } catch (err) {
      said = HesController._plainError(err);
      status = said.contains('Stopped') ? 'stopped' : 'failed';
    }
    terminal.finish('${j['id']}', status, said, _ms);
    final files = status == 'done' ? await BuiltinLinux.jobFiles('${j['folder']}').catchError((_) => <File>[]) : const <File>[];
    _terminalSays('${status == 'done' ? 'The terminal job is done' : status == 'stopped' ? 'The terminal job was stopped' : 'The terminal job did not work'}: ${j['task']}\n$said'
        '${files.isEmpty ? '' : '\n\nFiles: ${files.take(8).map((f) => f.path.split('/').last).join(', ')}. See System → Built-in Linux.'}');
    unawaited(nudge('terminal', status == 'done' ? 'Terminal job done' : 'Terminal job $status', '${j['task']}', urgent: true));
  }

  void _terminalSays(String text) {
    chat.add(ChatLine(false, text.length > 3000 ? '${text.substring(0, 3000)}…' : text, source: 'terminal'));
    announce([SystemNotice('TERMINAL', 'BUILT-IN LINUX', text.split('\n').first, NoticeLevel.info)], speak: false);
    changed();
  }

  // ── What popups and jobs may wait for that only HES itself can notice ──

  /// Every minute: something in the calendar that is about to start, and the first time they show up today.
  Future<void> triggerTick() async {
    final day = '${(state.ext['homeDay'] as Map?)?['day'] ?? ''}';
    if (day.isNotEmpty && state.ext['wakeFired'] != day) {
      if (state.ext['wakeFired'] != null) unawaited(HesNative.fireTrigger('wake')); // not on the day HES was installed
      state.ext['wakeFired'] = day;
    }
    final waits = [...popups.map((p) => p['when']), ...Jobs(state.ext).upcoming.map((j) => j.when)].whereType<Map>().where((w) => w['kind'] == 'event');
    if (waits.isEmpty) return;
    final now = DateTime.now(), told = {...((state.ext['eventFired'] as Map?) ?? const {})}..removeWhere((_, v) => (v as num) < _ms - 86400000);
    final cal = await HesNative.calendarRange(now, now.add(const Duration(hours: 13)));
    for (final before in waits.map((w) => (w['before'] as num?)?.toInt() ?? 15).toSet()) {
      for (final x in cal) {
        final left = ((x['start'] as num? ?? 0) - _ms) / 60000, key = '${x['id']}:${x['start']}:$before';
        if (x['allDay'] == true || left <= 0 || left > before || told.containsKey(key)) continue;
        told[key] = _ms;
        await HesNative.fireTrigger('event', {'event': '${x['title'] ?? ''}', 'before': '$before'});
      }
    }
    state.ext['eventFired'] = told;
  }
}
