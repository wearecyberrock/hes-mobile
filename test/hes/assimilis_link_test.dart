// HES ↔ Assimilis link. The first group runs everywhere. The "live" group talks to a real Assimilis server and runs
// only when ASSIMILIS_TEST_URL and ASSIMILIS_TEST_PASSWORD are set, e.g.
//   ASSIMILIS_TEST_URL=http://127.0.0.1:8787 ASSIMILIS_TEST_PASSWORD=... flutter test test/hes/assimilis_link_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/assimilis/links/hermes_link.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/sync/snapshot.dart';
import 'package:shared_preferences/shared_preferences.dart';

Stream<String> _sse(String s) => Stream.fromIterable(const LineSplitter().convert(s));

String _ev(String name, Object data) => 'event: $name\ndata: ${jsonEncode(data)}\n\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('stream reader', () {
    test('joins tokens and stops at done', () async {
      final seen = <String>[];
      final text = await HermesLink.readStream(
        _sse(
          _ev('context_status', {'x': 1}) +
              _ev('token', {'text': 'Hel'}) +
              _ev('token', {'text': 'lo ✓ "q"\n'}) +
              _ev('done', {}) +
              _ev('token', {'text': 'late'}),
        ),
        onDelta: seen.add,
      );
      expect(text, 'Hello ✓ "q"');
      expect(seen, ['Hel', 'lo ✓ "q"\n']);
    });

    test('the saved reply in done wins over the tokens', () async {
      final done = {
        'session': {
          'messages': [
            {'role': 'user', 'content': 'hi'},
            {'role': 'assistant', 'content': 'Full reply.'},
          ],
        },
      };
      expect(await HermesLink.readStream(_sse(_ev('token', {'text': 'Full rep'}) + _ev('done', done))), 'Full reply.');
    });

    test('an older assistant message is not taken as the reply', () async {
      final done = {
        'session': {
          'messages': [
            {'role': 'assistant', 'content': 'old'},
            {'role': 'user', 'content': 'new question'},
          ],
        },
      };
      expect(await HermesLink.readStream(_sse(_ev('token', {'text': 'new answer'}) + _ev('done', done))), 'new answer');
    });

    test('apperror and cancel throw', () async {
      await expectLater(HermesLink.readStream(_sse(_ev('apperror', {'message': 'No model'}))), throwsA(predicate((e) => '$e'.contains('No model'))));
      await expectLater(HermesLink.readStream(_sse(_ev('token', {'text': 'a'}) + _ev('cancel', {}))), throwsException);
    });

    test('a stream that closes early with no text throws', () async {
      await expectLater(HermesLink.readStream(_sse(_ev('context_status', {}))), throwsException);
    });

    test('multi-line data is joined', () async {
      expect(await HermesLink.readStream(_sse('event: token\ndata: {"text":\ndata: "ab"}\n\nevent: stream_end\ndata: {}\n\n')), 'ab');
    });
  });

  test('models: text models only, as the id chat takes', () {
    final d = {
      'types': [
        {'id': 'text', 'label': 'Text'},
        {'id': 'image', 'label': 'Image'},
      ],
      'models': [
        {
          'key': 'assimilis:custom:fake',
          'type': 'text',
          'runs': {'hermes': 'fake', 'assimilis': 'fake'},
        },
        {
          'key': 'ogai:qwen-image',
          'type': 'image',
          'runs': {'assimilis': 'ogai:qwen-image'},
        },
        {
          'key': 'bridge:only',
          'type': 'text',
          'runs': {'assimilis': 'bridge-only'},
        },
      ],
    };
    expect(HermesLink.parseModels(d), ['fake', 'bridge-only']);
  });

  test('addresses typed without http:// still work', () {
    expect(HermesLink.normalizeUrl(' 100.64.0.2:8787/ '), 'http://100.64.0.2:8787');
    expect(HermesLink.normalizeUrl('https://asm.example.com//'), 'https://asm.example.com');
    expect(HermesLink.normalizeUrl(''), '');
  });

  test('manifest lists every file with size and sha256', () {
    final files = {
      'a.md': Uint8List.fromList(utf8.encode('héllo')),
      'photos/1.jpg': Uint8List.fromList([1, 2, 3]),
    };
    final m = HesSnapshot.manifest('HES/x', files, storedAs: {'a.md': '/w/HES/x/a.md'});
    expect(m['complete'], true);
    final list = (m['files'] as List).cast<Map>();
    expect(list.map((f) => f['name']), ['a.md', 'photos/1.jpg']);
    expect(list.first['bytes'], 6);
    expect(list.first['sha256'], sha256.convert(utf8.encode('héllo')).toString());
    expect(list.first['storedAs'], '/w/HES/x/a.md');
  });

  final liveUrl = Platform.environment['ASSIMILIS_TEST_URL'] ?? '';
  final livePw = Platform.environment['ASSIMILIS_TEST_PASSWORD'] ?? '';
  group('live Assimilis', () {
    final secure = <String, String>{};
    late Directory tmp;

    setUpAll(() async {
      HttpOverrides.global = null; // real network for this group
      SharedPreferences.setMockInitialValues({});
      tmp = Directory.systemTemp.createTempSync('hes-live');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (c) async {
          final a = (c.arguments as Map?) ?? {};
          switch (c.method) {
            case 'write':
              secure['${a['key']}'] = '${a['value']}';
              return null;
            case 'read':
              return secure['${a['key']}'];
            case 'readAll':
              return secure;
            default:
              return null;
          }
        },
      );
      await HermesLink.instance.configure(liveUrl, livePw, model: Platform.environment['ASSIMILIS_TEST_MODEL'] ?? '');
    });

    test('a wrong password is reported as such', () async {
      await HermesLink.instance.configure(liveUrl, 'definitely-wrong');
      await expectLater(HermesLink.instance.test(), throwsA(predicate((e) => '$e'.contains('rejected the password'))));
      await HermesLink.instance.configure(liveUrl, livePw);
    });

    test('sign in and list models', () async {
      final msg = await HermesLink.instance.test();
      expect(msg, startsWith('Connected to Assimilis.'));
      final models = await HermesLink.instance.models();
      expect(models, isNotEmpty);
      expect(models.every((m) => !m.startsWith('ogai:') || m.contains('text')), isTrue);
    });

    test('chat: a reply streams back, unicode intact', () async {
      final deltas = <String>[];
      final r = await HermesLink.instance.chat('HES live test ✓ "quotes"', onDelta: deltas.add);
      expect(r, isNotEmpty);
      expect(deltas, isNotEmpty);
      if (Platform.environment['ASSIMILIS_TEST_ECHO'] == '1') expect(r, contains('HES live test ✓ "quotes"'));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('chat: a photo goes to the model as an image', () async {
      // 1×1 JPEG.
      final jpeg = base64Decode('/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wgALCAABAAEBAREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=');
      final r = await HermesLink.instance.chat('What is on this plate?', fresh: true, images: {'plate.jpg': Uint8List.fromList(jpeg)});
      expect(r, isNotEmpty);
      // The stub model writes IMAGE SEEN when a request carries an image: either the main turn (a vision model) or
      // Assimilis's own describe-the-image step for a text-only model, whose words then reach the main turn.
      if (Platform.environment['ASSIMILIS_TEST_ECHO'] == '1') expect(r, contains('IMAGE SEEN'), reason: 'the photo reached a model');
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('chat: two turns at once both answer (queued, no 409)', () async {
      final rs = await Future.wait([HermesLink.instance.chat('first at once'), HermesLink.instance.chat('second at once')]);
      expect(rs.every((r) => r.isNotEmpty), isTrue);
    }, timeout: const Timeout(Duration(minutes: 4)));

    test('chat: a lost cookie signs in again by itself', () async {
      await HermesLink.instance.configure(liveUrl, livePw); // clears the cookie and the session
      expect(await HermesLink.instance.chat('after reset', fresh: true), isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('snapshot: a broken send resumes without duplicates and ends with a checked manifest', () async {
      final e = HesEngine(HesEngine.newPlayer(name: 'Live', paths: [MaxPath.looksmax]));
      e.addQuest(title: 'Ünïcode quest ✓', kind: QuestKind.side, stat: StatId.INT);
      final snap = HesSnapshot.build(e, since: 0, screenMinutes: {'com.x': 5});
      final local = '${tmp.path}/snap';
      Directory(local).createSync();
      // Pretend an earlier send delivered README.md and then broke.
      final first = snap.files.keys.first;
      final stored = <String, String>{};
      await HermesLink.instance.uploadToWorkspace(snap.folder, {first: snap.files[first]!}, onStored: (n, p) async => stored[n] = p);
      File('$local/.progress').writeAsStringSync(jsonEncode(stored));

      final n = await snap.sendToAssimilis(localPath: local);
      expect(n, snap.files.length); // the rest plus MANIFEST.json, not the first file again
      final prog = (jsonDecode(File('$local/.progress').readAsStringSync()) as Map).cast<String, String>();
      expect(prog.keys.toSet(), {...snap.files.keys, 'MANIFEST.json'});
      for (final p in prog.entries) {
        expect(p.value, endsWith('${snap.folder}/${p.key}'), reason: 'stored under its own name, no -1 copy');
      }
      final root = Platform.environment['ASSIMILIS_TEST_WORKSPACE'];
      if (root != null) {
        final man = jsonDecode(File('$root/${snap.folder}/MANIFEST.json').readAsStringSync()) as Map;
        for (final f in (man['files'] as List).cast<Map>()) {
          final bytes = File('$root/${snap.folder}/${f['name']}').readAsBytesSync();
          expect(sha256.convert(bytes).toString(), f['sha256'], reason: '${f['name']} arrived intact');
        }
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }, skip: liveUrl.isEmpty || livePw.isEmpty ? 'set ASSIMILIS_TEST_URL and ASSIMILIS_TEST_PASSWORD' : false);
}
