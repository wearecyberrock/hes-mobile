import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../links/hermes_link.dart';
import '../settings.dart';
import 'edge_tts.dart';

/// The Jarvis voice (from assimilis-jarvis.js): Edge `en-GB-RyanNeural`, rate -6%, pitch -3Hz.
/// Roamie: `en-US-AndrewMultilingualNeural`. Offline, it falls back to the phone's own
/// British-English voice at a matching rate and pitch.
class JarvisVoice {
  JarvisVoice._();
  static final JarvisVoice instance = JarvisVoice._();

  static const personas = {
    'jarvis': (voice: 'en-GB-RyanNeural', rate: -6, pitch: -3, locale: 'en-GB', name: 'A'),
    'roamie': (voice: 'en-US-AndrewMultilingualNeural', rate: 0, pitch: 0, locale: 'en-US', name: 'Roamie'),
  };

  /// Short acknowledgements spoken while the brain thinks (same list as the desktop Jarvis).
  static const beats = [
    'One sec.', 'On it.', 'Hang on.', 'Got it.', 'Okay.', 'Sure.', 'Right.', 'Alright.', 'Checking.',
    "Let's see.", 'Sure thing.', 'Coming up.', 'One moment.', 'Bear with.', 'Will do.', 'Roger.', 'Righto.',
  ];

  // Created on first use, so screens that never speak do not start audio engines.
  AudioPlayer? _player;
  FlutterTts? _tts;
  bool _used = false;
  final _cache = <String, Uint8List>{};
  bool _ttsReady = false;
  Completer<void>? _speaking;
  int _said = 0; // bumped by stop and by each new line, so an audio file that arrives late is not played

  /// Emits true while speaking (drives the arc-reactor animation).
  final speakingStream = StreamController<bool>.broadcast();

  Future<FlutterTts> _ensureTts(String locale, int rate, int pitch) async {
    final tts = _tts ??= FlutterTts();
    if (_ttsReady) return tts;
    await tts.setLanguage(locale);
    // Prefer a male en-GB voice if the phone has one.
    try {
      final voices = (await tts.getVoices as List?) ?? const [];
      final match = voices.cast<Map>().firstWhere(
            (v) =>
                '${v['locale']}'.toLowerCase().startsWith(locale.toLowerCase()) &&
                '${v['name']}'.toLowerCase().contains(RegExp(r'male|gbb|gbd|rjs|ryan')),
            orElse: () => const {},
          );
      if (match.isNotEmpty) {
        await tts.setVoice({'name': '${match['name']}', 'locale': '${match['locale']}'});
      }
    } catch (_) {}
    await tts.setSpeechRate(0.5 * (1 + rate / 100));
    await tts.setPitch((1 + pitch / 40).clamp(0.5, 2.0));
    await tts.awaitSpeakCompletion(true);
    _ttsReady = true;
    return tts;
  }

  String randomBeat() => beats[Random().nextInt(beats.length)];

  Future<void> stop() async {
    _said++;
    if (_used) {
      try {
        await _player?.stop();
        await _tts?.stop();
      } catch (_) {}
    }
    final s = _speaking;
    _speaking = null;
    if (s != null && !s.isCompleted) s.complete();
    speakingStream.add(false);
  }

  /// Says [text] with the phone's voice for [locale] ("es-ES"), for talking across languages. False when it has none.
  Future<bool> speakIn(String text, String locale) async {
    await stop();
    _used = true;
    final tts = _tts ??= FlutterTts();
    _ttsReady = false; // the core's own voice is set again next time
    if (await tts.isLanguageAvailable(locale) != true) return false;
    await tts.setLanguage(locale);
    await tts.setSpeechRate(0.45);
    await tts.setPitch(1);
    await tts.awaitSpeakCompletion(true);
    await tts.speak(text);
    return true;
  }

  final _rest = <String, DateTime>{};
  bool _rests(String voice) => _rest[voice]?.isAfter(DateTime.now()) ?? false;
  void _tire(String voice) => _rest[voice] = DateTime.now().add(const Duration(minutes: 3));

  /// [text] as sound: the core's own voice, else Edge. Null when only the phone's own voice is left ([phone]).
  /// A voice that did not answer rests for three minutes, so the next sentence does not wait for it again.
  Future<Uint8List?> synth(String text, {int louder = 0}) async {
    final clean = _speechText(text);
    if (clean.isEmpty) return null;
    final s = await AssimilisSettings.get();
    final p = personas[s.persona] ?? personas['jarvis']!;
    Uint8List keep(String key, Uint8List b) {
      if (_cache.length > 40) _cache.remove(_cache.keys.first);
      return _cache[key] = b;
    }

    // 1. The core's own voice from your Hermes (Fish JARVIS if the server has a key, else its Edge voice).
    if (s.blob('voice_source') != 'phone' && !_rests('core') && await HermesLink.instance.configured) {
      final key = 'core|$clean', had = _cache[key];
      if (had != null) return had;
      try {
        final bytes = await HermesLink.instance.speak(clean, persona: s.persona).timeout(const Duration(seconds: 9));
        if (bytes != null && bytes.isNotEmpty) return keep(key, bytes);
      } catch (_) {}
      _tire('core');
    }
    // 2. Edge Ryan straight from the phone.
    if (s.edgeVoice && !_rests('edge')) {
      final key = '${p.voice}|$louder|$clean', had = _cache[key];
      if (had != null) return had;
      try {
        return keep(key, await EdgeTts.synthesize(clean, voice: p.voice, ratePercent: p.rate, pitchHz: p.pitch, volumePercent: louder * 10, timeout: const Duration(seconds: 9)));
      } catch (_) {
        _tire('edge'); // offline, or Edge changed its handshake
      }
    }
    return null;
  }

  /// The phone's own voice, which works offline. Completes when it is finished.
  Future<void> phone(String text) async {
    final clean = _speechText(text);
    if (clean.isEmpty) return;
    _used = true;
    final s = await AssimilisSettings.get();
    final p = personas[s.persona] ?? personas['jarvis']!;
    try {
      await (await _ensureTts(p.locale, p.rate, p.pitch)).speak(clean);
    } catch (_) {
      _ttsReady = false;
    }
  }

  /// Speak and wait until finished.
  Future<void> speak(String text) async {
    if (_speechText(text).isEmpty) return;
    await stop();
    final me = _said;
    _used = true;
    speakingStream.add(true);
    try {
      final bytes = await synth(text);
      if (me != _said) return;
      bytes == null ? await phone(text) : await _play(bytes);
    } finally {
      if (me == _said) speakingStream.add(false);
    }
  }

  Future<void> _play(Uint8List bytes) async {
    final player = _player ??= AudioPlayer();
    _speaking = Completer<void>();
    final c = _speaking!;
    late StreamSubscription sub;
    sub = player.onPlayerComplete.listen((_) {
      if (!c.isCompleted) c.complete();
      sub.cancel();
    });
    try {
      await player.play(BytesSource(bytes, mimeType: 'audio/mpeg'));
      await c.future.timeout(const Duration(minutes: 2), onTimeout: () {});
    } finally {
      await sub.cancel();
    }
  }

  /// Same idea as the desktop's SpeechText filter: don't read out code, URLs or markdown.
  static String _speechText(String t) {
    var s = t.replaceAll(RegExp(r'```[\s\S]*?```'), ' (code on screen) ');
    s = s.replaceAll(RegExp(r'https?://\S+'), ' link ');
    s = s.replaceAll(RegExp(r'[*_#>`|]'), '');
    s = s.replaceAll(RegExp(r'\$\$[\s\S]*?\$\$'), ' (equation on screen) ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s.length > 1200 ? '${s.substring(0, 1200)}…' : s;
  }
}

