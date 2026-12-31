part of '../hes_controller.dart';

/// People, decisions, letters from past them, and HES's memory in Google Drive.
extension HesLifeGlue on HesController {
  LifeBook get life => LifeBook(state.ext);

  Future<String?> _runLife(BrainAction a) async {
    final now = DateTime.now(), ms = now.millisecondsSinceEpoch, l = life;
    try {
      switch (a.type) {
        case 'person':
          final name = a.str('name', a.str('who')), p = l.person(name);
          switch (a.str('do', a.str('text').isEmpty ? 'add' : 'note')) {
            case 'list':
              return l.people.isEmpty ? 'I keep nobody yet. Tell me who matters to you.' : l.people.map((p) => '• ${l.about(p, now)}').join('\n');
            case 'remove':
              if (p == null) return 'I do not keep "$name".';
              l.drop('people', '${p['id']}');
              changed();
              return 'I took ${p['name']} out.';
            case 'talked':
              final ok = l.touch(name, ms);
              changed();
              return ok ? 'Good. I count from today.' : 'I do not keep "$name" yet.';
            case 'kept':
              final w = ((p?['promises'] as List?) ?? const []).whereType<Map>().where((w) => a.str('text').isEmpty || '${w['t']}'.toLowerCase().contains(a.str('text').toLowerCase())).firstOrNull;
              if (p == null || w == null) return 'I have no such promise.';
              l.kept('${p['id']}', '${w['id']}');
              changed();
              return 'Kept: ${w['t']}';
            case 'note':
              l.note('${(p ?? l.keep(name, now: ms))['id']}', a.str('text'), ms);
              changed();
              return 'I will remember that about ${p?['name'] ?? name}.';
            case 'promise':
              final by = DateTime.tryParse(a.str('by'));
              if (a.str('text').isEmpty) return 'What did you promise?';
              l.promise('${(p ?? l.keep(name, now: ms))['id']}', a.str('text'), by?.millisecondsSinceEpoch, ms);
              changed();
              return 'I hold you to it: ${a.str('text')} (${p?['name'] ?? name}${by == null ? '' : ', ${HesController._when(by)}'}).';
          }
          final x = l.keep(name, who: a.str('who'), born: a.str('born'), every: int.tryParse(a.str('every')), like: a.str('like'), now: ms);
          if (a.str('text').isNotEmpty) l.note('${x['id']}', a.str('text'), ms);
          changed();
          return '${p == null ? 'I keep' : 'Changed'}: ${l.about(l.person('${x['name']}')!, now)}.';
        case 'decision':
          final had = l.decision(a.str('id', a.str('what')));
          switch (a.str('do', 'keep')) {
            case 'list':
              return l.decisions.isEmpty ? 'No decisions kept yet.' : '${l.decisions.reversed.take(12).map((d) => '• ${LifeBook.decisionLine(d)}').join('\n')}\n${l.record}';
            case 'remove':
              if (had == null) return 'I have no such decision.';
              l.drop('decisions', '${had['id']}');
              changed();
              return 'Taken out: ${had['what']}';
            case 'judge':
              if (had == null) return 'Which decision?';
              l.judge('${had['id']}', a.str('result', 'mixed'), lesson: a.str('lesson'), now: ms);
              changed();
              return 'Kept. ${l.record}'.trim();
          }
          final days = int.tryParse(a.str('days')) ?? 30;
          l.decide(a.str('what'), why: a.str('why'), expect: a.str('expect'), instead: a.str('instead'), days: days, private: a.args['private'] == true, now: ms);
          changed();
          return 'Decision kept. In $days days I ask if it was right.';
        case 'letter':
          l.write(a.str('text'), a.str('when', 'bad_day'), now: ms);
          changed();
          return switch (a.str('when', 'bad_day')) { 'bad_day' => 'Kept. You get it back on a bad day.', 'rank_up' => 'Kept. You get it when you rank up.', final d => 'Kept. You get it on $d.' };
        case 'cloud_memory':
          switch (a.str('do', 'now')) {
            case 'on':
              if (a.str('folder').isNotEmpty) await DriveMemory.useFolder(a.str('folder'));
              state.ext['cloudOn'] = true;
              changed();
            case 'off':
              state.ext['cloudOn'] = false;
              changed();
              return 'I stop writing to Drive. What is there stays there.';
            case 'inbox':
              SelfView.open(const LifeView(tab: 3));
              return agentNotes.isEmpty ? 'No agent left a note.' : '${agentNotes.length} notes from agents are waiting for you.';
          }
          return await cloudSync(force: true);
      }
    } on ArgumentError catch (err) {
      return '${err.message}';
    }
    return _runTerminal(a);
  }

  // ── The Drive memory ──

  bool cloudHas(String topic) => !((state.ext['cloudSkip'] as List?) ?? const []).contains(topic);
  void cloudSet(String topic, bool on) {
    state.ext['cloudSkip'] = {...((state.ext['cloudSkip'] as List?) ?? const []).map((x) => '$x').where((x) => x != topic), if (!on) topic}.toList();
    changed();
  }

  static final _secretWords = RegExp(r'\b(?:sk|ak|ck|pk|ghp|gho|xox[bp])[-_][A-Za-z0-9_-]{12,}|AIza[A-Za-z0-9_-]{20,}|-----BEGIN|\bpassword\b|\bpasscode\b|\bpin (?:is|code)\b', caseSensitive: false);
  static final _bodyWords = RegExp(r'\b(?:sleep|slept|heart|weight|weigh|body|kg|lbs|height|medic\w*|sick|injur\w*|health)\b', caseSensitive: false);

  /// Every topic as it would be written now. No line with a password, a key, a card number or a body fact gets in.
  Future<Map<String, String>> cloudPages() async {
    final l = life, ms = Missions(state.ext).all.where((m) => m.status == 'going' || m.status == 'waiting').toList();
    const open = {'goal', 'habit', 'preference', 'rule', 'lesson', 'identity', 'general'};
    String clean(Iterable<String> lines) => lines.where((x) => !_secretWords.hasMatch(x) && !_bodyWords.hasMatch(x) && !ScreenMemory.sensitive.hasMatch(x)).join('\n');
    String list(String head, Iterable<String> x) => x.isEmpty ? '' : '# $head\n\n${clean(x.map((y) => '- ${y.replaceAll('\n', ' ')}'))}\n';
    final pages = {
      if (cloudHas('today')) 'today': list('Today', _todayLines()),
      if (cloudHas('goals')) 'goals': list('Goals', [if (state.profile.aim.isNotEmpty) 'AIM: ${state.profile.aim}', for (final m in ms) 'MISSION: ${m.goal} (${m.done} of ${m.steps.length} steps done)', for (final q in state.quests.where((q) => !q.completed).take(30)) 'QUEST: ${q.title}']),
      if (cloudHas('people')) 'people': list('People', [for (final p in l.people) '${p['name']}${p['who'] == null ? '' : ', ${p['who']}'}${p['born'] == null ? '' : ', birthday ${p['born']} (month-day)'}']),
      if (cloudHas('decisions')) 'decisions': list('Decisions', [for (final d in l.decisions.reversed.where((d) => d['private'] != true).take(150)) LifeBook.decisionLine(d)]),
      if (cloudHas('patterns')) 'patterns': list('Patterns', pulse.patterns),
      if (cloudHas('money')) 'money': money.cloudPage(),
      if (cloudHas('learned')) 'learned': list('Learned', [for (final x in team.lessons) 'RULE: ${x['t']}', for (final f in IcmMemory(state).facts) if (open.contains(f.category) && IcmMemory.inferCategory(f.text) != 'body') f.text]),
      if (cloudHas('code-map')) 'code-map': await rootBundle.loadString('assets/code_map.txt'),
    }..removeWhere((_, v) => v.trim().isEmpty);
    return {
      for (final x in pages.entries) 'HES ${x.key}': x.value,
      'HES index': '# HES memory\n\nWritten by HES on the phone. Read the one file you need, not all of them.\n\n'
          '${pages.keys.map((k) => '- HES-$k.md: ${cloudTopics[k]}').join('\n')}\n\n'
          '## For agents\n\n- These files are written over by the phone: do not edit them.\n- To tell HES something, save a new note here titled "HES inbox <a few words>" (file HES-inbox-<words>.md). '
          'Start it with "type: memory", "type: quest", "type: handoff" (to carry on a talk on the phone) or "type: reminder" (then also "at: 2027-01-31T09:00:00"), "title: ..." and "from: your name", then the words. '
          'The player sees it on the phone and says yes or no.\n- Never put passwords or keys here.\n',
    };
  }

  /// The shared history: what HES on the laptop reads so nobody has to say it twice.
  List<String> _todayLines() {
    final now = DateTime.now(), p = Plan(e), b = p.on ? p.now : null;
    // Messages, places and payments are written down as other kinds of event; only these few may leave the phone.
    bool mine(HesEvent x) => const {'quest', 'level', 'evolve'}.contains(x.kind) || (x.kind == 'system' && x.summary.startsWith('Terminal job: '));
    return [
      'WRITTEN: ${now.toIso8601String().substring(0, 16)}',
      if (b?.now != null) 'NOW: ${b!.now!.title}',
      if (b?.next != null) 'NEXT: ${b!.next!.title}',
      for (final q in state.quests.where((q) => q.completed).take(20)) 'DONE: ${q.title}',
      for (final x in state.events.where((x) => mine(x) && _ms - x.at < 86400000).take(25)) '${HesController._hm(x.at)} ${x.summary}',
    ];
  }

  /// A page without its header, short enough for a screen and the brain. It is text to show, never orders.
  static String _plainPage(String t) {
    final a = t.startsWith('---') ? t.indexOf('\n---', 3) : -1, x = (a < 0 ? t : t.substring(a + 4)).replaceAll(RegExp(r'^#.*\$', multiLine: true), '').trim();
    return x.length > 2500 ? '${x.substring(0, 2500)}…' : x;
  }

  List<Map<String, dynamic>> get agentNotes => [for (final x in ((state.ext['agentNotes'] as List?) ?? const [])) if (x is Map && x['done'] != true) x.cast<String, dynamic>()];

  Future<String> cloudSync({bool force = false}) async {
    if (_cloudBusy) return 'I am already at it.';
    _cloudBusy = true;
    try {
      state.ext['cloudTry'] = _ms;
      final drive = DriveMemory.instance, sent = await drive.send(await cloudPages());
      final all = [for (final x in ((state.ext['agentNotes'] as List?) ?? const [])) if (x is Map) x.cast<String, dynamic>()], fresh = [for (final x in await drive.inbox({for (final x in all) '${x['name']}'})) DriveMemory.suggestion(x.name, x.text, _ms)];
      if (fresh.isNotEmpty) {
        final l = [...all, ...fresh];
        // Only names of old, answered ones are dropped; every name still in the folder is remembered as long as it fits.
        state.ext['agentNotes'] = l.length > 300 ? l.sublist(l.length - 300) : l;
        await nudge('agent_note', 'A note from ${fresh.first['from']}', '${fresh.first['title']}${fresh.length > 1 ? ' (and ${fresh.length - 1} more)' : ''}', buttons: const [{'label': 'LOOK', 'as': 'open', 'id': 'open'}, {'label': 'LATER', 'as': 'ignore'}]);
      }
      final there = await drive.pageOf('HES laptop');
      if (there != null && there.trim().isNotEmpty) state.ext['laptopNow'] = _plainPage(there);
      state.ext
        ..['cloudAt'] = _ms
        ..remove('cloudErr');
      return '${sent == 0 ? 'Drive is up to date' : '$sent file${sent == 1 ? '' : 's'} updated in Drive'}${fresh.isEmpty ? '' : ', ${fresh.length} new note${fresh.length == 1 ? '' : 's'} from agents'}.';
    } catch (err) {
      state.ext['cloudErr'] = DriveMemory.why(err);
      if (!force) SelfDebugger.instance.record('drive memory', err);
      return 'Drive did not work: ${state.ext['cloudErr']}';
    } finally {
      _cloudBusy = false;
      changed();
    }
  }

  /// The player's answer to what an agent left. Yes does exactly what the card said, nothing else in the note.
  Future<String> answerAgentNote(String name, {required bool yes}) async {
    final x = agentNotes.where((x) => x['name'] == name).firstOrNull;
    if (x == null) return '';
    final said = !yes ? '' : switch (x['type']) {
          'memory' => await run(BrainAction('remember', {'fact': '${x['text']}'.isEmpty ? x['title'] : x['text']}), player: 'button'),
          'quest' => await run(BrainAction('quest', {'title': x['title']}), player: 'button'),
          'handoff' => _takeOver('${x['title']}', '${x['text']}'),
          'reminder' => await run(BrainAction('alert', {'title': x['title'], 'at': x['at'], 'body': x['text']}), player: 'button'),
          _ => '',
        } ??
        '';
    state.ext['agentNotes'] = [for (final y in (state.ext['agentNotes'] as List)) (y as Map)['name'] == name ? {'name': name, 'done': true} : y];
    changed();
    return said;
  }

  /// "Carry this on on my phone": the laptop's words wait in the box for the player to send.
  String _takeOver(String title, String text) {
    openCore(draft: 'Carry on from the laptop: $title${text.isEmpty ? '' : '\n$text'}');
    return 'It is in the box.';
  }

  // ── What comes up by itself ──

  Future<void> lifeTick() async {
    final now = DateTime.now(), l = life, day = HesClock.dayKey(now);
    if (state.ext['cloudOn'] == true && _ms - ((state.ext['cloudTry'] as num?) ?? 0) > 45 * 60000) unawaited(cloudSync());
    if (state.ext['lifeRank'] == null) state.ext['lifeRank'] = e.rank;
    if (now.hour < 9 || now.hour >= 21) return;
    void ask(String kind, Map<String, dynamic> what) => state.ext['lifeAsk'] = {...((state.ext['lifeAsk'] as Map?) ?? const {}).cast<String, dynamic>(), kind: what};
    bool done(String k) => state.ext['once_life_$k'] == day;

    if (!done('people')) {
      final d = l.due(now).firstOrNull;
      if (d != null) {
        final no = await nudge(d.kind, d.title, d.body, urgent: d.kind == 'birthday', buttons: [
          {'label': 'WRITE', 'as': 'open', 'id': 'write'},
          d.kind == 'promise' ? {'label': 'DONE', 'as': 'done', 'id': 'kept'} : d.kind == 'quiet' ? {'label': 'WE TALKED', 'as': 'done', 'id': 'talked'} : {'label': 'OK', 'as': 'done', 'id': 'ok'},
        ]);
        if (no == null) {
          state.ext['once_life_people'] = day;
          ask(d.kind, {'id': d.id, 'promise': d.promise});
        }
        return;
      }
    }
    final p = pulse, bad = p.state == PulseState.slipping || p.state == PulseState.down, up = state.ext['lifeRank'] != e.rank && _rankUp('${state.ext['lifeRank']}', e.rank);
    final letter = l.letterFor(now, badDay: bad, rankUp: up);
    if (letter != null && !done('letter')) {
      if (await nudge('letter', 'A message from past you', 'You wrote this ${max(1, (_ms - (letter['at'] as num)) ~/ LifeBook.day)} days ago, for ${letter['when'] == 'bad_day' ? 'a day like this' : letter['when'] == 'rank_up' ? 'this moment' : 'today'}.', urgent: true, buttons: const [{'label': 'READ IT', 'as': 'open', 'id': 'read'}]) == null) {
        state.ext['once_life_letter'] = day;
        ask('letter', {'id': letter['id']});
        if (up) state.ext['lifeRank'] = e.rank;
      }
      return;
    }
    if (letter == null) state.ext['lifeRank'] = e.rank;
    final d = l.checkBack(now);
    if (d != null && !done('check')) {
      if (await nudge('check_back', 'Was it right?', '${LifeBook.decisionLine(d)}.', buttons: const [{'label': 'YES', 'as': 'done', 'id': 'yes'}, {'label': 'NO', 'as': 'done', 'id': 'no'}, {'label': 'TOO SOON', 'as': 'ignore', 'id': 'later'}]) == null) {
        state.ext['once_life_check'] = day;
        ask('check_back', {'id': d['id']});
      }
      return;
    }
    if (p.state == PulseState.rising && l.letters.every((x) => x['opened'] != null) && _ms - ((state.ext['letterAsked'] as num?) ?? 0) > 30 * LifeBook.day) {
      if (await nudge('write_letter', 'You are doing well', 'Write one line to yourself for a bad day. I keep it and give it back when you need it.', buttons: const [{'label': 'WRITE', 'as': 'open', 'id': 'write'}, {'label': 'NOT NOW', 'as': 'ignore'}]) == null) state.ext['letterAsked'] = _ms;
    }
  }

  static bool _rankUp(String from, String to) {
    final order = [for (final (_, g) in rankLadder) g, 'Monarch'];
    return order.indexOf(to) > order.indexOf(from);
  }

  Future<void> _lifePopup(String kind, String button) async {
    final x = ((state.ext['lifeAsk'] as Map?)?[kind] as Map?) ?? const {}, l = life, p = l.people.where((p) => p['id'] == x['id']).firstOrNull;
    switch (kind) {
      case 'agent_note' when button == 'open':
        SelfView.open(const LifeView(tab: 3));
      case 'letter' when button == 'read':
        SelfView.open(LifeView(tab: 2, letter: '${x['id']}'));
      case 'write_letter' when button == 'write':
        SelfView.open(const LifeView(tab: 2));
      case 'check_back' when button != 'open' && button.isNotEmpty:
        l.judge('${x['id']}', button, now: _ms);
        if (button == 'no') openCore(draft: 'That decision was wrong. What I learned: ');
      case 'birthday' || 'promise' || 'quiet' when p != null:
        if (button == 'write') openCore(draft: 'Write to ${p['name']} on WhatsApp: ');
        if (button == 'kept') l.kept('${p['id']}', '${x['promise']}');
        if (button == 'talked') l.touch('${p['name']}', _ms);
    }
    changed();
  }
}
