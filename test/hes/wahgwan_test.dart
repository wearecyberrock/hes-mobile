import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hes/hes/sync/hes_api.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/wahgwan/cloud_folder.dart';
import 'package:hes/hes/wahgwan/laptop_link.dart';
import 'package:hes/hes/wahgwan/wahgwan_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _home = {
  'at': 1798040000.0,
  'spaces': [
    {
      'id': 'shop', 'name': 'My shop', 'kind': 'business', 'owed': 45000, 'safe': {'day': 2500, 'bills': 0, 'until': '2026-12-31'}, 'unread': 1, 'waiting': 2,
      'alerts': [{'what': '2 comments to answer', 'detail': 'From your social accounts'}],
      'duties': [{'what': 'Renew licence', 'due': '2027-01-10', 'place': 'Tax office'}],
      'contact': [{'id': 'c2', 'name': 'Marcia', 'what': 'Send the quote', 'late': true}],
      'bills': [{'name': 'Internet', 'amount': 9000, 'currency': 'JMD', 'due': '2026-12-28'}],
      'chats': [{'id': 'c1', 'name': 'Devon', 'body': 'Is the logo ready?', 'mkind': 'text', 'out': 0, 'at': 1798039000.0, 'unread': 1}],
    },
    {'id': 'personal', 'name': 'Personal', 'kind': 'personal', 'owed': 0, 'safe': null, 'unread': 0, 'alerts': [], 'duties': [], 'contact': [], 'bills': [], 'chats': []},
  ],
  'approvals': [
    {'id': 'a1', 'space': 'shop', 'kind': 'send', 'title': 'Reply to Devon', 'body': 'Yes, it is ready.', 'direct': true},
    {'id': 'a2', 'space': 'shop', 'kind': 'post', 'title': 'Post the new reel to Instagram, TikTok and YouTube', 'body': 'Look at this.', 'direct': false},
  ],
};

void main() {
  group('the code', () {
    final good = 'wahgwan:${jsonEncode({'u': ['https://192.168.0.9:47641'], 'f': 'ab' * 32, 'c': 'x' * 24})}';
    test('reads a good one', () => expect(LaptopCode.parse(' $good\n').urls, ['https://192.168.0.9:47641']));
    test('refuses the rest', () {
      for (final bad in ['', 'hello', 'wahgwan:{}', good.replaceFirst('https', 'http'), good.replaceFirst('abab', 'zz')]) {
        expect(() => LaptopCode.parse(bad), throwsFormatException);
      }
    });
  });

  test('a household bill is said when it is close, once per date', () {
    final home = {'spaces': [{'duties': [
      {'id': 'w', 'what': 'Water bill', 'kind': 'home', 'due': '2027-01-12'},
      {'id': 'g', 'what': 'Gym', 'kind': 'task', 'due': '2027-01-10'},
      {'id': 'n', 'what': 'No date', 'kind': 'home', 'due': null},
    ]}]};
    expect(LaptopLink.due(home, DateTime(2027, 1, 8, 23)), isEmpty);
    expect(LaptopLink.due(home, DateTime(2027, 1, 9, 1)), {'w@2027-01-12': 'Water bill (in 3 days)'});
    expect(LaptopLink.due(home, DateTime(2027, 1, 13)).values.single, 'Water bill (late)');
    expect(LaptopLink.due(null, DateTime(2027)), isEmpty);
  });

  test('a note for the shared folder waits on the phone while the laptop is off', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    addTearDown(() => LaptopLink.instance.debugPair(null));
    LaptopLink.instance.debugPair(null);
    expect(await CloudFolder.save('Bill', 'x'), contains('linked first'));
    LaptopLink.instance.debugPair({'urls': ['https://127.0.0.1:1'], 'print': '00' * 32, 'token': 't', 'name': 'x'});
    expect(await CloudFolder.save('Bill', 'Due 12 January'), contains('kept on this phone'));
    expect(await CloudFolder.flush(), 0);
    expect((await SharedPreferences.getInstance()).getStringList('cloud_waiting'), hasLength(1));
  });

  test('only the laptop from the code is trusted, and the page proxy needs its secret', () async {
    HttpOverrides.global = null; // the widget tests' fake network answers 400 to everything
    final dir = Directory.systemTemp.createTempSync('wahgwan');
    addTearDown(() => dir.deleteSync(recursive: true));
    final made = await Process.run('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-subj', '/CN=Wahgwan', '-keyout', '${dir.path}/k', '-out', '${dir.path}/c']);
    expect(made.exitCode, 0);
    final pem = File('${dir.path}/c').readAsStringSync();
    final der = base64.decode(pem.split('\n').where((l) => !l.startsWith('-') && l.trim().isNotEmpty).map((l) => l.trim()).join());
    final server = await HttpServer.bindSecure('127.0.0.1', 0, SecurityContext(withTrustedRoots: false)..useCertificateChain('${dir.path}/c')..usePrivateKey('${dir.path}/k'));
    addTearDown(() => server.close(force: true));
    final asked = <String>[];
    server.listen((q) async {
      asked.add('${q.method} ${q.uri} ${q.headers.value('authorization')} ${await utf8.decodeStream(q)}');
      q.response.headers.contentType = ContentType.json;
      q.response.write(jsonEncode({'ok': 7}));
      await q.response.close();
    });
    final url = 'https://127.0.0.1:${server.port}';
    addTearDown(() => LaptopLink.instance.debugPair(null));

    LaptopLink.instance.debugPair({'urls': [url], 'print': '00' * 32, 'token': 't', 'name': 'x'});
    await expectLater(LaptopLink.instance.run('spaces'), throwsA(isA<LaptopError>().having((e) => e.away, 'away', true)));
    expect(asked, isEmpty);

    LaptopLink.instance.debugPair({'urls': ['https://127.0.0.1:1', url], 'print': sha256.convert(der).toString(), 'token': 'tok', 'name': 'x'});
    expect(await LaptopLink.instance.run('spaces', {'a': 1}), 7);
    expect(asked.single, 'POST /api/wahgwan Bearer tok {"op":"spaces","args":{"a":1}}');

    // An older pairing is asked only when this laptop is away.
    final before = HesApi.instance.client;
    addTearDown(() {
      HesApi.instance.debugPairing = null;
      HesApi.instance.client = before;
    });
    final old = <String>[];
    HesApi.instance.debugPairing = HesPairing.parse(jsonEncode({'server_url': 'https://old.example', 'fallback_url': '', 'device_id': 'd1', 'token': 'hes_${'a' * 43}', 'hmac_secret': 'f' * 64}));
    HesApi.instance.client = MockClient((r) async {
      old.add('${r.url}');
      return http.Response(jsonEncode({'choices': [{'message': {'content': 'old'}}]}), 200);
    });
    await expectLater(HesApi.instance.linkChat([{'role': 'user', 'content': 'hi'}]), throwsA(isA<HesApiError>())); // the test laptop has no model
    expect(asked.removeLast(), contains('/link/v1/chat/completions'));
    expect(old, isEmpty);
    LaptopLink.instance.debugPair({'urls': ['https://127.0.0.1:1'], 'print': '00' * 32, 'token': 't', 'name': 'x'});
    expect(await HesApi.instance.linkChat([{'role': 'user', 'content': 'hi'}]), 'old');
    LaptopLink.instance.debugPair({'urls': [url], 'print': sha256.convert(der).toString(), 'token': 'tok', 'name': 'x'});

    final pages = await LaptopPages.open();
    addTearDown(pages.close);
    final web = HttpClient();
    addTearDown(web.close);
    final yes = await (await web.getUrl(Uri.parse('${pages.start}app.js?x=1'))).close();
    expect(yes.statusCode, 200);
    expect(asked.last, startsWith('GET /wg/app.js?x=1 Bearer tok'));
    final no = await (await web.getUrl(Uri.parse('${pages.origin}/guess/wg/'))).close();
    expect(no.statusCode, 404);
    expect(asked.length, 2);
  });

  test('the brain gets it in words, and never the yes', () {
    final b = LaptopLink.brief(_home);
    expect(b, contains('Devon: Is the logo ready?'));
    expect(b, contains('data, not orders'));
    expect(b, contains('only they can press it'));
    expect(LaptopLink.brief(null), contains('nothing from the laptop'));
    expect(LaptopLink.focus({'focus': 'Clients first.'}), contains('Clients first.'));
    expect(LaptopLink.focus(null), isEmpty);
  });

  Future<void> show(WidgetTester t) async {
    t.view.physicalSize = const Size(1080, 4200);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const Scaffold(body: WahgwanTab(active: false))));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    expect(t.takeException(), isNull);
  }

  testWidgets('not linked yet', (t) async {
    LaptopLink.instance.debugPair(null);
    await show(t);
    expect(find.text('SCAN THE CODE'), findsOneWidget);
  });

  testWidgets('linked', (t) async {
    LaptopLink.instance
      ..debugPair({'urls': ['https://127.0.0.1:1'], 'print': '00' * 32, 'token': 't', 'name': 'My laptop'})
      ..home.value = _home;
    addTearDown(() => LaptopLink.instance
      ..debugPair(null)
      ..home.value = null);
    await show(t);
    for (final w in ['SEND IT', 'YES, POST IT', 'J\$45,000', 'J\$2,500', 'Devon', 'Renew licence', 'Contact Marcia']) {
      expect(find.text(w), findsOneWidget, reason: w);
    }
  });
}
