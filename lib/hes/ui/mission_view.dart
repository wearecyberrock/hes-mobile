import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../brain/actions.dart';
import '../engine/missions.dart';
import '../hes_controller.dart';
import 'hes_ui.dart';

/// One mission: its steps, what HES found, what it needs from the player.
class MissionPage extends StatefulWidget {
  final String id;
  const MissionPage(this.id, {super.key});
  @override
  State<MissionPage> createState() => _MissionPageState();
}

class _MissionPageState extends State<MissionPage> {
  final _say = TextEditingController();
  bool _busy = false;
  HesController get hes => HesController.to;

  Future<void> _do(String what, {String text = '', bool close = false}) async {
    setState(() => _busy = what == 'work');
    final said = await hes.run(BrainAction('mission', {'do': what, 'id': widget.id, if (text.isNotEmpty) 'text': text}), player: 'button');
    if (!mounted) return;
    setState(() => _busy = false);
    if (close) Get.back();
    if (said != null) Hes.toast(said.length > 160 ? '${said.substring(0, 160)}…' : said);
  }

  @override
  Widget build(BuildContext context) => Obx(() {
        hes.rev.value;
        final m = Missions(hes.state.ext).byId(widget.id);
        if (m == null) return const HesPage(title: 'Mission', body: Center(child: Text('This mission is gone.')));
        final next = m.next;
        return HesPage(
          title: m.goal,
          subtitle: '${m.done} OF ${m.steps.length} STEPS · ${m.status.toUpperCase()}',
          actions: [
            PopupMenuButton<String>(
              onSelected: (v) => _do(v, close: v == 'remove'),
              itemBuilder: (_) => [if (m.status != 'stopped') const PopupMenuItem(value: 'stop', child: Text('Stop working on it')), const PopupMenuItem(value: 'remove', child: Text('Delete the mission'))],
            ),
          ],
          body: ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 40), children: [
            if (m.steps.isNotEmpty) LinearProgressIndicator(value: m.done / m.steps.length, color: Hes.gold, backgroundColor: AssimilisBrand.line),
            const SizedBox(height: 10),
            if (m.question.isNotEmpty)
              SysPanel(
                accent: Hes.gold,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('HES NEEDS YOU', style: AssimilisBrand.label(11, color: Hes.gold)),
                  const SizedBox(height: 4),
                  Text(m.question, style: AssimilisBrand.body(14)),
                  const SizedBox(height: 8),
                  TextField(controller: _say, minLines: 1, maxLines: 4, decoration: const InputDecoration(hintText: 'Your answer')),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, children: [
                    FilledButton(
                        onPressed: () {
                          final t = _say.text.trim();
                          _say.clear();
                          _do('answer', text: t.isEmpty ? 'Go on.' : t);
                        },
                        child: const Text('SEND')),
                    if (next?['who'] == 'you') OutlinedButton(onPressed: () => _do('step_done').then((_) => _do('answer', text: 'I did my part.')), child: const Text('I DID IT')),
                  ]),
                ]),
              ),
            if (m.status == 'going') ...[
              const SizedBox(height: 8),
              FilledButton(onPressed: _busy ? null : () => _do('work'), child: Text(_busy ? 'WORKING…' : 'WORK ON IT NOW')),
            ],
            const SysHeader('Steps', color: Hes.gold),
            if (m.steps.isEmpty) Text('HES is planning it.', style: AssimilisBrand.body(13, color: AssimilisBrand.muted)),
            for (final s in m.steps)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SysPanel(
                  accent: identical(s['do'], next?['do']) ? Hes.gold : Hes.sys,
                  padding: const EdgeInsets.all(10),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(s['done'] == true ? Icons.check_circle : (s['who'] == 'you' ? Icons.person_outline : Icons.smart_toy_outlined), size: 18, color: s['done'] == true ? Hes.green : AssimilisBrand.muted),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${s['do']}', style: AssimilisBrand.body(13.5)),
                        if ('${s['result'] ?? ''}'.isNotEmpty) Text('${s['result']}', style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
                      ]),
                    ),
                  ]),
                ),
              ),
            if (m.log.isNotEmpty) ...[
              const SysHeader('What happened'),
              for (final l in m.log.reversed.take(12)) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $l', style: AssimilisBrand.body(12, color: AssimilisBrand.muted))),
            ],
          ]),
        );
      });
}
