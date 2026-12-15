import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/hes_self.dart';
import 'package:hes/hes/engine/addon_seeds.dart';
import 'package:hes/hes/engine/biometric_raids.dart';
import 'package:hes/hes/engine/context_radar.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/icm_memory.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/engine/overlay_engine.dart';
import 'package:hes/hes/engine/script_engine.dart';
import 'package:hes/hes/tools/builtin_linux.dart';
import 'package:hes/hes/tools/phone_toolkit.dart';
import 'package:hes/hes/voice/hes_voice.dart';

class _FakeOps implements PhoneOps {
  @override
  Future<Map<String, Object?>> key(String key) async => {'ok': true};
  @override
  Future<Map<String, Object?>> openApp(String name) async => {'ok': true};
  @override
  Future<Map<String, Object?>> screen() async => {'ok': true, 'text': ''};
  @override
  Future<Map<String, Object?>> screenshot() async => {'ok': true};
  @override
  Future<Map<String, Object?>> swipe({String? direction, double? x1, double? y1, double? x2, double? y2}) async => {'ok': true};
  @override
  Future<Map<String, Object?>> tap({int? index, String? text, double? x, double? y}) async => {'ok': true};
  @override
  Future<Map<String, Object?>> task(String goal) async => {'ok': true};
  @override
  Future<Map<String, Object?>> type(String text, {int? index}) async => {'ok': true};
}

void main() {
  group('Wave 1: FIFO Speech Queue', () {
    tearDown(() async {
      HesVoice.speakerOverride = null;
      await HesVoice.instance.stop();
    });

    test('queues multiple outputs in strict FIFO order without cutting off the current voice', () async {
      final spoken = <String>[];
      final gate1 = Completer<void>();
      HesVoice.speakerOverride = (text) async {
        spoken.add('start:$text');
        if (text == 'First output') await gate1.future;
        spoken.add('end:$text');
      };

      final f1 = HesVoice.instance.say('First output');
      await Future.delayed(const Duration(milliseconds: 20));
      final f2 = HesVoice.instance.say('Second output');
      final f3 = HesVoice.instance.say('Third output');

      expect(spoken, ['start:First output']);
      expect(HesVoice.instance.queued.value, 2);

      gate1.complete();
      await Future.wait([f1, f2, f3]);
      expect(spoken, [
        'start:First output',
        'end:First output',
        'start:Second output',
        'end:Second output',
        'start:Third output',
        'end:Third output',
      ]);
    });

    test('urgent jumps ahead of normal queue items and interrupt stops immediately', () async {
      final spoken = <String>[];
      final gate1 = Completer<void>();
      HesVoice.speakerOverride = (text) async {
        spoken.add(text);
        if (text == 'One') await gate1.future;
      };

      final f1 = HesVoice.instance.say('One');
      await Future.delayed(const Duration(milliseconds: 20));
      final f2 = HesVoice.instance.say('Two');
      final f3 = HesVoice.instance.say('Alert', urgent: true);

      gate1.complete();
      await Future.wait([f1, f2, f3]);
      expect(spoken, ['One', 'Alert', 'Two']);
    });
  });

  group('Wave 2: Hermes/ICM 3-Tier Memory & Soul/Body Profile', () {
    test('categorizes, pins, consolidates duplicates, and recalls with BM25 ranking', () {
      final eng = HesEngine(HesEngine.newPlayer(name: 'Shakir', paths: const [MaxPath.looksmax, MaxPath.moneymax]));
      final mem = IcmMemory(eng.s);

      final f1 = mem.remember('I train calisthenics and PPL 4x a week', pinned: true);
      expect(f1.category, 'body');
      mem.remember('My 90 day boss goal is shipping Assimilis mobile');
      mem.remember('I train calisthenics and PPL 4x a week at 7am'); // near-duplicate
      mem.remember('Mom prefers warm short WhatsApp voice notes');

      final merged = mem.consolidate();
      expect(merged, greaterThanOrEqualTo(0));
      expect(mem.facts.length, 3);

      final hits = mem.recall('WhatsApp Mom voice');
      expect(hits, isNotEmpty);
      expect(hits.first.text, contains('Mom'));

      final sb = SoulBodyProfile(eng.s.ext);
      sb.set('boss_90d', 'Ship HES v8 + scale Agentsar');
      sb.set('kryptonite', 'Late-night TikTok');
      expect(sb.filledCount, 2);
      expect(sb.cloudBrief(), contains('Ship HES v8'));

      final icm = mem.buildIcmFiles();
      expect(icm.keys, containsAll(['AGENTS.md', '00_profile/SOUL_BODY.md', '01_memory/FACTS.md']));
      expect(icm['00_profile/SOUL_BODY.md'], contains('Late-night TikTok'));
    });
  });

  group('Wave 3A: Escalating Overlays & Universal Paste-to-Install', () {
    test('escalation curve shrinks interval as misses grow and respects floor', () {
      final curve = EscalationCurve(enabled: true, initialMinutes: 20, stepFactor: 0.6, minMinutes: 3, maxLevel: 5);
      expect(curve.intervalForMisses(0), 20);
      expect(curve.intervalForMisses(1), 12);
      expect(curve.intervalForMisses(2), 7);
      expect(curve.intervalForMisses(3), 4);
      expect(curve.intervalForMisses(4), 3);
      expect(curve.intervalForMisses(9), 3);
    });

    test('data_threshold and time triggers fire accurately and version rollback works', () {
      final ext = <String, dynamic>{};
      final engine = OverlayEngine(ext);
      final rule = HesOverlayRule(
        id: 'ov_1',
        name: 'Steps Nudge',
        triggerKind: 'data_threshold',
        triggerConfig: const {'metric': 'steps', 'op': '<', 'value': 2500},
        perms: const ['overlay'],
        html: '<p>Walk now</p>',
      );
      engine.upsert(rule, preserveGrants: false);
      expect(engine.byId('ov_1')!.needsApproval, isTrue);

      final now = DateTime(2026, 12, 15, 19, 0);
      expect(engine.dueNow(now, metrics: {'steps': 1200}).length, 1);
      expect(engine.dueNow(now, metrics: {'steps': 5000}), isEmpty);

      // Update + rollback
      final v2 = HesOverlayRule.fromJson(rule.toJson())..html = '<p>Walk 15 min!</p>';
      engine.upsert(v2);
      expect(engine.byId('ov_1')!.html, '<p>Walk 15 min!</p>');
      expect(engine.rollback('ov_1'), isTrue);
      expect(engine.byId('ov_1')!.html, '<p>Walk now</p>');
    });

    test('UniversalBlueprint auto-detects pasted Overlay JSON, Script JSON, Skill Markdown, and HTML', () {
      final ov = UniversalBlueprint.parse(jsonEncode({
        'name': 'Bedtime Lock',
        'mode': 'alarm_routine',
        'triggerKind': 'time',
        'triggerConfig': {'hour': 22, 'minute': 30},
        'perms': ['overlay', 'phone_settings'],
        'grants': ['overlay'], // must be stripped on paste!
        'html': '<p>Sleep</p>',
      }));
      expect(ov.kind, 'overlay');
      expect(ov.payload['grants'], isEmpty);

      final sc = UniversalBlueprint.parse('```json\n{"name":"Night Routine","steps":[{"kind":"set_setting","target":"silent","value":"on"}]}\n```');
      expect(sc.kind, 'script');

      final sk = UniversalBlueprint.parse('---\nname: study_turbo\nwhen: studying\ntriggers: study, exam\n---\nQuiz the player.');
      expect(sk.kind, 'skill');

      final app = UniversalBlueprint.parse('<!doctype html><html><head><title>Pomodoro</title></head><body>Hi</body></html>');
      expect(app.kind, 'addon');
      expect(app.name, 'Pomodoro');
    });
  });

  group('Wave 3B: Script Engine & Follow-Me Privacy Compiler', () {
    test('Follow-Me compiler excludes banking apps & password inputs and collapses typing', () {
      final compiled = ScriptEngine.compileFromTrace('Morning Message', [
        {'type': 'click', 'package': 'com.ncb.mobilebanking', 'text': 'Transfer', 'x': 100, 'y': 200},
        {'type': 'text', 'package': 'com.whatsapp', 'text': 'secret123', 'isPassword': true},
        {'type': 'click', 'package': 'com.whatsapp', 'text': 'Mom', 'x': 300, 'y': 400},
        {'type': 'text', 'package': 'com.whatsapp', 'text': 'Good', 'viewId': 'entry'},
        {'type': 'text', 'package': 'com.whatsapp', 'text': 'Good morning!', 'viewId': 'entry'},
        {'type': 'click', 'package': 'com.whatsapp', 'text': 'Send', 'x': 900, 'y': 1800},
      ]);

      expect(compiled.steps.any((s) => s.app.contains('ncb')), isFalse);
      expect(compiled.steps.any((s) => s.value.contains('secret123')), isFalse);
      final types = compiled.steps.where((s) => s.kind == 'type').toList();
      expect(types.length, 1);
      expect(types.first.value, 'Good morning!');
      expect(compiled.steps.last.target, 'Send');
    });

    test('ScriptStep resolves {{variables}} cleanly', () {
      final step = ScriptStep(kind: 'send_message', app: 'whatsapp', target: '{{who}}', value: 'Hey {{who}}, {{msg}}');
      final resolved = step.resolve({'who': 'Mom', 'msg': 'on my way'});
      expect(resolved.target, 'Mom');
      expect(resolved.value, 'Hey Mom, on my way');
    });
  });

  group('Wave 4: Offline Reflex Commands, Context Radar & Artemis MCP Routes', () {
    test('InstantParser handles silent, DND, screen OCR, and run script offline', () {
      expect(InstantParser.parse('put phone on silent')?.actions.single.type, 'set_phone_setting');
      expect(InstantParser.parse('turn on dnd')?.actions.single.args['setting'], 'dnd');
      expect(InstantParser.parse('read my screen')?.actions.single.type, 'ocr_screen');
      final runSc = InstantParser.parse('run script bedtime routine');
      expect(runSc?.actions.single.type, 'run_script');
      expect(runSc?.actions.single.args['name'], 'bedtime routine');
    });

    test('ContextRadar flags late open dailies, low steps, heavy screen time, and due overlays', () {
      final eng = HesEngine(HesEngine.newPlayer(name: 'Shakir', paths: const [MaxPath.looksmax, MaxPath.moneymax]));
      final alerts = ContextRadar.evaluate(
        eng.s,
        now: DateTime(2026, 12, 15, 23, 15),
        stepsToday: 1100,
        screenMinutesToday: 210,
      );
      final ids = alerts.map((a) => a.id).toSet();
      expect(ids, containsAll(['radar_late_dailies', 'radar_low_steps', 'radar_screen_time']));
    });

    test('PhoneToolkit exposes Artemis ocr_screen, memory_query, run_script, and show_overlay routes', () async {
      final tk = PhoneToolkit.instance;
      tk.ops = _FakeOps();
      tk.killed = () => false;
      tk.gate = null;
      tk.ocrScreen = () async => {'ok': true, 'text': 'Hello Screen', 'blocks': const []};
      tk.memoryQuery = (q, limit) async => [
            {'kind': 'fact:goal', 'text': 'Ship HES v8', 'score': 1.0, 'at': 0},
          ];
      tk.runScript = (name, vars) async => 'Ran $name with ${vars['who']}';
      tk.showOverlay = (spec) async => 'Showing ${spec['title']}';

      final ocrRes = await tk.handle('ocr_screen', {});
      expect(ocrRes.$1, 200);
      expect(ocrRes.$2['text'], 'Hello Screen');

      final memRes = await tk.handle('memory_query', {'query': 'HES'});
      expect(memRes.$1, 200);
      expect(memRes.$2['text'], contains('Ship HES v8'));

      final scRes = await tk.handle('run_script', {'script': 'Morning', 'vars': {'who': 'Mom'}});
      expect(scRes.$1, 200);
      expect(scRes.$2['result'], 'Ran Morning with Mom');

      final ovRes = await tk.handle('show_overlay', {'title': 'Math Gate'});
      expect(ovRes.$1, 200);
      expect(ovRes.$2['result'], 'Showing Math Gate');
    });

    test('HesSelf.manual covers every v8 organ and stays concise in compact mode', () {
      final eng = HesEngine(HesEngine.newPlayer(name: 'Shakir', paths: const [MaxPath.looksmax]));
      final full = HesSelf.manual(eng);
      final compact = HesSelf.manual(eng, compact: true);
      expect(full, contains('MEMORY & SOUL/BODY'));
      expect(full, contains('EMBEDDED COMPOSIO'));
      expect(full, contains('Samsung Galaxy Watch'));
      expect(full, contains('hologram_3d'));
      expect(full, contains('Super-App Power Pack'));
      expect(compact.length, lessThan(full.length ~/ 3));
    });

    test('3D Hologram, Cyber Racer 3D, and Pocket Code IDE match from natural requests', () {
      expect(AddonSeeds.fromRequest('make me a 3d hologram')?.id, 'hologram_3d');
      expect(AddonSeeds.fromRequest('build me a 3d car game')?.id, 'cyber_racer_3d');
      expect(AddonSeeds.fromRequest('make me a code ide')?.id, 'code_ide');
      expect(BuiltinLinux.powerPackScript, contains('ffmpeg'));
      expect(BuiltinLinux.powerPackScript, contains('yt-dlp'));
    });

    test('v9 Biometric Boss Raids: Zone-2 HR boss, Step-to-Unlock gate, and Cadence sprint progress accurately', () {
      final ext = <String, dynamic>{};
      final engine = BiometricRaidEngine(ext);

      // 1. Zone-2 Heart-Rate Boss Raid
      final hrBoss = BiometricRaid(
        id: 'hr1',
        title: 'Zone-2 VIT Boss',
        mode: 'hr_zone',
        minBpm: 130,
        maxBpm: 150,
        targetSeconds: 10,
      );
      engine.start(hrBoss);
      // Out of zone -> 0 progress
      var res = engine.tickAll(steps: 100, heartRate: 110, activity: 'walking', dtSeconds: 5);
      expect(res.single.inZone, isFalse);
      expect(res.single.raid.progressSeconds, 0);
      // In zone -> advances & completes
      res = engine.tickAll(steps: 120, heartRate: 142, activity: 'running', dtSeconds: 6);
      expect(res.single.inZone, isTrue);
      expect(res.single.justCompleted, isFalse);
      expect(res.single.raid.progressSeconds, 6);
      res = engine.tickAll(steps: 140, heartRate: 145, activity: 'running', dtSeconds: 4);
      expect(res.single.justCompleted, isTrue);
      expect(res.single.raid.completed, isTrue);
      expect(res.single.raid.peakBpm, 145);

      // 2. Live Step-to-Unlock Focus Gate
      final stepGate = BiometricRaid(
        id: 'sg1',
        title: '200-Step Instagram Unlock',
        mode: 'steps_unlock',
        targetSteps: 200,
        unlockPackage: 'com.instagram.android',
        unlockAppName: 'Instagram',
        unlockMinutes: 15,
      );
      engine.start(stepGate, currentSteps: 1000);
      res = engine.tickAll(steps: 1120, heartRate: 90, activity: 'walking');
      expect(res.single.raid.progressSteps, 120);
      expect(res.single.justCompleted, isFalse);
      res = engine.tickAll(steps: 1210, heartRate: 95, activity: 'walking');
      expect(res.single.justCompleted, isTrue);
      expect(res.single.raid.unlockAppName, 'Instagram');

      // 3. v9 offline reflexes
      final sgCmd = InstantParser.parse('walk 200 steps to unlock instagram for 20 min');
      expect(sgCmd?.actions.single.type, 'start_raid');
      expect(sgCmd?.actions.single.args['targetSteps'], 200);
      expect(sgCmd?.actions.single.args['unlockMinutes'], 20);
      expect(InstantParser.parse('start zone 2 boss raid')?.actions.single.args['mode'], 'hr_zone');
      expect(InstantParser.parse('turn on hey hes')?.actions.single.type, 'wake_word');
      expect(InstantParser.parse('buzz my watch')?.actions.single.type, 'watch_haptic');

      // 4. Repeating auto-disappear popup everywhere
      final ovCmd = InstantParser.parse('make a popup that pops up everywhere every 30 seconds and disappears after 5 seconds');
      expect(ovCmd?.actions.single.type, 'save_overlay');
      expect(ovCmd?.actions.single.args['mode'], 'banner');
      expect(ovCmd?.actions.single.args['triggerKind'], 'interval');
      expect(ovCmd?.actions.single.args['intervalSeconds'], 30);
      expect(ovCmd?.actions.single.args['durationSeconds'], 5);

      final secRule = HesOverlayRule.fromJson(ovCmd!.actions.single.args)..lastFiredAt = 1000000;
      expect(secRule.shouldFire(DateTime.fromMillisecondsSinceEpoch(1020000)), isFalse);
      expect(secRule.shouldFire(DateTime.fromMillisecondsSinceEpoch(1035000)), isTrue);
    });
  });
}
