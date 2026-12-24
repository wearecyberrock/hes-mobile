import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/phone/auto_mode.dart';
import 'package:hes/hes/phone/undo_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const t0 = 1765530000000; // a fixed "now"

  group('AutoMode rules', () {
    late Map<String, dynamic> ext;
    AutoMode am() => AutoMode(ext, random: Random(1));
    setUp(() => ext = {});

    test('every kind is off by default: HES asks', () {
      for (final k in AutoMode.kinds) {
        final c = am().check(k, now: t0);
        expect(c.auto, isFalse, reason: k);
        expect(c.why, contains('is off'));
      }
    });

    test('on = automatic; the kill switch beats every toggle', () {
      final a = am()..setOn('send', true);
      expect(a.check('send', now: t0).auto, isTrue);
      expect(a.check('comment', now: t0).auto, isFalse);
      a.killed = true;
      expect(a.check('send', now: t0).auto, isFalse);
      expect(a.check('send', now: t0).why, contains('kill switch'));
      a.killed = false;
      expect(a.check('send', now: t0).auto, isTrue);
    });

    test('a per-hour limit falls back to asking', () {
      final a = am()
        ..setOn('comment', true)
        ..setLimit('comment', const AutoLimit(2, 10, 0));
      a.record('comment', now: t0, auto: true);
      a.record('comment', now: t0 + 1000, auto: true);
      a.record('comment', now: t0 + 2000, auto: false); // asked ones do not count
      final c = a.check('comment', now: t0 + 3000);
      expect(c.auto, isFalse);
      expect(c.why, contains('2 an hour'));
      expect(a.check('comment', now: t0 + const Duration(minutes: 61).inMilliseconds).auto, isTrue);
    });

    test('a per-day limit', () {
      final a = am()
        ..setOn('like', true)
        ..setLimit('like', const AutoLimit(100, 3, 0));
      for (var i = 0; i < 3; i++) {
        a.record('like', now: t0 + i * const Duration(hours: 2).inMilliseconds, auto: true);
      }
      expect(a.check('like', now: t0 + const Duration(hours: 7).inMilliseconds).why, contains('3 a day'));
    });

    test('human pacing: waits out the gap plus jitter, or asks when the wait is too long', () {
      final a = am()..setOn('like', true);
      a.record('like', now: t0, auto: true);
      final c = a.check('like', now: t0 + 2000); // 8 s gap by default
      expect(c.auto, isTrue);
      expect(c.waitMs, inInclusiveRange(6000, 6000 + 2400));
      a
        ..setOn('post', true)
        ..record('post', now: t0, auto: true);
      final p = a.check('post', now: t0 + 1000); // 10 min gap: too long to wait
      expect(p.auto, isFalse);
      expect(p.why, contains('pacing'));
    });

    test('limits are clamped and survive JSON', () {
      final a = am()..setLimit('send', const AutoLimit(9999, -5, 99999));
      expect(a.limit('send').perHour, 200);
      expect(a.limit('send').perDay, 1);
      expect(a.limit('send').gapSec, 3600);
      a.setOn('send', true);
      a.record('send', now: t0, auto: true, app: 'whatsapp', target: 'Mom', text: 'x' * 500);
      final back = AutoMode((jsonDecode(jsonEncode(ext)) as Map).cast<String, dynamic>());
      expect(back.isOn('send'), isTrue);
      expect(back.log.single['text'].length, 200);
      expect(back.countSince('send', t0 - 1), 1);
    });

    test('the log keeps the last 300', () {
      final a = am();
      for (var i = 0; i < 320; i++) {
        a.record('tools', now: t0 + i, auto: false);
      }
      expect(a.log, hasLength(300));
      expect(a.log.first['at'], t0 + 20);
    });

    test('the brain is told what is on, and that only the player turns it on', () {
      final s = HesEngine.newPlayer(name: 'Shakir');
      expect(HesBrain.systemPrompt(HesEngine(s)), contains('AUTO MODE: all off'));
      AutoMode(s.ext).setOn('comment', true);
      final p = HesBrain.systemPrompt(HesEngine(s));
      expect(p, contains('on for Comment'));
      expect(p, contains('you cannot'));
      AutoMode(s.ext).killed = true;
      expect(HesBrain.systemPrompt(HesEngine(s)), contains('kill switch ON'));
    });

    test('"kill switch" works as an instant command', () {
      for (final t in ['kill switch', 'Stop everything', 'stop all auto', 'HES, kill switch!']) {
        expect(InstantParser.parse(t)?.actions.single.type, 'auto_mode', reason: t);
      }
      expect(InstantParser.parse('kill switch')!.actions.single.args['kill'], isTrue);
    });
  });

  group('HesController.guarded (the real path every send, comment, like, post and tool call takes)', () {
    late HesController hes;
    late List<MethodCall> calls;

    setUp(() {
      Get.testMode = true;
      calls = [];
      for (final ch in ['com.privateagent/accessibility', 'com.assimilis.hes/system']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (c) async {
          calls.add(c);
          return null;
        });
      }
      hes = HesController();
      hes.state = HesEngine.newPlayer(name: 'Shakir');
      AutoMode(hes.state.ext).undoSeconds = 0; // the undo window has its own tests below
      Get.put(hes);
    });
    tearDown(Get.reset);

    List<String> methods() => calls.map((c) => c.method).toList();

    test('undo window: an auto send waits behind UNDO; a tap on UNDO stops it and logs it', () async {
      final am = AutoMode(hes.state.ext)
        ..setOn('send', true)
        ..undoSeconds = 2;
      var ran = false;
      final f = hes.guarded('send', app: 'whatsapp', target: 'Mom', text: 'On my way', run: (_) async {
        ran = true;
        return 'Sent';
      });
      await Future.delayed(const Duration(milliseconds: 300));
      expect(hes.undoPending.value, contains('Mom'));
      expect(methods(), contains('undoShow'));
      UndoWindow.undoAll();
      expect(await f, contains('did not go out'));
      expect(ran, isFalse);
      expect(am.log.last['result'], contains('Undone'));
      expect(hes.undoPending.value, isEmpty);
      expect(methods(), contains('undoDismiss'));
    });

    test('undo window: untouched, it goes out after the wait; likes and tools never wait', () async {
      AutoMode(hes.state.ext)
        ..setOn('send', true)
        ..setOn('like', true)
        ..undoSeconds = 1;
      final t = Stopwatch()..start();
      expect(await hes.guarded('like', app: 'youtube', run: (_) async => 'Liked'), 'Liked');
      expect(t.elapsedMilliseconds, lessThan(900));
      expect(await hes.guarded('send', app: 'whatsapp', target: 'Mom', run: (_) async => 'Sent'), 'Sent');
      expect(t.elapsedMilliseconds, greaterThanOrEqualTo(1000));
    });

    test('undo window: the kill switch during the wait stops it', () async {
      final am = AutoMode(hes.state.ext)
        ..setOn('post', true)
        ..undoSeconds = 3;
      final f = hes.guarded('post', app: 'tiktok', run: (_) async => 'Posted');
      await Future.delayed(const Duration(milliseconds: 200));
      am.killed = true;
      expect(await f, contains('did not go out'));
    });

    test('off: runs in ask mode, no grant, logged as asked', () async {
      bool? sawAuto;
      final r = await hes.guarded('send', app: 'whatsapp', target: 'Mom', text: 'On my way', packages: const ['com.whatsapp'], run: (auto) async {
        sawAuto = auto;
        return 'Sent to Mom on WhatsApp: "On my way"';
      });
      expect(sawAuto, isFalse);
      expect(methods(), isNot(contains('autoGrant')));
      expect(r, 'Sent to Mom on WhatsApp: "On my way"');
      final row = AutoMode(hes.state.ext).log.single;
      expect(row['auto'], isFalse);
      expect(row['ok'], isTrue);
      expect(row['target'], 'Mom');
    });

    test('on: a grant for that kind only, inside that app, then revoked; logged as auto', () async {
      AutoMode(hes.state.ext).setOn('send', true);
      bool? sawAuto;
      await hes.guarded('send', app: 'whatsapp', target: 'Mom', text: 'hi', packages: const ['com.whatsapp'], run: (auto) async {
        sawAuto = auto;
        expect(methods(), contains('autoGrant'));
        return 'Sent to Mom on WhatsApp: "hi"';
      });
      expect(sawAuto, isTrue);
      final g = calls.firstWhere((c) => c.method == 'autoGrant').arguments as Map;
      expect(g['kinds'], ['send']);
      expect(g['packages'], ['com.whatsapp']);
      expect(g['taps'], 2);
      expect(methods().last, 'autoRevoke');
      expect(AutoMode(hes.state.ext).log.single['auto'], isTrue);
    });

    test('the other kinds stay off when one is on', () async {
      AutoMode(hes.state.ext).setOn('like', true);
      bool? sawAuto;
      await hes.guarded('comment', app: 'youtube', text: 'great video', run: (auto) async {
        sawAuto = auto;
        return 'done';
      });
      expect(sawAuto, isFalse);
      expect(methods(), isNot(contains('autoGrant')));
    });

    test('a failure is logged as failed, and the grant is still revoked', () async {
      AutoMode(hes.state.ext).setOn('post', true);
      final r = await hes.guarded('post', app: 'tiktok', run: (_) async => throw Exception('upload broke'));
      expect(r, contains('upload broke'));
      expect(methods().last, 'autoRevoke');
      expect(AutoMode(hes.state.ext).log.single['ok'], isFalse);
    });

    test('over the limit: asks, and says why', () async {
      final am = AutoMode(hes.state.ext)
        ..setOn('comment', true)
        ..setLimit('comment', const AutoLimit(1, 5, 0));
      am.record('comment', now: DateTime.now().millisecondsSinceEpoch, auto: true);
      bool? sawAuto;
      final r = await hes.guarded('comment', app: 'instagram', run: (auto) async {
        sawAuto = auto;
        return 'Posted.';
      });
      expect(sawAuto, isFalse);
      expect(r, contains('I asked first'));
      expect(r, contains('1 an hour'));
    });

    test('"kill switch" from chat turns everything off natively and pauses auto-replies', () async {
      AutoMode(hes.state.ext)
        ..setOn('send', true)
        ..setOn('like', true);
      hes.state.ext['autoReply'] = {'on': true, 'rules': []};
      final line = await hes.run(const BrainAction('auto_mode', {'kill': true}));
      expect(line, contains('Kill switch ON'));
      expect(AutoMode(hes.state.ext).killed, isTrue);
      final kill = calls.lastWhere((c) => c.method == 'setKilled');
      expect((kill.arguments as Map)['on'], isTrue);
      final ar = calls.lastWhere((c) => c.method == 'pushAutoReply');
      expect(jsonDecode((ar.arguments as Map)['config'] as String)['on'], isFalse);
      bool? sawAuto;
      await hes.guarded('send', run: (auto) async {
        sawAuto = auto;
        return 'ok';
      });
      expect(sawAuto, isFalse);
      // The brain cannot turn auto mode back on.
      expect(await hes.run(const BrainAction('auto_mode', {'kill': false})), contains('Only the player'));
      expect(AutoMode(hes.state.ext).killed, isTrue);
    });

    test('grants are scoped to the target app', () {
      expect(HesController.packagesFor('whatsapp'), contains('com.whatsapp'));
      expect(HesController.packagesFor('instagram'), ['com.instagram.android']);
      expect(HesController.packagesFor('tiktok'), contains('com.zhiliaoapp.musically'));
      expect(HesController.packagesFor('youtube'), ['com.google.android.youtube']);
    });
  });
}
