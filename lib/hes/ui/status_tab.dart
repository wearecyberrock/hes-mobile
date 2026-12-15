import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/progression.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../signals/live_telemetry.dart';
import 'hes_ui.dart';

/// STATUS: who you are in the System. Level, rank, the six stats, today's fuel and screen time.
class StatusTab extends StatelessWidget {
  const StatusTab({super.key});

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return Obx(() {
      hes.rev.value;
      final s = hes.state;
      final e = hes.e;
      final lv = e.level;
      final meals = e.mealsToday();
      return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 100), children: [
        if (e.inPenaltyZone)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SysPanel(
              accent: Hes.red,
              child: Row(children: [
                const Icon(Icons.warning_amber_rounded, color: Hes.red),
                const SizedBox(width: 10),
                Expanded(child: Text('PENALTY ZONE // Shield limits halved and XP slowed until the recovery quest is cleared.', style: AssimilisBrand.label(11, color: Hes.red))),
              ]),
            ),
          ),
        SysPanel(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            RankBadge(e.rank, size: 70),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.profile.name.toUpperCase(), style: AssimilisBrand.display(18)),
                if (s.profile.activeTitle.isNotEmpty) Text('[${s.profile.activeTitle}]', style: AssimilisBrand.label(11, color: Hes.gold)),
                Text('${s.profile.mainClass}${s.profile.subclass.isEmpty ? '' : ' · ${s.profile.subclass}'}', style: AssimilisBrand.label(11)),
                const SizedBox(height: 8),
                Row(children: [
                  Text('LV ${lv.level}', style: AssimilisBrand.display(14, color: Hes.sysSoft)),
                  const SizedBox(width: 10),
                  Expanded(child: HudBar(lv.next == 0 ? 0 : lv.xp / lv.next, color: Hes.sys)),
                ]),
                const SizedBox(height: 3),
                Text('${lv.xp} / ${lv.next} XP', style: AssimilisBrand.label(10)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _Mini('COINS', '${s.coins}', Hes.gold)),
          const SizedBox(width: 8),
          Expanded(child: _Mini('STREAK', '${s.streak}d', Hes.green)),
          const SizedBox(width: 8),
          Expanded(child: _Mini('MOMENTUM', '${(s.momentum * 100).round()}%', s.momentum < 1 ? Hes.red : Hes.sys)),
          const SizedBox(width: 8),
          Expanded(child: _Mini('POWER', e.power.toStringAsFixed(0), Hes.purple)),
        ]),
        if (s.profile.achievements.isNotEmpty) ...[
          SysHeader('Achievements', trailing: GestureDetector(
            onTap: () => Get.to(() => const AchievementsView()),
            child: Text('${s.profile.achievements.length} · ALL ›', style: AssimilisBrand.label(10, color: Hes.gold)),
          )),
          SizedBox(
            height: 34,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final a in Progression(e).recent.take(8))
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(border: Border.all(color: Hes.gold.withValues(alpha: 0.6)), color: Hes.gold.withValues(alpha: 0.07)),
                    child: Text('★ ${a['title']}', style: AssimilisBrand.label(10, color: Hes.gold)),
                  ),
                ),
            ]),
          ),
        ],
        SysHeader('Stats', trailing: s.ap > 0 ? Text('${s.ap} AP TO SPEND', style: AssimilisBrand.label(10, color: Hes.gold)) : null),
        SysPanel(
          child: Column(children: [
            for (final st in StatId.values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  SizedBox(width: 40, child: Text(st.name, style: AssimilisBrand.display(12, color: Hes.statColor(st)))),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(st.label, style: AssimilisBrand.label(10))),
                        Text('${(s.stats[st] ?? 10).toStringAsFixed(1)} · ${gradeFor(s.stats[st] ?? 10)}', style: AssimilisBrand.label(10, color: AssimilisBrand.text)),
                      ]),
                      const SizedBox(height: 4),
                      HudBar(((s.stats[st] ?? 10) / 100), color: Hes.statColor(st), height: 5),
                    ]),
                  ),
                  if (s.ap > 0)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.add_box_outlined, color: Hes.gold, size: 20),
                      onPressed: () {
                        if (hes.e.allocateAp(st)) hes.changed();
                      },
                    ),
                ]),
              ),
          ]),
        ),
        if (s.profile.paths.isNotEmpty) ...[
          const SysHeader('Maxing paths'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final p in s.profile.paths)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(border: Border.all(color: Hes.statColor(p.stat)), color: Hes.statColor(p.stat).withValues(alpha: 0.08)),
                child: Text('${p.label.toUpperCase()} · ${p.stat.name}', style: AssimilisBrand.label(10, color: Hes.statColor(p.stat))),
              ),
          ]),
        ],
        const SysHeader('Fuel today'),
        SysPanel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Fuel('CALORIES', meals.calories, s.settings.caloriesTarget, 'kcal', Hes.gold),
            const SizedBox(height: 8),
            _Fuel('PROTEIN', meals.protein, s.settings.proteinTarget, 'g', Hes.green),
            const SizedBox(height: 6),
            Text('Tell the Core what you ate, or scan your plate with the camera.', style: AssimilisBrand.label(10, color: AssimilisBrand.faint)),
          ]),
        ),
        const SysHeader('Live telemetry & wearables'),
        const _LiveTelemetryPanel(),
        const SysHeader('Screen time today'),
        const _ScreenTime(),
      ]);
    });
  }
}

class _Mini extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _Mini(this.label, this.value, this.color);
  @override
  Widget build(BuildContext context) => SysPanel(
        accent: color,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Column(children: [
          Text(value, style: AssimilisBrand.display(15, color: color)),
          const SizedBox(height: 2),
          Text(label, style: AssimilisBrand.label(8)),
        ]),
      );
}

class _Fuel extends StatelessWidget {
  final String label;
  final int v;
  final int target;
  final String unit;
  final Color color;
  const _Fuel(this.label, this.v, this.target, this.unit, this.color);
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label, style: AssimilisBrand.label(10))),
          Text('$v / $target $unit', style: AssimilisBrand.label(10, color: AssimilisBrand.text)),
        ]),
        const SizedBox(height: 4),
        HudBar(target <= 0 ? 0 : v / target, color: color, height: 5),
      ]);
}

class _ScreenTime extends StatefulWidget {
  const _ScreenTime();
  @override
  State<_ScreenTime> createState() => _ScreenTimeState();
}

class _ScreenTimeState extends State<_ScreenTime> {
  Map<String, int>? _usage;
  Map<String, String> _labels = const {};
  bool _access = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final u = await HesNative.usageToday();
    final access = await HesNative.usageAccessOn();
    final apps = await HesController.to.apps();
    if (!mounted) return;
    setState(() {
      _usage = u;
      _access = access;
      _labels = {for (final a in apps) a.packageName: a.name};
    });
  }

  @override
  Widget build(BuildContext context) {
    final u = _usage;
    if (u == null) return const SysPanel(child: LinearProgressIndicator());
    final top = u.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final total = u.values.fold(0, (a, b) => a + b);
    final shielded = {for (final r in HesController.to.state.guardRules.where((r) => r.enabled)) r.packageName: r};
    return SysPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${total ~/ 60}h ${total % 60}m on screen', style: AssimilisBrand.display(14)),
        const SizedBox(height: 8),
        if (top.isEmpty) Text(_access ? 'Nothing yet today.' : 'Allow Usage Access so HES can see screen time.', style: AssimilisBrand.label(10)),
        if (!_access)
          TextButton(onPressed: HesNative.openUsageAccessSettings, child: const Text('ALLOW USAGE ACCESS')),
        for (final t in top.take(6))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              if (shielded.containsKey(t.key)) const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.shield, size: 13, color: Hes.red)),
              Expanded(child: Text(_labels[t.key] ?? t.key, style: AssimilisBrand.body(13), overflow: TextOverflow.ellipsis)),
              Text(
                shielded[t.key]?.mode == GuardMode.dailyLimit ? '${t.value} / ${shielded[t.key]!.dailyLimitMin} min' : '${t.value} min',
                style: AssimilisBrand.label(10,
                    color: (shielded[t.key]?.mode == GuardMode.dailyLimit && t.value >= shielded[t.key]!.dailyLimitMin) ? Hes.red : AssimilisBrand.muted),
              ),
            ]),
          ),
      ]),
    );
  }
}

class _LiveTelemetryPanel extends StatefulWidget {
  const _LiveTelemetryPanel();
  @override
  State<_LiveTelemetryPanel> createState() => _LiveTelemetryPanelState();
}

class _LiveTelemetryPanelState extends State<_LiveTelemetryPanel> {
  @override
  void initState() {
    super.initState();
    LiveTelemetry.instance.acquire();
  }

  @override
  void dispose() {
    LiveTelemetry.instance.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = LiveTelemetry.instance;
    return Obx(() {
      final steps = t.steps.value;
      final goal = t.stepGoal.value;
      final hr = t.heartRate.value;
      final act = t.activity.value;
      final bat = t.battery.value;
      final chg = t.charging.value;
      final watches = t.wearables;
      final actColor = act == 'running' ? Hes.red : (act == 'walking' ? Hes.green : Hes.sys);
      return SysPanel(
        accent: actColor,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(act == 'running' ? Icons.directions_run : (act == 'walking' ? Icons.directions_walk : Icons.sensors), size: 15, color: actColor),
            const SizedBox(width: 6),
            Text('LIVE · ${act.toUpperCase()}', style: AssimilisBrand.label(10, color: actColor)),
            const Spacer(),
            if (hr > 25) ...[
              const Icon(Icons.favorite, size: 13, color: Hes.red),
              const SizedBox(width: 3),
              Text('${hr.round()} BPM', style: AssimilisBrand.label(10, color: Hes.red)),
              const SizedBox(width: 10),
            ],
            if (bat >= 0)
              Text('${chg ? '⚡' : ''}$bat%', style: AssimilisBrand.label(10, color: bat <= 20 ? Hes.red : AssimilisBrand.muted)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Text('STEPS (LIVE)', style: AssimilisBrand.label(10))),
            Text('$steps / $goal', style: AssimilisBrand.label(10, color: AssimilisBrand.text)),
          ]),
          const SizedBox(height: 4),
          HudBar(goal <= 0 ? 0 : (steps / goal).clamp(0.0, 1.0), color: Hes.green, height: 6),
          const SizedBox(height: 8),
          if (watches.isNotEmpty)
            Wrap(spacing: 6, runSpacing: 4, children: [
              for (final w in watches)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    border: Border.all(color: Hes.sys.withValues(alpha: 0.5)),
                    color: Hes.sys.withValues(alpha: 0.08),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.watch, size: 11, color: Hes.sys),
                    const SizedBox(width: 4),
                    Text(w, style: AssimilisBrand.label(9, color: Hes.sys)),
                  ]),
                ),
            ])
          else
            Text('Walk to watch the bar climb live. Pair a Galaxy Watch / Wear OS / BLE HRM for live heart rate.',
                style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
        ]),
      );
    });
  }
}

/// Every achievement, newest first, with what earned it.
class AchievementsView extends StatelessWidget {
  const AchievementsView({super.key});
  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'Achievements',
      body: Obx(() {
        hes.rev.value;
        final list = Progression(hes.e).recent;
        final p = hes.state.profile;
        return ListView(padding: const EdgeInsets.all(14), children: [
          Text('${p.mainClass}${p.subclass.isEmpty ? '' : ' · ${p.subclass}'}${p.classAuto ? '  (follows your stats)' : ''}', style: AssimilisBrand.label(11)),
          if (p.activeTitle.isNotEmpty) Text('[${p.activeTitle}]', style: AssimilisBrand.label(11, color: Hes.gold)),
          const SizedBox(height: 10),
          for (final a in list)
            ListTile(
              dense: true,
              leading: const Icon(Icons.military_tech, color: Hes.gold),
              title: Text('${a['title']}'),
              subtitle: Text('${a['desc'] ?? ''} · ${_day((a['at'] as num?)?.toInt() ?? 0)}', style: AssimilisBrand.label(9)),
            ),
        ]);
      }),
    );
  }

  static String _day(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.day}/${t.month}/${t.year}';
  }
}
