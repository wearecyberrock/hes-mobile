// Voice notes in the owner's Fish voice and media for chats.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/phone/messenger.dart';
import 'package:hes/hes/phone/undo_window.dart';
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
      if (c.method == 'write') secure['${a['key']}'] = '${a['value']}';
      if (c.method == 'read') return secure['${a['key']}'];
      return null;
    });
  });

  test('a voice note asks Fish for raw 48 kHz PCM (encoded to Ogg/Opus on the phone)', () async {
    late Map body;
    late String accept;
    HesVoice.client = MockClient((r) async {
      body = jsonDecode(r.body) as Map;
      accept = r.headers['Accept']!;
      return http.Response.bytes(List<int>.filled(9600, 0), 200);
    });
    final pcm = await HesVoice.instance.fishSpeech('on my way', 'k', 'voice-1', 's2.1-pro', format: 'pcm');
    expect(pcm.length, 9600);
    expect(body['format'], 'pcm');
    expect(body['sample_rate'], 48000);
    expect(body.containsKey('mp3_bitrate'), isFalse);
    expect(accept, '*/*');
  });

  test('WhatsApp ids, file types', () {
    expect(HesMessenger.jidFor('876 555 1234'), '18765551234@s.whatsapp.net');
    expect(HesMessenger.jidFor('+44 7700 900123'), '447700900123@s.whatsapp.net');
    expect(HesMessenger.jidFor('12'), isNull);
    expect(HesMessenger.mimeOf('/x/HES-voice-1.opus'), 'audio/ogg');
    expect(HesMessenger.mimeOf('a.JPG'), 'image/jpeg');
    expect(HesMessenger.mimeOf('b.mp4'), 'video/mp4');
    expect(HesMessenger.mimeOf('c.zip'), '*/*');
  });

  test('"send mom a voice note saying …" works offline', () {
    final r = InstantParser.parse("Send Mom a voice note saying I'm running ten minutes late")!;
    final a = r.actions.single;
    expect(a.type, 'voice_note');
    expect(a.str('to'), 'Mom');
    expect(a.str('text'), "I'm running ten minutes late");
    final b = InstantParser.parse('voice note Dana: see you at 8')!.actions.single;
    expect(b.str('to'), 'Dana');
    expect(b.str('text'), 'see you at 8');
  });

  test('the brain knows voice_note and send_media', () {
    final p = HesBrain.systemPrompt(HesEngine(HesEngine.newPlayer()));
    expect(p, contains('"type":"voice_note"'));
    expect(p, contains('"type":"send_media"'));
    expect(BrainResult.parse('{"reply":"ok","actions":[{"type":"voice_note","to":"Mom","text":"hi"}]}', 'api', (s) => (jsonDecode(s) as Map).cast<String, dynamic>()).actions.single.type, 'voice_note');
  });

  group('controller', () {
    late HesController hes;
    setUp(() {
      Get.testMode = true;
      hes = HesController();
      hes.state = HesEngine.newPlayer(name: 'Shakir');
      VoiceAllow(hes.state.ext).add('Mom'); // voice notes only go to people on the owner's list
      Get.put(hes);
    });
    tearDown(Get.reset);

    test('no Fish key: says where to add it, sends nothing', () async {
      final r = await hes.run(const BrainAction('voice_note', {'to': 'Mom', 'text': 'hi'}));
      expect(r, contains('Fish key'));
    });
    test('voice notes are WhatsApp/Telegram only; media needs a photo or link', () async {
      expect(await hes.run(const BrainAction('voice_note', {'to': 'Mom', 'text': 'hi', 'app': 'sms'})), contains('WhatsApp or Telegram'));
      expect(await hes.run(const BrainAction('send_media', {'to': 'Mom'})), contains('Attach the photo'));
    });
  });
}
