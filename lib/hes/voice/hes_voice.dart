import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import '../../assimilis/voice/jarvis_voice.dart';

/// The System's voice. Order: Fish Audio straight from the phone (if you saved a Fish key here) →
/// your Assimilis core voice (Fish JARVIS on the server) → Edge Ryan → the phone's own TTS.
class HesVoice {
  HesVoice._();
  static final HesVoice instance = HesVoice._();
  static const _secure = FlutterSecureStorage();
  static const defaultReference = 'e13fa398a7f445a685316a3de6089ce7'; // Assimilis JARVIS voice
  static const defaultModel = 's3-pro';

  final speaking = false.obs;
  late final _player = AudioPlayer();
  final _cache = <String, Uint8List>{};

  Future<({String key, String reference, String model})> fishConfig() async => (
        key: await _secure.read(key: 'hes_fish_key') ?? '',
        reference: await _secure.read(key: 'hes_fish_ref') ?? defaultReference,
        model: await _secure.read(key: 'hes_fish_model') ?? defaultModel,
      );

  Future<void> saveFish({required String key, String? reference, String? model}) async {
    await _secure.write(key: 'hes_fish_key', value: key.trim());
    if (reference != null && reference.trim().isNotEmpty) await _secure.write(key: 'hes_fish_ref', value: reference.trim());
    if (model != null && model.trim().isNotEmpty) await _secure.write(key: 'hes_fish_model', value: model.trim());
  }

  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
    await JarvisVoice.instance.stop();
    speaking.value = false;
  }

  Future<void> say(String text) async {
    final clean = text.replaceAll(RegExp(r'[\[\]*_#>`|]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) return;
    speaking.value = true;
    try {
      final fish = await fishConfig();
      if (fish.key.isNotEmpty) {
        try {
          final bytes = _cache[clean] ?? await _fish(clean, fish.key, fish.reference, fish.model);
          if (_cache.length > 60) _cache.remove(_cache.keys.first);
          _cache[clean] = bytes;
          await _play(bytes);
          return;
        } catch (_) {
          // Fall back to the Jarvis chain below.
        }
      }
      await JarvisVoice.instance.speak(clean);
    } finally {
      speaking.value = false;
    }
  }

  Future<Uint8List> _fish(String text, String key, String reference, String model) async {
    final r = await http
        .post(Uri.parse('https://api.fish.audio/v1/tts'),
            headers: {'Authorization': 'Bearer $key', 'Content-Type': 'application/json', 'model': model},
            body: jsonEncode({'text': text, 'reference_id': reference, 'format': 'mp3', 'normalize': true, 'latency': 'balanced'}))
        .timeout(const Duration(seconds: 25));
    if (r.statusCode >= 400 || r.bodyBytes.length < 200) throw Exception('Fish ${r.statusCode}');
    return r.bodyBytes;
  }

  Future<void> _play(Uint8List bytes) async {
    final done = Completer<void>();
    late StreamSubscription sub;
    sub = _player.onPlayerComplete.listen((_) {
      if (!done.isCompleted) done.complete();
      sub.cancel();
    });
    await _player.play(BytesSource(bytes, mimeType: 'audio/mpeg'));
    await done.future.timeout(const Duration(minutes: 2), onTimeout: () {});
  }
}
