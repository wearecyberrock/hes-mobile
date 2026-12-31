part of '../hes_controller.dart';

/// Scheduled jobs, quiet hours and the one manager for what HES says by itself.
extension HesJobsGlue on HesController {
  /// The newer actions. [HesController.run] sends everything it does not know here.
  Future<String?> _runMore(BrainAction a, {String? player}) async {
    switch (a.type) {
      case 'schedule':
        return scheduleJob(a);
      case 'unschedule':
        final j = Jobs(state.ext).find(a.str('id', a.str('match', a.str('title'))));
        if (j == null) return 'Nothing like that is scheduled.';
        await removeJob(j.id);
        return 'Cancelled: ${j.title}.';
      case 'quiet_hours':
        final n = Nudges(state.ext);
        final f = InstantParser.parseTime(a.str('from')), t = InstantParser.parseTime(a.str('to'));
        if (a.args['on'] is bool) n.quietOn = a.args['on'] as bool;
        if (f != null || t != null) n.setQuiet(f == null ? n.from : f.$1 * 60 + f.$2, t == null ? n.to : t.$1 * 60 + t.$2);
        if (a.args['per_day'] is num) n.perDay = a.integer('per_day');
        changed();
        return n.quietOn ? 'Quiet from ${Plan.hm(n.from)} to ${Plan.hm(n.to)}. Your own reminders and alarms still come. At most ${n.perDay} popups of my own a day.' : 'Quiet hours are off.';
    }
    return _runHands(a, player: player);
  }

  // ── Jobs ──

  Future<String> scheduleJob(BrainAction a) async {
    final inner = a.args['do'] is Map ? (a.args['do'] as Map).cast<String, dynamic>() : <String, dynamic>{};
    final at = DateTime.tryParse(a.str('at'));
    if (inner.isEmpty) return 'What should I do then?';
    final Map<String, dynamic>? wait;
    try {
      wait = Trigger.parse(a.args['when'], _placeFor);
    } on ArgumentError catch (err) {
      return '${err.message}';
    }
    if (at == null && wait == null) return 'I need a time for that.';
    if (wait != null && inner['type'] == 'alert') return setPopup({...inner, 'when': wait, 'always': a.args['always'] == true});
    final days = [for (final d in (a.args['days'] is List ? a.args['days'] as List : const [])) if (d is num && d >= 1 && d <= 7) d.toInt()];
    final now = DateTime.now();
    if (inner['type'] == 'send_message') {
      try {
        final c = await HesMessenger.instance.resolve('${inner['to'] ?? ''}');
        inner['to'] = c.name;
        inner['number'] = c.number;
      } catch (err) {
        if (HesMessenger.appFor('${inner['app'] ?? 'whatsapp'}') == 'sms') return HesController._plainError(err);
        if ('$err'.contains('Which ')) return HesController._plainError(err);
      }
    }
    final Job job;
    try {
      job = Jobs(state.ext).add(inner, (at ?? now).toLocal(), days: days, title: a.str('title'), when: wait, always: a.args['always'] == true, now: now);
    } on ArgumentError catch (err) {
      return '${err.message}';
    }
    changed();
    final when = job.when != null ? '${Trigger.label(job.when)}${job.always ? ', every time' : ''}' : '${HesController._when(DateTime.fromMillisecondsSinceEpoch(job.at))}${days.isEmpty ? '' : ', then ${days.length == 7 ? 'every day' : 'on ${days.map((d) => Plan.dayNames[d - 1]).join(', ')}'}'}';
    if (job.status == 'needs_ok') {
      final ok = await askYes('Do this $when?', _jobText(job), yes: 'YES, DO IT THEN');
      if (!ok) return 'Saved for $when, but it waits for your yes: Plan → Coming up → APPROVE. "${job.title}"';
      Jobs(state.ext).approve(job.id);
      changed();
    }
    e.event('system', 'Scheduled: ${job.title}');
    await syncJobs();
    return 'Set for $when: ${job.title}';
  }

  /// Exactly what will happen, for the yes card.
  static String _jobText(Job j) {
    final wa = j.type == 'send_message' && HesMessenger.appFor('${j.action['app'] ?? 'whatsapp'}') != 'sms';
    return '${Jobs.describe(j.action)}\n\nIt goes out by itself, without asking again.'
        '${wa && '${j.action['number'] ?? ''}'.isNotEmpty ? ' If the phone is still locked 10 minutes later, it goes as a normal text instead.' : ''}';
  }

  Future<void> approveJob(String id) async {
    final j = Jobs(state.ext).byId(id);
    if (j == null || !await askYes('Do this ${j.when != null ? Trigger.label(j.when) : HesController._when(DateTime.fromMillisecondsSinceEpoch(j.at))}?', _jobText(j), yes: 'YES, DO IT THEN')) return;
    Jobs(state.ext).approve(id);
    changed();
    await syncJobs();
  }

  Future<void> removeJob(String id) async {
    Jobs(state.ext).remove(id);
    changed();
    await syncJobs();
  }

  static bool _plainText(Job j) => j.type == 'send_message' && HesMessenger.appFor('${j.action['app'] ?? 'whatsapp'}') == 'sms' && '${j.action['number'] ?? ''}'.isNotEmpty;

  /// Tells Android which jobs to wake HES for. The kill switch holds everything that reaches other people.
  Future<void> syncJobs() async {
    final killed = AutoMode(state.ext).killed;
    await HesNative.syncJobs([
      for (final j in Jobs(state.ext).upcoming)
        if (j.status == 'ready' && !(killed && Jobs.outward.contains(j.type)))
          {'id': j.id, 'at': j.at, 'days': j.days.join(','), 'title': j.title, 'when': ?j.when, if (j.always) 'always': true, if (_plainText(j)) ...{'to': j.action['number'], 'text': j.action['text'], 'name': j.action['to']}},
    ]);
  }

  static const _needsScreen = {'send_message', 'voice_note', 'send_media', 'post', 'phone_task', 'run_script', 'open_app', 'close_app'};

  /// Runs what is due. Called every minute, when HES opens, and when Android wakes it for a job.
  Future<void> jobsTick() async {
    if (_jobsBusy) return;
    _jobsBusy = true;
    try {
      final jobs = Jobs(state.ext);
      var touched = false;
      for (final r in AlertSpec.decodeList(await HesNative.drainJobs())) {
        if (r['started'] == true) {
          jobs.happened('${r['id']}', (r['at'] as num?)?.toInt() ?? 0);
          touched = true;
          continue;
        }
        final j = jobs.byId('${r['id']}');
        if (j == null || j.at != (r['at'] as num?)?.toInt()) continue;
        jobs.finish(j.id, '${r['result']}', ok: r['ok'] == true, now: DateTime.now());
        _jobSaid(j, '${r['result']}', r['ok'] == true);
        AutoMode(state.ext).record('send', now: DateTime.now().millisecondsSinceEpoch, auto: true, app: 'sms', target: '${j.action['to']}', text: '${j.action['text']}', result: '${r['result']}', ok: r['ok'] == true);
        touched = true;
      }
      final now = DateTime.now(), due = jobs.due(now), killed = AutoMode(state.ext).killed;
      for (final j in due.missed) {
        jobs.finish(j.id, j.status == 'needs_ok' ? 'You never said yes, so it did not go out.' : 'I could not do it in time, so I left it.', ok: false, now: now, missed: true);
        announce([SystemNotice('SCHEDULED', 'NOT DONE', '${j.title}. ${j.status == 'needs_ok' ? 'It was still waiting for your yes.' : 'It was too late to still make sense.'}', NoticeLevel.urgent)], speak: false);
        touched = true;
      }
      for (final j in due.run) {
        if (killed && Jobs.outward.contains(j.type)) continue;
        final late = now.millisecondsSinceEpoch - j.at;
        if (_plainText(j) && Platform.isAndroid) {
          if (late > 90000) await HesNative.fireJob(j.id); // Android held the alarm back; it still sends only once
          continue;
        }
        var action = Map<String, dynamic>.of(j.action);
        if (_needsScreen.contains(j.type) && await HesNative.phoneLocked()) {
          if (j.type != 'send_message' || '${action['number'] ?? ''}'.isEmpty || late < 10 * 60000) continue; // waits for you to unlock
          action['app'] = 'sms';
        }
        jobs.start(j.id);
        changed();
        await saveNow(); // written down first: a crash can never make it go out twice
        String said;
        var ok = true;
        try {
          said = await _doJob(BrainAction.fromJson(action)) ?? 'Done.';
          ok = !HesController._failed.hasMatch(said);
        } catch (err) {
          ok = false;
          said = HesController._plainError(err);
        }
        jobs.finish(j.id, said, ok: ok, now: DateTime.now());
        _jobSaid(j, said, ok);
        touched = true;
      }
      if (touched) {
        changed();
        await syncJobs();
      }
    } finally {
      _jobsBusy = false;
    }
  }

  void _jobSaid(Job j, String said, bool ok) {
    e.event('system', '${ok ? 'Did' : 'Could not do'} the scheduled job: ${j.title}');
    chat.add(ChatLine(false, '${ok ? '' : 'The scheduled job did not work. '}$said', source: 'scheduled'));
    announce([SystemNotice('SCHEDULED', ok ? 'DONE' : 'DID NOT WORK', said, ok ? NoticeLevel.info : NoticeLevel.urgent)], speak: false);
  }

  /// The player said yes to this one when it was set, so a message goes out without a second card.
  Future<String?> _doJob(BrainAction a) async {
    if (a.type == 'send_message') {
      final app = a.str('app', 'whatsapp'), to = a.str('number').isEmpty ? a.str('to') : a.str('number');
      final pkgs = HesController.packagesFor(app);
      await AutoMode.grant('send', taps: AutoMode.taps['send'] ?? 3, packages: pkgs);
      try {
        final r = await _sendMessageNow(a, app, to, a.str('text'), true);
        AutoMode(state.ext).record('send', now: DateTime.now().millisecondsSinceEpoch, auto: true, app: app, target: a.str('to'), text: a.str('text'), result: r, ok: !HesController._failed.hasMatch(r));
        return r;
      } finally {
        await AutoMode.revoke();
      }
    }
    return run(a);
  }

  // ── What HES says by itself ──

  /// A popup HES decides to show. Goes through [Nudges] (quiet hours, daily limit, what they keep closing).
  /// Returns why it did not show, or null when it did.
  Future<String?> nudge(String kind, String title, String body, {List<Map<String, dynamic>>? buttons, bool urgent = false}) async {
    final n = Nudges(state.ext), now = DateTime.now(), no = n.refuse(kind, now, urgent: urgent);
    // Something that matters is kept until quiet hours are over; the rest is dropped.
    final wait = no == 'quiet hours' && urgent && !n.muted.contains(kind);
    if (no != null && !wait) return no;
    n.shown(kind, now);
    if (!wait && kind != 'buds' && buds.has('popups')) sayInEars('$title. $body');
    changed();
    await setPopup({
      'id': 'hes-$kind',
      'title': title,
      'body': body,
      'tag': 'HES',
      'at': (wait ? n.quietEnds(now) : now.add(const Duration(seconds: 2))).toIso8601String(),
      'style': 'banner',
      'escalate': false,
      'after': 0,
      'buttons': buttons ?? const [{'label': 'OK', 'as': 'done'}],
    });
    return null;
  }
}
