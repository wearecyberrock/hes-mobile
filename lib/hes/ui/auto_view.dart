import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../hub/brand.dart';
import '../hes_controller.dart';
import '../engine/screen_memory.dart';
import '../phone/auto_mode.dart';
import '../phone/undo_window.dart';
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
          const SysHeader('Undo window'),
          Text('Automatic messages, comments and posts wait this long behind an UNDO notification first.', style: AssimilisBrand.label(9)),
          Wrap(spacing: 6, children: [
            for (final s in const [0, 5, 10, 20, 30])
              ChoiceChip(
                key: ValueKey('undo_$s'),
                label: Text(s == 0 ? 'OFF' : '$s S'),
                selected: am.undoSeconds == s,
                onSelected: (_) {
                  am.undoSeconds = s;
                  hes.changed();
                },
              ),
          ]),
          const SysHeader('Voice notes go to'),
          const _VoiceAllowEditor(),
          const SysHeader('Screen memory'),
          const _ScreenMemoryPanel(),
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

/// Who may get voice notes in the owner's cloned Fish voice. Nobody until the owner adds them.
class _VoiceAllowEditor extends StatefulWidget {
  const _VoiceAllowEditor();
  @override
  State<_VoiceAllowEditor> createState() => _VoiceAllowEditorState();
}

class _VoiceAllowEditorState extends State<_VoiceAllowEditor> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final va = VoiceAllow(hes.state.ext);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Voice notes in your Fish voice only go to these contacts (names as saved in WhatsApp / Telegram, or numbers). '
          'Empty = nobody.', style: AssimilisBrand.label(9)),
      Wrap(spacing: 6, runSpacing: 4, children: [
        for (final n in va.names)
          InputChip(
            label: Text(n),
            onDeleted: () {
              va.remove(n);
              hes.changed();
              setState(() {});
            },
          ),
      ]),
      Row(children: [
        Expanded(child: TextField(key: const ValueKey('voice_allow_field'), controller: _c, decoration: const InputDecoration(labelText: 'Add a contact'))),
        TextButton(
          onPressed: () {
            va.add(_c.text);
            _c.clear();
            hes.changed();
            setState(() {});
          },
          child: const Text('ADD'),
        ),
      ]),
    ]);
  }
}

/// Screen memory: the toggle, how long notes last, how many there are, and FORGET.
class _ScreenMemoryPanel extends StatefulWidget {
  const _ScreenMemoryPanel();
  @override
  State<_ScreenMemoryPanel> createState() => _ScreenMemoryPanelState();
}

class _ScreenMemoryPanelState extends State<_ScreenMemoryPanel> {
  @override
  void initState() {
    super.initState();
    ScreenMemory.instance.load().then((_) => mounted ? setState(() {}) : null);
  }

  @override
  Widget build(BuildContext context) {
    final m = ScreenMemory.instance;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('Remember what HES saw', style: AssimilisBrand.label(11)),
        subtitle: Text(
            'Short text notes (app, who, when, what happened), never screenshots. Never banking, payment or password '
            'apps, and never a screen with passwords, codes or card numbers. ${m.notes.length} notes kept.',
            style: AssimilisBrand.label(9)),
        value: m.on,
        onChanged: (v) async {
          await m.setOn(v);
          setState(() {});
        },
      ),
      Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('KEEP FOR', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
        for (final d in const [7, 30, 90])
          ChoiceChip(
            label: Text('$d DAYS'),
            selected: m.days == d,
            onSelected: (_) async {
              await m.setDays(d);
              setState(() {});
            },
          ),
        OutlinedButton(
          key: const ValueKey('forget_screen_memory'),
          onPressed: () async {
            final n = await m.forget();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forgot $n screen notes.')));
            setState(() {});
          },
          child: const Text('FORGET ALL'),
        ),
      ]),
    ]);
  }
}
