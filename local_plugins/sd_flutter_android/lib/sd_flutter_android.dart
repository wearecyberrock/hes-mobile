import 'dart:io';
import 'dart:typed_data';

/// HES does not bundle on-device Stable Diffusion. This keeps the PrivateLM API so the shared code compiles,
/// reports the real device memory (used to recommend local LLM sizes) and refuses image generation clearly.
class SdFlutterAndroid {
  static const unavailable = 'On-device image generation is not included in HES. Use a cloud or Assimilis model for images.';

  Future<String?> getPlatformVersion() async => Platform.operatingSystemVersion;

  static Future<String> detectGpuVendor() async => 'unknown';

  static int? _meminfoMb(String key) {
    try {
      for (final line in File('/proc/meminfo').readAsLinesSync()) {
        if (line.startsWith('$key:')) {
          final kb = int.parse(RegExp(r'(\d+)').firstMatch(line)!.group(1)!);
          return kb ~/ 1024;
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<int> getDeviceMemory() async => _meminfoMb('MemTotal') ?? 4096;

  static Future<int> getAvailableMemory() async => _meminfoMb('MemAvailable') ?? 0;

  static Future<dynamic> initModelRaw(String path, {bool useGpu = true}) async => unavailable;

  static Future<bool> initModel(String path, {bool useGpu = true}) async => false;

  static Future<Uint8List?> generateImage(
    String prompt, {
    int steps = 20,
    Function(int step, int total)? onProgress,
  }) async =>
      throw UnsupportedError(unavailable);

  static Future<void> unloadModel() async {}
}
