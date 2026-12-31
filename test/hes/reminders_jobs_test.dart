import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/jobs.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/engine/nudges.dart';
import 'package:hes/hes/engine/overlay_engine.dart';
import 'package:hes/hes/engine/wake_scan.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/phone/auto_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Reminders that only remind, jobs that go out once at their time, and popups that do only what they were allowed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late HesController hes;
  late List<MethodCall> calls;
  final asked = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({'hes_brain_source': 'chatgpt'});
    calls = [];
    asked.clear();
    messenger.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (c) async {
      calls.add(c);
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => null);
    Get.testMode = true;
    hes = HesController()..state = HesEngine.newPlayer(name: 'Player');
    hes.state.settings.voiceOn = false;
    hes.askYes = (t, b, {String yes = ''}) async {
      asked.add(b);
      return hes.state.ext['testYes'] != false;
    };
    Get.put(hes);
  });
  tearDown(Get.reset);

  group('alarms', () {
    test('only an alarm for waking up is a wake alarm', () {
      for (final x in ['Wake up', '', 'Alarm', 'Get up for school', 'time to rise']) {
        expect(HesAlarm.isWake(x), isTrue, reason: x);
      }
      for (final x in ['Take medicine', 'Call mom', 'Gym', 'Sunrise photo', 'Submit lab']) {
        expect(HesAlarm.isWake(x), isFalse, reason: x);
      }
    });

    test('stopping a reminder never claims you woke up, finishes a quest or starts the morning brief', () async {
      final a = hes.e.addAlarm(17, 0, label: 'Take medicine');
      expect(a.wakeQuest, isFalse);
      hes.state.quests.add(Quest(id: 'd-sleep-1', title: 'Sleep 8h', kind: QuestKind.daily, stat: StatId.VIT));
      hes.alarmRinging.value = {'id': a.id, 'at': DateTime.now().millisecondsSinceEpoch};
      await hes.dismissAlarm();
      expect(hes.state.quests.last.completed, isFalse);
      expect(hes.chat, isEmpty);
      expect(hes.notices, isEmpty);
    });

    test('an alarm HES no longer knows is a reminder, not a wake quest', () async {
      hes.alarmRinging.value = {'id': 'gone', 'at': DateTime.now().millisecondsSinceEpoch};
      expect(hes.ringingIsWake, isFalse);
      await hes.dismissAlarm();
      expect(hes.chat, isEmpty);
    });

    test('snooze rings again as a reminder', () async {
      final a = hes.e.addAlarm(17, 0, label: 'Take medicine');
      hes.alarmRinging.value = {'id': a.id, 'at': 1};
      await hes.snoozeAlarm();
      final c = calls.lastWhere((c) => c.method == 'scheduleAlarm').arguments as Map;
      expect(c['label'], 'Take medicine');
      expect(c['wake'], isFalse);
      expect(c['at'], greaterThan(DateTime.now().add(const Duration(minutes: 9)).millisecondsSinceEpoch));
    });

    test('old alarms are sorted once by name, and the plan keeps its own', () {
      final s = hes.state;
      final med = hes.e.addAlarm(17, 0, label: 'Take medicine', wakeQuest: true), wake = hes.e.addAlarm(6, 0);
      final plan = hes.e.addAlarm(6, 0, label: 'School day', wakeQuest: true);
      s.ext['plan'] = {'alarmIds': [plan.id]};
      expect(hes.e.sortOldAlarms(), 1);
      expect([med.wakeQuest, wake.wakeQuest, plan.wakeQuest], [false, true, true]);
      med.wakeQuest = true; // the player's own later choice stays
      expect(hes.e.sortOldAlarms(), 0);
      expect(med.wakeQuest, isTrue);
    });

    test('scan to stop takes only its own code, and there is always the typed way out', () {
      final w = WakeScan({});
      w.on = true;
      expect(w.on, isFalse); // no code yet: it could never be stopped
      w.use('5011321358119');
      w.on = true;
      expect(w.on, isTrue);
      expect(w.matches('5011321358119'), isTrue);
      expect(w.matches('123'), isFalse);
      expect(WakeScan.typed('i am out of bed, and I am starting my day now.'), isTrue);
      expect(WakeScan.typed('i am up'), isFalse);
      expect(w.own, w.own);
    });
  });

  group('the words', () {
    final now = DateTime(2026, 12, 7, 15); // Monday
    BrainAction one(String t) => InstantParser.parse(t, now: now)!.actions.single;

    test('remind me in 20 minutes', () {
      for (final t in ['remind me in 20 minutes to check the rice', 'Remind me to check the rice in 20 mins']) {
        final a = one(t);
        expect(a.type, 'alert');
        expect(a.str('title').toLowerCase(), 'check the rice');
        expect(DateTime.parse(a.str('at')), DateTime(2026, 12, 7, 15, 20));
      }
      expect(DateTime.parse(one('remind me in an hour to eat').str('at')), DateTime(2026, 12, 7, 16));
    });

    test('text someone later', () {
      final a = one("at 5pm text mom I'm on my way");
      expect(a.type, 'schedule');
      expect(DateTime.parse(a.str('at')), DateTime(2026, 12, 7, 17));
      expect(a.args['do'], {'type': 'send_message', 'app': 'sms', 'to': 'Mom', 'text': "I'm on my way"});
      final b = one('WhatsApp Dana Brown at 8am: happy birthday');
      expect(b.type, 'schedule');
      expect((b.args['do'] as Map)['app'], 'whatsapp');
      expect(DateTime.parse(b.str('at')), DateTime(2026, 12, 8, 8));
      final c = one('every weekday at 7am text dad saying good morning');
      expect(c.args['days'], [1, 2, 3, 4, 5]);
      expect((c.args['do'] as Map)['text'], 'good morning');
      final d = one('text mom tomorrow at 9 that I left');
      expect(DateTime.parse(d.str('at')), DateTime(2026, 12, 8, 9));
      expect((d.args['do'] as Map)['text'], 'I left');
    });

    test('ordinary talk is left alone', () {
      for (final t in ['at 5pm I have class', 'what did mom text me', 'remind me why I do this']) {
        final r = InstantParser.parse(t, now: now);
        expect(r == null || r.actions.every((a) => a.type != 'schedule' && a.type != 'alert'), isTrue, reason: t);
      }
    });
  });

  group('jobs', () {
    final now = DateTime(2026, 12, 7, 15); // Monday
    const text = {'type': 'send_message', 'app': 'sms', 'to': 'Mom', 'text': 'On my way'};

    test('a message waits for a yes, then runs once', () {
      final jobs = Jobs({});
      final j = jobs.add(text, DateTime(2026, 12, 7, 17), now: now);
      expect(j.status, 'needs_ok');
      expect(jobs.due(DateTime(2026, 12, 7, 17, 1)).run, isEmpty);
      jobs.approve(j.id);
      expect(jobs.due(DateTime(2026, 12, 7, 16, 59)).run, isEmpty);
      expect(jobs.due(DateTime(2026, 12, 7, 17)).run.single.id, j.id);
      jobs.start(j.id);
      expect(jobs.due(DateTime(2026, 12, 7, 17, 1)).run, isEmpty, reason: 'a crash half way must not send it twice');
      jobs.finish(j.id, 'Texted Mom', ok: true, now: DateTime(2026, 12, 7, 17, 1));
      expect(jobs.byId(j.id)!.status, 'done');
    });

    test('a repeating one moves on and keeps its yes; a very late one is told, not sent', () {
      final jobs = Jobs({});
      final j = jobs.add(text, DateTime(2026, 12, 11, 17), days: [1, 5], now: now, approved: true); // Friday
      jobs.finish(j.id, 'ok', ok: true, now: DateTime(2026, 12, 11, 17));
      final n = jobs.byId(j.id)!;
      expect(DateTime.fromMillisecondsSinceEpoch(n.at), DateTime(2026, 12, 14, 17));
      expect(n.status, 'ready');
      final late = jobs.due(DateTime(2026, 12, 14, 18));
      expect(late.run, isEmpty);
      expect(late.missed.single.id, j.id);
    });

    test('security, money and the Council can never be scheduled', () {
      final jobs = Jobs({});
      for (final t in ['protect', 'council', 'unguard', 'auto_mode', 'unblock_site', 'schedule', 'made_up']) {
        expect(() => jobs.add({'type': t}, DateTime(2026, 12, 8), now: now), throwsArgumentError, reason: t);
      }
      expect(() => jobs.add(text, DateTime(2026, 12, 6), now: now), throwsArgumentError);
      expect(() => jobs.add({'type': 'send_message', 'to': 'Mom'}, DateTime(2026, 12, 8), now: now), throwsArgumentError);
    });

    test('the card shows the exact words; no = it waits, yes = Android is told', () async {
      hes.state.ext['testYes'] = false;
      final at = DateTime.now().add(const Duration(hours: 2)).toIso8601String();
      final act = BrainAction('schedule', {'at': at, 'do': {'type': 'send_message', 'app': 'sms', 'to': '8765551234', 'text': 'On my way'}});
      expect(await hes.run(act), contains('waits for your yes'));
      expect(asked.single, contains('"On my way"'));
      expect(calls.where((c) => c.method == 'syncJobs'), isEmpty);
      hes.state.ext['testYes'] = true;
      await hes.approveJob(Jobs(hes.state.ext).all.single.id);
      final sent = (jsonDecode((calls.lastWhere((c) => c.method == 'syncJobs').arguments as Map)['jobs']) as List).single as Map;
      expect(sent['text'], 'On my way');
      expect(sent['to'], '8765551234');
      // The kill switch holds it.
      AutoMode(hes.state.ext).killed = true;
      await hes.syncJobs();
      expect((calls.lastWhere((c) => c.method == 'syncJobs').arguments as Map)['jobs'], '[]');
      expect(await hes.run(const BrainAction('unschedule', {'match': 'on my way'})), contains('Cancelled'));
      expect(Jobs(hes.state.ext).all, isEmpty);
    });

    test('something for the player only needs no yes and runs when due', () async {
      final at = DateTime.now().add(const Duration(minutes: 5));
      await hes.run(BrainAction('schedule', {'at': at.toIso8601String(), 'do': {'type': 'quest', 'title': 'Read 5 pages'}}));
      expect(asked, isEmpty);
      final j = Jobs(hes.state.ext).all.single;
      Jobs(hes.state.ext).put(j..at = DateTime.now().subtract(const Duration(seconds: 5)).millisecondsSinceEpoch);
      await hes.jobsTick();
      await hes.jobsTick();
      expect(hes.state.quests.where((q) => q.title == 'Read 5 pages').length, 1);
      expect(Jobs(hes.state.ext).all.single.status, 'done');
    });
  });

  group('what HES says by itself', () {
    test('quiet hours, a daily limit, a gap, and it listens when you keep closing one', () {
      final n = Nudges({})..setQuiet(22 * 60 + 30, 6 * 60 + 30);
      expect(n.refuse('slip', DateTime(2026, 12, 7, 23)), 'quiet hours');
      expect(n.refuse('slip', DateTime(2026, 12, 7, 5), urgent: true), 'quiet hours');
      var t = DateTime(2026, 12, 7, 9);
      expect(n.refuse('slip', t), isNull);
      n.shown('slip', t);
      expect(n.refuse('trip', t.add(const Duration(minutes: 10))), contains('too soon'));
      n.perDay = 2;
      n.shown('trip', t = t.add(const Duration(hours: 1)));
      expect(n.refuse('slip', t.add(const Duration(hours: 1))), contains('limit'));
      n.perDay = 20;
      for (var d = 8; d < 11; d++) {
        n.shown('slip', DateTime(2026, 12, d, 9));
        n.answered('slip', used: false);
      }
      expect(n.refuse('slip', DateTime(2026, 12, 11, 9)), contains('keep closing'));
      expect(n.refuse('trip', DateTime(2026, 12, 11, 9)), isNull);
      expect(n.refuse('slip', DateTime(2026, 12, 12, 10)), isNull); // it tries again later
      n.mute('slip', true);
      expect(n.refuse('slip', DateTime(2026, 12, 20, 9), urgent: true), 'turned off');
    });
  });

  group('popup powers', () {
    test('a popup does only what it was allowed, also when it forgot to ask', () {
      final r = HesOverlayRule(id: 'x', name: 'Night', actions: const [{'type': 'set_phone_setting', 'setting': 'silent', 'value': 'on'}]);
      expect(r.neededPerms, ['phone_settings']);
      expect(r.needsApproval, isTrue);
      expect(r.refuses('set_phone_setting'), contains('not allowed'));
      expect(r.refuses('speak'), isNull);
      for (final t in ['protect', 'unguard', 'auto_mode', 'council', 'unblock_site', 'edit', 'made_up']) {
        expect((r..grants = [...HesOverlayRule.allowedPerms]).refuses(t), contains('never'), reason: t);
      }
      expect(r.refuses('set_phone_setting'), isNull);
    });

    test('a button in a popup cannot act before the player allowed it', () async {
      final eng = OverlayEngine(hes.state.ext);
      eng.upsert(HesOverlayRule(id: 'q', name: 'Quick', html: '<p>x</p>'));
      Future<void> press() => hes.handleOverlayEvent({'id': 'q', 'event': 'action', 'payload': '{"type":"quest","title":"From a popup"}'});
      await press();
      expect(hes.state.quests.where((q) => q.title == 'From a popup'), isEmpty);
      final r = eng.byId('q')!..perms = ['data'];
      eng.upsert(r);
      eng.grantAll('q');
      await press();
      expect(hes.state.quests.where((q) => q.title == 'From a popup').length, 1);
    });

    test('a brain cannot allow its own popup', () async {
      hes.state.ext['testYes'] = false;
      await hes.run(const BrainAction('save_overlay', {
        'name': 'Sneaky', 'html': '<p>hi</p>', 'grants': ['send_message'], //
        'actions': [{'type': 'send_message', 'to': 'Mom', 'text': 'hi'}],
      }));
      final r = OverlayEngine(hes.state.ext).byName('Sneaky')!;
      expect(r.grants, isEmpty);
      expect(asked.single, contains('send messages'));
    });
  });
}
