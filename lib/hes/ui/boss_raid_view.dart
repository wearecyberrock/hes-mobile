import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../engine/biometric_raids.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../signals/live_telemetry.dart';
import 'hes_ui.dart';
import 'holo_widgets.dart';

/// System → Watch & Boss Raids:
/// - Biometric-Adaptive Boss Raids (Zone-2 HR Boss, Live Step-to-Unlock Focus Gates, Cadence Sprints)
/// - Samsung Galaxy Watch / Wear OS Companion Tile Sync & Silent Escalating Wrist Haptics
class BossRaidView extends StatefulWidget {
  const BossRaidView({super.key});
  @override
  State<BossRaidView> createState() => _BossRaidViewState();
}

class _BossRaidViewState extends State<BossRaidView> {
  HesController get hes => HesController.to;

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

  Future<void> _customStepGate() async {
    final appCtl = TextEditingController(text: 'Instagram');
    final stepsCtl = TextEditingController(text: '200');
    final minsCtl = TextEditingController(text: '15');
    final ok = await Get.dialog<bool>(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: Text('[ NEW STEP-UNLOCK GATE ]', style: AssimilisBrand.display(13, color: Hes.sysSoft)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: appCtl, decoration: const InputDecoration(labelText: 'App to unlock (e.g. Instagram, TikTok)')),
          const SizedBox(height: 8),
          TextField(controller: stepsCtl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Live steps required')),
          const SizedBox(height: 8),
          TextField(controller: minsCtl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Pass duration (minutes)')),
        ]),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('ARM GATE')),
        ],
      ),
    ));
    if (ok != true) return;
    final steps = int.tryParse(stepsCtl.text.trim()) ?? 200;
    final mins = int.tryParse(minsCtl.text.trim()) ?? 15;
    final app = appCtl.text.trim().isEmpty ? 'App' : appCtl.text.trim();
    await hes.startBiometricRaid(BiometricRaid(
      id: 'raid_${DateTime.now().millisecondsSinceEpoch}',
      title: '$steps-STEP ${app.toUpperCase()} UNLOCK GATE',
      subtitle: 'Walk $steps live steps to earn $mins min on $app.',
      mode: 'steps_unlock',
      stat: 'DSC',
      targetSteps: steps.clamp(20, 50000),
      unlockAppName: app,
      unlockMinutes: mins.clamp(5, 180),
      rewardXp: (steps / 3).round().clamp(30, 300),
      rewardCoins: (steps / 10).round().clamp(10, 100),
    ));
    Hes.toast('Step-Unlock Gate armed: walk $steps live steps!');
  }

  @override
  Widget build(BuildContext context) {
    final t = LiveTelemetry.instance;
    return HesPage(
      title: 'Boss Raids & Watch',
      subtitle: 'BIOMETRIC BOSSES · STEP GATES · GALAXY WATCH HAPTICS',
      actions: [
        IconButton(
          tooltip: 'Sync live tile to watch',
          icon: const Icon(Icons.watch, color: Hes.sysSoft, size: 20),
          onPressed: () async {
            await hes.syncWatchTile();
            Hes.toast('Synced live System tile to paired watch.');
          },
        ),
      ],
      body: Obx(() {
        hes.rev.value;
        final steps = t.steps.value;
        final hr = t.heartRate.value;
        final act = t.activity.value;
        final watches = t.wearables;
        final eng = BiometricRaidEngine(hes.state.ext);
        final active = eng.activeRaids;
        final cleared = eng.clearedRaids;
        final prePopup = hes.watchPrePopup;

        return ListView(padding: const EdgeInsets.fromLTRB(14, 10, 14, 100), children: [
          // ── LIVE BIOMETRIC TELEMETRY HERO ──
          SysPanel(
            accent: hr > 125 ? Hes.red : Hes.sys,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                HoloPill(act.toUpperCase(), color: act == 'running' ? Hes.red : (act == 'walking' ? Hes.green : Hes.sys), pulsing: act != 'still'),
                const SizedBox(width: 8),
                if (watches.isNotEmpty)
                  Expanded(child: HoloPill(watches.first, color: Hes.gold, icon: Icons.watch))
                else
                  Expanded(child: Text('PHONE SENSORS · PAIR WATCH FOR HR', style: AssimilisBrand.label(8.5, color: AssimilisBrand.muted), overflow: TextOverflow.ellipsis)),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                HoloArcGauge(
                  size: 112,
                  progress: t.stepGoal.value <= 0 ? 0 : (steps / t.stepGoal.value),
                  valueText: '$steps',
                  label: 'LIVE STEPS',
                  subLabel: '/ ${t.stepGoal.value}',
                  color: Hes.green,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const Icon(Icons.favorite, size: 15, color: Hes.red),
                      const SizedBox(width: 5),
                      Text(
                        hr > 25 ? '${hr.round()} BPM' : 'STANDBY BPM',
                        style: AssimilisBrand.display(18, color: hr > 25 ? Hes.red : AssimilisBrand.muted),
                      ),
                    ]),
                    const SizedBox(height: 4),
                    LiveEcgWaveform(bpm: hr, color: hr > 125 ? Hes.red : Hes.sys),
                    const SizedBox(height: 4),
                    Text(
                      hes.liveRaidStatus.value.isNotEmpty ? hes.liveRaidStatus.value : 'Start a Biometric Boss Raid or Step-Unlock Gate below.',
                      style: AssimilisBrand.label(8.5, color: Hes.sysSoft),
                    ),
                  ]),
                ),
              ]),
            ]),
          ),

          // ── ACTIVE RAIDS ──
          SysHeader('Active raids (${active.length})', color: Hes.red, trailing: TextButton(onPressed: _customStepGate, child: const Text('+ STEP GATE'))),
          if (active.isEmpty)
            const SysPanel(
              accent: AssimilisBrand.faint,
              child: Text('No active raid. Launch a Zone-2 VIT Boss or a 200-Step App Unlock Gate below — live sensors drive the boss bar in real time.',
                  style: TextStyle(fontSize: 12, color: AssimilisBrand.muted)),
            ),
          for (final r in active)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SysPanel(
                accent: r.mode == 'hr_zone' ? Hes.red : Hes.gold,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    HoloArcGauge(
                      size: 86,
                      progress: r.progress,
                      valueText: '${(r.progress * 100).round()}%',
                      label: r.mode == 'steps_unlock' ? 'CHARGE' : 'DMG',
                      color: r.mode == 'hr_zone' ? Hes.red : Hes.gold,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(r.title, style: AssimilisBrand.display(13, color: AssimilisBrand.text)),
                        const SizedBox(height: 3),
                        Text(r.goalSummary, style: AssimilisBrand.label(9.5, color: Hes.sysSoft)),
                        const SizedBox(height: 6),
                        HudBar(r.progress, color: r.mode == 'hr_zone' ? Hes.red : Hes.gold, height: 6),
                        const SizedBox(height: 4),
                        Row(children: [
                          Text(r.progressText, style: AssimilisBrand.label(9.5, color: AssimilisBrand.text)),
                          const Spacer(),
                          Text('+${r.rewardXp} XP · +${r.rewardCoins}c', style: AssimilisBrand.label(9, color: Hes.gold)),
                        ]),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    TextButton(
                      onPressed: () {
                        final raidEng = BiometricRaidEngine(hes.state.ext);
                        raidEng.cancel(r.id);
                        if (raidEng.activeRaids.isEmpty) {
                          hes.liveRaidStatus.value = '';
                        }
                        hes.changed();
                      },
                      child: const Text('ABORT RAID', style: TextStyle(color: Hes.red)),
                    ),
                  ]),
                ]),
              ),
            ),

          // ── PRESET BOSS RAIDS & STEP GATES ──
          const SysHeader('Launch biometric raid', color: Hes.gold),
          for (final p in BiometricRaidEngine.presets)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SysPanel(
                accent: p.mode == 'hr_zone' ? Hes.red : (p.mode == 'steps_unlock' ? Hes.gold : Hes.green),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(children: [
                  Icon(
                    p.mode == 'hr_zone' ? Icons.monitor_heart : (p.mode == 'steps_unlock' ? Icons.directions_walk : Icons.directions_run),
                    color: p.mode == 'hr_zone' ? Hes.red : (p.mode == 'steps_unlock' ? Hes.gold : Hes.green),
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(p.title, style: AssimilisBrand.label(10.5, color: AssimilisBrand.text, w: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(p.subtitle, style: AssimilisBrand.label(9, color: AssimilisBrand.muted)),
                    ]),
                  ),
                  FilledButton(
                    onPressed: () async {
                      final copy = BiometricRaid.fromJson(p.toJson())..id = '${p.id}_${DateTime.now().millisecondsSinceEpoch}';
                      await hes.startBiometricRaid(copy);
                      Hes.toast('Started: ${p.title}');
                    },
                    child: const Text('START'),
                  ),
                ]),
              ),
            ),

          // ── GALAXY WATCH / WEAR OS COMPANION & HAPTICS ──
          const SysHeader('Galaxy Watch / Wear OS bridge', color: Hes.sys),
          SysPanel(
            accent: Hes.sys,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.watch_outlined, color: Hes.sys, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    watches.isEmpty ? 'NO WATCH DETECTED YET' : 'PAIRED: ${watches.join(' · ')}',
                    style: AssimilisBrand.label(10, color: watches.isEmpty ? AssimilisBrand.muted : Hes.green, w: FontWeight.w700),
                  ),
                ),
                OutlinedButton(
                  onPressed: () async {
                    await hes.syncWatchTile();
                    Hes.toast(watches.isEmpty
                        ? 'No paired watch detected — connect in Wear OS / Galaxy Wearable.'
                        : 'Live System Tile pushed to watch.');
                  },
                  child: const Text('SYNC TILE'),
                ),
              ]),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('SILENT ESCALATING WRIST HAPTICS BEFORE POPUPS', style: AssimilisBrand.label(10, color: AssimilisBrand.text)),
                subtitle: Text(
                  'Buzzes your Galaxy Watch / Wear OS silently first (gentle → escalate → urgent) before firing a floating phone overlay.',
                  style: AssimilisBrand.label(9, color: AssimilisBrand.muted),
                ),
                value: prePopup,
                onChanged: (v) {
                  hes.watchPrePopup = v;
                  hes.changed();
                },
              ),
              const SizedBox(height: 6),
              Text('TEST WRIST HAPTIC CADENCE', style: AssimilisBrand.label(8.5, color: Hes.sysSoft)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final pat in const [('gentle', 'GENTLE'), ('escalate', 'ESCALATE'), ('urgent', 'URGENT'), ('victory', 'BOSS VICTORY')])
                  OutlinedButton(
                    onPressed: () async {
                      final sent = await HesNative.watchHaptic(
                        pattern: pat.$1,
                        title: '[ HES · ${pat.$2} ]',
                        body: 'Silent wrist haptic pulse from HES Core.',
                      );
                      Hes.toast(sent
                          ? 'Sent ${pat.$2} wrist haptic.'
                          : 'No paired watch detected — connect in Wear OS / Galaxy Wearable.');
                    },
                    child: Text(pat.$2),
                  ),
              ]),
            ]),
          ),

          if (cleared.isNotEmpty) ...[
            SysHeader('Defeated bosses (${cleared.length})', color: Hes.green),
            for (final c in cleared.take(8))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SysPanel(
                  accent: Hes.green,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(children: [
                    const Icon(Icons.military_tech, color: Hes.gold, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(c.title, style: AssimilisBrand.body(12))),
                    Text('+${c.rewardXp} XP', style: AssimilisBrand.label(9, color: Hes.green)),
                  ]),
                ),
              ),
          ],
        ]);
      }),
    );
  }
}
