import 'dart:math';

import 'package:flutter/services.dart';

import '../engine/addons.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/progression.dart';
import '../signals/phone_signals.dart';
import 'actions.dart';

/// What one review changed, after the limits.
class GmOutcome {
  final notices = <SystemNotice>[];
  final done = <String>[]; // what changed, one line each
  final refused = <String>[]; // what the limits stopped, and why
  /// Addons the review wants the builder to change or fix: {id, change, error}. The controller runs the builder.
  final improve = <Map<String, String>>[];
  bool get acted => done.isNotEmpty;
}

/// The Game Master: every few hours (and first thing each HES day) an AI reviews the player's state, what happened
/// and the phone signals, and may act with a few moves: a popup, a quest, a stat nudge, a title or class change, a note.
/// The AI decides *what*; this class decides *how much*: every move is checked against hard limits and written to
/// the event log (kind `gm`), which is also the ledger the limits read and the AI sees next time.
class GameMaster {
  final HesEngine e;
  GameMaster(this.e);
  HesState get s => e.s;

  static const every = Duration(hours: 3);
  static const maxMoves = 4;
  static const questsPerDay = 2;
  static const questMaxHours = 48;
  static const statStep = 0.5;
  static const statPerDay = 1.0;
  static const identityEvery = Duration(days: 7);
  static const noticeRepeat = Duration(hours: 20);
  static const maxFacts = 60;

  static const moves = {'notice', 'quest', 'stat', 'title', 'class', 'remember', 'addon', 'improve', 'achievement'};
  static const addonEvery = Duration(days: 3);
  static const improveEvery = Duration(hours: 20);

  DateTime get _now => e.clock.now();
  int get _nowMs => _now.millisecondsSinceEpoch;

  bool due() => s.gmLastRun == 0 || _nowMs - s.gmLastRun >= every.inMilliseconds;

  /// The first review of this HES day (days start at 04:00).
  bool get morning => s.gmLastRun == 0 || HesClock.dayKey(DateTime.fromMillisecondsSinceEpoch(s.gmLastRun)) != e.today;

  void markRun() => s.gmLastRun = _nowMs;

  Iterable<HesEvent> _ledger(String move, {Duration? within, bool today = false}) => s.events.where((ev) =>
      ev.kind == 'gm' &&
      ev.meta?['move'] == move &&
      (within == null || _nowMs - ev.at < within.inMilliseconds) &&
      (!today || HesClock.dayKey(DateTime.fromMillisecondsSinceEpoch(ev.at)) == e.today));

  static String _cut(String v, int n) {
    final t = v.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length <= n ? t : '${t.substring(0, n - 1)}…';
  }

  static StatId? _stat(String v) => StatId.values.where((x) => x.name == v.trim().toUpperCase()).firstOrNull;

  /// Applies the AI's moves within the limits.
  GmOutcome apply(List<BrainAction> actions) {
    final out = GmOutcome();
    var used = 0;
    var noticed = false;
    for (final a in actions) {
      if (!moves.contains(a.type)) continue;
      if (used >= maxMoves) {
        out.refused.add('${a.type}: more than $maxMoves moves in one review');
        continue;
      }
      final why = _cut(a.str('why'), 160);
      String? refuse;
      switch (a.type) {
        case 'notice':
          final title = _cut(a.str('title').toUpperCase(), 40);
          final body = _cut(a.str('body'), 240);
          if (title.isEmpty || body.isEmpty) {
            refuse = 'a notice needs a title and a body';
          } else if (noticed) {
            refuse = 'one popup per review';
          } else if (_ledger('notice', within: noticeRepeat).any((ev) => ev.meta?['title'] == title)) {
            refuse = '"$title" was already shown in the last ${noticeRepeat.inHours} hours';
          } else {
            noticed = true;
            final level = NoticeLevel.values.where((l) => l.name == a.str('level')).firstOrNull ?? NoticeLevel.info;
            out.notices.add(SystemNotice('SYSTEM // GAME MASTER', title, body, level));
            e.event('gm', 'Notice: $title — $body', meta: {'move': 'notice', 'title': title});
            out.done.add('Notice: $title');
          }
        case 'quest':
          final title = _cut(a.str('title'), 70);
          final kind = a.str('kind', 'side') == 'urgent' ? QuestKind.urgent : QuestKind.side;
          if (title.isEmpty) {
            refuse = 'a quest needs a title';
          } else if (_ledger('quest', today: true).length >= questsPerDay) {
            refuse = 'already $questsPerDay Game Master quests today';
          } else if (s.quests.any((q) => !q.completed && q.title.toLowerCase() == title.toLowerCase())) {
            refuse = '"$title" is already open';
          } else {
            final hours = a.integer('hours', 24).clamp(1, questMaxHours);
            final q = e.addQuest(
              title: title,
              kind: kind,
              stat: _stat(a.str('stat')) ?? StatId.DSC,
              target: a.dbl('target', 1).clamp(1, 1000).toDouble(),
              unit: _cut(a.str('unit', 'done'), 16),
              expiresIn: Duration(hours: hours),
              source: 'gm',
              note: why.isEmpty ? null : why,
            );
            out.notices.add(SystemNotice('SYSTEM // NEW QUEST', q.title.toUpperCase(), '${kind.name.toUpperCase()} · +${q.xp} XP · due in ${hours}h${why.isEmpty ? '' : ' · $why'}',
                kind == QuestKind.urgent ? NoticeLevel.urgent : NoticeLevel.info));
            e.event('gm', 'Quest: $title${why.isEmpty ? '' : ' ($why)'}', stat: q.stat, meta: {'move': 'quest', 'quest': q.id});
            out.done.add('Quest: $title');
          }
        case 'stat':
          final stat = _stat(a.str('stat'));
          final want = a.dbl('delta');
          if (stat == null) {
            refuse = 'unknown stat "${a.str('stat')}"';
          } else if (want == 0 || want.isNaN) {
            refuse = 'no change';
          } else if (why.isEmpty) {
            refuse = 'a stat change needs a reason';
          } else {
            final spent = _ledger('stat', today: true).where((ev) => ev.stat == stat).fold(0.0, (t, ev) => t + ((ev.meta?['delta'] as num?)?.abs() ?? 0));
            final room = max(0.0, statPerDay - spent);
            final delta = (want.clamp(-statStep, statStep) * 100).round() / 100;
            final applied = (delta.sign * min(delta.abs(), room) * 100).round() / 100;
            if (applied == 0) {
              refuse = '${stat.name} already moved ${spent.toStringAsFixed(1)} today';
            } else {
              final v = s.stats[stat] ?? 10;
              s.stats[stat] = (max(0.0, v + applied) * 100).round() / 100;
              final sign = applied > 0 ? '+' : '';
              e.event('gm', '${stat.name} $sign${applied.toStringAsFixed(2)}: $why', stat: stat, meta: {'move': 'stat', 'delta': applied});
              out.notices.add(SystemNotice('SYSTEM // STATUS', '${stat.name} $sign${applied.toStringAsFixed(1)}', why, applied > 0 ? NoticeLevel.gold : NoticeLevel.info));
              out.done.add('${stat.name} $sign${applied.toStringAsFixed(2)}');
            }
          }
        case 'title':
          final title = _cut(a.str('title'), 32);
          if (title.isEmpty) {
            refuse = 'no title given';
          } else if (_ledger('title', within: identityEvery).isNotEmpty) {
            refuse = 'a title was already given this week';
          } else if (s.profile.activeTitle == title) {
            refuse = 'already wearing [$title]';
          } else {
            if (!s.profile.titles.contains(title)) s.profile.titles.add(title);
            // A title the player chose stays on; the new one waits in their list.
            if (!s.profile.titlePinned || s.profile.activeTitle.isEmpty) s.profile.activeTitle = title;
            e.event('gm', 'Title: [$title]${why.isEmpty ? '' : ' — $why'}', meta: {'move': 'title', 'title': title});
            out.notices.add(SystemNotice('SYSTEM // TITLE', 'TITLE ACQUIRED: $title', why.isEmpty ? 'The System has given you a new title.' : why, NoticeLevel.gold));
            out.done.add('Title: $title');
          }
        case 'class':
          final main = _cut(a.str('main'), 32);
          final sub = _cut(a.str('sub'), 32);
          if (main.isEmpty) {
            refuse = 'no class given';
          } else if (_ledger('class', within: identityEvery).isNotEmpty) {
            refuse = 'the class already changed this week';
          } else if (!s.profile.classAuto) {
            refuse = 'the player chose their class (${s.profile.mainClass}); only they change it';
          } else if (s.profile.aim.isNotEmpty) {
            refuse = 'the class follows the player\'s aim in real life (${s.profile.aim})';
          } else if (s.profile.mainClass == main && s.profile.subclass == sub) {
            refuse = 'already $main';
          } else {
            final was = s.profile.mainClass;
            s.profile.mainClass = main;
            s.profile.subclass = sub;
            e.event('gm', 'Class: $was → $main${sub.isEmpty ? '' : ' / $sub'}${why.isEmpty ? '' : ' — $why'}', meta: {'move': 'class', 'from': was});
            out.notices.add(SystemNotice('SYSTEM // CLASS CHANGE', main.toUpperCase(), '${sub.isEmpty ? '' : 'Subclass: $sub. '}${why.isEmpty ? 'Your path has changed.' : why}', NoticeLevel.gold));
            out.done.add('Class: $main');
          }
        case 'addon':
          final name = _cut(a.str('name'), 40);
          if (name.isEmpty) {
            refuse = 'an addon needs a name';
          } else if (_ledger('addon', within: addonEvery).isNotEmpty) {
            refuse = 'an addon was already forged in the last ${addonEvery.inDays} days';
          } else if (!s.settings.addonAutoInstall) {
            // The player decides: the design waits in System → Addons with INSTALL / NO THANKS.
            final x = Addons(e).suggest(a.args, why: why, from: 'game master');
            if (x == null) {
              refuse = 'the player already declined "$name" or it is installed';
            } else {
              e.event('gm', 'Addon suggested: $name${why.isEmpty ? '' : ' — $why'}', meta: {'move': 'addon', 'suggested': x['id']});
              out.notices.add(SystemNotice('SYSTEM // EVOLUTION', x['evolves'] == null ? 'ADDON SUGGESTED' : 'ADDON UPGRADE SUGGESTED',
                  '$name${why.isEmpty ? '' : '. $why'} Open System → Addons to install it.', NoticeLevel.gold));
              out.done.add('Suggested addon: $name');
            }
          } else {
            try {
              final f = Addons(e).forge(a.args);
              e.event('gm', 'Addon ${f.created ? 'forged' : 'evolved'}: $name${why.isEmpty ? '' : ' — $why'}', meta: {'move': 'addon', 'addon': f.addon['id']});
              out.notices.add(SystemNotice('SYSTEM // EVOLUTION', f.created ? 'NEW ADDON INSTALLED' : 'ADDON EVOLVED', '$name${why.isEmpty ? '' : '. $why'}', NoticeLevel.gold));
              out.done.add('Addon: $name');
            } catch (err) {
              refuse = '$err';
            }
          }
        case 'improve':
          // Evolution of what is already installed: fix a crashed screen, or make a well-used app better.
          final target = Addons(e).find(a.str('addon', a.str('name')));
          final change = _cut(a.str('change'), 600);
          final broken = target == null ? null : Addons.brokenWith(target);
          if (target == null) {
            refuse = 'no addon called "${a.str('addon')}"';
          } else if ('${target['html'] ?? ''}'.isEmpty) {
            refuse = '${target['name']} has no screen to change (evolve it with "addon")';
          } else if (change.isEmpty && broken == null) {
            refuse = 'say what to change';
          } else if (_ledger('improve', within: improveEvery).isNotEmpty) {
            refuse = 'an addon was already improved in the last ${improveEvery.inHours} hours';
          } else if (broken == null && !s.settings.addonAutoInstall) {
            e.event('gm', 'Improvement suggested for ${target['name']}: $change', meta: {'move': 'improve', 'addon': target['id']});
            out.notices.add(SystemNotice('SYSTEM // EVOLUTION', 'UPGRADE IDEA', '${target['name']}: $change. Open it and use EVOLVE to apply.', NoticeLevel.gold));
            out.done.add('Upgrade idea for ${target['name']}');
          } else {
            e.event('gm', '${broken != null ? 'Fixing' : 'Improving'} ${target['name']}${change.isEmpty ? '' : ': $change'}', meta: {'move': 'improve', 'addon': target['id']});
            out.improve.add({'id': '${target['id']}', 'change': change.isEmpty ? 'Fix the error so the app works.' : change, 'error': broken ?? ''});
            out.done.add('${broken != null ? 'Fixing' : 'Improving'} ${target['name']}');
          }
        case 'achievement':
          final pr = Progression(e);
          final got = _ledger('achievement', today: true).isNotEmpty ? null : pr.awardCustom(a.str('title'), why.isEmpty ? a.str('desc') : why, source: 'gm');
          if (got == null) {
            refuse = pr.refusal ?? 'one Game Master achievement a day';
          } else {
            e.event('gm', 'Achievement: ${a.str('title')}', meta: {'move': 'achievement'});
            out.notices.addAll(got);
            out.done.add('Achievement: ${a.str('title')}');
          }
        case 'remember':
          final fact = _cut(a.str('fact'), 200);
          if (fact.isEmpty || s.facts.contains(fact)) {
            refuse = 'nothing new to remember';
          } else {
            s.facts.add(fact);
            if (s.facts.length > maxFacts) s.facts.removeRange(0, s.facts.length - maxFacts);
            e.event('gm', 'Noted: $fact', meta: {'move': 'remember'});
            out.done.add('Noted: $fact');
          }
      }
      if (refuse != null) {
        out.refused.add('${a.type}: $refuse');
      } else {
        used++;
      }
    }
    return out;
  }

  /// What the AI reads: the player, today, recent events, its own ledger, and the phone signals.
  /// [extra] = what the phone senses now and security, from the controller.
  String brief(List<DaySignals> days, {bool morning = false, Map<String, String> appLabels = const {}, String extra = ''}) {
    final lv = e.level;
    final dailies = e.todaysDailies;
    final open = e.openQuests.where((q) => q.kind != QuestKind.daily).take(8).toList();
    final since = s.gmLastRun == 0 ? _nowMs - const Duration(hours: 24).inMilliseconds : s.gmLastRun;
    final recent = s.events.where((ev) => ev.at >= since && ev.kind != 'gm').take(20).toList();
    final ledger = s.events.where((ev) => ev.kind == 'gm' && _nowMs - ev.at < const Duration(days: 7).inMilliseconds).take(15).toList();
    final meals = e.mealsToday();
    String ago(int at) {
      final m = (_nowMs - at) ~/ 60000;
      return m < 90 ? '${m}m ago' : m < 48 * 60 ? '${m ~/ 60}h ago' : '${m ~/ 1440}d ago';
    }

    final b = StringBuffer()
      ..writeln('${morning ? 'MORNING REVIEW' : 'CHECK-IN'} · ${_now.toIso8601String().substring(0, 16)} (${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][_now.weekday - 1]})')
      ..writeln()
      ..writeln('PLAYER ${s.profile.name}: Lv ${lv.level} · Rank ${e.rank} · class ${s.profile.mainClass}${s.profile.subclass.isEmpty ? '' : ' / ${s.profile.subclass}'} · title [${s.profile.activeTitle}]')
      ..writeln('Stats: ${s.stats.entries.map((x) => '${x.key.name} ${x.value.toStringAsFixed(1)}').join(' · ')}')
      ..writeln('Streak ${s.streak} (best ${s.bestStreak}) · momentum ${(s.momentum * 100).round()}%${e.inPenaltyZone ? ' · IN PENALTY ZONE' : ''} · paths: ${s.profile.paths.map((p) => p.label).join(', ')}')
      ..writeln('Today: dailies ${dailies.where((q) => q.completed).length}/${dailies.length} done${dailies.any((q) => !q.completed) ? ' (open: ${dailies.where((q) => !q.completed).map((q) => q.title).join('; ')})' : ''} · ${meals.calories}/${s.settings.caloriesTarget} kcal · ${meals.protein}/${s.settings.proteinTarget} g protein')
      ..writeln('Open quests: ${open.isEmpty ? 'none' : open.map((q) => '${q.title} [${q.kind.name}]').join('; ')}');
    b.write(Progression(e).brief());
    if (s.facts.isNotEmpty) b.writeln('Known about the player: ${s.facts.reversed.take(10).join(' | ')}');
    final addons = Addons(e).brief().trim();
    if (addons.isNotEmpty) b.writeln(addons.replaceFirst(RegExp(r'\(log with[^\n]*\)'), ''));
    // What the player actually entered, so the review can judge the trend, not just the tracker's name.
    final data = Addons(e).dataBrief(recent: 2, budget: 2500).trim();
    if (data.isNotEmpty) b.writeln(data.replaceFirst(RegExp(r'\(what the player entered[^\n]*\)'), ''));
    b
      ..writeln()
      ..writeln('SINCE YOUR LAST REVIEW:')
      ..writeln(recent.isEmpty ? '- nothing logged' : recent.map((ev) => '- ${ago(ev.at)}: ${ev.summary}').join('\n'))
      ..writeln()
      ..writeln('YOUR LEDGER (last 7 days):')
      ..writeln(ledger.isEmpty ? '- nothing yet' : ledger.map((ev) => '- ${ago(ev.at)}: ${ev.summary}').join('\n'))
      ..writeln();
    if (days.isEmpty) {
      b.writeln('PHONE SIGNALS: not available (Usage Access is off).');
    } else {
      final facts = SignalDigest.facts(days);
      b
        ..writeln('PHONE SIGNALS (each row: the night ending on that date, then that day from 04:00; newest last, today is still running):')
        ..write(SignalDigest.table(days, labels: appLabels))
        ..writeln(facts.isEmpty ? 'Nothing stands out.' : facts.map((f) => '- $f').join('\n'));
    }
    if (extra.trim().isNotEmpty) b.writeln(extra.trim());
    final used = _ledger('quest', today: true).length;
    b
      ..writeln()
      ..writeln('LIMITS LEFT TODAY: quests ${max(0, questsPerDay - used)} · title ${_ledger('title', within: identityEvery).isEmpty ? 'yes' : 'no'} · class ${_ledger('class', within: identityEvery).isEmpty && s.profile.classAuto ? 'yes' : 'no'} · achievement ${_ledger('achievement', today: true).isEmpty ? 'yes' : 'no'} · addon ${_ledger('addon', within: addonEvery).isEmpty ? 'yes' : 'no'} · improve ${_ledger('improve', within: improveEvery).isEmpty ? 'yes' : 'no'}');
    return b.toString();
  }

  /// When no AI is reachable: the few patterns that should never go unsaid.
  static List<BrainAction> rules(List<DaySignals> days, {double sleepGoalH = 7}) {
    final full = days.where((d) => d.complete).toList();
    if (full.isEmpty) return const [];
    final streak = SignalDigest.shortStreak(full, sleepGoalH: sleepGoalH);
    final last = full.last;
    if (streak >= 3) {
      final nights = full.reversed.take(streak).toList().reversed.map((d) => SignalDigest.hm(d.sleepMin!)).join(', ');
      return [
        BrainAction('notice', {
          'title': 'SLEEP DEBT',
          'body': '$streak short nights in a row: $nights. Recovery tonight: phone down by 23:00.',
          'level': 'urgent',
        }),
        const BrainAction('quest', {'title': 'Phone down by 23:00 tonight', 'kind': 'urgent', 'stat': 'VIT', 'hours': 22, 'why': 'Sleep debt'}),
      ];
    }
    if (last.nightMin >= 60) {
      return [
        BrainAction('notice', {
          'title': 'NIGHT SCROLL',
          'body': '${last.nightMin} minutes on the phone between 00:00 and 05:00 last night. Put the phone across the room tonight.',
          'level': 'info',
        }),
      ];
    }
    return const [];
  }

  static const _roleFallback = 'You are the GAME MASTER of HES. Review the player and answer one JSON object: '
      '{"reply":"...","actions":[...]} with at most 4 moves of type notice, quest, stat, title, class or remember.';

  static String? _role;
  static Future<String> role([AssetBundle? bundle]) async {
    if (_role != null) return _role!;
    try {
      return _role = await (bundle ?? rootBundle).loadString('assets/roles/game_master.md');
    } catch (_) {
      return _roleFallback;
    }
  }
}
