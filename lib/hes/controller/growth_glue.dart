part of '../hes_controller.dart';

/// Following through: day records, slipping, weak hours, the evening talk, the Sunday review, and stats with reasons.
extension HesGrowthGlue on HesController {
  Pulse get pulse => Pulse(state.ext, DateTime.now());

  Future<String?> _runGrowth(BrainAction a) async {
    final p = pulse;
    switch (a.type) {
      case 'stat_test':
        final id = a.str('id', a.str('test'));
        final v = double.tryParse(a.str('value')) ?? StatLab(e).measured(id);
        if (v == null) return 'Which test, and what was the number? Tests: ${StatLab.tests.where((t) => t.kind == 'number').map((t) => t.id).join(', ')}. The rest are in Growth.';
        final said = StatLab(e).record(id, v);
        changed();
        return said;
      case 'stats_auto':
        final lab = StatLab(e);
        if (a.args['undo'] == true) {
          final said = lab.undo();
          lab.auto = false; // they disagreed: points wait for them from now on
          changed();
          return '$said I leave new points to you now. Say "put my points in yourself" to change that.';
        }
        lab.auto = a.args['on'] != false;
        changed();
        final did = lab.auto ? _allocate() : const <String>[];
        return lab.auto ? (did.isEmpty ? 'I put your points where your real work was, and say why.' : did.join('\n')) : 'New points wait for you.';
      case 'evening':
        p.put(e.today, {for (final k in ['good', 'hard', 'tomorrow']) if (a.str(k).isNotEmpty) k: a.str(k).length > 300 ? a.str(k).substring(0, 300) : a.str(k)});
        e.event('system', 'Evening talk${a.str('tomorrow').isEmpty ? '' : ': tomorrow, ${a.str('tomorrow')}'}');
        state.ext.remove('eveningOpen');
        changed();
        return a.str('tomorrow').isEmpty ? 'Kept.' : 'Kept. Tomorrow I start with: ${a.str('tomorrow')}';
      case 'rescue':
        return rescue();
      case 'review':
        return growthReport(a.str('what', 'week'));
      case 'ask_why':
        state.ext['askWhy'] = a.args['on'] != false;
        changed();
        await pushGuard();
        return state.ext['askWhy'] == true ? 'When you open a shielded app I ask what you came for.' : 'I no longer ask why you open an app.';
    }
    return _runPlaces(a);
  }

  /// A button on one of HES's own popups.
  Future<void> _ownPopup(String kind, String button) async {
    switch (kind) {
      case 'slip' when button == 'rescue':
        chat.add(ChatLine(false, await rescue(), source: 'system'));
      case 'budget' when button == 'open':
        SelfView.open(const MoneyView());
      case 'payment' when button == 'no':
        openCore(draft: 'A payment on my account was not me. Tell me what to do right now to stop it: ');
      case 'place' when button == 'name':
        SelfView.open(const PlacesView());
      case 'addon' when button.isNotEmpty:
        PopupsView.openAddon(button);
      case 'birthday' || 'promise' || 'quiet' || 'check_back' || 'letter' || 'write_letter' || 'agent_note':
        await _lifePopup(kind, button);
      case 'client':
        await _clientPopup(button);
      case 'buds' when button == 'yes' || button == 'no':
        buds.set('on', button == 'yes');
        changed();
        if (button == 'yes') sayInEars('Good. I am here.');
      case 'evening' when button == 'talk':
        openCore(draft: 'Evening talk: ');
      case 'mission':
        final m = Missions(state.ext).all.where((x) => x.status == 'waiting' && x.next?['who'] == 'you').firstOrNull;
        if (m == null || button == 'ok') return;
        Missions(state.ext).note(m.id, 'Done by you.', DateTime.now().millisecondsSinceEpoch, stepDone: true);
        if (Missions(state.ext).byId(m.id)?.status != 'done') Missions(state.ext).answer(m.id, 'I did my part.', DateTime.now().millisecondsSinceEpoch);
        changed();
    }
  }

  /// A day that went wrong gets the short list: rescue mode in the plan, or the three smallest quests.
  Future<String> rescue() async {
    final plan = Plan(e);
    if (plan.on && plan.modes.any((m) => m.id == Plan.rescue)) {
      plan.setMode(Plan.rescue);
      await planChanged();
      return 'Rescue mode for today. Only this: ${e.todaysDailies.where((q) => !q.completed).map((q) => q.title).take(4).join('; ')}. The rest can wait.';
    }
    final open = e.todaysDailies.where((q) => !q.completed).toList()..sort((a, b) => a.xp.compareTo(b.xp));
    for (final q in open.skip(2)) {
      state.quests.remove(q);
    }
    e.event('system', 'Rescue day: ${open.length > 2 ? open.length - 2 : 0} quests let go');
    changed();
    return open.isEmpty ? 'Everything is done already. Rest.' : 'Rescue day. Only this: ${open.take(2).map((q) => q.title).join('; ')}. The rest is let go for today.';
  }

  String growthReport(String what) {
    final p = pulse;
    return switch (what) {
      'patterns' => p.patterns.isEmpty ? 'I need at least two weeks of days before I can see patterns.' : p.patterns.join('\n'),
      'old_new' || 'progress' => p.oldAndNew == null ? 'I need four weeks of days for that.' : p.oldAndNew!.map((r) => '${r.what}: ${r.then} → ${r.now}${r.better ? ' ▲' : ''}').join('\n'),
      'now' => p.brief(),
      _ => p.week(),
    };
  }

  /// What the phone measured goes into the day records.
  void _keepSignals(List<DaySignals> days) {
    final p = pulse, steps = HesSenses.stepsByDate(state.ext);
    for (final d in days.where((d) => d.complete)) {
      final had = p.all.where((x) => x.day == d.date).firstOrNull;
      p.put(d.date, {
        'screen': d.screenMin,
        'night': d.nightMin,
        'pickups': d.pickups,
        if (had?.m['sleepFrom'] != 'health') 'sleep': d.sleepMin,
        'steps': steps[d.date]?['steps'],
      });
    }
  }

  List<String> _allocate() {
    final did = StatLab(e).allocate();
    if (did.isNotEmpty) {
      changed();
      announce([SystemNotice('SYSTEM // STATS', 'POINTS PLACED', '${did.join('\n')}\nGrowth shows every reason. You can take it back there.', NoticeLevel.gold)], speak: false);
    }
    return did;
  }

  Future<void> growthTick() async {
    final now = DateTime.now(), day = '${now.year}-${now.month}-${now.day}';
    bool once(String k) {
      if (state.ext['once_$k'] == day) return false;
      state.ext['once_$k'] = day;
      return true;
    }

    if (state.ap > 0 && StatLab(e).auto && state.profile.onboarded) _allocate();
    if (now.minute == 5 && now.hour % 6 == 1) unawaited(healthSync().catchError((_) => ''));
    final p = pulse;
    if (now.hour >= 9 && now.hour < 21) {
      if (p.state == PulseState.slipping && state.ext['once_slip'] != day) {
        if (once('slipfire')) unawaited(HesNative.fireTrigger('slipping'));
        final no = await nudge('slip', 'You are slipping a little', '${p.signs.firstOrNull ?? 'You do less than your normal.'} Want the short list for today?', buttons: const [{'label': 'SHORT LIST', 'as': 'done', 'id': 'rescue'}, {'label': 'I AM FINE', 'as': 'ignore'}]);
        if (no == null) once('slip');
      }
      final ahead = p.warnAhead();
      if (ahead != null && state.ext['once_weak'] != day) {
        if (await nudge('weak_hour', 'A weak hour is coming', ahead) == null) once('weak');
      }
    }
    if (now.hour == state.settings.nightlyBriefHour && now.minute >= 5 && state.ext['once_evening'] != day) {
      final sunday = now.weekday == DateTime.sunday;
      if (sunday) chat.add(ChatLine(false, p.week(), source: 'review'));
      final no = await nudge('evening', sunday ? 'Your week in 2 minutes' : '2 minutes to close the day', sunday ? p.week().split('\n').first : 'What went well, what got in the way, and one thing for tomorrow.', buttons: const [{'label': 'TALK', 'as': 'open', 'id': 'talk'}, {'label': 'NOT TODAY', 'as': 'ignore'}]);
      if (no == null) {
        once('evening');
        state.ext['eveningOpen'] = now.add(const Duration(hours: 5)).millisecondsSinceEpoch;
      }
    }
  }

  /// Sleep, workouts, steps and resting heart from Health Connect (watches, Samsung Health, Google Fit…).
  Future<String> healthSync() async {
    final r = await HesNative.healthRead(days: 14);
    if (r['ok'] != true) return '${r['why'] ?? 'Health Connect is not there.'}';
    final p = pulse, seen = {for (final x in (state.ext['healthSeen'] is List ? state.ext['healthSeen'] as List : const [])) '$x'};
    var workouts = 0;
    for (final raw in (r['days'] is List ? r['days'] as List : const [])) {
      if (raw is! Map) continue;
      p.put('${raw['date']}', {
        if (raw['sleep'] is num && (raw['sleep'] as num) > 60) ...{'sleep': raw['sleep'], 'sleepFrom': 'health'},
        'steps': raw['steps'],
        'heart': raw['heart'],
        'gym': raw['workoutMin'],
      });
    }
    for (final w in (r['workouts'] is List ? r['workouts'] as List : const [])) {
      if (w is! Map || !seen.add('${w['id']}')) continue;
      final min = (w['min'] as num?)?.toInt() ?? 0, at = DateTime.fromMillisecondsSinceEpoch((w['at'] as num?)?.toInt() ?? 0);
      if (min < 8 || HesClock.dayKey(at) != e.today) continue;
      workouts++;
      announce(e.gain(kind: 'log', summary: '${w['name']}: $min min (from your watch)', stat: StatId.STR, statGain: 0.3, xp: (min / 2).clamp(5, 40).round(), coins: 5), speak: false);
      final q = e.todaysDailies.where((q) => !q.completed && min >= 15 && RegExp(r'\b(train|workout|gym|exercise|push-?ups?|run)\b', caseSensitive: false).hasMatch(q.title)).firstOrNull;
      if (q != null) announce(e.completeQuest(q.id));
    }
    state.ext['healthSeen'] = seen.toList().reversed.take(200).toList().reversed.toList();
    state.ext['healthAt'] = DateTime.now().millisecondsSinceEpoch;
    changed();
    return 'Read ${(r['days'] as List?)?.length ?? 0} days from Health Connect${workouts == 0 ? '' : ', $workouts new workout${workouts == 1 ? '' : 's'} today'}.';
  }
}
