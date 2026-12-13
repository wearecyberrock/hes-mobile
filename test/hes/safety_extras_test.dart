// Voice-note allowlist and screen memory (the undo window is tested with HesController.guarded in auto_mode_test).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/screen_memory.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/phone/undo_window.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ScreenMemory.instance.reset();
  });

  group('voice-note allowlist', () {
    test('empty list = nobody; names match loosely, numbers on their last 7 digits', () {
      final ext = <String, dynamic>{};
      final v = VoiceAllow(ext);
      expect(v.allowed('Mom'), isFalse);
      v
        ..add('Mom')
        ..add('Melburn')
        ..add('+1 876 555 0123')
        ..add('mom');
      expect(v.names, ['Mom', 'Melburn', '+1 876 555 0123'], reason: 'no duplicates');
      expect(v.allowed('mom'), isTrue);
      expect(v.allowed('Melburn '), isTrue);
      expect(v.allowed('8765550123'), isTrue);
      expect(v.allowed('Mommy'), isFalse);
      expect(v.allowed('5550199'), isFalse);
      v.remove('MOM');
      expect(v.allowed('Mom'), isFalse);
    });

    test('a voice note to someone not on the list is refused before any recording', () async {
      Get.testMode = true;
      final calls = <String>[];
      for (final ch in ['com.privateagent/accessibility', 'com.assimilis.hes/system']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (c) async {
          calls.add(c.method);
          return null;
        });
      }
      final hes = HesController()..state = HesEngine.newPlayer(name: 'Shakir');
      Get.put(hes);
      final r = await hes.run(const BrainAction('voice_note', {'app': 'whatsapp', 'to': 'Unknown Guy', 'text': 'hello'}));
      expect(r, contains('not on it'));
      expect(calls, isNot(contains('encodeVoiceNote')));
      Get.reset();
    });
  });

  group('screen memory', () {
    final m = ScreenMemory.instance;
    final now = DateTime(2026, 12, 13, 10);

    test('keeps a short note of an ordinary app, with a few labels', () async {
      expect(await m.note(app: 'com.whatsapp', who: 'Melburn', gist: 'Read the chat → he will send the logo tonight', seen: ['Melburn', 'logo tonight?', 'Type a message'], now: now), isTrue);
      final line = m.search('melburn logo').single;
      expect(line, contains('WhatsApp'));
      expect(line, contains('Melburn'));
      expect(line, contains('logo'));
    });

    test('never banking, payment, wallet or password apps', () async {
      for (final app in ['com.ncb.mobilebanking', 'com.paypal.android.p2pmobile', 'com.x8bit.bitwarden', 'com.google.android.apps.authenticator2', 'com.lynk.wallet']) {
        expect(await m.note(app: app, gist: 'checked something', now: now), isFalse, reason: app);
      }
      expect(m.notes, isEmpty);
    });

    test('never a screen showing passwords, codes or card numbers, in any app', () async {
      expect(await m.note(app: 'com.android.chrome', gist: 'signed in', seen: ['Enter your password'], now: now), isFalse);
      expect(await m.note(app: 'com.google.android.gm', gist: 'Your verification code is 123456', now: now), isFalse);
      expect(await m.note(app: 'com.whatsapp', gist: 'sent card', seen: ['4111 1111 1111 1111'], now: now), isFalse);
      expect(m.notes, isEmpty);
    });

    test('notes expire after the chosen days; off keeps nothing; FORGET wipes', () async {
      await m.note(app: 'com.whatsapp', gist: 'old chat', now: now.subtract(const Duration(days: 40)));
      await m.note(app: 'com.whatsapp', gist: 'new chat', now: now);
      expect(m.notes.map((n) => n.gist), ['new chat'], reason: '30 days by default');
      await m.setOn(false);
      expect(await m.note(app: 'com.whatsapp', gist: 'while off', now: now), isFalse);
      await m.setOn(true);
      expect(await m.forget(), 1);
      expect(m.notes, isEmpty);
    });

    test('the brain finds screen notes when it searches memory', () async {
      await m.note(app: 'com.instagram.android', who: 'Kemar', gist: 'Opened the DM → he asked about the price', now: now);
      HesBrain.memoryExtra = (q) => m.search(q);
      final e = HesEngine(HesEngine.newPlayer(name: 'Shakir'));
      final t = await HesBrain.readAsync(e, const BrainAction('read', {'what': 'memory', 'query': 'kemar price'}));
      expect(t, contains('Instagram'));
      expect(t, contains('Kemar'));
      HesBrain.memoryExtra = null;
    });
  });
}
