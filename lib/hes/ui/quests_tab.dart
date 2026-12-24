import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../engine/biometric_raids.dart';
import '../engine/models.dart';
import '../hes_controller.dart';
import 'boss_raid_view.dart';
import 'hes_ui.dart';
import 'holo_widgets.dart';
import 'plan_view.dart';
import 'self_pages.dart';

/// QUESTS: today's dailies, biometric boss raids, then urgent / dungeon / boss / side quests. Tap +1 to log progress, the check to clear.
class QuestsTab extends StatelessWidget {
  const QuestsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return Obx(() {
      hes.rev.value;
      final e = hes.e;
      final dailies = e.todaysDailies;
      final open = hes.state.quests.where((q) => !q.completed && q.kind != QuestKind.daily).toList()
        ..sort((a, b) => _order(a.kind).compareTo(_order(b.kind)));
      final done = hes.state.quests.where((q) => q.completed && q.kind != QuestKind.daily).toList().reversed.take(8).toList();
      final cleared = dailies.where((q) => q.completed).length;
      final activeRaids = BiometricRaidEngine(hes.state.ext).activeRaids;
      final ratio = dailies.isEmpty ? 0.0 : cleared / dailies.length;
      return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 110), children: [
        // ── DAILY COMPLETION + BIOMETRIC BOSS RAID HERO ──
        SysPanel(
          accent: activeRaids.isNotEmpty ? Hes.red : (e.dailiesCleared ? Hes.green : Hes.sys),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              HoloArcGauge(
                size: 74,
                progress: ratio,
                valueText: '$cleared/${dailies.length}',
                label: 'DAILIES',
                color: e.dailiesCleared ? Hes.green : Hes.sys,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    e.dailiesCleared ? 'ALL DAILIES CLEARED' : 'DAILY EVOLUTION PROTOCOL',
                    style: AssimilisBrand.display(13, color: e.dailiesCleared ? Hes.green : Hes.sysSoft),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    activeRaids.isNotEmpty
                        ? 'LIVE BOSS: ${activeRaids.first.title} (${(activeRaids.first.progress * 100).round()}%)'
                        : 'Clear dailies to protect streak & lift Focus Shields.',
                    style: AssimilisBrand.label(9.5, color: activeRaids.isNotEmpty ? Hes.red : AssimilisBrand.muted),
                  ),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    HoloPill(
                      activeRaids.isNotEmpty ? 'OPEN RAID ARENA' : 'BOSS RAIDS & WATCH',
                      color: activeRaids.isNotEmpty ? Hes.red : Hes.gold,
                      icon: Icons.monitor_heart,
                      pulsing: activeRaids.isNotEmpty,
                      onTap: () => SelfView.open(const BossRaidView()),
                    ),
                  ]),
                ]),
              ),
            ]),
          ]),
        ),
        const PlanStrip(),
        SysHeader('Daily quests', trailing: Text('$cleared / ${dailies.length}', style: AssimilisBrand.label(11, color: cleared == dailies.length && dailies.isNotEmpty ? Hes.green : Hes.sysSoft))),
        if (dailies.isEmpty) const HudNote('Dailies are issued at 04:00.'),
        for (final q in dailies) _QuestCard(q),
        if (e.dailiesCleared)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('ALL DAILIES CLEARED // Shields that wait for quests are lifted.', style: AssimilisBrand.label(10, color: Hes.green)),
          ),
        const SysHeader('Active quests'),
        if (open.isEmpty) const HudNote('No open quests. Ask the Core for one, or add your own with +.'),
        for (final q in open) _QuestCard(q),
        if (done.isNotEmpty) ...[
          const SysHeader('Cleared', color: AssimilisBrand.faint),
          for (final q in done)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                const Icon(Icons.check, size: 14, color: Hes.green),
                const SizedBox(width: 8),
                Expanded(child: Text(q.title, style: AssimilisBrand.body(12, color: AssimilisBrand.muted))),
                Text('+${q.xp} XP', style: AssimilisBrand.label(9)),
              ]),
            ),
        ],
      ]);
    });
  }

  static int _order(QuestKind k) => const [QuestKind.recovery, QuestKind.urgent, QuestKind.boss, QuestKind.dungeon, QuestKind.side, QuestKind.hidden, QuestKind.daily].indexOf(k);
}

class _QuestCard extends StatelessWidget {
  final Quest q;
  const _QuestCard(this.q);

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final c = Hes.kindColor(q.kind);
    final left = q.deadlineAt == null ? null : DateTime.fromMillisecondsSinceEpoch(q.deadlineAt!).difference(DateTime.now());
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SysPanel(
        accent: q.completed ? AssimilisBrand.faint : c,
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text(q.kind.name.toUpperCase(), style: AssimilisBrand.label(9, color: c)),
                const SizedBox(width: 6),
                Text('· ${q.stat.name}', style: AssimilisBrand.label(9, color: Hes.statColor(q.stat))),
                if (left != null && !q.completed) ...[
                  const SizedBox(width: 6),
                  Text(left.isNegative ? '· EXPIRED' : '· ${left.inHours}h ${left.inMinutes % 60}m left', style: AssimilisBrand.label(9, color: left.inHours < 2 ? Hes.red : AssimilisBrand.muted)),
                ],
              ]),
              const SizedBox(height: 3),
              Text(q.title,
                  style: AssimilisBrand.body(14, color: q.completed ? AssimilisBrand.muted : AssimilisBrand.text).copyWith(decoration: q.completed ? TextDecoration.lineThrough : null)),
              if (q.target > 1) ...[
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(child: HudBar(q.ratio, color: c, height: 4)),
                  const SizedBox(width: 8),
                  Text('${_n(q.progress)}/${_n(q.target)} ${q.unit}', style: AssimilisBrand.label(9)),
                ]),
              ],
              const SizedBox(height: 3),
              Text('+${q.xp} XP · +${q.coins} coins${q.penalty != null ? ' · fail: ${q.penalty}' : ''}', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
            ]),
          ),
          if (!q.completed) ...[
            if (q.target > 1)
              IconButton(
                tooltip: 'Log progress',
                icon: const Icon(Icons.add_circle_outline, color: Hes.sysSoft),
                onPressed: () => _progress(context),
              ),
            IconButton(
              tooltip: 'Clear',
              icon: Icon(Icons.check_box_outline_blank, color: c),
              onPressed: () {
                hes.announce(hes.e.completeQuest(q.id));
                hes.changed();
                hes.pushGuard();
              },
            ),
          ] else
            const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.check_box, color: Hes.green)),
        ]),
      ),
    );
  }

  static String _n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  void _progress(BuildContext context) {
    final hes = HesController.to;
    final step = q.target >= 20 ? (q.target / 4).roundToDouble() : 1.0;
    final ctl = TextEditingController(text: _n(step));
    Get.dialog(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: Text(q.title, style: AssimilisBrand.body(15)),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Add (${q.unit})'),
        ),
        actions: [
          TextButton(onPressed: Get.back, child: const Text('CANCEL')),
          FilledButton(
            onPressed: () {
              final v = double.tryParse(ctl.text.trim()) ?? 0;
              Get.back();
              if (v <= 0) return;
              hes.announce(hes.e.progressQuest(q.id, v));
              hes.changed();
              hes.pushGuard();
            },
            child: const Text('LOG'),
          ),
        ],
      ),
    ));
  }
}

/// Add-a-quest sheet (used by the Quests tab's + button).
void showAddQuest() {
  final hes = HesController.to;
  final title = TextEditingController();
  final target = TextEditingController(text: '1');
  final unit = TextEditingController(text: 'done');
  var kind = QuestKind.side;
  var stat = StatId.DSC;
  var hours = 0;
  Get.bottomSheet(
    Theme(
      data: Hes.theme(),
      child: StatefulBuilder(builder: (ctx, set) {
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('[ NEW QUEST ]', style: AssimilisBrand.display(14, color: Hes.sysSoft)),
              const SizedBox(height: 12),
              TextField(controller: title, autofocus: true, decoration: const InputDecoration(labelText: 'Quest')),
              const SizedBox(height: 10),
              Wrap(spacing: 6, children: [
                for (final k in [QuestKind.side, QuestKind.urgent, QuestKind.boss, QuestKind.dungeon])
                  ChoiceChip(label: Text(k.name.toUpperCase()), selected: kind == k, onSelected: (_) => set(() => kind = k)),
              ]),
              const SizedBox(height: 6),
              Wrap(spacing: 6, children: [
                for (final s in StatId.values) ChoiceChip(label: Text(s.name), selected: stat == s, onSelected: (_) => set(() => stat = s)),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: TextField(controller: target, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Target'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: unit, decoration: const InputDecoration(labelText: 'Unit'))),
              ]),
              const SizedBox(height: 10),
              Wrap(spacing: 6, children: [
                for (final h in [0, 2, 6, 24, 72])
                  ChoiceChip(label: Text(h == 0 ? 'NO DEADLINE' : '${h}H'), selected: hours == h, onSelected: (_) => set(() => hours = h)),
              ]),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () {
                  if (title.text.trim().isEmpty) return;
                  hes.e.addQuest(
                    title: title.text.trim(),
                    kind: kind,
                    stat: stat,
                    target: double.tryParse(target.text) ?? 1,
                    unit: unit.text.trim().isEmpty ? 'done' : unit.text.trim(),
                    expiresIn: hours == 0 ? null : Duration(hours: hours),
                  );
                  hes.changed();
                  Get.back();
                },
                child: const Text('ACCEPT QUEST'),
              ),
            ]),
          ),
        );
      }),
    ),
    backgroundColor: AssimilisBrand.panel,
    isScrollControlled: true,
  );
}
