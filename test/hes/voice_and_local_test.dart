// The System's Fish Audio voice (the models Assimilis uses, falling through a model the plan lacks, a readable error)
// and which downloaded file the on-phone brain thinks with.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/voice/hes_voice.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secure = <String, String>{};
  setUp(() {
    secure.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async {
      final a = (c.arguments as Map?) ?? {};
      switch (c.method) {
        case 'write':
          secure['${a['key']}'] = '${a['value']}';
        case 'read':
          return secure['${a['key']}'];
        case 'delete':
          secure.remove('${a['key']}');
      }
      return null;
    });
  });

  group('Fish Audio voice', () {
    test('model order follows the Assimilis server; the retired default moves to the current one', () async {
      expect(HesVoice.modelChain('drama-3'), ['drama-3', 's2.1-pro', 's2.1-pro-free']);
      expect(HesVoice.modelChain('s2.1-pro-free'), ['s2.1-pro-free']);
      expect(HesVoice.modelChain('s3-pro'), ['s2.1-pro-free']);
      expect(HesVoice.modelChain('speech-9'), ['speech-9', 'drama-3', 's2.1-pro', 's2.1-pro-free']);
      secure['hes_fish_model'] = 's3-pro';
      expect((await HesVoice.instance.fishConfig()).model, 's2.1-pro-free');
    });

    test('a model the plan lacks falls through to the next, and the working one is remembered', () async {
      final asked = <String>[];
      final mp3 = List<int>.filled(400, 7);
      HesVoice.client = MockClient((r) async {
        asked.add(r.headers['model']!);
        expect(r.url.toString(), 'https://api.fish.audio/v1/tts');
        expect(r.headers['Authorization'], 'Bearer fish-key');
        final b = jsonDecode(r.body) as Map;
        expect(b['reference_id'], 'voice-1');
        expect(b['format'], 'mp3');
        if (r.headers['model'] == 'drama-3') return http.Response('{"message":"Insufficient balance"}', 402);
        return http.Response.bytes(mp3, 200, headers: {'content-type': 'audio/mpeg'});
      });
      final bytes = await HesVoice.instance.fishSpeech('hello', 'fish-key', 'voice-1', 'drama-3');
      expect(bytes.length, 400);
      expect(asked, ['drama-3', 's2.1-pro']);
      expect(secure['hes_fish_model'], 's2.1-pro');
    });

    test('errors say what to fix', () async {
      HesVoice.client = MockClient((r) async => http.Response('{"message":"Invalid token"}', 401));
      await expectLater(HesVoice.instance.fishSpeech('hi', 'bad', 'v', 'drama-3'),
          throwsA(predicate((e) => '$e'.contains('refused the API key') && '$e'.contains('401'))));
      HesVoice.client = MockClient((r) async => http.Response('{"message":"reference not found"}', 400));
      await expectLater(HesVoice.instance.fishSpeech('hi', 'k', 'nope', 's2.1-pro'),
          throwsA(predicate((e) => '$e'.contains('refused every model') && '$e'.contains('reference not found'))));
      secure['hes_fish_key'] = '';
      expect(await HesVoice.instance.testFish(), contains('No Fish Audio key'));
    });
  });

  test('the on-phone brain uses the newest downloaded chat model, never a projector or image model', () {
    DateTime d(int day) => DateTime(2026, 12, day);
    expect(
        HesBrain.pickChatModel([
          (name: 'gemma-3-4b-it-Q4_K_M.gguf', modified: d(1)),
          (name: 'mmproj-gemma-3-4b-f16.gguf', modified: d(5)),
          (name: 'nomic-embed-text-v1.5.Q8_0.gguf', modified: d(5)),
          (name: 'realisticVision.safetensors', modified: d(5)),
          (name: 'Llama-3.2-3B-Instruct-Q4_K_M.gguf', modified: d(3)),
          (name: 'notes.txt', modified: d(9)),
        ]),
        'Llama-3.2-3B-Instruct-Q4_K_M.gguf');
    expect(HesBrain.pickChatModel([(name: 'gemma3-1b.litertlm', modified: d(1))]), 'gemma3-1b.litertlm');
    expect(HesBrain.pickChatModel([(name: 'mmproj.gguf', modified: d(1))]), isNull);
    expect(HesBrain.pickChatModel(const []), isNull);
  });
}
