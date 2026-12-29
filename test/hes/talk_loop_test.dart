// The talk with HES: it keeps listening after silence and errors, sends each thing once, and ends when told.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/voice/hes_voice.dart';
import 'package:hes/hes/voice/talk_loop.dart';

class FakeEar implements Ear {
  bool ok = true;
  int rounds = 0;
  late void Function(String, bool) words;
  late void Function(String) ended;
  @override
  Future<bool> ready() async => ok;
  @override
  Future<void> listen(VoiceUse use, {required void Function(String, bool) words, required void Function(String) ended}) async {
    rounds++;
    this.words = words;
    this.ended = ended;
  }

  @override
  Future<void> stop() async {}
}

void main() {
  late FakeEar ear;
  late TalkLoop loop;
  late List<String> sent, off;
  var box = '';
  Completer<void>? speaking;
  Future<void> beat() => Future.delayed(const Duration(milliseconds: 40));

  setUp(() {
    ear = FakeEar();
    sent = [];
    off = [];
    box = '';
    speaking = null;
    loop = TalkLoop(
        ear: ear,
        onSend: (t) async => sent.add(t),
        onHeard: (t) => box = t,
        quiet: () async => speaking?.future,
        hush: () async => speaking?.isCompleted == false ? speaking!.complete() : null,
        onOff: off.add,
        gap: const Duration(milliseconds: 4));
  });
  tearDown(() => loop.dispose());

  test('a talk goes on: answer, listen, answer; final words sent twice by the phone are sent once', () async {
    await loop.start(VoiceUse.talk);
    ear.words('hello', true);
    ear.words('hello', true);
    await beat();
    expect(sent, ['hello']);
    expect(ear.rounds, 2);
    ear.words('how are you', false);
    ear.ended(''); // no final result: what was heard still counts
    await beat();
    expect(sent, ['hello', 'how are you']);
    expect(loop.listening.value, isTrue);
  });

  test('silence and errors do not end a talk, a long silence does', () async {
    await loop.start(VoiceUse.talk);
    for (final e in ['error_no_match', 'error_speech_timeout', 'error_busy', 'error_network']) {
      ear.ended(e);
      await beat();
      expect(loop.listening.value, isTrue, reason: e);
    }
    expect(sent, isEmpty);
    for (var i = 0; i < TalkLoop.maxSilentRounds; i++) {
      ear.ended('');
      await beat();
    }
    expect(loop.use.value, VoiceUse.off);
    expect(off.single, contains('quiet'));
  });

  test('it waits until HES has finished speaking, and a tap cuts in', () async {
    speaking = Completer<void>();
    final s = speaking!;
    await loop.start(VoiceUse.ask); // hush would complete it: use a fresh one below
    await loop.stop();
    expect(s.isCompleted, isTrue);
    await loop.start(VoiceUse.talk);
    speaking = Completer<void>();
    ear.words('tell me a story', true);
    await beat();
    final rounds = ear.rounds;
    expect(loop.listening.value, isFalse);
    await loop.nudge();
    await beat();
    expect(ear.rounds, rounds + 1);
    expect(loop.listening.value, isTrue);
  });

  test('dictation adds to the box through pauses and never sends', () async {
    await loop.start(VoiceUse.dictate, already: 'Dear Mom');
    ear.words('I am', false);
    ear.words('I am on my way', true);
    await beat();
    ear.words('see you soon', false);
    expect(box, 'Dear Mom I am on my way see you soon');
    await loop.stop();
    expect(sent, isEmpty);
    expect(box, 'Dear Mom I am on my way see you soon');
  });

  test('no microphone: it says so; ending a talk stops it for good', () async {
    ear.ok = false;
    await loop.start(VoiceUse.talk);
    expect(off.single, contains('microphone'));
    ear.ok = true;
    await loop.start(VoiceUse.talk);
    await loop.stop();
    ear.words('late words', true);
    await beat();
    expect(sent, isEmpty);
    expect(loop.listening.value, isFalse);
  });

  test('cutting HES off never holds up the next line', () async {
    final said = <String>[];
    final never = Completer<void>();
    HesVoice.speakerOverride = (t) {
      said.add(t);
      return t == 'long story' ? never.future : Future.value();
    };
    addTearDown(() => HesVoice.speakerOverride = null);
    unawaited(HesVoice.instance.say('long story'));
    await beat();
    await HesVoice.instance.stop();
    await HesVoice.instance.say('next').timeout(const Duration(seconds: 1));
    await beat();
    expect(said, ['long story', 'next']);
    expect(HesVoice.instance.speaking.value, isFalse);
  });
}
