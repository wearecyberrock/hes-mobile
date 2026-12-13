import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../hub/brand.dart';
import '../hes_controller.dart';
import '../phone/auto_mode.dart';
import 'hes_ui.dart';

/// System → Auto mode: the kill switch, one toggle per action type, its limits, and the action log.
class AutoModeView extends StatelessWidget {
  const AutoModeView({super.key});

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'Auto mode',
      subtitle: 'WHAT HES DOES WITHOUT ASKING',
      body: Obx(() {
        hes.rev.value;
        final am = AutoMode(hes.state.ext);
        final log = am.log.reversed.take(120).toList();
        return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 40), children: [
          SysPanel(
            accent: am.killed ? Hes.red : Hes.sys,
            child: Row(children: [
              Icon(am.killed ? Icons.power_settings_new : Icons.bolt, color: am.killed ? Hes.red : Hes.sys),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(am.killed ? 'KILL SWITCH ON' : 'KILL SWITCH', style: AssimilisBrand.label(13, color: am.killed ? Hes.red : AssimilisBrand.text)),
                  Text(
                      am.killed
                          ? 'Everything asks you first. Auto-replies are paused. Turn it off to let your toggles work again.'
                          : 'One tap stops every auto action, the running phone task and auto-replies. You can also say "kill switch".',
                      style: AssimilisBrand.label(9)),
                ]),
              ),
              Switch(value: am.killed, activeThumbColor: Hes.red, onChanged: (v) => hes.setKill(v)),
            ]),
          ),
          const SysHeader('Actions'),
          for (final k in AutoMode.kinds) _KindTile(kind: k, am: am),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
                'Off = HES asks first (the Allow card on screen, or the chat opened with your text typed). '
                'Paying, buying, transfers and deleting always ask, whatever is on here. '
                'Limits keep the pace human: Instagram and TikTok ban accounts that like or comment at bot speed.',
                style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
          ),
          SysHeader('Action log', trailing: log.isEmpty ? null : Text('${am.log.length} kept', style: AssimilisBrand.label(9))),
          if (log.isEmpty) const HudNote('Nothing yet. Every send, comment, like, post and tool call HES makes shows up here.'),
          for (final r in log) _LogRow(r),
        ]);
      }),
    );
  }
}

class _KindTile extends StatelessWidget {
  final String kind;
  final AutoMode am;
  const _KindTile({required this.kind, required this.am});

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final l = am.limit(kind);
    final now = DateTime.now().millisecondsSinceEpoch;
    final today = am.countSince(kind, now - const Duration(days: 1).inMilliseconds);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SysPanel(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        accent: am.enabled(kind) ? Hes.green : AssimilisBrand.faint,
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(AutoMode.labels[kind]!.toUpperCase(), style: AssimilisBrand.label(12, color: AssimilisBrand.text)),
              Text(AutoMode.help[kind]!, style: AssimilisBrand.label(9)),
              GestureDetector(
                onTap: () => _editLimits(context, hes),
                child: Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text('${l.perHour}/hour · ${l.perDay}/day · ${l.gapSec}s apart · $today in 24 h  ✎', style: AssimilisBrand.label(9, color: Hes.sysSoft)),
                ),
              ),
            ]),
          ),
          Switch(
            value: am.isOn(kind),
            activeThumbColor: Hes.green,
            onChanged: (v) {
              am.setOn(kind, v);
              hes.e.event('system', 'Auto mode: ${AutoMode.labels[kind]} ${v ? 'ON' : 'off'}');
              hes.changed();
            },
          ),
        ]),
      ),
    );
  }

  Future<void> _editLimits(BuildContext context, HesController hes) async {
    final l = am.limit(kind);
    final hour = TextEditingController(text: '${l.perHour}');
    final day = TextEditingController(text: '${l.perDay}');
    final gap = TextEditingController(text: '${l.gapSec}');
    Widget field(String label, TextEditingController c) => TextField(controller: c, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: label));
    final ok = await Get.dialog<bool>(AlertDialog(
      title: Text('${AutoMode.labels[kind]} limits'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        field('Most per hour', hour),
        field('Most per day', day),
        field('Seconds between two', gap),
      ]),
      actions: [
        TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
        TextButton(onPressed: () => Get.back(result: true), child: const Text('SAVE')),
      ],
    ));
    if (ok != true) return;
    int n(TextEditingController c, int d) => int.tryParse(c.text.trim()) ?? d;
    am.setLimit(kind, AutoLimit(n(hour, l.perHour), n(day, l.perDay), n(gap, l.gapSec)));
    hes.changed();
  }
}

class _LogRow extends StatelessWidget {
  final Map<String, dynamic> r;
  const _LogRow(this.r);

  @override
  Widget build(BuildContext context) {
    final t = DateTime.fromMillisecondsSinceEpoch((r['at'] as num?)?.toInt() ?? 0);
    final when = '${t.day}/${t.month} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final auto = r['auto'] == true;
    final ok = r['ok'] != false;
    final what = [r['app'], r['target']].where((x) => x != null && '$x'.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SysPanel(
        padding: const EdgeInsets.all(10),
        accent: ok ? (auto ? Hes.green : Hes.sys) : Hes.red,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('${AutoMode.labels[r['kind']] ?? r['kind']}'.toUpperCase(), style: AssimilisBrand.label(10, color: AssimilisBrand.text)),
            const SizedBox(width: 8),
            Text(auto ? 'AUTO' : 'ASKED', style: AssimilisBrand.label(9, color: auto ? Hes.green : Hes.sysSoft)),
            const Spacer(),
            Text(when, style: AssimilisBrand.label(9)),
          ]),
          if (what.isNotEmpty) Text(what, style: AssimilisBrand.label(10)),
          if ('${r['text'] ?? ''}'.isNotEmpty) Text('"${r['text']}"', style: AssimilisBrand.label(10, color: AssimilisBrand.faint)),
          if ('${r['result'] ?? ''}'.isNotEmpty) Text('→ ${r['result']}', style: AssimilisBrand.label(9, color: ok ? AssimilisBrand.faint : Hes.red)),
        ]),
      ),
    );
  }
}
