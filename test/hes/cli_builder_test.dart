// Claude Code / Codex in Termux as the add-on builder (the Builder setting) and as a HES brain source.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/assimilis/links/hermes_link.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/tools/builder_run.dart';
import 'package:hes/hes/tools/termux_cli.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A pretend Termux: runs the "CLI" (an answer function), keeps its output file, serves it back in chunks.
class FakeTermux {
  final files = <String, List<int>>{};
  final runs = <Map<String, Object?>>[];
  int chunks = 0;
  String Function(String cli, String stdin) answer = (c, s) => 'ok';
  Object? fail; // a PlatformException to throw, or a map {exit, stderr}
  Duration delay = Duration.zero;

  Future<Map<String, Object?>> call(Map<String, Object?> a) async {
    if (a['hesRun'] is Map) {
      runs.add(a);
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      final f = fail;
      if (f is PlatformException) throw f;
      if (f is Map) return {'stdout': 'HESOUT ${f['exit']} 0\n', 'stderr': '${f['stderr']}', 'exitCode': f['exit']};
      final run = a['hesRun'] as Map;
      final out = utf8.encode(answer('${run['cli']}', '${a['stdin']}'));
      files['${run['file']}'] = out;
      return {'stdout': 'HESOUT 0 ${out.length}\n', 'stderr': '', 'exitCode': 0};
    }
    final c = a['hesChunk'] as Map;
    chunks++;
    final data = files['${c['file']}']!;
    final from = c['offset'] as int;
    final to = (from + (c['length'] as int)).clamp(0, data.length);
    if (c['last'] == true) files.remove('${c['file']}');
    return {'stdout': base64Encode(data.sublist(from, to)), 'exitCode': 0};
  }
}

const _doc = '<!DOCTYPE html><html><head><title>Calc</title></head><body><div id=app></div><script>hesState({});</script></body></html>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeTermux termux;

  setUp(() {
    termux = FakeTermux();
    TermuxCli.runOverride = termux.call;
    SharedPreferences.setMockInitialValues({});
    HesBrain.fakeSource = null;
    HesBrain.cliChatTimeout = const Duration(seconds: 90);
  });
  tearDown(() {
    TermuxCli.runOverride = null;
    HesBrain.fakeSource = null;
  });

  group('long answers come back whole', () {
    test('a 100 KB answer is read back in pieces, byte for byte, and the file is cleaned up', () async {
      final big = 'é${'x' * 100000}✓';
      termux.answer = (cli, stdin) => big;
      final out = await TermuxCli.runLong('claude', 'SYS', const [{'role': 'user', 'content': 'build it'}]);
      expect(out, big);
      expect(termux.chunks, 4, reason: '30 KB a piece');
      expect(termux.files, isEmpty);
      final run = termux.runs.single;
      expect(run['args'], containsAll(['-c', 'claude']));
      expect('${run['stdin']}', contains('SYS'));
      expect('${run['stdin']}', contains('Do not use any tools'));
      expect('${run['stdin']}', contains('USER: build it'));
      expect('${(run['args'] as List)[1]}', contains('claude -p --output-format text'), reason: 'the prompt goes on stdin, not as an argument');
      expect('${(run['args'] as List)[1]}', contains('codex exec --skip-git-repo-check --output-last-message'));
    });

    test('failures come back in plain words', () async {
      termux.fail = {'exit': 1, 'stderr': 'Invalid API key · Please run /login'};
      await expectLater(TermuxCli.runLong('claude', 's', const []), throwsA(predicate((e) => '$e'.contains('not logged in'))));
      termux.fail = PlatformException(code: 'TERMUX_MISSING');
      await expectLater(TermuxCli.runLong('codex', 's', const []), throwsA(predicate((e) => '$e'.contains('Termux is not installed'))));
      termux.fail = {'exit': 127, 'stderr': 'bash: codex: command not found'};
      await expectLater(TermuxCli.runLong('codex', 's', const []), throwsA(predicate((e) => '$e'.contains('not installed'))));
    });
  });

  group('the Builder setting', () {
    Future<({String text, String source})> Function(String, List<Map<String, String>>) brain(List<String> calls, String text) =>
        (s, m) async {
          calls.add(m.last['content']!);
          return (text: text, source: 'assimilis');
        };

    test('set to Claude Code: the CLI writes the add-on with the builder instructions; the brain is not used', () async {
      String? stdin;
      termux.answer = (cli, s) {
        stdin = s;
        return '```html\n$_doc\n```';
      };
      final calls = <String>[];
      final run = BuilderRun.phone('claude', brain(calls, 'x'));
      final html = await run.finish(await run.write('BUILD THIS ADDON: "Calculator"'), 'BUILD THIS ADDON: "Calculator"');
      expect(html, _doc);
      expect(run.by, 'Claude Code');
      expect(run.note, isEmpty);
      expect(calls, isEmpty);
      expect(stdin, contains('You are the HES addon builder'));
      expect(stdin, contains('THE LIVE BRIDGE'));
    });

    test('Codex goes through its own command', () async {
      final run = BuilderRun.phone('codex', brain([], 'x'));
      termux.answer = (cli, s) => _doc;
      await run.write('r');
      expect((termux.runs.single['hesRun'] as Map)['cli'], 'codex');
      expect(run.by, 'Codex');
    });

    test('the CLI fails: the normal brain builds it once, and the notice says why', () async {
      termux.fail = {'exit': 1, 'stderr': 'Please run /login'};
      final calls = <String>[];
      final run = BuilderRun.phone('claude', brain(calls, '<!DOCTYPE html><html><body><script>1</script>'));
      termux.answer = (c, s) => fail('the CLI should not be asked again');
      final first = await run.write('REQ');
      final html = await run.finish(first, 'REQ'); // cut off: the continuation goes to the brain too
      expect(termux.runs.length, 1, reason: 'the CLI is tried once per job');
      expect(calls.length, 2);
      expect(run.by, 'My Assimilis');
      expect(run.note, contains('Claude Code could not build it'));
      expect(run.note, contains('not logged in'), reason: 'TermuxCli.explain wording');
      expect(html, contains('<script>1</script>'));
    });

    test('a cut-off answer from the CLI is continued by the CLI and joined', () async {
      final half = '<!DOCTYPE html><html><head></head><body><script>var a = 1;';
      final rest = '\nvar b = 2;</script></body></html>';
      final prompts = <String>[];
      termux.answer = (c, s) {
        prompts.add(s);
        return prompts.length == 1 ? half : rest;
      };
      final run = BuilderRun.phone('claude', brain([], 'x'));
      final html = await run.finish(await run.write('REQ'), 'REQ');
      expect(html, '$half$rest');
      expect(termux.runs.length, 2);
      expect(prompts[1], contains('ASSISTANT: $half'));
      expect(prompts[1], contains('Continue EXACTLY where you stopped'));
    });

    test('auto: the brain order builds, and says which source did', () async {
      final calls = <String>[];
      final run = BuilderRun.phone('auto', brain(calls, _doc));
      await run.write('REQ');
      expect(termux.runs, isEmpty);
      expect(run.by, 'My Assimilis');
    });

    test('the setting is saved with the state, Auto by default', () {
      expect(HesSettings().builder, 'auto');
      expect(HesSettings.fromJson(HesSettings(builder: 'claude').toJson()).builder, 'claude');
      expect(HesSettings.fromJson(const {'builder': 'rm -rf'}).builder, 'auto');
      expect(HesSettings().toJson().containsKey('builder'), isFalse);
    });

    test('Versions knows who built each version, and a rollback brings its builder back', () {
      final clock = FixedClock(DateTime(2026, 12, 13, 12));
      final s = HesEngine.newPlayer(name: 'Shakir', clock: clock);
      final x = Addons(HesEngine(s, clock: clock));
      x.forge({'name': 'Calculator', 'kind': 'app', 'html': '<div>v1</div>', 'builtBy': 'Claude Code'}, exact: true);
      x.forge({'name': 'Calculator', 'html': '<div>v2</div>', 'builtBy': 'My Assimilis'}, exact: true);
      final a = x.find('Calculator')!;
      expect(a['builtBy'], 'My Assimilis');
      expect((a['history'] as List).first['by'], 'Claude Code');
      x.forge({'name': 'Calculator', 'description': 'design only'}, exact: true);
      expect(x.find('Calculator')!['builtBy'], 'My Assimilis', reason: 'no new code, same builder');
      final now = x.find('Calculator')!;
      x.rollback(now, 0);
      expect(now['builtBy'], 'Claude Code');
      expect(now['html'], '<div>v1</div>');
    });
  });

  group('Agent CLI as a brain source', () {
    late HesEngine e;
    final asked = <BrainSource>[];

    setUp(() async {
      SharedPreferences.setMockInitialValues({'hes_brain_source': 'cli', 'hes_brain_cli': 'claude'});
      final clock = FixedClock(DateTime(2026, 12, 13, 12));
      e = HesEngine(HesEngine.newPlayer(name: 'Shakir', clock: clock), clock: clock);
      asked.clear();
      HesBrain.fakeSource = (src, sys, input) async {
        asked.add(src);
        return '{"reply":"from ${src.name}","actions":[]}';
      };
    });

    test('the order: the CLI first for chat and builds, skipped for fast replies', () {
      expect(HesBrain.orderFor(BrainSource.cli, cli: true).first, BrainSource.cli);
      expect(HesBrain.orderFor(BrainSource.cli, cli: true).skip(1), HesBrain.defaultOrder.where((s) => s != BrainSource.cli));
      expect(HesBrain.orderFor(BrainSource.cli), isNot(contains(BrainSource.cli)));
      expect(HesBrain.orderFor(BrainSource.auto, cli: true), HesBrain.defaultOrder);
      expect(HesBrain.orderFor(BrainSource.auto), isNot(contains(BrainSource.cli)));
      expect(HesBrain.orderFor(BrainSource.chatgpt, cli: true), [BrainSource.chatgpt]);
    });

    test('Auto: sign-ins on the phone first, the player may change it, and a brain that fails is not asked again at once', () async {
      expect(HesBrain.defaultOrder.take(3), [BrainSource.chatgpt, BrainSource.cli, BrainSource.assimilis]);
      expect(HesBrain.parseOrder(['local', 'nonsense', 'chatgpt']), [BrainSource.local, BrainSource.chatgpt, BrainSource.cli, BrainSource.assimilis, BrainSource.apiKey]);
      HesBrain.wakeAll();
      addTearDown(HesBrain.wakeAll);
      final limit = HesBrain.turnLimit;
      addTearDown(() => HesBrain.turnLimit = limit);
      HesBrain.turnLimit = const Duration(milliseconds: 50);
      await HesBrain.instance.setSource(BrainSource.auto);
      await HesBrain.instance.setAutoOrder([BrainSource.assimilis, BrainSource.chatgpt, BrainSource.apiKey, BrainSource.local, BrainSource.cli]);
      HesBrain.fakeSource = (src, sys, input) async {
        asked.add(src);
        if (src == BrainSource.assimilis) await Future<void>.delayed(const Duration(seconds: 1));
        return '{"reply":"from ${src.name}","actions":[]}';
      };
      expect((await HesBrain.instance.think('how are you', e)).reply, 'from chatgpt');
      expect(asked, [BrainSource.assimilis, BrainSource.chatgpt]); // too slow, then the next one
      asked.clear();
      expect((await HesBrain.instance.think('how are you', e)).reply, 'from chatgpt');
      expect(asked, [BrainSource.chatgpt]);
      // Switched off: never asked, and the last one cannot be.
      asked.clear();
      expect(await HesBrain.instance.setSwitch(BrainSource.chatgpt, false), isTrue);
      expect(await HesBrain.instance.setSwitch(BrainSource.assimilis, false), isTrue);
      expect((await HesBrain.instance.think('how are you', e)).reply, 'from apiKey');
      expect((await HesBrain.instance.fullOrder).length, HesBrain.defaultOrder.length);
      for (final s in [BrainSource.apiKey, BrainSource.local]) {
        await HesBrain.instance.setSwitch(s, false);
      }
      expect(await HesBrain.instance.setSwitch(BrainSource.cli, false), isFalse);
      expect(HermesLink.isGone('https://elevedenbot.tech/'), isTrue);
      expect(HermesLink.isGone('http://192.168.0.2:8780'), isFalse);
    });

    test('Core chat thinks with Claude Code, and its answer goes through the same action checks', () async {
      final seen = <String>[];
      termux.answer = (c, s) {
        seen.add(HesBrain.instance.thinkingWith.value);
        return '{"reply":"Logged.","actions":[{"type":"log","summary":"50 push-ups","stat":"STR","xp":20},{"type":"wire_money","to":"x"}]}';
      };
      final r = await HesBrain.instance.think('what should I focus on this evening?', e);
      expect(r.reply, 'Logged.');
      expect(r.source, 'cli');
      expect(r.actions.map((a) => a.type), ['log'], reason: 'unknown action types are dropped, as for every source');
      expect(seen, ['Claude Code', 'Claude Code'], reason: 'told once that wire_money does not exist, then left; ' '"thinking with Claude Code…" while it runs');
      expect(HesBrain.instance.thinkingWith.value, isEmpty);
      expect(asked, isEmpty);
      expect('${termux.runs.first['stdin']}', contains('PLAYER SAYS: what should I focus on'));
      expect('${termux.runs.last['stdin']}', contains('THERE IS NO ACTION "wire_money"'));
    });

    test('Codex when the owner picks it', () async {
      await HesBrain.instance.setCli('codex');
      termux.answer = (c, s) => '{"reply":"hi from $c","actions":[]}';
      expect((await HesBrain.instance.think('hello there', e)).reply, 'hi from codex');
    });

    test('the CLI fails: the normal order answers, and the status says why', () async {
      termux.fail = PlatformException(code: 'TERMUX_PERMISSION');
      final r = await HesBrain.instance.think('how am I doing', e);
      expect(r.reply, startsWith('from chatgpt'));
      expect(r.reply, contains('Agent CLIs'), reason: 'the reply says why the CLI did not answer, with the fix');
      expect(asked, [BrainSource.chatgpt]);
    });

    test('the CLI is too slow: after the limit the normal order answers', () async {
      HesBrain.cliChatTimeout = const Duration(milliseconds: 80);
      termux.delay = const Duration(milliseconds: 400);
      termux.answer = (c, s) => '{"reply":"late","actions":[]}';
      final r = await HesBrain.instance.think('quick question', e);
      expect(r.reply, startsWith('from chatgpt'));
      expect(r.reply, contains('ChatGPT account answered instead'), reason: 'a fallback away from the chosen CLI is never silent');
      expect(HesBrain.instance.thinkingWith.value, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 450)); // let the slow run finish
    });

    test('voice replies, photos and instant commands never wait for the CLI', () async {
      termux.answer = (c, s) => fail('the CLI must not be asked');
      expect((await HesBrain.instance.think('how am I doing', e, fast: true)).reply, 'from chatgpt');
      expect((await HesBrain.instance.think('alarm 6:30', e)).source, isNot('cli'));
      expect(termux.runs, isEmpty);
    });

    test('builds (complete with cli) go to the CLI; other jobs stay on the fast sources', () async {
      termux.answer = (c, s) => _doc;
      final b = await HesBrain.instance.complete('SYS', const [{'role': 'user', 'content': 'BUILD'}], maxTokens: 32000, allowLocal: false, cli: true);
      expect(b.source, 'cli');
      expect(b.text, _doc);
      final other = await HesBrain.instance.complete('SYS', const [{'role': 'user', 'content': 'reply to Bob'}]);
      expect(other.source, 'chatgpt');
      expect(termux.runs.length, 1);
    });
  });
}
