import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/hes_self.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/tools/builtin_linux.dart';
import 'package:hes/hes/tools/termux_cli.dart';
import 'package:hes/hes/ui/self_pages.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  final calls = <(String, Map<String, Object?>)>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('hes-rootfs');
    Directory('${root.path}/root/.hes').createSync(recursive: true);
    File('${root.path}/root/.hes/base-ok').writeAsStringSync('');
    calls.clear();
    BuiltinLinux.nativeOverride = (m, a) async {
      calls.add((m, a));
      if (m == 'linuxStatus') return {'supported': true, 'ready': true, 'installing': false, 'stage': 'ready', 'rootfs': root.path};
      if (m == 'linuxRun') return {'stdout': 'ANSWER from ${a['script'].toString().contains('agy') ? 'agy' : 'claude'}', 'stderr': '', 'exitCode': 0, 'timedOut': false};
      return null;
    };
    TermuxCli.runOverride = null;
    await BuiltinLinux.select(false);
  });

  tearDown(() {
    BuiltinLinux.nativeOverride = null;
    root.deleteSync(recursive: true);
  });

  test('with Built-in chosen, the Agent CLI runs in HES\'s own Linux, not Termux', () async {
    await BuiltinLinux.select(true);
    final st = await TermuxCli.status();
    expect(st.installed && st.permitted, isTrue);
    final out = await TermuxCli.runLong('agy', 'You are HES.', [
      {'role': 'user', 'content': 'hi'}
    ]);
    expect(out, 'ANSWER from agy');
    final run = calls.lastWhere((c) => c.$1 == 'linuxRun').$2;
    expect('${run['script']}', contains('agy -p "\$P" --output-format text'));
    expect('${run['stdin']}', contains('USER: hi'));
  });

  test('Claude Code with tools gets the HES toolkit MCP; without tools it does not', () {
    expect(BuiltinLinux.runScript('claude', tools: true), contains('--mcp-config /root/.hes/mcp.json'));
    expect(BuiltinLinux.runScript('claude', tools: false), isNot(contains('mcp')));
    expect(BuiltinLinux.runScript('agy', tools: false), contains('task.txt')); // huge prompts go through a file
  });

  test('errors come back in plain words', () {
    expect(BuiltinLinux.explain('claude', 127, 'bash: claude: command not found', false, 60), contains('not installed'));
    expect(BuiltinLinux.explain('claude', 1, 'Invalid API key · Please run /login', false, 60), contains('SIGN IN'));
    expect(BuiltinLinux.explain('agy', 134, 'tcmalloc: large alloc failed', false, 60), contains('Gemini CLI'));
    expect(BuiltinLinux.explain('agy', -1, '', true, 60), contains('60 s'));
  });

  test('terminal output is made readable and a Claude token is recognised', () {
    expect(BuiltinLinux.plain('\x1B[32mGreen\x1B[0m\r\nLoading 10%\rLoading 100%\n'), 'Green\nLoading 100%\n');
    expect(BuiltinLinux.claudeTokenPattern.hasMatch('Your token: sk-ant-oat01-AbCdEfGhIjKlMnOpQrStUvWxYz_0123'), isTrue);
  });

  test('HES changes its own settings on request, but never the owner-only ones', () async {
    final s = HesEngine.newPlayer(name: 'Jin');
    expect(await HesSelf.set(s, 'voice', 'off'), contains('off'));
    expect(s.settings.voiceOn, isFalse);
    expect(await HesSelf.set(s, 'builder', 'agy'), contains('Antigravity'));
    expect(s.settings.builder, 'agy');
    expect(await HesSelf.set(s, 'calories target', '2600'), contains('2600'));
    expect(s.settings.caloriesTarget, 2600);
    expect(await HesSelf.set(s, 'auto_mode', 'on'), contains('tell me why'));
    expect(await HesSelf.set(s, 'cli_host', 'builtin'), contains('own Linux'));
    expect(await BuiltinLinux.selected(), isTrue);
    expect(await HesSelf.set(s, 'warp drive', 'on'), contains('no setting'));
    // A saved builder of "agy" survives save and load.
    expect(HesSettings.fromJson(s.settings.toJson()).builder, 'agy');
  });

  test('the brain knows itself: the self manual and the new actions', () {
    final e = HesEngine(HesEngine.newPlayer(name: 'Jin'));
    final m = HesSelf.manual(e);
    expect(m, contains('HES SELF'));
    expect(m, contains('Built-in Linux'));
    expect(m, contains('hes_setting'));
    expect(BrainAction.types, containsAll(['hes_setting', 'hes_open']));
    expect(SelfPages.keyFor('Brain & Voice'), 'brain');
    expect(SelfPages.keyFor('the upgrades page'), 'upgrades');
    expect(SelfPages.keyFor('claude code'), 'linux');
  });

  test('"have Antigravity upgrade my Calculator" goes to agy', () {
    final r = InstantParser.parse('have antigravity upgrade my Calculator so it has history')!;
    expect(r.actions.single.type, 'upgrade');
    expect(r.actions.single.args['agent'], 'agy');
    expect(r.reply, contains('Antigravity'));
  });
}
