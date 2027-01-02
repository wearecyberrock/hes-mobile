import 'dart:math' as math;

import 'models.dart';

/// Result emitted when a live biometric tick updates or completes a Boss Raid / Step-Unlock Gate.
class RaidTickResult {
  final BiometricRaid raid;
  final bool justCompleted;
  final bool inZone;
  final String statusLine;
  const RaidTickResult({
    required this.raid,
    required this.justCompleted,
    required this.inZone,
    required this.statusLine,
  });
}

/// A real-time biometric Boss Raid or Step-to-Unlock Focus Gate driven by phone sensors + Samsung Watch / BLE HR.
///
/// Modes:
/// - `hr_zone`: hold heart rate inside `[minBpm, maxBpm]` for `targetSeconds` (e.g. 130–150 BPM Zone-2 for 20 min).
/// - `steps_unlock`: walk `targetSteps` live steps from `startSteps` to earn an instant Focus Shield pass (`unlockPackage`, `unlockMinutes`).
/// - `cadence_sprint`: stay actively `'walking'` or `'running'` for `targetSeconds`.
class BiometricRaid {
  String id;
  String title;
  String subtitle;
  String mode; // hr_zone | steps_unlock | cadence_sprint
  String stat; // VIT | STR | DSC
  int minBpm;
  int maxBpm;
  int targetSeconds;
  int targetSteps;
  int startSteps;
  int progressSeconds;
  int progressSteps;
  double peakBpm;
  int rewardXp;
  int rewardCoins;
  double rewardStatGain;
  String unlockPackage;
  String unlockAppName;
  int unlockMinutes;
  bool active;
  bool completed;
  int startedAt;
  int completedAt;

  BiometricRaid({
    required this.id,
    required this.title,
    this.subtitle = '',
    required this.mode,
    this.stat = 'VIT',
    this.minBpm = 130,
    this.maxBpm = 155,
    this.targetSeconds = 1200,
    this.targetSteps = 200,
    this.startSteps = -1,
    this.progressSeconds = 0,
    this.progressSteps = 0,
    this.peakBpm = 0,
    this.rewardXp = 220,
    this.rewardCoins = 75,
    this.rewardStatGain = 1.0,
    this.unlockPackage = '',
    this.unlockAppName = '',
    this.unlockMinutes = 15,
    this.active = true,
    this.completed = false,
    int? startedAt,
    this.completedAt = 0,
  }) : startedAt = startedAt ?? DateTime.now().millisecondsSinceEpoch;

  /// Progress fraction 0.0 .. 1.0 (Boss damage dealt).
  double get progress {
    if (completed) return 1.0;
    if (mode == 'steps_unlock') {
      return targetSteps <= 0 ? 1.0 : (progressSteps / targetSteps).clamp(0.0, 1.0);
    }
    return targetSeconds <= 0 ? 1.0 : (progressSeconds / targetSeconds).clamp(0.0, 1.0);
  }

  /// Remaining Boss HP fraction 1.0 .. 0.0.
  double get bossHpRemaining => (1.0 - progress).clamp(0.0, 1.0);

  String get goalSummary => switch (mode) {
        'hr_zone' => 'Hold $minBpm–$maxBpm BPM for ${(targetSeconds / 60).ceil()} min',
        'steps_unlock' => 'Walk $targetSteps live steps${unlockAppName.isEmpty ? '' : ' to unlock $unlockAppName ($unlockMinutes min)'}',
        'cadence_sprint' => 'Keep moving for ${(targetSeconds / 60).ceil()} min',
        _ => subtitle,
      };

  String get progressText => switch (mode) {
        'steps_unlock' => '$progressSteps / $targetSteps steps',
        _ => '${_fmtSec(progressSeconds)} / ${_fmtSec(targetSeconds)}',
      };

  static String _fmtSec(int s) {
    final m = s ~/ 60;
    final r = s % 60;
    return '${m.toString().padLeft(2, '0')}:${r.toString().padLeft(2, '0')}';
  }

  StatId get statId => StatId.values.where((x) => x.name == stat.toUpperCase()).firstOrNull ?? StatId.VIT;

  /// Advances this raid by [dtSeconds] given live [steps], [heartRate], and [activity] (`still|walking|running`).
  RaidTickResult tick({
    required int steps,
    required double heartRate,
    required String activity,
    int dtSeconds = 1,
    int? nowMs,
  }) {
    if (!active || completed) {
      return RaidTickResult(raid: this, justCompleted: false, inZone: false, statusLine: completed ? 'BOSS DEFEATED' : 'PAUSED');
    }
    if (heartRate > peakBpm) peakBpm = heartRate;

    var inZone = false;
    var status = '';

    switch (mode) {
      case 'hr_zone':
        inZone = heartRate >= minBpm && heartRate <= maxBpm;
        if (inZone) {
          progressSeconds += math.max(1, dtSeconds);
          status = 'IN ZONE (${heartRate.round()} BPM) · DEALING BOSS DAMAGE';
        } else if (heartRate <= 25) {
          status = 'WAITING FOR WATCH / HEART-RATE SENSOR ($minBpm–$maxBpm BPM)';
        } else if (heartRate < minBpm) {
          status = '${heartRate.round()} BPM — PUSH HIGHER (TARGET $minBpm–$maxBpm)';
        } else {
          status = '${heartRate.round()} BPM — EASE SLIGHTLY INTO $minBpm–$maxBpm ZONE';
        }
        if (progressSeconds >= targetSeconds) {
          progressSeconds = targetSeconds;
          completed = true;
          active = false;
          completedAt = nowMs ?? DateTime.now().millisecondsSinceEpoch;
          return RaidTickResult(raid: this, justCompleted: true, inZone: true, statusLine: 'VIT BOSS DEFEATED!');
        }

      case 'steps_unlock':
        if (startSteps < 0) startSteps = math.max(0, steps);
        if (steps < startSteps) startSteps = math.max(0, steps);
        final delta = math.max(0, steps - startSteps);
        inZone = delta > progressSteps || activity == 'walking' || activity == 'running';
        progressSteps = math.max(progressSteps, delta);
        status = inZone ? 'MOVING · $progressSteps / $targetSteps STEPS' : 'WALK TO CHARGE UNLOCK GATE ($progressSteps / $targetSteps)';
        if (progressSteps >= targetSteps) {
          progressSteps = targetSteps;
          completed = true;
          active = false;
          completedAt = nowMs ?? DateTime.now().millisecondsSinceEpoch;
          return RaidTickResult(
            raid: this,
            justCompleted: true,
            inZone: true,
            statusLine: unlockAppName.isEmpty ? 'STEP GATE CLEARED!' : 'UNLOCKED $unlockAppName ($unlockMinutes MIN)!',
          );
        }

      case 'cadence_sprint':
        inZone = activity == 'walking' || activity == 'running';
        if (inZone) {
          progressSeconds += math.max(1, dtSeconds);
          status = '${activity.toUpperCase()} · DEALING BOSS DAMAGE';
        } else {
          status = 'STANDSTILL — MOVE TO DAMAGE THE BOSS';
        }
        if (progressSeconds >= targetSeconds) {
          progressSeconds = targetSeconds;
          completed = true;
          active = false;
          completedAt = nowMs ?? DateTime.now().millisecondsSinceEpoch;
          return RaidTickResult(raid: this, justCompleted: true, inZone: true, statusLine: 'RAID BOSS DEFEATED!');
        }
    }

    return RaidTickResult(raid: this, justCompleted: false, inZone: inZone, statusLine: status);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'mode': mode,
        'stat': stat,
        'minBpm': minBpm,
        'maxBpm': maxBpm,
        'targetSeconds': targetSeconds,
        'targetSteps': targetSteps,
        'startSteps': startSteps,
        'progressSeconds': progressSeconds,
        'progressSteps': progressSteps,
        'peakBpm': peakBpm,
        'rewardXp': rewardXp,
        'rewardCoins': rewardCoins,
        'rewardStatGain': rewardStatGain,
        'unlockPackage': unlockPackage,
        'unlockAppName': unlockAppName,
        'unlockMinutes': unlockMinutes,
        'active': active,
        'completed': completed,
        'startedAt': startedAt,
        'completedAt': completedAt,
      };

  factory BiometricRaid.fromJson(Map<String, dynamic> j) => BiometricRaid(
        id: '${j['id'] ?? 'raid_${DateTime.now().microsecondsSinceEpoch}'}',
        title: '${j['title'] ?? 'Biometric Boss Raid'}',
        subtitle: '${j['subtitle'] ?? ''}',
        mode: '${j['mode'] ?? 'steps_unlock'}',
        stat: '${j['stat'] ?? 'VIT'}',
        minBpm: (j['minBpm'] as num?)?.toInt() ?? 130,
        maxBpm: (j['maxBpm'] as num?)?.toInt() ?? 155,
        targetSeconds: (j['targetSeconds'] as num?)?.toInt() ?? 1200,
        targetSteps: (j['targetSteps'] as num?)?.toInt() ?? 200,
        startSteps: (j['startSteps'] as num?)?.toInt() ?? -1,
        progressSeconds: (j['progressSeconds'] as num?)?.toInt() ?? 0,
        progressSteps: (j['progressSteps'] as num?)?.toInt() ?? 0,
        peakBpm: (j['peakBpm'] as num?)?.toDouble() ?? 0,
        rewardXp: (j['rewardXp'] as num?)?.toInt() ?? 220,
        rewardCoins: (j['rewardCoins'] as num?)?.toInt() ?? 75,
        rewardStatGain: (j['rewardStatGain'] as num?)?.toDouble() ?? 1.0,
        unlockPackage: '${j['unlockPackage'] ?? ''}',
        unlockAppName: '${j['unlockAppName'] ?? ''}',
        unlockMinutes: (j['unlockMinutes'] as num?)?.toInt() ?? 15,
        active: j['active'] != false,
        completed: j['completed'] == true,
        startedAt: (j['startedAt'] as num?)?.toInt(),
        completedAt: (j['completedAt'] as num?)?.toInt() ?? 0,
      );
}

/// Manages active & cleared biometric Boss Raids and Step-to-Unlock Gates inside `state.ext['biometric_raids']`.
class BiometricRaidEngine {
  final Map<String, dynamic> ext;
  BiometricRaidEngine(this.ext);

  List<BiometricRaid> get all => [
        for (final r in (ext['biometric_raids'] as List? ?? const []))
          if (r is Map) BiometricRaid.fromJson(r.cast<String, dynamic>()),
      ];

  void _save(List<BiometricRaid> list) {
    ext['biometric_raids'] = [for (final r in list.take(24)) r.toJson()];
  }

  /// A raid nobody finished within a day is over: it would keep the sensors running for ever.
  void forget(int now) {
    final l = all;
    final old = l.where((r) => r.active && !r.completed && r.startedAt > 0 && now - r.startedAt > 86400000).toList();
    if (old.isEmpty) return;
    for (final r in old) {
      r.active = false;
    }
    _save(l);
  }

  List<BiometricRaid> get activeRaids => all.where((r) => r.active && !r.completed).toList();
  List<BiometricRaid> get clearedRaids => all.where((r) => r.completed).toList();

  BiometricRaid start(BiometricRaid raid, {int currentSteps = 0}) {
    final list = all;
    if (raid.mode == 'steps_unlock' && raid.startSteps < 0) {
      raid.startSteps = math.max(0, currentSteps);
    }
    raid.active = true;
    raid.completed = false;
    list.removeWhere((r) => r.id == raid.id);
    list.insert(0, raid);
    _save(list);
    return raid;
  }

  void cancel(String id) {
    final list = all;
    list.removeWhere((r) => r.id == id);
    _save(list);
  }

  /// Evaluates every active biometric raid against the latest 1 Hz sensor reading.
  List<RaidTickResult> tickAll({
    required int steps,
    required double heartRate,
    required String activity,
    int dtSeconds = 1,
    int? nowMs,
  }) {
    final list = all;
    if (list.isEmpty) return const [];
    final results = <RaidTickResult>[];
    var dirty = false;
    for (final r in list) {
      if (!r.active || r.completed) continue;
      final res = r.tick(steps: steps, heartRate: heartRate, activity: activity, dtSeconds: dtSeconds, nowMs: nowMs);
      results.add(res);
      dirty = true;
    }
    if (dirty) _save(list);
    return results;
  }

  /// Ready-to-launch Boss Raids & Step-to-Unlock Gates.
  static List<BiometricRaid> get presets => [
        BiometricRaid(
          id: 'preset_zone2_boss',
          title: 'IRON HEART · ZONE-2 VIT BOSS',
          subtitle: 'Hold 130–150 BPM on your Samsung Watch / HRM for 20 minutes.',
          mode: 'hr_zone',
          stat: 'VIT',
          minBpm: 130,
          maxBpm: 150,
          targetSeconds: 1200,
          rewardXp: 300,
          rewardCoins: 100,
          rewardStatGain: 1.4,
        ),
        BiometricRaid(
          id: 'preset_ig_step_gate',
          title: '200-STEP FOCUS UNLOCK GATE',
          subtitle: 'Walk 200 live steps to earn a 15-minute Instagram pass.',
          mode: 'steps_unlock',
          stat: 'DSC',
          targetSteps: 200,
          unlockPackage: 'com.instagram.android',
          unlockAppName: 'Instagram',
          unlockMinutes: 15,
          rewardXp: 65,
          rewardCoins: 20,
          rewardStatGain: 0.4,
        ),
        BiometricRaid(
          id: 'preset_tiktok_step_gate',
          title: '300-STEP TIKTOK UNLOCK GATE',
          subtitle: 'Walk 300 live steps to earn a 15-minute TikTok pass.',
          mode: 'steps_unlock',
          stat: 'DSC',
          targetSteps: 300,
          unlockPackage: 'com.zhiliaoapp.musically',
          unlockAppName: 'TikTok',
          unlockMinutes: 15,
          rewardXp: 85,
          rewardCoins: 25,
          rewardStatGain: 0.5,
        ),
        BiometricRaid(
          id: 'preset_brisk_sprint',
          title: 'SHADOW RUNNER · 10-MIN CADENCE RAID',
          subtitle: 'Keep walking or running for 10 continuous minutes (phone sensors only).',
          mode: 'cadence_sprint',
          stat: 'STR',
          targetSeconds: 600,
          rewardXp: 180,
          rewardCoins: 60,
          rewardStatGain: 0.9,
        ),
      ];
}
