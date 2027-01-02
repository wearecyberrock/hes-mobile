import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../assimilis/voice/jarvis_voice.dart';
import '../native/hes_native.dart';
import 'speech.dart';

/// The System's voice. Order: Fish Audio straight from the phone (if you saved a Fish key here) →
/// your Assimilis core voice (Fish JARVIS on the server) → Edge Ryan → the phone's own TTS.
class HesVoice {
  HesVoice._();
  static final HesVoice instance = HesVoice._();
  static const _secure = FlutterSecureStorage();
  static const defaultReference = 'e13fa398a7f445a685316a3de6089ce7'; // Assimilis JARVIS voice
  // The Fish models Assimilis uses (server/api/world_voice.py FISH_MODELS), best first. A model the key's plan does
  // not include answers 400 or 402, so the next one is tried, as the server does.
  static const models = ['drama-3', 's2.1-pro', 's2.1-pro-free'];
  static const defaultModel = 's2.1-pro-free';
  static const _retired = {'s3-pro'}; // an old default that Fish does not take: saved settings move to the default
  @visibleForTesting
  static http.Client client = http.Client();
  @visibleForTesting
  static String api = 'https://api.fish.audio';

  final speaking = false.obs;
  final queued = 0.obs;
  /// Why Fish Audio did not speak last time (empty when it did). Shown under the voice settings.
  final fishError = ''.obs;
  AudioPlayer? _player;
  final _cache = <String, Uint8List>{};
  final _queue = <_SpeechItem>[];
  /// How loud to speak: decibels on top, and the media volume to speak at (null = as it stands). Set by HesController.
  static int Function()? gain;
  static Future<Future<void> Function()?> Function()? raise;

  bool _draining = false;
  int _generation = 0;
  Completer<void> _hushed = Completer<void>(); // completes when stop is pressed: a line cut off never holds up the next

  /// For tests: replaces actual audio synthesis/playback while exercising the FIFO queue.
  @visibleForTesting
  static Future<void> Function(String text)? speakerOverride;

  Future<({String key, String reference, String model})> fishConfig() async => (
        key: await _secure.read(key: 'hes_fish_key') ?? '',
        reference: await _secure.read(key: 'hes_fish_ref') ?? defaultReference,
        model: _model(await _secure.read(key: 'hes_fish_model')),
      );

  static String _model(String? saved) {
    final m = (saved ?? '').trim();
    return m.isEmpty || _retired.contains(m) ? defaultModel : m;
  }

  /// The models to try, in order: the chosen one, then (for one of Assimilis's) the cheaper ones after it, as the
  /// server's _fish_model_chain does; a custom model falls back to all of them.
  @visibleForTesting
  static List<String> modelChain(String preferred) {
    final m = _model(preferred);
    final i = models.indexOf(m);
    return i >= 0 ? models.sublist(i) : [m, ...models];
  }

  Future<void> saveFish({required String key, String? reference, String? model}) async {
    await _secure.write(key: 'hes_fish_key', value: key.trim());
    if (reference != null && reference.trim().isNotEmpty) await _secure.write(key: 'hes_fish_ref', value: reference.trim());
    if (model != null && model.trim().isNotEmpty) await _secure.write(key: 'hes_fish_model', value: model.trim());
    _fishRests = DateTime(2000);
    _cache.clear();
  }

  /// Clears every queued line and stops the voice speaking right now.
  Future<void> stop() async {
    _generation++;
    for (final item in _queue) {
      if (!item.done.isCompleted) item.done.complete();
    }
    _queue.clear();
    _now?.grow();
    queued.value = 0;
    final cut = _hushed;
    _hushed = Completer<void>();
    if (!cut.isCompleted) cut.complete();
    try {
      await _player?.stop();
    } catch (_) {}
    if (speakerOverride == null) {
      try {
        await JarvisVoice.instance.stop();
      } catch (_) {}
    }
    speaking.value = false;
  }

  /// Speaks [text] in FIFO order so a new output never cuts off the previous one.
  /// Pass [interrupt] true to stop the current line immediately (e.g. user barge-in), or [urgent] true to speak next.
  /// The same words already being said or waiting are not said a second time.
  Future<void> say(String text, {bool interrupt = false, bool urgent = false}) async {
    final clean = Speech.clean(text);
    if (clean.isEmpty) return;
    if (interrupt) await stop();
    final twin = [?_now, ..._queue].where((x) => x.whole == clean).firstOrNull;
    if (twin != null) return twin.done.future;
    final item = _SpeechItem(clean, speakerOverride != null ? [clean] : Speech.parts(clean));
    _add(item, urgent: urgent);
    return item.done.future;
  }

  /// An answer that is still being written: add its sentences as they come, then close it.
  LiveSpeech begin() {
    final item = _SpeechItem('', [])..open = true;
    return LiveSpeech._(this, item);
  }

  void _add(_SpeechItem item, {bool urgent = false}) {
    if (urgent) {
      _queue.insert(0, item);
    } else {
      // Cap backlog at 12 items so rapid background bursts never stall for minutes.
      if (_queue.length >= 12) {
        final dropped = _queue.removeAt(0);
        if (!dropped.done.isCompleted) dropped.done.complete();
      }
      _queue.add(item);
    }
    queued.value = _queue.length;
    if (_draining && identical(_queue.first, item)) _prime(item, 0);
    unawaited(_drain());
  }

  _SpeechItem? _now;

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    final back = speakerOverride == null ? await raise?.call().catchError((_) => null) : null;
    try {
      while (_queue.isNotEmpty) {
        final gen = _generation;
        final item = _now = _queue.removeAt(0);
        queued.value = _queue.length;
        speaking.value = true;
        try {
          await Future.any([_speakItem(item, gen), _hushed.future]);
        } catch (e) {
          debugPrint('[HES voice] speak error: $e');
        } finally {
          if (!item.done.isCompleted) item.done.complete();
          item.open = false;
        }
      }
    } finally {
      _now = null;
      _draining = false;
      unawaited(back?.call().catchError((_) {}));
      speaking.value = false;
      queued.value = _queue.length;
    }
  }

  /// Says the pieces of [item] one after the other, and makes the sound of the next one while this one plays.
  Future<void> _speakItem(_SpeechItem item, int gen) async {
    for (var i = 0; gen == _generation; i++) {
      while (i >= item.parts.length) {
        if (!item.open) return;
        await (item.grew = Completer<void>()).future;
        if (gen != _generation) return;
      }
      final text = item.parts[i], override = speakerOverride;
      if (override != null) {
        await override(text);
        continue;
      }
      final bytes = await _prime(item, i);
      if (gen != _generation) return;
      if (i + 1 < item.parts.length) {
        unawaited(_prime(item, i + 1));
      } else if (!item.open && _queue.isNotEmpty) {
        unawaited(_prime(_queue.first, 0));
      }
      try {
        bytes == null ? await JarvisVoice.instance.phone(text) : await _play(bytes);
      } catch (e) {
        debugPrint('[HES voice] could not play: $e'); // the rest is still said
      }
    }
  }

  Future<Uint8List?> _prime(_SpeechItem item, int i) => i >= item.parts.length || speakerOverride != null ? Future.value() : item.audio[i] ??= _sound(item.parts[i]).catchError((_) => null);

  DateTime _fishRests = DateTime(2000);

  /// [text] as sound in the best voice there is; null = the phone's own voice has to say it.
  Future<Uint8List?> _sound(String text) async {
    final db = gain?.call() ?? 0, key = '$db|$text', had = _cache[key];
    if (had != null) return had;
    final fish = await fishConfig();
    if (fish.key.isNotEmpty && DateTime.now().isAfter(_fishRests)) {
      try {
        final bytes = await fishSpeech(text, fish.key, fish.reference, fish.model, db: db).timeout(const Duration(seconds: 12), onTimeout: () => throw Exception('Fish Audio did not answer in time'));
        fishError.value = '';
        if (_cache.length > 60) _cache.remove(_cache.keys.first);
        return _cache[key] = bytes;
      } catch (e) {
        _fishRests = DateTime.now().add(const Duration(minutes: 3)); // the next sentences do not wait for it again
        fishError.value = '$e'.replaceFirst('Exception: ', '');
        debugPrint('[HES voice] Fish Audio failed, using the backup voice: $e');
      }
    }
    return JarvisVoice.instance.synth(text, louder: db);
  }

  /// MP3 of [text] in the Fish voice [reference]. Throws a message that says what to fix.
  @visibleForTesting
  Future<Uint8List> fishSpeech(String text, String key, String reference, String model, {String format = 'mp3', int db = 0}) async {
    final body = jsonEncode({
      'text': text,
      'reference_id': reference,
      'format': format,
      if (format == 'mp3') 'mp3_bitrate': 128,
      if (format == 'pcm') 'sample_rate': voiceNoteRate,
      'normalize': true,
      'latency': 'balanced',
      if (db != 0) 'prosody': {'speed': 1, 'volume': db},
    });
    var why = '';
    for (final m in modelChain(model)) {
      final http.Response r;
      try {
        r = await client
            .post(Uri.parse('$api/v1/tts'),
                headers: {'Authorization': 'Bearer $key', 'Content-Type': 'application/json', 'Accept': format == 'mp3' ? 'audio/mpeg' : '*/*', 'model': m}, body: body)
            .timeout(const Duration(seconds: 25));
      } on TimeoutException {
        throw Exception('Fish Audio did not answer in time');
      } catch (e) {
        throw Exception('Could not reach Fish Audio ($e)');
      }
      if (r.statusCode < 400 && r.bodyBytes.length >= 200) {
        if (m != _model(model)) await _secure.write(key: 'hes_fish_model', value: m); // remember the one that works
        return r.bodyBytes;
      }
      final detail = utf8.decode(r.bodyBytes, allowMalformed: true).trim();
      why = 'HTTP ${r.statusCode}${detail.isEmpty ? '' : ': ${detail.length > 120 ? detail.substring(0, 120) : detail}'}';
      if (r.statusCode == 401 || r.statusCode == 403) throw Exception('Fish Audio refused the API key ($why). Check the key in System → Brain → Fish Audio voice');
      if (r.statusCode == 400 || r.statusCode == 402 || r.statusCode == 404) continue; // that model is not on this plan: try the next
      throw Exception('Fish Audio failed ($why)');
    }
    throw Exception('Fish Audio refused every model (${modelChain(model).join(', ')}; last $why). Check the voice reference id and your Fish plan');
  }

  /// 24 kHz: a rate both Fish raw PCM (8k/16k/24k/32k/44.1k) and Android's Opus encoder (8k/12k/16k/24k/48k) accept.
  static const voiceNoteRate = 24000;

  /// [text] in the owner's Fish voice as an Ogg/Opus voice note (what WhatsApp plays as a voice message).
  /// Fish gives raw 24 kHz PCM; the phone's own Opus encoder packs it (HesMedia.kt). Throws what to fix.
  Future<File> voiceNote(String text) async {
    final clean = text.replaceAll(RegExp(r'[\[\]*_#>`|]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) throw Exception('What should the voice note say?');
    final fish = await fishConfig();
    if (fish.key.isEmpty) throw Exception('Voice notes use your Fish Audio voice: save your Fish key in System → Brain & Voice first');
    final pcm = await fishSpeech(clean, fish.key, fish.reference, fish.model, format: 'pcm');
    final dir = Directory('${(await getTemporaryDirectory()).path}/hes_media');
    await dir.create(recursive: true);
    // Old notes are not needed once sent.
    for (final f in dir.listSync().whereType<File>()) {
      if (DateTime.now().difference(f.statSync().modified).inHours > 24) f.deleteSync();
    }
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final raw = File('${dir.path}/voice-$stamp.pcm');
    await raw.writeAsBytes(pcm, flush: true);
    final out = File('${dir.path}/HES-voice-$stamp.opus');
    final err = await HesNative.encodeVoiceNote(raw.path, out.path, rate: voiceNoteRate);
    try {
      await raw.delete();
    } catch (_) {}
    if (err != null) throw Exception(err);
    if (!await out.exists() || await out.length() < 200) throw Exception('The voice note came out empty');
    return out;
  }

  /// Speaks a test line with Fish Audio only. Returns what happened, for the settings screen.
  Future<String> testFish() async {
    final fish = await fishConfig();
    if (fish.key.isEmpty) return 'No Fish Audio key saved on this phone yet.';
    try {
      final bytes = await fishSpeech('System online. Voice check complete.', fish.key, fish.reference, fish.model);
      fishError.value = '';
      speaking.value = true;
      try {
        await _play(bytes);
      } finally {
        speaking.value = false;
      }
      return 'Fish Audio works (${(await fishConfig()).model}).';
    } catch (e) {
      fishError.value = '$e'.replaceFirst('Exception: ', '');
      return fishError.value;
    }
  }

  Future<void> _play(Uint8List bytes) async {
    final player = _player ??= AudioPlayer();
    final done = Completer<void>();
    late StreamSubscription sub;
    sub = player.onPlayerComplete.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    try {
      await player.play(BytesSource(bytes, mimeType: 'audio/mpeg'));
      // The player says when it is done. If that word never comes, go on after the longest this can take.
      await done.future.timeout(Duration(seconds: 4 + bytes.length ~/ 4000), onTimeout: () {});
    } finally {
      await sub.cancel();
    }
  }
}

class _SpeechItem {
  final String whole;
  final List<String> parts;
  final audio = <int, Future<Uint8List?>>{};
  final Completer<void> done = Completer<void>();

  /// More may come.
  bool open = false;
  Completer<void>? grew;
  _SpeechItem(this.whole, this.parts);

  void grow() {
    final g = grew;
    grew = null;
    if (g != null && !g.isCompleted) g.complete();
  }
}

/// One answer being said while it is written.
class LiveSpeech {
  final HesVoice _voice;
  final _SpeechItem _item;
  bool _queued = false;
  LiveSpeech._(this._voice, this._item);

  bool get started => _queued;

  void add(String text) {
    final clean = Speech.clean(text);
    if (clean.isEmpty || !_item.open || _item.done.isCompleted) return;
    _item.parts.addAll(Speech.parts(clean));
    if (!_queued) {
      _queued = true;
      _voice._add(_item);
    } else if (identical(_voice._now, _item)) {
      unawaited(_voice._prime(_item, _item.parts.length - 1));
    }
    _item.grow();
  }

  void close() {
    _item.open = false;
    _item.grow();
    if (!_queued && !_item.done.isCompleted) _item.done.complete();
  }
}
