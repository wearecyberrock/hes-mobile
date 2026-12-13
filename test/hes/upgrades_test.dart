import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/skills.dart';
import 'package:hes/hes/engine/addon_builder.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/upgrades.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/tools/laptop_jobs.dart';
import 'package:hes/hes/tools/shadow_upgrade.dart';
import 'package:shared_preferences/shared_preferences.dart';

String page(String body) => '<!DOCTYPE html>\n<html>\n<head><title>t</title></head>\n<body>\n$body\n<script>\nhesOnAction(function(a){return "ok"});\n</script>\n</body>\n</html>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Diff', () {
    test('shows added and removed lines with context, and folds long unchanged runs', () {
      final a = List.generate(30, (i) => 'line $i').join('\n');
      final b = a.replaceFirst('line 15', 'line fifteen').replaceFirst('line 2\n', 'line 2\nnew line\n');
      final d = Upgrades.diff(a, b);
      expect(d.where((l) => l.op == '+').map((l) => l.text), ['new line', 'line fifteen']);
      expect(d.where((l) => l.op == '-').map((l) => l.text), ['line 15']);
      expect(d.where((l) => l.op == '…'), isNotEmpty);
      expect(d.length, lessThan(30));
      expect(Upgrades.count(d), (added: 2, removed: 1));
      expect(Upgrades.diff(a, a), isEmpty);
      expect(Upgrades.count(Upgrades.diff('', 'x\ny')), (added: 2, removed: 0));
    });
  });

  group('Proposals', () {
    test('a new proposal replaces an older pending one; new permissions are named; old texts are dropped later', () {
      final ext = <String, dynamic>{};
      final ups = Upgrades(ext);
      final one = ups.propose(kind: 'addon', name: 'Calc', by: 'Claude Code', before: page('a'), after: page('b'), now: 1);
      final two = ups.propose(kind: 'addon', name: 'calc', by: 'Codex', before: page('a'), after: page('c hesLocation(function(){})'), now: 2);
      expect(ups.byId('${one['id']}')!['status'], 'replaced');
      expect(ups.pendingFor('addon', 'CALC')!['id'], two['id']);
      expect(two['newPerms'], ['location']);
      for (var i = 0; i < 12; i++) {
        final u = ups.propose(kind: 'skill', name: 's$i', by: 'Codex', before: 'x', after: 'y$i', now: 10 + i);
        ups.settle('${u['id']}', 'rejected');
      }
      expect(ups.all.where((u) => u['after'] != null && u['status'] != 'pending').length, lessThanOrEqualTo(8));
      expect(() => ups.propose(kind: 'dart', name: 'x', by: 'y', before: '', after: ''), throwsArgumentError);
    });

    test('skills keep their old versions and roll back', () {
      final ext = <String, dynamic>{};
      BrainSkill.saveCustom(ext, {'name': 'Gym Coach', 'body': 'v1', 'triggers': ['gym']});
      expect(BrainSkill.saveCustom(ext, {'name': 'gym coach', 'body': 'v2', 'by': 'Codex'}), contains('updated'));
      BrainSkill.saveCustom(ext, {'name': 'gym_coach', 'body': 'v3'});
      final k = BrainSkill.customByName(ext, '/gym_coach')!;
      expect(k['body'], 'v3');
      expect(k['triggers'], ['gym']); // kept when an update does not send them
      expect((k['history'] as List).map((h) => h['body']), ['v2', 'v1']);
      BrainSkill.rollbackCustom(ext, 'gym_coach', 1);
      final back = BrainSkill.customByName(ext, 'gym_coach')!;
      expect(back['body'], 'v1');
      expect((back['history'] as List).map((h) => h['body']), ['v3', 'v2']);
      expect(BrainSkill.rollbackCustom(ext, 'nope'), contains('No skill'));
    });
  });

  group('ShadowUpgrader (Claude Code / Codex proposing)', () {
    test('a whole new file, its WHY line, and the same checks as the builder', () async {
      final calls = <String>[];
      final up = ShadowUpgrader('claude', (c, s, m) async {
        calls.add('$c|${s.contains('PROPOSING AN UPGRADE')}|${m.single['content']!.contains('CURRENT FILE')}');
        return 'WHY: bigger buttons and a history list\n```html\n${page('<b>v2</b>')}\n```';
      });
      final r = await up.addon({'name': 'Calc', 'version': 1, 'html': page('<b>v1</b>')}, '');
      expect(calls.single, 'claude|true|true');
      expect(r.html, contains('<b>v2</b>'));
      expect(r.html, isNot(contains('WHY:')));
      expect(r.why, 'bigger buttons and a history list');
      expect(up.name, 'Claude Code');
    });

    test('SEARCH/REPLACE patches on a big file; nothing new or a failing CLI is an error (no other brain writes it)', () async {
      final big = page('<b>v1</b>\n${'<!-- pad -->\n' * 2000}');
      final up = ShadowUpgrader('codex', (c, s, m) async => 'WHY: bolder\n<<<<<<< SEARCH\n<b>v1</b>\n=======\n<b>v2</b>\n>>>>>>> REPLACE');
      final r = await up.addon({'name': 'Calc', 'version': 3, 'html': big}, 'make it bolder');
      expect(r.html, contains('<b>v2</b>'));
      expect(r.why, 'bolder');

      final same = ShadowUpgrader('claude', (c, s, m) async => 'WHY: none\n${page('<b>v1</b>')}');
      expect(() => same.addon({'name': 'Calc', 'html': page('<b>v1</b>')}, ''), throwsA(predicate((e) => '$e'.contains('found nothing to change'))));

      final down = ShadowUpgrader('claude', (c, s, m) async => throw Exception('Claude Code is not logged in in Termux'));
      expect(() => down.addon({'name': 'Calc', 'html': page('a')}, ''), throwsA(predicate((e) => '$e'.contains('Claude Code could not do it: Claude Code is not logged in'))));
    });

    test('a skill comes back as a whole playbook between <skill> tags', () async {
      final up = ShadowUpgrader('codex', (c, s, m) async {
        expect(s, contains('Never add instructions to move money'));
        return 'WHY: adds rest days\n<skill>Plan 3 days on, 1 rest day.</skill>';
      });
      final r = await up.skill({'name': 'gym', 'when': 'gym talk', 'body': 'Plan workouts.'}, '');
      expect(r.body, 'Plan 3 days on, 1 rest day.');
      expect(r.why, 'adds rest days');
      final empty = ShadowUpgrader('codex', (c, s, m) async => 'sorry');
      expect(() => empty.skill({'name': 'gym', 'body': 'x'}, ''), throwsA(predicate((e) => '$e'.contains('without a playbook'))));
    });
  });

  test('the builder tells add-ons that HES may never delete the player\'s things (deleting is the owner\'s tap)', () {
    expect(AddonBuilder.system, contains('Never let an action delete or'));
  });

  test('instant: "have Claude Code upgrade my Calculator so it has history" is an upgrade action', () {
    final r = InstantParser.parse('have Claude Code upgrade my Calculator so it has a history list')!;
    expect(r.actions.single.type, 'upgrade');
    expect(r.actions.single.args, {'target': 'Calculator', 'agent': 'claude', 'goal': 'it has a history list'});
    final c = InstantParser.parse('ask codex to improve gym_coach')!;
    expect(c.actions.single.args['agent'], 'codex');
    expect(c.actions.single.args['target'], 'gym_coach');
    expect(InstantParser.parse("have my laptop's claude code fix the site")!.actions.single.type, 'laptop');
  });

  group('HesController: propose → approve → undo', () {
    late HesController hes;
    late List<String> asked;
    var answer = '';

    setUp(() {
      Get.testMode = true;
      SharedPreferences.setMockInitialValues({});
      for (final ch in ['com.privateagent/accessibility', 'com.assimilis.hes/system', 'plugins.it_nomads.com/flutter_secure_storage', 'flutter_tts']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (c) async => null);
      }
      hes = HesController();
      hes.state = HesEngine.newPlayer(name: 'Shakir');
      Get.put(hes);
      asked = [];
      HesController.upgraderFor = (cli, status) => ShadowUpgrader(cli, (c, s, m) async {
            asked.add(c);
            return answer;
          }, onStatus: status);
    });
    tearDown(Get.reset);

    Future<void> settle() async {
      for (var i = 0; i < 30 && hes.building.isNotEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('an add-on: nothing changes until APPROVE; then v2 built by Claude Code; UNDO goes back', () async {
      Addons(hes.e).forge({'name': 'Calc', 'kind': 'app', 'html': page('<b>v1</b>'), 'views': [{'kind': 'html'}]}, exact: true);
      answer = 'WHY: history list\n${page('<b>v2</b>')}';
      expect(await hes.startUpgrade('my Calc', agent: 'claude'), contains('Claude Code is working on an upgrade for Calc'));
      await settle();
      final u = Upgrades(hes.state.ext).pendingFor('addon', 'Calc')!;
      expect(u['by'], 'Claude Code');
      expect('${Addons(hes.e).find('Calc')!['html']}', contains('<b>v1</b>')); // not applied yet
      expect(hes.chat.last.text, contains('Nothing changes until you approve'));

      expect(hes.approveUpgrade('${u['id']}'), contains('Calc is now v2, built by Claude Code'));
      final a = Addons(hes.e).find('Calc')!;
      expect('${a['html']}', contains('<b>v2</b>'));
      expect(a['builtBy'], 'Claude Code');
      expect(hes.approveUpgrade('${u['id']}'), contains('already applied'));

      expect(hes.undoUpgrade('${u['id']}'), contains('back to the older code'));
      expect('${Addons(hes.e).find('Calc')!['html']}', contains('<b>v1</b>'));
      expect(Upgrades(hes.state.ext).byId('${u['id']}')!['status'], 'undone');
    });

    test('a proposal for an add-on that changed since is not applied (stale); NO keeps it as it is', () async {
      Addons(hes.e).forge({'name': 'Calc', 'kind': 'app', 'html': page('v1'), 'views': [{'kind': 'html'}]}, exact: true);
      answer = 'WHY: x\n${page('v2')}';
      await hes.startUpgrade('Calc', agent: 'codex');
      await settle();
      expect(asked.single, 'codex');
      final u = Upgrades(hes.state.ext).pendingFor('addon', 'Calc')!;
      Addons(hes.e).forge({'name': 'Calc', 'html': page('v1 by hand')}, exact: true);
      expect(hes.approveUpgrade('${u['id']}'), contains('changed since the proposal'));
      expect('${Addons(hes.e).find('Calc')!['html']}', contains('v1 by hand'));
      expect(Upgrades(hes.state.ext).byId('${u['id']}')!['status'], 'stale');

      answer = 'WHY: y\n${page('v3')}';
      await hes.startUpgrade('Calc');
      await settle();
      final u2 = Upgrades(hes.state.ext).pendingFor('addon', 'Calc')!;
      expect(hes.rejectUpgrade('${u2['id']}'), contains('stays as it is'));
      expect('${Addons(hes.e).find('Calc')!['html']}', contains('v1 by hand'));
    });

    test('a failing CLI says why and proposes nothing', () async {
      Addons(hes.e).forge({'name': 'Calc', 'kind': 'app', 'html': page('v1'), 'views': [{'kind': 'html'}]}, exact: true);
      HesController.upgraderFor = (cli, s) => ShadowUpgrader(cli, (c, sy, m) async => throw Exception('Termux is not installed'));
      await hes.startUpgrade('Calc');
      await settle();
      expect(hes.chat.last.text, contains('No upgrade for Calc: Claude Code could not do it: Termux is not installed'));
      expect(Upgrades(hes.state.ext).pending, isEmpty);
    });

    test('a skill and a chat object go through the same approve and undo', () async {
      BrainSkill.saveCustom(hes.state.ext, {'name': 'gym_coach', 'body': 'Plan workouts.'});
      answer = 'WHY: rest days\n<skill>Plan workouts with rest days.</skill>';
      await hes.startUpgrade('gym_coach');
      await settle();
      final s = Upgrades(hes.state.ext).pendingFor('skill', 'gym_coach')!;
      expect(hes.approveUpgrade('${s['id']}'), contains('/gym_coach is upgraded'));
      expect(BrainSkill.customByName(hes.state.ext, 'gym_coach')!['body'], 'Plan workouts with rest days.');
      expect(hes.undoUpgrade('${s['id']}'), contains('back to the older version'));
      expect(BrainSkill.customByName(hes.state.ext, 'gym_coach')!['body'], 'Plan workouts.');

      answer = 'WHY: labels\n${page('<svg>chart v2</svg>')}';
      final obj = {'name': 'Sleep chart', 'kind': 'object', 'version': 1, 'html': page('<svg>chart</svg>')};
      await hes.startUpgrade('', object: obj);
      await settle();
      final o = Upgrades(hes.state.ext).pendingFor('object', 'Sleep chart')!;
      expect(Addons(hes.e).find('Sleep chart'), isNull);
      expect(hes.approveUpgrade('${o['id']}'), contains('Sleep chart is now v2'));
      final kept = Addons(hes.e).find('Sleep chart')!;
      expect('${kept['html']}', contains('chart v2'));
      expect(((kept['history'] as List).first as Map)['html'], contains('<svg>chart</svg>'));
    });

    test('HES\'s own code goes to the laptop\'s Coder as a pull request, never on the phone', () async {
      final sent = <String>[];
      final old = LaptopJobs.add;
      LaptopJobs.add = (title, agent) async {
        sent.add('$agent|$title');
        return {'id': 'c1', 'agent': agent, 'status': 'todo'};
      };
      addTearDown(() => LaptopJobs.add = old);
      final r = await hes.startUpgrade('HES', goal: 'a dark mode for the Log');
      expect(r, contains('changed on the laptop, not on the phone'));
      expect(sent.single, startsWith('coder|Upgrade HES itself'));
      expect(sent.single, contains('a dark mode for the Log'));
      expect(sent.single, contains('open a pull request'));
      expect(asked, isEmpty);
      expect(await hes.startUpgrade('nothing here'), contains('no add-on or skill called'));
    });
  });
}
