import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../brain/actions.dart';
import '../engine/models.dart';
import '../engine/plan.dart';
import '../engine/pulse.dart';
import '../engine/stat_lab.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'hes_ui.dart';

/// GROWTH: how the player follows through against their own normal, what is behind it, and where each stat comes from.
class GrowthView extends StatelessWidget {
  const GrowthView({super.key});
  HesController get hes => HesController.to;

  static (String, Color) look(PulseState s) => switch (s) {
        PulseState.fresh => ('GETTING TO KNOW YOU', Hes.sys),
        PulseState.steady => ('STEADY', Hes.green),
        PulseState.rising => ('RISING', Hes.gold),
        PulseState.slipping => ('SLIPPING', Hes.gold),
        PulseState.down => ('DOWN', Hes.red),
      };

  Future<void> _run(String type, [Map<String, dynamic> args = const {}]) async {
    final said = await hes.run(BrainAction(type, args), player: 'button');
    if (said != null) Hes.toast(said);
  }

  @override
  Widget build(BuildContext context) => HesPage(
        title: 'Growth',
        subtitle: 'MEASURED AGAINST YOUR OWN NORMAL',
        body: Obx(() {
          hes.rev.value;
          final p = hes.pulse, lab = StatLab(hes.e);
          final old = p.oldAndNew, week = p.last(7), risky = p.riskyHours;
          final (name, color) = look(p.state);
          return ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 40), children: [
            SysPanel(
              accent: color,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(name, style: AssimilisBrand.display(18, color: color))),
                  Text('${p.score}', style: AssimilisBrand.display(30, color: color)),
                  Text(' /100', style: AssimilisBrand.label(11)),
                ]),
                Text(p.state == PulseState.fresh ? 'I need a few more days before I can tell what is normal for you.' : 'Last 3 days ${(p.lately * 100).round()}%. Your normal is ${(p.normal * 100).round()}%.', style: AssimilisBrand.body(13, color: AssimilisBrand.muted)),
                for (final s in p.signs) Padding(padding: const EdgeInsets.only(top: 6), child: Text('• $s', style: AssimilisBrand.body(13))),
                if (p.state == PulseState.slipping || p.state == PulseState.down) ...[
                  const SizedBox(height: 10),
                  FilledButton(onPressed: () => _run('rescue'), child: const Text('GIVE ME THE SHORT LIST')),
                ],
              ]),
            ),
            if (week.isNotEmpty) ...[
              const SysHeader('Last 7 days'),
              for (final d in week.reversed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    SizedBox(width: 44, child: Text(Plan.dayNames[d.date.weekday - 1].substring(0, 3), style: AssimilisBrand.label(11))),
                    Expanded(child: HudBar(d.ratio, color: d.ratio >= p.normal ? Hes.green : Hes.gold, height: 7)),
                    SizedBox(width: 52, child: Text('${d.done} of ${d.all}', textAlign: TextAlign.right, style: AssimilisBrand.label(11, color: AssimilisBrand.text))),
                  ]),
                ),
            ],
            const SysHeader('What I noticed', color: Hes.gold),
            if (p.patterns.isEmpty && risky.isEmpty) Text('I need about two weeks of days before I can see patterns.', style: AssimilisBrand.body(13, color: AssimilisBrand.muted)),
            for (final x in p.patterns) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $x', style: AssimilisBrand.body(13))),
            if (risky.isNotEmpty) Text('• Your apps pull hardest around ${risky.map((r) => Plan.clock(r.hour * 60)).join(', ')}.', style: AssimilisBrand.body(13)),
            if (old != null) ...[
              const SysHeader('Old you, new you', color: Hes.green),
              for (final r in old)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(child: Text(r.what, style: AssimilisBrand.body(13))),
                    Text('${r.then}  →  ', style: AssimilisBrand.body(13, color: AssimilisBrand.muted)),
                    Text(r.now, style: AssimilisBrand.body(13, w: FontWeight.w700, color: r.better ? Hes.green : Hes.gold)),
                  ]),
                ),
            ],
            const SysHeader('Stat tests', color: Hes.sys),
            Text('A test moves its stat toward what was measured, once a week.', style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
            const SizedBox(height: 6),
            for (final t in StatLab.tests) _test(context, lab, t),
            const SysHeader('Why your stats are what they are', color: Hes.gold),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('HES places new points', style: AssimilisBrand.body(14)),
              subtitle: Text('Where your real work of the last two weeks was, with the reason.', style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
              value: lab.auto,
              onChanged: (v) => _run('stats_auto', {'on': v}),
            ),
            for (final (i, x) in lab.log.reversed.take(8).indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 44, child: Text('${x['stat']}', style: AssimilisBrand.display(12, color: Hes.statColor(StatId.values.byName('${x['stat']}'))))),
                  Expanded(child: Text('${(x['from'] as num).toStringAsFixed(1)} → ${(x['to'] as num).toStringAsFixed(1)} · ${x['why']}', style: AssimilisBrand.body(12.5))),
                  if (i == 0) TextButton(onPressed: () => _run('stats_auto', const {'undo': true}), child: const Text('UNDO')),
                ]),
              ),
            const SysHeader('Helpers'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Ask "why are you here?"', style: AssimilisBrand.body(14)),
              subtitle: Text('When you open an app that is under Focus Shield.', style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
              value: hes.state.ext['askWhy'] != false,
              onChanged: (v) => _run('ask_why', {'on': v}),
            ),
            SysPanel(
              accent: Hes.green,
              child: Row(children: [
                const Icon(Icons.favorite_outline, color: Hes.green),
                const SizedBox(width: 10),
                Expanded(child: Text('Health Connect: sleep, workouts, steps and resting heart from your watch. Read only, and never synced. My brain only hears things like "you sleep less than usual".', style: AssimilisBrand.body(12.5))),
                TextButton(
                  onPressed: () async {
                    final said = await hes.healthSync();
                    if (said.startsWith('Read')) return Hes.toast(said);
                    Hes.toast(await HesNative.healthAsk() ?? 'Allow it, then come back and tap this again.');
                  },
                  child: Text(hes.state.ext['healthAt'] == null ? 'CONNECT' : 'READ NOW'),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: () => Get.to(() => HesPage(title: 'Your week', body: ListView(padding: const EdgeInsets.all(16), children: [Text(p.week(), style: AssimilisBrand.body(14.5))]))), child: const Text('SHOW MY WEEK')),
          ]);
        }),
      );

  Widget _test(BuildContext context, StatLab lab, StatTest t) {
    final h = lab.history(t.id), last = h.lastOrNull, m = t.kind == 'data' ? lab.measured(t.id) : null;
    String n(num v) => v % 1 == 0 ? '${v.toInt()}' : v.toStringAsFixed(1);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SysPanel(
        accent: Hes.statColor(t.stat),
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        child: Row(children: [
          SizedBox(width: 40, child: Text(t.stat.name, style: AssimilisBrand.display(12, color: Hes.statColor(t.stat)))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.name, style: AssimilisBrand.body(13.5, w: FontWeight.w600)),
              Text(
                  t.kind == 'data' && last == null
                      ? (m == null ? 'Needs more days' : 'Now ${n(m)} ${t.unit}')
                      : last == null
                          ? 'Not tested yet'
                          : '${n(last['v'] as num)} ${t.unit} · ${last['score']}/100${h.length > 1 ? ' · before: ${n(h[h.length - 2]['v'] as num)}' : ''}',
                  style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
            ]),
          ),
          TextButton(
            onPressed: t.kind == 'data'
                ? (m == null ? null : () => _run('stat_test', {'id': t.id, 'value': m}))
                : () async {
                    final v = await Get.to<double>(() => StatTestPage(t));
                    if (v != null) await _run('stat_test', {'id': t.id, 'value': v});
                  },
            child: Text(t.kind == 'data' ? 'USE IT' : 'TEST'),
          ),
        ]),
      ),
    );
  }
}

/// Runs one test and gives its number back.
class StatTestPage extends StatefulWidget {
  final StatTest test;
  const StatTestPage(this.test, {super.key});
  @override
  State<StatTestPage> createState() => _StatTestPageState();
}

class _StatTestPageState extends State<StatTestPage> {
  final _r = Random();
  final _in = TextEditingController();
  final _focus = FocusNode();
  Timer? _t;
  bool started = false;
  int left = 0, right = 0, round = 0, miss = 0, len = 4, best = 3;
  String shown = '';
  int answer = 0;
  bool? green;
  bool tapped = false;
  final answers = <int, int>{};
  final _watch = Stopwatch();

  StatTest get t => widget.test;

  @override
  void dispose() {
    _t?.cancel();
    _in.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _end(double v) {
    _t?.cancel();
    Get.back(result: v);
  }

  void _start() {
    setState(() => started = true);
    switch (t.kind) {
      case 'timer':
        _watch.start();
        _t = Timer.periodic(const Duration(milliseconds: 200), (_) => setState(() {}));
      case 'digits':
        _nextDigits();
      case 'sums':
        left = 60;
        _nextSum();
        _t = Timer.periodic(const Duration(seconds: 1), (_) {
          if (--left <= 0) return _end(right.toDouble());
          setState(() {});
        });
      case 'gonogo':
        _nextLight();
    }
  }

  void _nextDigits() {
    _in.clear();
    setState(() => shown = [for (var i = 0; i < len; i++) i == 0 ? 1 + _r.nextInt(9) : _r.nextInt(10)].join());
    _t = Timer(Duration(milliseconds: 700 + 550 * len), () {
      if (!mounted) return;
      setState(() => answer = 1); // now they type
      _focus.requestFocus();
    });
  }

  void _checkDigits() {
    if (_in.text.trim() == shown) {
      best = max(best, len);
      miss = 0;
      len++;
    } else if (++miss >= 2 || len >= 14) {
      return _end(best.toDouble());
    }
    answer = 0;
    _nextDigits();
  }

  void _nextSum() {
    final a = 3 + _r.nextInt(27), b = 2 + _r.nextInt(18);
    final (String s, int v) = switch (_r.nextInt(3)) { 0 => ('$a + $b', a + b), 1 => ('${a + b} − $b', a), _ => ('${2 + a % 10} × ${2 + b % 9}', (2 + a % 10) * (2 + b % 9)) };
    _in.clear();
    setState(() {
      shown = s;
      answer = v;
    });
  }

  void _nextLight() {
    if (round >= 40) return _end(100 * right / 40);
    setState(() => green = null);
    _t = Timer(Duration(milliseconds: 350 + _r.nextInt(500)), () {
      if (!mounted) return;
      setState(() {
        green = _r.nextInt(100) < 70;
        tapped = false;
        round++;
      });
      _t = Timer(const Duration(milliseconds: 650), () {
        if (green == tapped) right++;
        if (mounted) _nextLight();
      });
    });
  }

  Widget _number(String hint, void Function() done) => TextField(
        controller: _in,
        focusNode: _focus,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.\-]'))],
        textAlign: TextAlign.center,
        style: AssimilisBrand.display(28),
        decoration: InputDecoration(hintText: hint),
        onChanged: t.kind == 'sums'
            ? (v) {
                if (int.tryParse(v) == answer) {
                  right++;
                  _nextSum();
                }
              }
            : null,
        onSubmitted: (_) => done(),
      );

  @override
  Widget build(BuildContext context) => HesPage(
        title: t.name,
        subtitle: '${t.stat.name} · ${t.stat.label.toUpperCase()}',
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            Text(t.how, style: AssimilisBrand.body(15), textAlign: TextAlign.center),
            const SizedBox(height: 24),
            Expanded(child: Center(child: _body())),
          ]),
        ),
      );

  Widget _body() {
    if (t.kind == 'number') {
      void done() {
        final v = double.tryParse(_in.text);
        v == null ? Hes.toast('Type the number.') : _end(v);
      }

      return Column(mainAxisSize: MainAxisSize.min, children: [_number(t.unit, done), const SizedBox(height: 16), FilledButton(onPressed: done, child: const Text('SAVE'))]);
    }
    if (t.kind == 'questions') {
      return ListView(shrinkWrap: true, children: [
        for (final (i, q) in t.questions.indexed) ...[
          Text(q, style: AssimilisBrand.body(14)),
          Wrap(spacing: 6, children: [
            for (final (v, l) in const [(0, 'Never'), (1, 'A little'), (2, 'Some'), (3, 'Mostly'), (4, 'Fully')]) ChoiceChip(label: Text(l), selected: answers[i] == v, onSelected: (_) => setState(() => answers[i] = v)),
          ]),
          const SizedBox(height: 12),
        ],
        FilledButton(onPressed: answers.length < t.questions.length ? null : () => _end(answers.values.fold<int>(0, (a, b) => a + b).toDouble()), child: const Text('SAVE')),
      ]);
    }
    if (!started) return FilledButton(onPressed: _start, child: const Text('START'));
    return switch (t.kind) {
      'timer' => Column(mainAxisSize: MainAxisSize.min, children: [
          Text((_watch.elapsedMilliseconds / 1000).toStringAsFixed(1), style: AssimilisBrand.display(56, color: Hes.gold)),
          const SizedBox(height: 20),
          FilledButton(onPressed: () => _end((_watch.elapsedMilliseconds / 1000).roundToDouble()), child: const Text('STOP')),
        ]),
      'digits' => answer == 0 ? Text(shown, style: AssimilisBrand.display(44, color: Hes.gold)) : Column(mainAxisSize: MainAxisSize.min, children: [_number('$len digits', _checkDigits), const SizedBox(height: 16), FilledButton(onPressed: _checkDigits, child: const Text('CHECK'))]),
      'sums' => Column(mainAxisSize: MainAxisSize.min, children: [
          Text('$left s · $right right', style: AssimilisBrand.label(13)),
          const SizedBox(height: 12),
          Text(shown, style: AssimilisBrand.display(40, color: Hes.gold)),
          const SizedBox(height: 12),
          _number('answer', () {}),
          TextButton(onPressed: _nextSum, child: const Text('SKIP')),
        ]),
      _ => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => tapped = green != null || tapped,
          child: SizedBox.expand(
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(radius: 80, backgroundColor: green == null ? AssimilisBrand.line : (green! ? Hes.green : Hes.red), child: Text(green == null ? '' : (green! ? 'TAP' : 'NO'), style: AssimilisBrand.display(26, color: Colors.black))),
                const SizedBox(height: 16),
                Text('$round of 40', style: AssimilisBrand.label(12)),
              ]),
            ),
          ),
        ),
    };
  }
}
