import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../engine/biometric_raids.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/progression.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../signals/live_telemetry.dart';
import 'boss_raid_view.dart';
import 'growth_view.dart';
import 'hes_ui.dart';
import 'holo_widgets.dart';
import 'self_pages.dart';

/// STATUS: who you are in the System. Level, rank, holographic stat radar, live biometrics & watch, fuel and screen time.
class StatusTab extends StatelessWidget {
  /// In front: only then the live sensors run.
  final bool active;
  const StatusTab({super.key, this.active = true});

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return Obx(() {
      hes.rev.value;
      final s = hes.state;
      final e = hes.e;
      final lv = e.level;
      final meals = e.mealsToday();
      final activeRaid = BiometricRaidEngine(s.ext).activeRaids.firstOrNull;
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
        // ── HUNTER DOSSIER HERO ──
        SysPanel(
          accent: AssimilisBrand.rankColor(e.rank),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            RankBadge(e.rank, size: 74),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(
                      s.profile.name.toUpperCase(),
                      style: AssimilisBrand.display(18, color: AssimilisBrand.text)
                          .copyWith(shadows: [Shadow(color: Hes.sys.withValues(alpha: 0.6), blurRadius: 12)]),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  HoloPill('LV ${lv.level}', color: Hes.sys),
                ]),
                if (s.profile.activeTitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text('[ ${s.profile.activeTitle.toUpperCase()} ]', style: AssimilisBrand.label(10, color: Hes.gold, w: FontWeight.w700)),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('${s.profile.mainClass}${s.profile.subclass.isEmpty ? '' : ' · ${s.profile.subclass}'}', style: AssimilisBrand.label(10.5, color: Hes.sysSoft)),
                ),
                const SizedBox(height: 10),
                HudBar(lv.next == 0 ? 0 : lv.xp / lv.next, color: Hes.sys, height: 6),
                const SizedBox(height: 4),
                Row(children: [
                  Text('${lv.xp} / ${lv.next} XP', style: AssimilisBrand.label(9.5, color: AssimilisBrand.muted)),
                  const Spacer(),
                  Text('${lv.next == 0 ? 0 : ((lv.xp / lv.next) * 100).round()}%', style: AssimilisBrand.label(9.5, color: Hes.sysSoft)),
                ]),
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
        if (activeRaid != null) ...[
          const SizedBox(height: 10),
          SysPanel(
            accent: Hes.red,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            onTap: () => SelfView.open(const BossRaidView()),
            child: Row(children: [
              HoloArcGauge(
                size: 56,
                progress: activeRaid.progress,
                valueText: '${(activeRaid.progress * 100).round()}%',
                label: 'RAID',
                color: Hes.red,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('ACTIVE BIOMETRIC RAID · ${activeRaid.title}', style: AssimilisBrand.label(9.5, color: Hes.red, w: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 3),
                  Text(activeRaid.progressText, style: AssimilisBrand.display(13, color: AssimilisBrand.text)),
                  Text(hes.liveRaidStatus.value.isNotEmpty ? hes.liveRaidStatus.value : activeRaid.goalSummary, style: AssimilisBrand.label(8.5, color: Hes.sysSoft), maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
              const Icon(Icons.chevron_right, color: Hes.red),
            ]),
          ),
        ],
        SysHeader(
          'Live telemetry & watch',
          color: Hes.green,
          trailing: GestureDetector(
            onTap: () => SelfView.open(const BossRaidView()),
            child: Text('BOSS RAIDS ›', style: AssimilisBrand.label(9.5, color: Hes.gold, w: FontWeight.w700)),
          ),
        ),
        _LiveTelemetryPanel(active),
        if (s.profile.achievements.isNotEmpty) ...[
          SysHeader('Achievements', color: Hes.gold, trailing: GestureDetector(
            onTap: () => Get.to(() => const AchievementsView()),
            child: Text('${s.profile.achievements.length} · ALL ›', style: AssimilisBrand.label(10, color: Hes.gold)),
          )),
          SizedBox(
            height: 34,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final a in Progression(e).recent.take(8))
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: HoloPill('★ ${a['title']}', color: Hes.gold),
                ),
            ]),
          ),
        ],
        SysHeader('Stats matrix', trailing: s.ap > 0 ? HoloPill('${s.ap} AP READY', color: Hes.gold, pulsing: true) : GestureDetector(onTap: () => SelfView.open(const GrowthView()), child: Text('WHY THESE? ›', style: AssimilisBrand.label(9.5, color: Hes.gold)))),
        SysPanel(
          child: Column(children: [
            Center(
              child: RadarChart(
                size: 186,
                color: Hes.sys,
                labels: [for (final st in StatId.values) st.name],
                values: [for (final st in StatId.values) (s.stats[st] ?? 10)],
              ),
            ),
            const SizedBox(height: 8),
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
              HoloPill('${p.label} · ${p.stat.name}', color: Hes.statColor(p.stat)),
          ]),
        ],
        const SysHeader('Fuel today', color: Hes.gold),
        SysPanel(
          accent: Hes.gold,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Fuel('CALORIES', meals.calories, s.settings.caloriesTarget, 'kcal', Hes.gold),
            const SizedBox(height: 8),
            _Fuel('PROTEIN', meals.protein, s.settings.proteinTarget, 'g', Hes.green),
            const SizedBox(height: 6),
            Text('Tell the Core what you ate, or scan your plate with the camera.', style: AssimilisBrand.label(10, color: AssimilisBrand.faint)),
          ]),
        ),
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
          Text(
            value,
            style: AssimilisBrand.display(15, color: color).copyWith(shadows: [Shadow(color: color.withValues(alpha: 0.55), blurRadius: 8)]),
          ),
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
  final bool active;
  const _LiveTelemetryPanel(this.active);
  @override
  State<_LiveTelemetryPanel> createState() => _LiveTelemetryPanelState();
}

class _LiveTelemetryPanelState extends State<_LiveTelemetryPanel> {
  @override
  void initState() {
    super.initState();
    if (widget.active) LiveTelemetry.instance.acquire();
  }

  @override
  void didUpdateWidget(_LiveTelemetryPanel old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) widget.active ? LiveTelemetry.instance.acquire() : LiveTelemetry.instance.release();
  }

  @override
  void dispose() {
    if (widget.active) LiveTelemetry.instance.release();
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
        onTap: () => SelfView.open(const BossRaidView()),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            HoloPill(act, color: actColor, pulsing: act != 'still'),
            const Spacer(),
            if (bat >= 0)
              HoloPill('${chg ? '⚡' : ''}$bat%', color: bat <= 20 ? Hes.red : Hes.sysSoft),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            HoloArcGauge(
              size: 104,
              progress: goal <= 0 ? 0 : (steps / goal),
              valueText: '$steps',
              label: 'STEPS',
              subLabel: '/ $goal',
              color: Hes.green,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Icon(Icons.favorite, size: 14, color: Hes.red),
                  const SizedBox(width: 5),
                  Text(
                    hr > 25 ? '${hr.round()} BPM' : 'STANDBY BPM',
                    style: AssimilisBrand.display(16, color: hr > 25 ? Hes.red : AssimilisBrand.muted),
                  ),
                ]),
                const SizedBox(height: 4),
                LiveEcgWaveform(bpm: hr, color: hr > 25 ? Hes.red : Hes.sys, height: 34),
                const SizedBox(height: 6),
                if (watches.isNotEmpty)
                  Wrap(spacing: 5, runSpacing: 4, children: [
                    for (final w in watches.take(2)) HoloPill(w, color: Hes.sys, icon: Icons.watch),
                  ])
                else
                  Text('Walk to charge the ring live · Tap for Boss Raids & Watch sync.',
                      style: AssimilisBrand.label(8.5, color: AssimilisBrand.faint)),
              ]),
            ),
          ]),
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
          Text('${p.mainClass}${p.subclass.isEmpty ? '' : ' · ${p.subclass}'}${p.classAuto ? '  (follows your ${p.aim.isEmpty ? 'stats' : 'aim: ${p.aim}'})' : ''}', style: AssimilisBrand.label(11)),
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
