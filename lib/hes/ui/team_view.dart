import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../brain/actions.dart';
import '../brain/token_meter.dart';
import '../engine/act_log.dart';
import '../engine/team.dart';
import '../hes_controller.dart';
import 'hes_ui.dart';

/// OPERATIONS: HES's team, what each did by itself and why (with UNDO), the lessons it keeps and the weekly exam.
class TeamView extends StatefulWidget {
  const TeamView({super.key});
  @override
  State<TeamView> createState() => _TeamViewState();
}

class _TeamViewState extends State<TeamView> {
  HesController get hes => HesController.to;
  static const colors = {'judge1': Hes.gold, 'judge2': Hes.green, 'lawyer': Hes.purple, 'fixer': Hes.red};
  String said = '', busy = '';
  static TextStyle get dim => AssimilisBrand.body(12.5, color: AssimilisBrand.muted);

  Future<void> _do(String what, Map<String, dynamic> args) async {
    if (busy.isNotEmpty) return;
    setState(() => busy = what);
    final r = await hes.run(BrainAction('team', args), player: 'button').catchError((Object e) => '$e');
    if (mounted) {
      setState(() {
        busy = '';
        said = r ?? '';
      });
    }
  }

  Future<void> _ask(String title, Map<String, dynamic> args) async {
    final c = TextEditingController();
    final q = await Get.dialog<String>(AlertDialog(
      title: Text(title, style: AssimilisBrand.body(16, w: FontWeight.w700)),
      content: TextField(controller: c, autofocus: true, minLines: 1, maxLines: 4),
      actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), FilledButton(onPressed: () => Get.back(result: c.text.trim()), child: const Text('ASK'))],
    ));
    if (q != null && q.isNotEmpty) await _do('Thinking', {...args, 'question': q});
  }

  static String _when(Object? at) {
    final d = DateTime.fromMillisecondsSinceEpoch((at as num?)?.toInt() ?? 0);
    return '${d.day}/${d.month} ${d.hour}:${d.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _open(Mind m) async {
    await Get.bottomSheet<void>(
      SafeArea(
        child: Obx(() {
          hes.rev.value;
          final t = hes.team, l = t.notes(m.id);
          return Container(
            constraints: BoxConstraints(maxHeight: Get.height * .75),
            decoration: const BoxDecoration(color: Hes.bg, borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(18), children: [
              Text(m.name, style: AssimilisBrand.body(17, w: FontWeight.w700, color: colors[m.id] ?? Hes.sys)),
              Text(m.job, style: dim),
              Text('Tokens: ${TokenMeter.short(hes.mindStats(m).today)} today, ${TokenMeter.short(hes.mindStats(m).total)} in all (estimated)', style: dim),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton(
                    onPressed: () {
                      Get.back<void>();
                      _ask('Ask ${m.name}', {'do': 'ask', 'who': m.id});
                    },
                    child: const Text('ASK')),
                OutlinedButton(
                    onPressed: () {
                      t.speak(m.id);
                      hes.changed();
                      Get.back<void>();
                      hes.openCore();
                    },
                    child: Text(m.id == 'hes' ? 'BRING HES BACK' : 'TALK TO THIS ONE')),
                if (!Team.fixed.contains(m.id))
                  OutlinedButton(
                      onPressed: () {
                        t.setOn(m.id, !t.isOn(m.id));
                        hes.changed();
                      },
                      child: Text(t.isOn(m.id) ? 'TURN OFF' : 'TURN ON')),
              ]),
              const SizedBox(height: 14),
              Text(l.isEmpty ? 'No memories yet.' : 'What it remembers', style: AssimilisBrand.body(13.5, w: FontWeight.w600)),
              for (final (i, x) in l.indexed.toList().reversed)
                Row(children: [
                  Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text('${x['t']}${((x['n'] as num?) ?? 1) > 1 ? ' (${x['n']} times)' : ''}', style: AssimilisBrand.body(13)))),
                  IconButton(
                      tooltip: 'Forget',
                      onPressed: () {
                        t.forget(m.id, i);
                        hes.changed();
                      },
                      icon: const Icon(Icons.close, size: 17)),
                ]),
            ]),
          );
        }),
      ),
      isScrollControlled: true,
    );
  }

  /// One member: what it costs, what it keeps, and when it last did something.
  Widget _member(Mind m, Team t) {
    final s = hes.mindStats(m), color = colors[m.id] ?? Hes.sys, day = TokenMeter.instance.today.value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        onTap: () => _open(m),
        child: SysPanel(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
          accent: color,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(t.speaking.id == m.id ? Icons.record_voice_over : t.isOn(m.id) ? Icons.circle : Icons.circle_outlined, size: 13, color: color),
              const SizedBox(width: 8),
              Expanded(child: Text(m.name, style: AssimilisBrand.body(14, w: FontWeight.w700))),
              Text('${TokenMeter.short(s.today)} today', style: AssimilisBrand.body(12.5, w: FontWeight.w600, color: color)),
            ]),
            const SizedBox(height: 5),
            LinearProgressIndicator(value: day <= 0 ? 0 : (s.today / day).clamp(0, 1).toDouble(), minHeight: 3, color: color, backgroundColor: AssimilisBrand.faint.withValues(alpha: .25)),
            const SizedBox(height: 5),
            Text(
                '${TokenMeter.short(s.total)} tokens in all${s.calls > 0 ? ' · ${s.calls} jobs' : ''} · memory ${s.memories}${s.room > 0 ? ' of ${s.room}' : ' facts'} · ${s.at == 0 ? 'not used yet' : 'last ${_when(s.at)}'}${t.isOn(m.id) ? '' : ' · off'}',
                style: dim),
          ]),
        ),
      ),
    );
  }

  bool allActs = false;

  /// Every action, with what was asked, what HES said and what really changed.
  List<Widget> _acts() {
    final l = ActLog(hes.state.ext).all.reversed.toList();
    return [
      const SysHeader('Action log'),
      Text(l.isEmpty ? 'Nothing yet. Everything I do for you is written here, with what really changed.' : 'What I did, what I said, and what really changed. The last part is checked in my saved data, not my word.', style: dim),
      const SizedBox(height: 8),
      for (final x in l.take(allActs ? ActLog.max : 5))
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SysPanel(
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
            accent: _proofColor(x),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${x['by'] ?? 'HES'} · ${_when(x['at'])} · ${x['asked']}', style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
              Text('${'${x['type']}'.replaceAll('_', ' ')}${'${x['what']}'.isEmpty ? '' : ' · ${x['what']}'}', style: AssimilisBrand.body(13.5, w: FontWeight.w600)),
              if ('${x['said']}'.isNotEmpty) Text('I said: ${x['said']}', style: dim),
              Text(ActLog.proofLine(x), style: AssimilisBrand.body(12.5, color: _proofColor(x))),
            ]),
          ),
        ),
      if (l.length > 5) TextButton(onPressed: () => setState(() => allActs = !allActs), child: Text(allActs ? 'SHOW LESS' : 'SHOW ALL ${l.length}')),
    ];
  }

  static Color _proofColor(Map x) => switch (ActLog.proof(x)) { 'changed' => Hes.green, 'nothing' || 'failed' => Hes.red, 'phone' => Hes.gold, _ => Hes.sys };

  @override
  Widget build(BuildContext context) => HesPage(
        title: 'Operations',
        subtitle: 'THE TEAM, WHAT IT DID, AND WHY',
        body: Obx(() {
          hes.rev.value;
          final t = hes.team, ops = t.ops.reversed.take(60).toList(), exams = t.exams, last = exams.lastOrNull, lessons = t.lessons;
          return ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 40), children: [
            Text('Today ${TokenMeter.short(TokenMeter.instance.today.value)} tokens · since install ${TokenMeter.short(TokenMeter.instance.total.value)} (estimated)', style: dim),
            const SizedBox(height: 8),
            ..._acts(),
            const SysHeader('The team'),
            for (final m in Team.minds) _member(m, t),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton(onPressed: busy.isEmpty ? () => _ask('What should they decide?', {'do': 'court'}) : null, child: const Text('ASK THE COURT')),
              OutlinedButton(onPressed: busy.isEmpty ? () => _do('Night shift', {'do': 'shift'}) : null, child: const Text('RUN THE NIGHT SHIFT NOW')),
              OutlinedButton(onPressed: busy.isEmpty ? () => _do('Exam', {'do': 'exam'}) : null, child: const Text('TAKE THE EXAM')),
            ]),
            if (busy.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('$busy…', style: dim), const SizedBox(height: 6), const LinearProgressIndicator()])),
            if (said.isNotEmpty && busy.isEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: SysPanel(child: SelectableText(said, style: AssimilisBrand.body(13.5)))),
            const SysHeader('What they did'),
            if (ops.isEmpty) Text('Nothing yet. They work at night while the phone charges.', style: dim),
            for (final x in ops)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SysPanel(
                  padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
                  accent: colors[x['by']] ?? Hes.sys,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${Team.mind('${x['by']}')?.name ?? 'HES'} · ${_when(x['at'])}${x['kind'] == 'undone' ? ' · taken back' : x['kind'] == 'idea' ? ' · idea' : ''}', style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
                        Text('${x['what']}', style: AssimilisBrand.body(13.5, w: FontWeight.w600)),
                        if ('${x['why'] ?? ''}'.isNotEmpty) Text('Why: ${x['why']}', style: dim),
                      ]),
                    ),
                    if (x['was'] is Map) TextButton(onPressed: () => _do('Undo', {'do': 'undo', 'id': x['id']}), child: const Text('UNDO')),
                    if (x['by'] == 'fixer' && x['kind'] == 'idea')
                      TextButton(
                          onPressed: () async {
                            final r = await hes.run(BrainAction('laptop', {'task': 'In the hes-mobile repository, find the cause of this error and fix it with a test, on a new branch: ${x['what']}'}), player: 'button');
                            if (mounted) setState(() => said = r ?? '');
                          },
                          child: const Text('SEND TO LAPTOP')),
                  ]),
                ),
              ),
            const SysHeader('Lessons I keep', color: Hes.gold),
            if (lessons.isEmpty) Text('When you say "no, not that", I learn from it at night. A lesson only stays if my exam does not get worse.', style: dim),
            for (final (i, x) in lessons.indexed)
              Row(children: [
                Expanded(child: Text('${x['t']}', style: AssimilisBrand.body(13.5))),
                IconButton(
                    tooltip: 'Forget this lesson',
                    onPressed: () {
                      hes.state.ext['lessons'] = [...lessons]..removeAt(i);
                      hes.changed();
                    },
                    icon: const Icon(Icons.close, size: 18)),
              ]),
            const SysHeader('The weekly exam', color: Hes.green),
            Text(last == null ? 'Twenty fixed messages. I say what I would do, nothing is really done, and the score shows if I got better or worse.' : '${last['right']} of ${last['of']} right on ${_when(last['at'])}.', style: last == null ? dim : AssimilisBrand.body(15, w: FontWeight.w700)),
            if (exams.length > 1) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Before: ${exams.reversed.skip(1).take(8).map((x) => x['right']).join(', ')}', style: dim)),
            for (final w in (last?['wrong'] as List? ?? const [])) Padding(padding: const EdgeInsets.only(top: 4), child: Text('✗ $w', style: dim)),
          ]);
        }),
      );
}
