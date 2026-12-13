// Agent CLIs in Termux as a shadow-agent brain, and the phone toolkit they (and the laptop) drive the phone with.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/controllers/settings_controller.dart';
import 'package:hes/hes/tools/phone_toolkit.dart';
import 'package:hes/hes/tools/termux_cli.dart';
import 'package:hes/hub/shadow_brain.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeOps implements PhoneOps {
  final calls = <String>[];
  Map<String, Object?> ok(String r) {
    calls.add(r);
    return {'ok': true, 'result': r};
  }

  @override
  Future<Map<String, Object?>> screen() async => {'ok': true, 'app': 'com.whatsapp', 'text': '[0] "Chats"'};
  @override
  Future<Map<String, Object?>> tap({int? index, String? text, double? x, double? y}) async => ok('tap $index');
  @override
  Future<Map<String, Object?>> type(String text, {int? index}) async => ok('type $text');
  @override
  Future<Map<String, Object?>> swipe({String? direction, double? x1, double? y1, double? x2, double? y2}) async => ok('swipe $direction');
  @override
  Future<Map<String, Object?>> key(String key) async => ok('key $key');
  @override
  Future<Map<String, Object?>> openApp(String name) async => ok('open $name');
  @override
  Future<Map<String, Object?>> screenshot() async => {'ok': true, 'png': 'iVBOR'};
  @override
  Future<Map<String, Object?>> task(String goal) async => ok('task $goal');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the test binding fakes every HttpClient with 400s; these tests use real local sockets
  final secure = <String, String>{};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    secure.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async {
      final a = (c.arguments as Map?) ?? const {};
      switch (c.method) {
        case 'read':
          return secure['${a['key']}'];
        case 'write':
          secure['${a['key']}'] = '${a['value']}';
        case 'delete':
          secure.remove('${a['key']}');
      }
      return null;
    });
    ShadowBrain.reset();
    TermuxCli.runOverride = null;
  });

  group('CLI as a model source', () {
    test('an agent on CLI thinks through its CLI; the others stay on the core', () async {
      await ShadowBrain.load();
      final asked = <String>[];
      ShadowBrain.core = (s, m) async => 'core answer';
      ShadowBrain.cliRunner = (cli, s, m) async {
        asked.add(cli);
        return '$cli answer';
      };
      await ShadowBrain.setSource(ShadowBrain.pocketStrike.id, ShadowSource.cli);
      await ShadowBrain.setCli(ShadowBrain.pocketStrike.id, 'gemini');
      expect(await ShadowBrain.think('sys', const [], agent: ShadowBrain.pocketStrike.id), 'gemini answer');
      expect(await ShadowBrain.think('sys', const [], agent: ShadowBrain.privateLM.id), 'core answer');
      expect(asked, ['gemini']);
      expect(ShadowBrain.usesCore(ShadowBrain.pocketStrike.id), isTrue, reason: 'no own model or key prompt on CLI either');
    });

    test('the choice survives a restart', () async {
      await ShadowBrain.setSource(ShadowBrain.privateAgent.id, ShadowSource.cli);
      await ShadowBrain.setCli(ShadowBrain.privateAgent.id, 'codex');
      ShadowBrain.reset();
      await ShadowBrain.load();
      expect(ShadowBrain.sourceOf(ShadowBrain.privateAgent.id), ShadowSource.cli);
      expect(ShadowBrain.cliOf(ShadowBrain.privateAgent.id), 'codex');
    });

    test("PrivateLM's inference mode maps to the three sources", () {
      expect(SettingsController.sourceForMode('core'), ShadowSource.core);
      expect(SettingsController.sourceForMode('cli'), ShadowSource.cli);
      expect(SettingsController.sourceForMode('local'), ShadowSource.own);
      expect(SettingsController.sourceForMode('cloud'), ShadowSource.own);
    });
  });

  group('Termux runner', () {
    test('runs run-agent.sh with the CLI name and the prompt on stdin', () async {
      Map<String, Object?>? sent;
      TermuxCli.runOverride = (a) async {
        sent = a;
        return {'stdout': '  Done: 3 unread chats.\n', 'stderr': '', 'exitCode': 0};
      };
      final r = await TermuxCli.run('claude', 'You are PrivateAgent.', [
        {'role': 'user', 'content': 'check WhatsApp'}
      ]);
      expect(r, 'Done: 3 unread chats.');
      expect(sent!['args'], [TermuxCli.script, 'claude']);
      expect('${sent!['stdin']}', allOf(contains('You are PrivateAgent.'), contains('USER: check WhatsApp'), contains('hes-android')));
      expect('${sent!['stdin']}', contains('Money, payments and deleting always need the owner'));
    });

    test('failures come back as plain words with the fix', () async {
      TermuxCli.runOverride = (a) async => {'stdout': '', 'stderr': 'Invalid API key · Please run /login', 'exitCode': 1};
      await expectLater(TermuxCli.run('claude', 's', const []), throwsA(predicate((e) => '$e'.contains('not logged in'))));
      TermuxCli.runOverride = (a) async => {'stdout': '', 'stderr': 'bash: gemini: command not found', 'exitCode': 127};
      await expectLater(TermuxCli.run('gemini', 's', const []), throwsA(predicate((e) => '$e'.contains('not installed'))));
      TermuxCli.runOverride = (a) async => throw PlatformException(code: 'TERMUX_PERMISSION');
      await expectLater(TermuxCli.run('claude', 's', const []), throwsA(predicate((e) => '$e'.contains('Agent CLIs'))));
      expect(TermuxCli.explain(1, '', 0, 'allow-external-apps is not true'), contains('setup script'));
    });
  });

  group('Phone toolkit', () {
    late FakeOps ops;
    late List<String> gated;
    var killed = false;

    setUp(() async {
      ops = FakeOps();
      gated = [];
      killed = false;
      PhoneToolkit.instance
        ..ops = ops
        ..gate = ((what, run) async {
          gated.add(what);
          return run();
        })
        ..killed = (() => killed);
      expect(await PhoneToolkit.instance.start(overLan: false), contains('127.0.0.1'));
    });

    tearDown(() => PhoneToolkit.instance.stop());

    Future<(int, String)> call(String path, {Object? body, String? token, String method = 'POST'}) async {
      final c = HttpClient();
      try {
        final req = method == 'POST'
            ? await c.postUrl(Uri.parse('http://127.0.0.1:${PhoneToolkit.port}$path'))
            : await c.getUrl(Uri.parse('http://127.0.0.1:${PhoneToolkit.port}$path'));
        if (token != null) req.headers.set('Authorization', 'Bearer $token');
        if (body != null) req.write(jsonEncode(body));
        final res = await req.close();
        return (res.statusCode, await utf8.decodeStream(res));
      } finally {
        c.close(force: true);
      }
    }

    test('no token, wrong token: refused; ping needs none', () async {
      expect((await call('/v1/ping', method: 'GET')).$1, 200);
      expect((await call('/v1/screen')).$1, 401);
      expect((await call('/v1/screen', token: 'x' * 64)).$1, 401);
    });

    test('reads run as is; every action goes through the auto-mode gate', () async {
      final t = await PhoneToolkit.instance.token();
      final s = await call('/v1/screen', token: t);
      expect(s.$1, 200);
      expect(s.$2, contains('com.whatsapp'));
      expect(gated, isEmpty);
      final tap = await call('/v1/tap', token: t, body: {'index': 3});
      expect(jsonDecode(tap.$2)['result'], 'tap 3');
      await call('/v1/open_app', token: t, body: {'name': 'WhatsApp'});
      expect(gated, ['Agent CLI: tap [3]', 'Agent CLI: open WhatsApp']);
    });

    test('the kill switch stops every agent at once', () async {
      killed = true;
      final r = await call('/v1/tap', token: await PhoneToolkit.instance.token(), body: {'index': 1});
      expect(r.$1, 423);
      expect(ops.calls, isEmpty);
    });

    test('pairing hands the token out once, only while the window is open', () async {
      expect((await call('/pair', method: 'GET')).$1, 403);
      PhoneToolkit.instance.openPairing();
      final p = await call('/pair', method: 'GET');
      expect(p.$1, 200);
      expect(p.$2, await PhoneToolkit.instance.token());
      expect((await call('/pair', method: 'GET')).$1, 403, reason: 'one use');
    });

    test('a new token locks out the old one', () async {
      final old = await PhoneToolkit.instance.token();
      await PhoneToolkit.instance.rotateToken();
      expect((await call('/v1/screen', token: old)).$1, 401);
      expect((await call('/v1/screen', token: await PhoneToolkit.instance.token())).$1, 200);
    });

    test('over LAN only private Wi-Fi and Tailscale addresses get in', () {
      bool ok(String ip, {bool lan = true}) => PhoneToolkit.allowedPeer(InternetAddress(ip), lan: lan);
      expect(ok('127.0.0.1', lan: false), isTrue);
      expect(ok('192.168.1.20', lan: false), isFalse);
      expect(ok('192.168.1.20'), isTrue);
      expect(ok('100.101.102.103'), isTrue, reason: 'Tailscale');
      expect(ok('10.0.0.5'), isTrue);
      expect(ok('8.8.8.8'), isFalse);
      expect(ok('100.200.1.1'), isFalse, reason: 'outside 100.64.0.0/10');
    });
  });
}
