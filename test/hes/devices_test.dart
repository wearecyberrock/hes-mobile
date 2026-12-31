import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/devices/buds.dart';
import 'package:hes/hes/devices/nearby.dart';
import 'package:hes/hes/devices/tv.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/native/hes_native.dart';
import 'package:hes/hes/sync/drive_memory.dart';
import 'package:hes/hes/tools/laptop_jobs.dart';
import 'package:hes/hes/ui/devices_view.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/ui/nearby_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final native = <MethodCall>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late HesController hes;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    native.clear();
    messenger.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (c) async {
      native.add(c);
      return c.method == 'shareReceive' ? '{"ok":true,"name":"Pixel"}' : null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => null);
    Get.testMode = true;
    hes = HesController()..state = HesEngine.newPlayer(name: 'Jin');
    Get.put(hes);
    hes.askYes = (t, b, {String yes = 'YES'}) async => true;
  });
  tearDown(() async {
    await TvPage.stop();
    Get.reset();
  });

  group('sharing', () {
    test('only known kinds are read, and long or strange offers are refused', () {
      final m = Nearby.read(Nearby.manifest('quests', 'Ana', '3 quests', [(name: 'quests.json', size: 90)]))!;
      expect((m.kind, m.from, m.files.single.size), ('quests', 'Ana', 90));
      expect(Nearby.read(Nearby.manifest('vault', 'Ana', 'x', [(name: 'v', size: 1)])), isNull);
      expect(Nearby.read(Nearby.manifest('file', 'Ana', 'x', [for (var i = 0; i < 51; i++) (name: '$i', size: 1)])), isNull);
      expect(Nearby.read('nonsense'), isNull);
    });

    test('a contact card survives the trip', () {
      final c = Nearby.readCard(Nearby.vcard({'name': 'Lee, Ana', 'phone': '+1 876 555 0100', 'about': 'Likes; chess'}));
      expect(c, {'name': 'Lee, Ana', 'phone': '+1 876 555 0100', 'about': 'Likes; chess'});
    });

    test('quests that come in are added once, with who they are from', () async {
      hes.e.addQuest(title: 'Read 10 pages');
      final f = File('${Directory.systemTemp.createTempSync('hes').path}/0_quests.json')..writeAsStringSync('{"quests":[{"title":"Read 10 pages"},{"title":"Run 2 km"}]}');
      final r = await hes.shareTake(Nearby.manifest('quests', 'Ana', '2 quests', [(name: 'quests.json', size: 9)]), [f.path]);
      expect(r, '1 quest added.');
      expect(hes.state.quests.where((q) => q.title == 'Run 2 km').single.note, 'From Ana');
      expect(f.existsSync(), isFalse);
    });

    test('the brain can only open the page: private things and unknown add-ons are refused', () async {
      expect(await hes.run(const BrainAction('share', {'what': 'vault'})), contains('never leave this way'));
      expect(await hes.run(const BrainAction('share', {'what': 'addon', 'name': 'nope'})), contains('no add-on'));
      expect(native.where((c) => c.method == 'shareSend'), isEmpty);
    });

    testWidgets('receive: the code, the offer, and a yes', (t) async {
      await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const NearbyView(receive: true)));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('pick "Pixel"'), findsOneWidget);
      Future<void> says(Map<String, dynamic> x) async {
        await messenger.handlePlatformMessage('com.assimilis.hes/system', const StandardMethodCodec().encodeMethodCall(MethodCall('shareEvent', x)), (_) {});
        await t.pump(const Duration(milliseconds: 100));
      }

      HesNative.listen((_) async {});
      await says({'event': 'code', 'text': '123456'});
      expect(find.text('123 456'), findsOneWidget);
      await says({'event': 'offer', 'text': Nearby.manifest('addon', 'Ana', 'Water log', [(name: 'addon.json', size: 2048)])});
      expect(find.textContaining('Ana wants to give you'), findsOneWidget);
      expect(find.text('Water log'), findsOneWidget);
      await t.tap(find.text('TAKE IT'));
      await t.pump(const Duration(milliseconds: 100));
      expect(native.lastWhere((c) => c.method == 'shareReply').arguments, {'yes': true});
      await t.pump(const Duration(seconds: 2));
    });
  });

  group('tv', () {
    setUp(() => HttpOverrides.global = null);

    test('the big screen opens only with its code and shows nothing private', () async {
      hes.e.addQuest(title: 'Maths page 12');
      TvPage.state = hes.tvState;
      final url = await TvPage.start(ip: '127.0.0.1'), c = HttpClient();
      Future<(int, String)> get(String u) async {
        final r = await (await c.getUrl(Uri.parse(u))).close();
        return (r.statusCode, await utf8.decodeStream(r));
      }

      expect((await get(url)).$2, contains('<title>HES</title>'));
      final s = jsonDecode((await get('$url/s')).$2) as Map;
      expect((s['quests'] as List).map((q) => q['t']), contains('Maths page 12'));
      expect(s.keys.toSet().difference({'face', 'next', 'why', 'block', 'level', 'quests', 'say'}), isEmpty);
      expect((await get('${url.substring(0, url.lastIndexOf('/'))}/wrong/s')).$1, 404);
      c.close(force: true);
    });

    test('a Roku gets the key, and nothing outside the house is ever called', () async {
      final got = <String>[], s = await HttpServer.bind('127.0.0.1', 0);
      s.listen((q) {
        got.add('${q.method} ${q.uri.path}');
        q.response.close();
      });
      await TvRemote.press(Tv('roku', 'Roku', '127.0.0.1', s.port), 'volup');
      expect(got, ['POST /keypress/VolumeUp']);
      await expectLater(TvRemote.press(const Tv('roku', 'x', '8.8.8.8', 80), 'ok'), throwsException);
      await expectLater(TvRemote.open(const Tv('cast', 'x', '172.32.0.1', 80), 'http://x'), throwsException);
      await s.close(force: true);
    });

    test('a Chromecast opens the page and turns the volume', () async {
      final d = Directory.systemTemp.createTempSync('cast').path;
      expect(Process.runSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', '$d/k.pem', '-out', '$d/c.pem', '-days', '2', '-subj', '/CN=cast']).exitCode, 0);
      final s = await SecureServerSocket.bind('127.0.0.1', 0, SecurityContext()..useCertificateChain('$d/c.pem')..usePrivateKey('$d/k.pem'));
      final got = <(String, Map)>[], buf = <int>[];
      s.listen((c) {
        buf.clear();
        void say(String ns, Map m) => c.add(CastLink.frame('sender-0', ns, m, from: 'receiver-0'));
        say('urn:x-cast:com.google.cast.tp.heartbeat', {'type': 'PING'});
        c.listen((x) {
          buf.addAll(x);
          while (buf.length >= 4) {
            final n = ByteData.sublistView(Uint8List.fromList(buf.sublist(0, 4))).getUint32(0);
            if (buf.length < 4 + n) return;
            final m = CastLink.open(Uint8List.fromList(buf.sublist(4, 4 + n)))!;
            buf.removeRange(0, 4 + n);
            got.add((m.ns.split('.').last, m.data));
            if (m.ns.endsWith('receiver')) {
              say(m.ns, {
                'type': 'RECEIVER_STATUS', 'requestId': m.data['requestId'], //
                'status': {'volume': {'level': .5, 'muted': false}, 'applications': [{'appId': CastLink.pageApp, 'transportId': 't1', 'sessionId': 's1'}]},
              });
            }
          }
        }, onError: (_) {});
      });
      final tv = Tv('cast', 'Living room', '127.0.0.1', s.port);
      await TvRemote.open(tv, 'http://192.168.1.4:1/abc');
      expect(got.any((m) => m.$1 == 'dashcast' && m.$2['url'] == 'http://192.168.1.4:1/abc'), isTrue);
      expect(got.any((m) => m.$2['type'] == 'PONG'), isTrue);
      await TvRemote.press(tv, 'volup');
      expect(((got.lastWhere((m) => m.$2['type'] == 'SET_VOLUME').$2['volume']) as Map)['level'], closeTo(.56, .001));
      await expectLater(TvRemote.press(tv, 'left'), throwsException);
      await s.close();
    });

    test('answers on the network become televisions', () {
      expect(Tv.fromSsdp('HTTP/1.1 200 OK\r\nST: roku:ecp\r\n', '192.168.1.9')!.kind, 'roku');
      expect(Tv.fromSsdp('HTTP/1.1 200 OK\r\nST: upnp:rootdevice\r\n', '192.168.1.9'), isNull);
    });
  });

  test('earbuds: codes and groups are never read out, and nothing is said before a yes', () async {
    expect(Buds.line({'title': 'Mom', 'text': 'Call me https://x.y/z'}), 'Mom says: Call me a link');
    expect(Buds.line({'title': 'Bank', 'text': 'Your OTP is 123456'}), isNull);
    expect(Buds.line({'title': 'Class', 'text': 'hi', 'group': true}), isNull);
    expect(hes.buds.has('messages'), isFalse);
    await hes.run(const BrainAction('earbuds', {'on': true}));
    await hes.run(const BrainAction('earbuds', {'part': 'messages', 'on': false}));
    expect((hes.buds.has('brief'), hes.buds.has('messages')), (true, false));
  });

  group('phone and laptop', () {
    test('today goes to the laptop without messages, places or body facts', () async {
      hes.e.event('system', 'Message to Mom (whatsapp): love you');
      hes.e.event('system', 'Terminal job: build my site');
      hes.e.event('quest', 'Slept 8 hours');
      final t = (await hes.cloudPages())['HES today']!;
      expect(t, contains('build my site'));
      expect(t, isNot(contains('Mom')));
      expect(t, isNot(contains('Slept')));
      hes.state.ext['cloudSkip'] = ['today'];
      expect((await hes.cloudPages()).containsKey('HES today'), isFalse);
    });

    test('a hand-over carries the talk one way, and waits in the box the other way', () async {
      final sent = <String>[];
      LaptopJobs.add = (t, a) async {
        sent.add(t);
        return {'id': '1'};
      };
      hes.chat.add(ChatLine(true, 'Plan the shop page'));
      await hes.run(const BrainAction('handoff', {'task': 'finish the shop page'}));
      expect(sent.single, allOf(contains('finish the shop page'), contains('THEM: Plan the shop page')));

      final n = DriveMemory.suggestion('HES-inbox-a.md', 'type: handoff\ntitle: The shop page\nfrom: Hermes\nHeader is done.', 1);
      expect(n['type'], 'handoff');
      hes.state.ext['agentNotes'] = [n];
      await hes.answerAgentNote('HES-inbox-a.md', yes: true);
      expect(hes.coreAsk.value!.draft, 'Carry on from the laptop: The shop page\nHeader is done.');
    });
  });

  testWidgets('the devices page fits and turns the earbuds on', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    hes.state.ext['tv'] = const Tv('roku', 'Bedroom', '192.168.1.9', 8060).toJson();
    await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const HesDevicesView()));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Bedroom (Roku)'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Talk to me in my earbuds'), 200, scrollable: find.byType(Scrollable).first);
    await t.tap(find.text('Talk to me in my earbuds'));
    await t.pump(const Duration(milliseconds: 300));
    expect(hes.buds.on, isTrue);
    await t.pump(const Duration(seconds: 2));
  });
}
