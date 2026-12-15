import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../assimilis/links/shared_providers.dart';
import '../../services/local_image_service.dart';

/// Unified HES image generation pipeline:
/// 1. Cloud API (OpenAI DALL-E / gpt-image-1 or Gemini Imagen when configured & online)
/// 2. On-device Stable Diffusion (`LocalImageService` when an SD model is loaded)
/// 3. Guaranteed Offline Graphic Forge (pure Dart `package:image` cyberpunk/Manhwa poster PNG)
///
/// Every output is saved into `cache/hes_media/` so Android FileProvider can share it cleanly
/// to Instagram, TikTok, YouTube, or WhatsApp in the same Core turn.
class ImageGenerator {
  ImageGenerator._();

  static Future<Directory> _mediaDir() async {
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}/hes_media');
    await dir.create(recursive: true);
    return dir;
  }

  static Future<({bool ok, String path, String source, String note})> generate(
    String prompt, {
    String style = 'manhwa',
    void Function(String status)? onStatus,
  }) async {
    final clean = prompt.trim();
    if (clean.isEmpty) {
      return (ok: false, path: '', source: 'none', note: 'Give a prompt describing what image to create.');
    }

    final dir = await _mediaDir();
    final outFile = File('${dir.path}/hes_gen_${DateTime.now().millisecondsSinceEpoch}.png');

    // Tier 1: Cloud API (OpenAI if key configured)
    try {
      final providers = await SharedProviders.load();
      final openaiKey = (providers['openai']?['key'] ?? '').trim();
      if (openaiKey.isNotEmpty) {
        onStatus?.call('Generating image via OpenAI…');
        final res = await http
            .post(
              Uri.parse('https://api.openai.com/v1/images/generations'),
              headers: {
                'Authorization': 'Bearer $openaiKey',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'model': 'gpt-image-1',
                'prompt': clean,
                'size': '1024x1024',
              }),
            )
            .timeout(const Duration(seconds: 45));
        if (res.statusCode == 200) {
          final j = jsonDecode(res.body) as Map;
          final data = (j['data'] as List?)?.firstOrNull;
          if (data is Map) {
            final b64 = data['b64_json'] as String?;
            final url = data['url'] as String?;
            Uint8List? bytes;
            if (b64 != null && b64.isNotEmpty) {
              bytes = base64Decode(b64);
            } else if (url != null && url.startsWith('http')) {
              final dl = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 25));
              if (dl.statusCode == 200) bytes = dl.bodyBytes;
            }
            if (bytes != null && bytes.isNotEmpty) {
              await outFile.writeAsBytes(bytes, flush: true);
              return (ok: true, path: outFile.path, source: 'openai', note: 'Generated via OpenAI.');
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[ImageGenerator] Cloud tier skipped: $e');
    }

    // Tier 2: On-device Stable Diffusion (`LocalImageService`)
    try {
      if (Get.isRegistered<LocalImageService>()) {
        final sd = Get.find<LocalImageService>();
        if (sd.isModelLoaded.value && !sd.isGenerating.value) {
          onStatus?.call('Generating image offline with local Stable Diffusion…');
          final pngBytes = await sd.generateImage(
            prompt: clean,
            onProgress: (step, total) => onStatus?.call('Local SD step $step/$total…'),
          );
          if (pngBytes != null && pngBytes.isNotEmpty) {
            await outFile.writeAsBytes(pngBytes, flush: true);
            return (ok: true, path: outFile.path, source: 'local_sd', note: 'Generated offline on-device with Stable Diffusion.');
          }
        }
      }
    } catch (e) {
      debugPrint('[ImageGenerator] Local SD tier skipped: $e');
    }

    // Tier 3: Guaranteed Offline Graphic Forge (works 100% offline with zero keys/weights)
    try {
      onStatus?.call('Forging offline Manhwa / Cyberpunk graphic…');
      final bytes = forgeOfflinePoster(clean, style: style);
      await outFile.writeAsBytes(bytes, flush: true);
      return (
        ok: true,
        path: outFile.path,
        source: 'offline_forge',
        note: 'Generated offline via HES Graphic Forge (add an OpenAI key or local SD model for photorealistic synthesis).',
      );
    } catch (e) {
      return (ok: false, path: '', source: 'error', note: 'Image generation failed: $e');
    }
  }

  /// Pure-Dart offline poster/graphic generator using `package:image`. Deterministic & fast.
  static Uint8List forgeOfflinePoster(String prompt, {String style = 'manhwa'}) {
    const w = 768;
    const h = 768;
    final canvas = img.Image(width: w, height: h);
    final seed = prompt.codeUnits.fold<int>(17, (a, b) => (a * 31 + b) & 0x7fffffff);
    final rng = math.Random(seed);

    final isGold = style.toLowerCase().contains('gold') || prompt.toLowerCase().contains('gold');
    final isRed = style.toLowerCase().contains('red') || prompt.toLowerCase().contains('boss');
    final accent = isRed
        ? img.ColorRgba8(248, 113, 113, 255)
        : isGold
            ? img.ColorRgba8(251, 191, 36, 255)
            : img.ColorRgba8(56, 189, 248, 255);
    final accentDim = isRed
        ? img.ColorRgba8(120, 30, 40, 255)
        : isGold
            ? img.ColorRgba8(120, 88, 20, 255)
            : img.ColorRgba8(14, 72, 115, 255);

    // Vertical deep-space gradient
    for (var y = 0; y < h; y++) {
      final t = y / h;
      final r = (7 + t * 14).round();
      final g = (10 + t * 20).round();
      final b = (20 + t * 32).round();
      img.drawLine(canvas, x1: 0, y1: y, x2: w - 1, y2: y, color: img.ColorRgba8(r, g, b, 255));
    }

    // Perspective / HUD grid lines
    for (var x = 48; x < w; x += 48) {
      img.drawLine(canvas, x1: x, y1: 0, x2: x, y2: h - 1, color: img.ColorRgba8(20, 36, 56, 255));
    }
    for (var y = 48; y < h; y += 48) {
      img.drawLine(canvas, x1: 0, y1: y, x2: w - 1, y2: y, color: img.ColorRgba8(20, 36, 56, 255));
    }

    // Concentric holographic core rings
    const cx = w ~/ 2;
    const cy = 320;
    for (final radius in const [210, 175, 130, 85, 42]) {
      img.drawCircle(canvas, x: cx, y: cy, radius: radius, color: radius == 175 || radius == 85 ? accent : accentDim);
    }
    for (var i = 0; i < 24; i++) {
      final a = (i / 24.0) * math.pi * 2;
      final x1 = (cx + math.cos(a) * 140).round();
      final y1 = (cy + math.sin(a) * 140).round();
      final x2 = (cx + math.cos(a) * 205).round();
      final y2 = (cy + math.sin(a) * 205).round();
      img.drawLine(canvas, x1: x1, y1: y1, x2: x2, y2: y2, color: i % 3 == 0 ? accent : accentDim);
    }

    // Subtle energy particles
    for (var i = 0; i < 60; i++) {
      final px = rng.nextInt(w - 40) + 20;
      final py = rng.nextInt(h - 40) + 20;
      img.fillCircle(canvas, x: px, y: py, radius: rng.nextInt(3) + 1, color: i % 4 == 0 ? accent : accentDim);
    }

    // Manhwa outer border & corner brackets
    img.drawRect(canvas, x1: 24, y1: 24, x2: w - 25, y2: h - 25, color: accent, thickness: 3);
    img.drawRect(canvas, x1: 36, y1: 36, x2: w - 37, y2: h - 37, color: accentDim, thickness: 1);

    // Text banner box at bottom
    img.fillRect(canvas, x1: 48, y1: 556, x2: w - 48, y2: h - 54, color: img.ColorRgba8(10, 15, 26, 235));
    img.drawRect(canvas, x1: 48, y1: 556, x2: w - 48, y2: h - 54, color: accent, thickness: 2);

    img.drawString(canvas, '[ HES // VISUAL FORGE ]', font: img.arial24, x: 70, y: 572, color: accent);

    // Wrap prompt text cleanly (ASCII-safe for built-in bitmap font)
    final safe = prompt.replaceAll(RegExp(r'[^\x20-\x7E]'), ' ').trim();
    final lines = _wrap(safe.isEmpty ? 'SYSTEM VISUALIZATION' : safe.toUpperCase(), 38).take(3).toList();
    var ty = 612;
    for (final line in lines) {
      img.drawString(canvas, line, font: img.arial24, x: 70, y: ty, color: img.ColorRgba8(230, 237, 243, 255));
      ty += 32;
    }

    return Uint8List.fromList(img.encodePng(canvas));
  }

  static List<String> _wrap(String text, int width) {
    final words = text.split(RegExp(r'\s+'));
    final lines = <String>[];
    var cur = '';
    for (final w in words) {
      if (cur.isEmpty) {
        cur = w;
      } else if (cur.length + 1 + w.length <= width) {
        cur = '$cur $w';
      } else {
        lines.add(cur);
        cur = w;
      }
    }
    if (cur.isNotEmpty) lines.add(cur);
    return lines;
  }
}
