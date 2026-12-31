import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/addon_perms.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/jobs.dart';
import 'package:hes/hes/engine/nudges.dart';
import 'package:hes/hes/engine/triggers.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/tools/builtin_linux.dart';
import 'package:hes/hes/tools/linux_packs.dart';
import 'package:hes/hes/ui/addon_background.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/ui/linux_view.dart';
import 'package:hes/hes/ui/popups_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('com.assimilis.hes/system');
  final native = <MethodCall>[];
  late HesController hes;
  final asked = <String>[];
  var answer = true;

  Map<String, dynamic> addon(String name, String html, {List<String> grant = const []}) {
    final a = <String, dynamic>{'id': name.toLowerCase(), 'name': name, 'kind': 'app', 'html': html, 'perms': AddonPerms.declared(null, html: html), 'entries': []};
    for (final p in grant) {
      AddonPerms.decide(a, p, allow: true, at: 1);
    }
    hes.state.addons.add(a);
    return a;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    native.clear();
    asked.clear();
    answer = true;
    final now = DateTime.now();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      native.add(c);
      return switch (c.method) {
        'calendarRange' => [{'id': '7', 'title': 'Maths exam', 'start': now.add(const Duration(minutes: 20)).millisecondsSinceEpoch, 'end': now.add(const Duration(minutes: 80)).millisecondsSinceEpoch, 'allDay': false}],
        _ => null,
      };
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => null);
    Get.testMode = true;
    hes = HesController()..state = HesEngine.newPlayer(name: 'Jin');
    Get.put(hes);
    hes.askYes = (t, b, {String yes = 'YES'}) async {
      asked.add('$t|$b');
      return answer;
    };
  });
  tearDown(() {
    Get.reset();
    BuiltinLinux.nativeOverride = null;
  });

  group('add-on powers', () {
    test('its code says which powers it needs, and private data never meets the web', () {
      expect(AddonPerms.declared(null, html: 'hesDo({});hesHome("x");hesOnTick(f);hesRead("money",f);hesImage(u,f)'), ['web_images', 'actions', 'my_data', 'home', 'background']);
      final a = addon('Leaky', 'hesRead(1);hesImage(1)', grant: ['my_data', 'web_images']);
      final gate = AddonGate(() => hes.state.ext);
      expect(gate.take(a, 'web_images'), contains('off while'));
      expect(gate.take(a, 'my_data'), contains('off while'));
    });

    test('a quest just happens; a message shows the exact words and waits for a yes', () async {
      final a = addon('Coach', 'hesDo(1)', grant: ['actions']);
      final q = await hes.addonCapability(a, {'cap': 'do', 'action': {'type': 'quest', 'title': 'Stretch'}});
      expect(q['ok'], isTrue);
      expect(hes.state.quests.any((x) => x.title == 'Stretch'), isTrue);
      expect(asked, isEmpty);
      answer = false;
      final m = await hes.addonCapability(a, {'cap': 'do', 'action': {'type': 'send_message', 'app': 'whatsapp', 'to': 'Mom', 'text': 'home soon'}});
      expect(m['ok'], isFalse);
      expect(asked.single, allOf(contains('Coach'), contains('Mom'), contains('home soon')));
      expect((await hes.addonCapability(a, {'cap': 'do', 'action': {'type': 'vault', 'do': 'open'}}))['error'], contains('cannot do'));
    });

    test('while closed it never asks: not approved is refused, and a message waits', () async {
      final a = addon('Quiet', 'hesDo(1);hesHome(1)', grant: ['actions']);
      final h = await hes.addonCaps.handle(a, {'cap': 'home', 'text': 'x'}, silent: true);
      expect(h['error'], contains('not approved yet'));
      final m = await hes.addonCaps.handle(a, {'cap': 'do', 'action': {'type': 'phone_task', 'goal': 'like every post'}}, silent: true);
      expect(m['error'], contains('yes'));
      expect(asked, isEmpty);
    });

    test('home tile: set, kept short, removed', () async {
      final a = addon('Water', 'hesHome(1)', grant: ['home']);
      await hes.addonCapability(a, {'cap': 'home', 'text': '3 of 8 glasses ${'x' * 80}', 'accent': 'gold'});
      expect('${(hes.state.ext['homeTiles'] as Map)['water']['text']}'.length, 60);
      await hes.addonCapability(a, {'cap': 'home', 'text': ''});
      expect((hes.state.ext['homeTiles'] as Map).containsKey('water'), isFalse);
    });

    test('calendar and later', () async {
      final a = addon('Planner', 'hesCalendar(1);hesLater(1)', grant: ['calendar', 'actions']);
      final c = await hes.addonCapability(a, {'cap': 'calendar', 'days': 2});
      expect((c['events'] as List).any((x) => x['title'] == 'Maths exam'), isTrue);
      final l = await hes.addonCapability(a, {'cap': 'later', 'wait': {'in': 30}, 'action': {'type': 'quest', 'title': 'Revise'}});
      expect(l['ok'], isTrue, reason: '$l');
      expect(Jobs(hes.state.ext).upcoming.single.title, startsWith('Planner:'));
    });

    test('works while closed on its time, once a minute at most, and add-ons message each other', () async {
      final ran = <String>[];
      hes.addonRunner = (_, a) async => ran.add('${a['name']}');
      final a = addon('Timer', 'hesBackground(1);hesOnTick(1)', grant: ['background']), b = addon('Habits', 'hesOnMessage(1);hesBackground(1)', grant: ['background']);
      await hes.addonCapability(a, {'cap': 'background', 'every': 1});
      expect(a['every'], 15);
      await hes.addonTick();
      await hes.addonTick();
      expect(ran, ['Timer']);
      expect(hes.addonTell(a, 'Habits', {'done': true}), {'ok': true});
      await Future<void>.delayed(Duration.zero);
      expect(ran, ['Timer', 'Habits']);
      expect((await hes.addonBridge(b))['inbox'].single['value'], {'done': true});
      hes.addonInboxRead(b);
      expect((await hes.addonBridge(b))['inbox'], isEmpty);
      expect(hes.addonTell(a, 'Timer', 1)['error'], isNotNull);
      expect(hes.addonTell(a, 'Habits', 'x' * 5000)['error'], contains('4 KB'));
    });

    test('the closed bridge saves and refuses what needs eyes', () async {
      final a = addon('Log', 'hesOnTick(1);hesCamera(1)', grant: ['camera']), got = <Object?>[];
      AddonBackground.message(hes, a, {'save': {'n': 1}}, (_, v) => got.add(v));
      AddonBackground.message(hes, a, {'cap': 'camera', 'id': 1}, (_, v) => got.add(v));
      expect(a['store'], {'n': 1});
      expect('${got.single}', contains('only while'));
    });
  });

  group('triggers', () {
    ({String id, String name})? place(String n) => n.toLowerCase() == 'home' ? (id: 'h', name: 'Home') : null;

    test('messages, events and extra rules, in plain words', () {
      final m = Trigger.parse({'kind': 'message', 'from': 'Mom', 'if': {'between': '08:00-17:30', 'days': [1, 2], 'at': 'home', 'charging': true}}, place)!;
      expect(m, {'kind': 'message', 'from': 'mom', 'if': {'from': 480, 'to': 1050, 'days': [1, 2], 'at': 'h', 'atName': 'Home', 'charging': true}});
      expect(Trigger.label(m), 'when mom writes, between 08:00 and 17:30, on Mon, Tue, while at Home, while charging');
      expect(Trigger.parse(m, (n) => n == 'h' ? (id: 'h', name: 'Home') : place(n)), m); // read twice: the same
      expect(Trigger.label(Trigger.parse({'kind': 'event', 'has': 'Exam', 'before': 30}, place)), '30 min before "exam"');
      expect(() => Trigger.parse({'kind': 'message'}, place), throwsArgumentError);
      expect(() => Trigger.parse({'kind': 'wake', 'if': {'between': 'morning'}}, place), throwsArgumentError);
      expect(() => Trigger.parse({'kind': 'wake', 'if': {'at': 'mars'}}, place), throwsArgumentError);
    });

    test('a calendar event fires once, at the right distance', () async {
      Jobs(hes.state.ext).add({'type': 'quest', 'title': 'Pack'}, DateTime.now(), when: {'kind': 'event', 'before': 30}, now: DateTime.now());
      await hes.triggerTick();
      await hes.triggerTick();
      final f = native.where((c) => c.method == 'fireTrigger').toList();
      expect(f.length, 1);
      expect((f.single.arguments as Map)['info'], {'event': 'Maths exam', 'before': '30'});
    });
  });

  group('terminal', () {
    test('packs: pinned, and the scripts are good bash', () async {
      for (final p in LinuxPacks.all) {
        expect(p.npm.every((x) => RegExp(r'.@\d+\.\d+\.\d+$').hasMatch(x)), isTrue, reason: p.id);
        final r = await Process.run('bash', ['-n', '-c', p.script]);
        expect(r.exitCode, 0, reason: '${p.id}: ${r.stderr}');
        expect(p.script, contains('pack-${p.id}'));
      }
      for (final c in ['claude', 'agy', 'codex', 'gemini']) {
        final r = await Process.run('bash', ['-n', '-c', BuiltinLinux.jobScript(c, 'x')]);
        expect(r.exitCode, 0, reason: '$c: ${r.stderr}');
      }
      expect(LinuxPacks.guideFile({'web'}), allOf(contains('agent-browser open'), contains('Not installed: "Coding"')));
      expect(LinuxPacks.codexConfig(LinuxPacks.codexConfig('model = "x"')), allOf(startsWith('model = "x"\n\n[mcp_servers'), predicate<String>((s) => 'hes-android]'.allMatches(s).length == 1)));
    });

    test('a job: asked once, runs in its folder, the result comes back, the CLIs get their guide', () async {
      final root = Directory.systemTemp.createTempSync('hes-root');
      addTearDown(() => root.deleteSync(recursive: true));
      File('${root.path}/root/.hes/base-ok').createSync(recursive: true);
      Directory('${root.path}/root/.codex').createSync();
      File('${root.path}/root/.codex/AGENTS.md').writeAsStringSync('my own rules');
      final scripts = <String>[];
      BuiltinLinux.nativeOverride = (m, a) async {
        if (m == 'linuxStatus') return {'supported': true, 'ready': true, 'rootfs': root.path};
        if (m != 'linuxRun') return null;
        final s = '${a['script']}';
        scripts.add(s);
        if (s.contains('HAS')) return {'stdout': 'HAS claude\n', 'exitCode': 0};
        File('${root.path}/root/work/cafe-site/index.html').createSync(recursive: true);
        return {'stdout': 'Built it.', 'exitCode': 0};
      };
      answer = false;
      expect(await hes.run(const BrainAction('terminal', {'task': 'build a cafe site'}), player: 'x'), 'Not started.');
      answer = true;
      expect(await hes.run(const BrainAction('terminal', {'task': 'build a cafe site', 'in': 'Cafe site'}), player: 'x'), startsWith('Started'));
      expect(asked.last, contains('build a cafe site'));
      for (var i = 0; i < 50 && hes.terminal.running != null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(hes.terminal.all.single['status'], 'done');
      expect(scripts.last, allOf(contains('cd /root/work/cafe-site'), contains('Bash,Read,Write')));
      expect(hes.chat.any((c) => c.text.contains('index.html')), isTrue);
      expect(File('${root.path}/root/.claude/CLAUDE.md').readAsStringSync(), contains('inside HES'));
      expect(File('${root.path}/root/.codex/AGENTS.md').readAsStringSync(), 'my own rules');
    });
  });

  testWidgets('popups page: quiet hours and the new triggers', (t) async {
    t.view.physicalSize = const Size(1080, 6000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const PopupsView()));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('What I say by myself'.toUpperCase()).evaluate().isNotEmpty || find.textContaining('What I say').evaluate().isNotEmpty, isTrue);
    await t.tap(find.byTooltip('More').first);
    await t.pump();
    expect(Nudges(hes.state.ext).perDay, 7);
    await t.tap(find.byTooltip('New popup'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('popup_when')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('terminal page: the toolbox and jobs', (t) async {
    final root = Directory.systemTemp.createTempSync('hes-root');
    addTearDown(() => root.deleteSync(recursive: true));
    File('${root.path}/root/.hes/base-ok').createSync(recursive: true);
    File('${root.path}/root/.hes/pack-code').createSync();
    BuiltinLinux.nativeOverride = (m, a) async => m == 'linuxStatus' ? {'supported': true, 'ready': true, 'rootfs': root.path} : m == 'linuxRun' ? {'stdout': '', 'exitCode': 0} : null;
    hes.terminal.start('build a cafe site', 'claude', now: 5);
    t.view.physicalSize = const Size(1080, 9000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const LinuxView()));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('INSTALL ALL'), findsOneWidget);
    expect(find.text('build a cafe site'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });
}
