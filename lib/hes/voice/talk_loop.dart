import 'dart:async';

import 'package:get/get.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// How the microphone is being used.
/// [ask]: one spoken question, sent when you pause. [dictate]: your words go into the message box, through pauses,
/// until you tap again, and nothing is sent. [talk]: back and forth, listening again after every answer.
enum VoiceUse { off, ask, dictate, talk }

/// The phone's speech recogniser, small enough to fake in a test.
abstract class Ear {
  Future<bool> ready();

  /// One round of listening. [words] may be called many times; [ended] once or more when the round is over.
  Future<void> listen(VoiceUse use, {required void Function(String text, bool isFinal) words, required void Function(String error) ended});
  Future<void> stop();
}

class PhoneEar implements Ear {
  final _speech = stt.SpeechToText();
  bool _ready = false;
  void Function(String error)? _ended;
  Timer? _settle;

  /// Another language than the phone's own, such as es_ES.
  String? locale;

  @override
  Future<bool> ready() async => _ready = _ready ||
      await _speech.initialize(
        onStatus: (s) {
          if (s == 'done' || s == 'doneNoResult') _ended?.call('');
          // You stopped speaking; the phone is still working out the last words. "done" normally follows.
          if (s == 'notListening') {
            _settle?.cancel();
            _settle = Timer(const Duration(seconds: 2), () => _ended?.call(''));
          }
        },
        onError: (e) => _ended?.call(e.errorMsg),
      );

  @override
  Future<void> listen(VoiceUse use, {required void Function(String text, bool isFinal) words, required void Function(String error) ended}) async {
    _settle?.cancel();
    _ended = ended;
    await _speech.listen(
      onResult: (r) => words(r.recognizedWords, r.finalResult),
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        localeId: locale,
        cancelOnError: true,
        listenMode: use == VoiceUse.ask ? stt.ListenMode.confirmation : stt.ListenMode.dictation,
        listenFor: const Duration(seconds: 55),
        pauseFor: Duration(seconds: use == VoiceUse.dictate ? 5 : 3),
      ),
    );
  }

  @override
  Future<void> stop() async {
    _settle?.cancel();
    _ended = null;
    await _speech.cancel();
  }
}

/// Keeps a conversation going. The recogniser ends a round for many reasons (a pause, nothing heard, busy, a network
/// blip); only the player, a missing permission or a long silence may end the talk.
class TalkLoop {
  final Ear ear;

  /// Sends what was heard and completes when the answer is there.
  final Future<void> Function(String text) onSend;

  /// Words for the message box: what was heard so far in this round.
  final void Function(String text) onHeard;

  /// Completes when HES has finished speaking.
  final Future<void> Function() quiet;

  /// Stops HES speaking.
  final Future<void> Function() hush;

  /// Told when the mode changes to off, with a reason worth showing (or '').
  final void Function(String why) onOff;

  /// Shorter in tests.
  final Duration gap;

  TalkLoop({required this.ear, required this.onSend, required this.onHeard, required this.quiet, required this.hush, required this.onOff, this.gap = const Duration(milliseconds: 350)});

  static const maxSilentRounds = 12;

  final use = VoiceUse.off.obs;
  final listening = false.obs;
  int _round = 0, _silent = 0;
  bool _open = false;
  String _words = '', _kept = '';
  Timer? _late, _watchdog, _pause;

  bool get talking => use.value == VoiceUse.talk;

  /// [already] is what stands in the box, so dictation adds to it.
  Future<void> start(VoiceUse to, {String already = ''}) async {
    if (to == VoiceUse.off) return stop();
    _close();
    use.value = to;
    _silent = 0;
    _kept = to == VoiceUse.dictate ? already.trim() : '';
    await hush();
    bool ok;
    try {
      ok = await ear.ready();
    } catch (_) {
      ok = false;
    }
    if (use.value != to) return;
    if (!ok) return stop('Speech recognition is not available. Allow the microphone for HES.');
    await _listen();
  }

  Future<void> stop([String why = '']) async {
    if (use.value == VoiceUse.off) return;
    _close();
    use.value = VoiceUse.off;
    try {
      await ear.stop();
    } catch (_) {}
    onOff(why);
  }

  /// A tap in the middle of a talk: send what was heard now, or cut HES off and listen.
  Future<void> nudge() async {
    if (!talking) return;
    if (listening.value) {
      if (_words.trim().isNotEmpty) await _finish(_round, '');
      return;
    }
    await hush(); // [quiet] completes and the loop listens again; while HES is still thinking it waits for the answer
  }

  static final _hanging = RegExp(r"(?:^|\s)(?:and|but|so|or|because|cause|to|the|a|an|my|your|his|her|their|with|of|for|from|in|on|at|um+|uh+|er+|hmm*|like|if|when|that|then|is|are|was|i|i'm|can you|could you|please|about|send|tell|ask|call|text|say|saying)[,]?$", caseSensitive: false);
  static final _whole = RegExp(r"^(?:yes|yeah|yep|no|nope|stop|ok|okay|thanks|thank you|next|continue|go on|go ahead|done|cancel|wait|never mind|hello|hi|hey)[.!]?$", caseSensitive: false);

  /// How long a silence means "your turn", as people hear it: short after a finished sentence, longer when the last
  /// word hangs in the air ("send it to…").
  static Duration patience(String said) {
    final t = said.trim();
    if (_whole.hasMatch(t)) return const Duration(milliseconds: 800);
    if (_hanging.hasMatch(t)) return const Duration(milliseconds: 2600);
    return Duration(milliseconds: t.split(RegExp(r'\s+')).length < 3 ? 1600 : 1200);
  }

  void _close() {
    _pause?.cancel();
    _round++;
    _open = false;
    listening.value = false;
    _late?.cancel();
    _watchdog?.cancel();
  }

  Future<void> _listen() async {
    final id = ++_round;
    _open = true;
    _words = '';
    listening.value = true;
    void watch() {
      _watchdog?.cancel();
      _watchdog = Timer(const Duration(seconds: 60), () => _finish(id, 'stuck'));
    }

    watch();
    try {
      await ear.listen(
        use.value,
        words: (text, isFinal) {
          if (id != _round || !_open) return;
          if (text.trim().isNotEmpty) _words = text;
          onHeard(_joined);
          watch();
          _pause?.cancel();
          if (isFinal) {
            _finish(id, '');
          } else if (use.value != VoiceUse.dictate && _words.trim().isNotEmpty) {
            _pause = Timer(patience(_words), () => _finish(id, ''));
          }
        },
        ended: (error) {
          if (id != _round || !_open) return;
          // The final words can arrive just after "done".
          _late?.cancel();
          _late = Timer(gap, () => _finish(id, error));
        },
      );
    } catch (e) {
      await _finish(id, '$e');
    }
  }

  String get _joined => [_kept, _words.trim()].where((x) => x.isNotEmpty).join(' ');

  Future<void> _finish(int id, String error) async {
    if (id != _round || !_open) return;
    _open = false;
    _pause?.cancel();
    _late?.cancel();
    _watchdog?.cancel();
    listening.value = false;
    final said = _words.trim(), mode = use.value;
    try {
      await ear.stop();
    } catch (_) {}
    if (id != _round) return;
    if (error.contains('permission')) return stop('Allow the microphone for HES, then try again.');

    if (said.isEmpty) {
      _silent++;
      if (mode == VoiceUse.ask) return stop(error.contains('network') ? 'Speech needs internet on this phone right now.' : '');
      if (_silent >= maxSilentRounds) return stop('I stopped listening because it was quiet. Tap to talk again.');
    } else {
      _silent = 0;
      if (mode == VoiceUse.dictate) {
        _kept = _joined;
        _words = '';
      } else {
        if (mode == VoiceUse.ask) await stop();
        try {
          await onSend(said);
          if (mode == VoiceUse.ask) return;
          await quiet();
        } catch (_) {
          if (mode == VoiceUse.ask) return;
        }
      }
    }
    // A busy recogniser needs a moment longer each time.
    final wait = error.isEmpty || said.isNotEmpty ? gap : gap * (1 + _silent.clamp(1, 5));
    await Future.delayed(wait);
    if (id == _round && use.value == mode) await _listen();
  }

  void dispose() {
    _close();
    use.value = VoiceUse.off;
    unawaited(ear.stop().catchError((_) {}));
  }
}
