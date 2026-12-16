// Connected apps through Composio: tool search, read-only tools for the brain, write tools under auto mode.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/brain/hes_self.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/phone/auto_mode.dart';
import 'package:hes/hes/tools/connectors.dart';
import 'package:hes/hes/tools/phone_toolkit.dart';
import 'package:hes/hes/tools/unified_tools.dart';
import 'package:hes/workstation/features/agent/data/built_in_tools.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secure = <String, String>{};
  final native = <MethodCall>[];
  var allow = true;
  setUp(() {
    secure
      ..clear()
      ..['hes_composio_key'] = 'ak_test'
      ..['hes_composio_user'] = 'shakir';
    native.clear();
    allow = true;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async {
      final a = (c.arguments as Map?) ?? {};
      if (c.method == 'write') secure['${a['key']}'] = '${a['value']}';
      if (c.method == 'read') return secure['${a['key']}'];
      return null;
    });
    for (final ch in ['com.privateagent/accessibility', 'com.assimilis.hes/system']) {
      m.setMockMethodCallHandler(MethodChannel(ch), (c) async {
        native.add(c);
        return c.method == 'confirm' ? allow : null;
      });
    }
  });

  test('kinds: read, send, post, delete, money, tools', () {
    expect(Composio.kindOf('GMAIL_FETCH_EMAILS'), 'read');
    expect(Composio.kindOf('GOOGLECALENDAR_LIST_EVENTS'), 'read');
    expect(Composio.kindOf('GMAIL_SEND_EMAIL'), 'send');
    expect(Composio.kindOf('GMAIL_REPLY_TO_THREAD'), 'send');
    expect(Composio.kindOf('GMAIL_DELETE_DRAFT'), 'delete');
    expect(Composio.kindOf('GMAIL_MOVE_TO_TRASH'), 'delete');
    expect(Composio.kindOf('STRIPE_CREATE_PAYMENT_INTENT'), 'money');
    expect(Composio.kindOf('YOUTUBE_UPLOAD_VIDEO'), 'post');
    expect(Composio.kindOf('INSTAGRAM_CREATE_MEDIA_CONTAINER'), 'post');
    expect(Composio.kindOf('YOUTUBE_LIST_COMMENTS'), 'read');
    expect(Composio.kindOf('GOOGLEDRIVE_UPLOAD_FILE'), 'tools'); // private storage, not a public post
    expect(Composio.kindOf('GOOGLECALENDAR_CREATE_EVENT'), 'tools');
    expect(Composio.kindOf('GOOGLESHEETS_BATCH_UPDATE'), 'tools');
  });

  test('search and execute speak Composio v3.1 (x-api-key, user_id, arguments)', () async {
    final seen = <http.Request>[];
    Composio.client = MockClient((r) async {
      seen.add(r);
      if (r.url.path.endsWith('/tools')) {
        return http.Response(
            jsonEncode({
              'items': [
                {
                  'slug': 'GMAIL_SEND_EMAIL',
                  'name': 'Send email',
                  'description': 'Sends an email',
                  'input_parameters': {
                    'properties': {'recipient_email': {'type': 'string'}, 'subject': {'type': 'string'}, 'body': {'type': 'string'}},
                    'required': ['recipient_email', 'body'],
                  }
                }
              ]
            }),
            200);
      }
      return http.Response(jsonEncode({'successful': true, 'data': {'id': 'm1'}, 'error': null}), 200);
    });
    final tools = await Composio.instance.search('send email', toolkit: 'GMAIL');
    expect(seen.last.url.toString(), 'https://backend.composio.dev/api/v3.1/tools?query=send+email&toolkit_slug=gmail&limit=8');
    expect(seen.last.headers['x-api-key'], 'ak_test');
    final text = Composio.describe(tools);
    expect(text, contains('GMAIL_SEND_EMAIL [send]'));
    expect(text, contains('recipient_email*:string'));
    expect(text, contains('subject:string'));
    final r = await Composio.instance.execute('gmail_send_email', {'recipient_email': 'a@b.c', 'body': 'hi'});
    expect(seen.last.url.path, '/api/v3.1/tools/execute/GMAIL_SEND_EMAIL');
    expect(jsonDecode(seen.last.body), {'user_id': 'shakir', 'arguments': {'recipient_email': 'a@b.c', 'body': 'hi'}});
    expect(r['successful'], isTrue);
  });

  test('the brain can search tools and read a read-only tool; it cannot run a sending tool as a read', () async {
    Composio.client = MockClient((r) async => r.url.path.endsWith('/tools')
        ? http.Response(jsonEncode({'items': []}), 200)
        : http.Response(jsonEncode({'successful': true, 'data': {'events': ['Gym 6am']}}), 200));
    final e = HesEngine(HesEngine.newPlayer());
    expect(await HesBrain.readAsync(e, const BrainAction('read', {'what': 'tools', 'query': 'calendar'})), contains('No tools found'));
    expect(await HesBrain.readAsync(e, const BrainAction('read', {'what': 'tool', 'slug': 'GOOGLECALENDAR_LIST_EVENTS'})), contains('Gym 6am'));
    expect(await HesBrain.readAsync(e, const BrainAction('read', {'what': 'tool', 'slug': 'GMAIL_SEND_EMAIL'})), contains('use the "tool" action'));
    expect(HesBrain.systemPrompt(e), contains('"what":"tools"'));
  });

  test('a bad key says so', () async {
    Composio.client = MockClient((r) async => http.Response(jsonEncode({'error': {'message': 'Invalid API key'}}), 401));
    await expectLater(Composio.instance.search('x'), throwsA(predicate((e) => '$e'.contains('refused the API key'))));
  });

  test('a consumer (ck_) or ClawLink key is named before any call; a project id is not a user id', () async {
    var calls = 0;
    Composio.client = MockClient((r) async {
      calls++;
      return http.Response('{}', 200);
    });
    secure['hes_composio_key'] = 'ck_abc';
    await expectLater(Composio.instance.search('x'), throwsA(predicate((e) => '$e'.contains('consumer key') && '$e'.contains('ak_'))));
    expect(calls, 0);
    expect(Composio.keyHint('cllk_live_x'), contains('ClawLink'));
    expect(Composio.keyHint('ak_good'), isNull);
    expect(Composio.userHint('pr_ajosm43ur_w5'), contains('not a user id'));
    expect(Composio.userHint('shakir'), isNull);
  });

  test('no accounts under the saved user id: the one user id in the project is found and saved', () async {
    Composio.client = MockClient((r) async {
      final items = r.url.queryParameters.containsKey('user_ids')
          ? []
          : [
              {'id': 'ca_1', 'user_id': 'pg-test-123', 'status': 'ACTIVE', 'toolkit': {'slug': 'gmail'}}
            ];
      return http.Response(jsonEncode({'items': items}), 200);
    });
    final list = await Composio.instance.accounts();
    expect(list.single.toolkit, 'gmail');
    expect(secure['hes_composio_user'], 'pg-test-123');
  });

  test('no accounts anywhere: says to connect them, and flags a project id in the user field', () async {
    secure['hes_composio_user'] = 'pr_ajosm43ur_w5';
    Composio.client = MockClient((r) async => http.Response(jsonEncode({'items': []}), 200));
    await expectLater(Composio.instance.accounts(), throwsA(predicate((e) => '$e'.contains('not a user id') && '$e'.contains('Connected accounts'))));
  });

  group('tool action in the controller', () {
    late HesController hes;
    late List<String> executed;
    setUp(() {
      Get.testMode = true;
      executed = [];
      Composio.client = MockClient((r) async {
        executed.add(r.url.pathSegments.last);
        return http.Response(jsonEncode({'successful': true, 'data': {}}), 200);
      });
      hes = HesController();
      hes.state = HesEngine.newPlayer(name: 'Shakir');
      AutoMode(hes.state.ext).undoSeconds = 0;
      Get.put(hes);
    });
    tearDown(Get.reset);

    test('send with auto off: the Allow card asks; denied = not sent, and logged', () async {
      allow = false;
      final r = await hes.run(const BrainAction('tool', {'slug': 'GMAIL_SEND_EMAIL', 'args': {'body': 'hi'}}));
      expect(r, contains('did not allow'));
      expect(executed, isEmpty);
      expect(native.where((c) => c.method == 'confirm').single.arguments['kinds'], ['send']);
      expect(AutoMode(hes.state.ext).log.single['auto'], isFalse);
    });

    test('send with auto on: runs without a card, logged as auto', () async {
      AutoMode(hes.state.ext).setOn('send', true);
      final r = await hes.run(const BrainAction('tool', {'slug': 'GMAIL_SEND_EMAIL', 'args': {'body': 'hi'}}));
      expect(r, contains('Done'));
      expect(executed, ['GMAIL_SEND_EMAIL']);
      expect(native.where((c) => c.method == 'confirm'), isEmpty);
      expect(AutoMode(hes.state.ext).log.single['auto'], isTrue);
    });

    test('delete always asks, even with every toggle on', () async {
      for (final k in AutoMode.kinds) {
        AutoMode(hes.state.ext).setOn(k, true);
      }
      allow = false;
      expect(await hes.run(const BrainAction('tool', {'slug': 'GMAIL_DELETE_MESSAGE', 'args': {}})), contains('Not done'));
      expect(executed, isEmpty);
      expect(native.single.arguments['kinds'], ['delete']);
      allow = true;
      expect(await hes.run(const BrainAction('tool', {'slug': 'GMAIL_DELETE_MESSAGE', 'args': {}})), contains('Done'));
    });

    test('read-only tools need no approval and return their data', () async {
      Composio.client = MockClient((r) async {
        executed.add(r.url.pathSegments.last);
        return http.Response(jsonEncode({'successful': true, 'data': {'messages': [{'subject': 'Invoice #42'}]}}), 200);
      });
      final out = await hes.run(const BrainAction('tool', {'slug': 'GMAIL_FETCH_EMAILS'}));
      expect(out, contains('Done'));
      expect(out, contains('Invoice #42'));
      expect(native.where((c) => c.method == 'confirm'), isEmpty);
    });

    test('toolkit alias normalization and search fallback recover when query param returns empty', () async {
      expect(Composio.normToolkit('google_calendar'), 'googlecalendar');
      expect(Composio.normToolkit('Google Drive'), 'googledrive');
      expect(Composio.normToolkit('x'), 'twitter');
      Composio.client = MockClient((r) async {
        if (r.url.queryParameters.containsKey('search')) {
          return http.Response(
              jsonEncode({
                'items': [
                  {'slug': 'GOOGLECALENDAR_LIST_EVENTS', 'name': 'List events', 'description': 'List calendar events', 'input_parameters': {}}
                ]
              }),
              200);
        }
        return http.Response(jsonEncode({'items': []}), 200);
      });
      final tools = await Composio.instance.search('list events', toolkit: 'google_calendar');
      expect(tools.single['slug'], 'GOOGLECALENDAR_LIST_EVENTS');
    });

    test('HesSelf exposes connected Composio toolkits in system prompt and PhoneToolkit routes composio_*', () async {
      HesSelf.composioAccounts = 2;
      HesSelf.composioToolkits = const ['github', 'gmail'];
      final e = HesEngine(HesEngine.newPlayer());
      expect(HesSelf.manual(e), contains('github, gmail'));
      final tk = PhoneToolkit.instance;
      tk.ops = HesPhoneOps((_) async => 'ok');
      tk.composioAccounts = () async => {'ok': true, 'text': 'Connected: gmail'};
      tk.composioSearch = (q, t, l) async => {'ok': true, 'text': 'GMAIL_FETCH_EMAILS'};
      tk.composioExecute = (slug, args) async => {'ok': true, 'result': 'ran $slug'};
      expect((await tk.handle('composio_accounts', {})).$2['text'], contains('gmail'));
      expect((await tk.handle('composio_search_tools', {'toolkit': 'gmail', 'query': 'read'})).$2['text'], 'GMAIL_FETCH_EMAILS');
      expect((await tk.handle('composio_execute', {'slug': 'GMAIL_FETCH_EMAILS', 'args': {}})).$2['result'], 'ran GMAIL_FETCH_EMAILS');
      HesSelf.composioAccounts = 0;
      HesSelf.composioToolkits = const [];
    });

    test('compact local GGUF prompt stays small and exposes Composio, SerpApi, MCP, and HES system actions', () {
      final e = HesEngine(HesEngine.newPlayer(name: 'Shakir'));
      final compact = HesBrain.systemPrompt(e, compact: true, extra: 'CONNECTED COMPOSIO APPS (LIVE): gmail');
      expect(compact.length, lessThan(4500));
      expect(compact, contains('"what":"tools"'));
      expect(compact, contains('"what":"web"'));
      expect(compact, contains('"type":"mcp_tool"'));
      expect(compact, contains('"type":"hes_setting"'));
      expect(compact, contains('"type":"diagnose_self"'));
      expect(compact, contains('CONNECTED COMPOSIO APPS (LIVE): gmail'));
    });

    test('HesUnifiedTools exposes Composio, SerpApi, and HES System tools inside BuiltInTools for all models', () async {
      final names = BuiltInTools.all().map((t) => t.name).toSet();
      expect(
        names,
        containsAll([
          'composio_accounts',
          'composio_search_tools',
          'composio_execute',
          'serp_search',
          'hes_core_state',
          'hes_core_action',
          'hes_memory_query',
          'hes_diagnose',
        ]),
      );
      final tk = PhoneToolkit.instance;
      tk.coreState = () async => 'LV 5 RANK C';
      tk.coreAct = (a) async => 'acted:${a['type']}';
      tk.serpSearch = (q, eng, loc, lim) async => {'ok': true, 'text': 'HIT:$eng:$q'};
      expect(await HesUnifiedTools.hesCoreState().run({}), 'LV 5 RANK C');
      expect(await HesUnifiedTools.hesCoreAction().run({'action': {'type': 'log', 'summary': 'test'}}), 'acted:log');
      expect(await HesUnifiedTools.serpSearch().run({'query': 'dart', 'engine': 'google'}), 'HIT:google:dart');
      tk.coreState = null;
      tk.coreAct = null;
      tk.serpSearch = null;
    });

    test('post needs a supported app and a file', () async {
      expect(await hes.run(const BrainAction('post', {'app': 'myspace'})), contains('Post where'));
      expect(await hes.run(const BrainAction('post', {'app': 'tiktok'})), contains('Attach the photo or video'));
    });
  });
}
