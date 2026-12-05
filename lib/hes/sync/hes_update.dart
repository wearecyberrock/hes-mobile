import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// One published HES build: GitHub release "build-N" with an arm64 APK.
class HesRelease {
  final int build; // the CI run number N
  final String tag;
  final String apkName;
  final String apkUrl;
  final int size;
  final String notes;
  final DateTime? at;
  const HesRelease({required this.build, required this.tag, required this.apkName, required this.apkUrl, this.size = 0, this.notes = '', this.at});

  /// The Android versionCode CI gives build N (see .github/workflows/build-apk.yml). Old builds were all 400.
  int get versionCode => HesUpdater.versionCodeFor(build);
  String get label => 'build $build';

  Map<String, dynamic> toJson() => {'build': build, 'tag': tag, 'apkName': apkName, 'apkUrl': apkUrl, 'size': size, 'notes': notes, 'at': at?.toIso8601String()};
}

/// What happened when the System tried to update itself.
enum UpdateStep { idle, checking, downloading, ready, needsPermission, newKey, installing, failed }

/// Self-update without the Play Store: read the newest GitHub release, download the APK into the app's own
/// folder, check it is signed by the same key as this install (or Android refuses to update in place), hand it
/// to the package installer. Player data stays: an in-place update keeps hes_state.json.
class HesUpdater {
  static const repo = 'wearecyberrock/hes-mobile';
  static const _ch = MethodChannel('com.aichat.ai_chat/model_import');
  static const codeBase = 1000;

  static int versionCodeFor(int build) => codeBase + build;

  /// "build-23" → 23. Anything else → 0 (never offered).
  static int buildOf(String tag) => int.tryParse(RegExp(r'^build-(\d+)$').firstMatch(tag.trim())?.group(1) ?? '') ?? 0;

  /// Pure: the newest usable release in a GitHub /releases list (drafts, pre-releases, foreign tags and
  /// releases without an APK are skipped).
  static HesRelease? pick(List<dynamic> releases) {
    HesRelease? best;
    for (final r in releases.whereType<Map>()) {
      if (r['draft'] == true || r['prerelease'] == true) continue;
      final tag = '${r['tag_name'] ?? ''}';
      final n = buildOf(tag);
      if (n <= 0) continue;
      final apks = (r['assets'] as List? ?? const []).whereType<Map>().where((a) => '${a['name']}'.endsWith('.apk')).toList();
      if (apks.isEmpty) continue;
      final a = apks.firstWhere((a) => '${a['name']}'.contains('arm64'), orElse: () => apks.first);
      final url = '${a['browser_download_url'] ?? ''}';
      if (!url.startsWith('https://github.com/$repo/releases/download/')) continue;
      final rel = HesRelease(
        build: n,
        tag: tag,
        apkName: '${a['name']}',
        apkUrl: url,
        size: (a['size'] as num?)?.toInt() ?? 0,
        notes: '${r['body'] ?? ''}',
        at: DateTime.tryParse('${r['published_at'] ?? ''}'),
      );
      if (best == null || rel.build > best.build) best = rel;
    }
    return best;
  }

  static bool isNewer(HesRelease r, int installedCode) => r.versionCode > installedCode;

  /// The installed versionCode (Flutter's build number).
  static Future<int> installedCode() async => int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;

  static Future<String> installedVersion() async {
    final p = await PackageInfo.fromPlatform();
    return '${p.version} (${p.buildNumber})';
  }

  static Future<HesRelease?> latest({http.Client? client}) async {
    final c = client ?? http.Client();
    try {
      final res = await c
          .get(Uri.parse('https://api.github.com/repos/$repo/releases?per_page=10'), headers: const {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw HttpException('GitHub answered ${res.statusCode}');
      return pick(jsonDecode(res.body) as List<dynamic>);
    } finally {
      if (client == null) c.close();
    }
  }

  static Future<Directory> _dir() async {
    final base = await getExternalStorageDirectory(); // = getExternalFilesDir(null): the FileProvider's "updates/" root
    if (base == null) throw const FileSystemException('No app storage');
    return Directory('${base.path}/updates')..createSync(recursive: true);
  }

  /// Downloads the APK (reuses a complete earlier download). [progress] gets 0..1.
  static Future<File> download(HesRelease r, {void Function(double)? progress, http.Client? client}) async {
    final dir = await _dir();
    final name = r.apkName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final f = File('${dir.path}/$name');
    if (await f.exists() && r.size > 0 && await f.length() == r.size) return f;
    for (final old in dir.listSync().whereType<File>()) {
      if (old.path != f.path) old.deleteSync();
    }
    final c = client ?? http.Client();
    final part = File('${f.path}.part');
    try {
      final res = await c.send(http.Request('GET', Uri.parse(r.apkUrl)));
      if (res.statusCode != 200) throw HttpException('Download answered ${res.statusCode}');
      final total = res.contentLength ?? r.size;
      final sink = part.openWrite();
      var got = 0;
      try {
        await for (final chunk in res.stream.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) progress?.call(got / total);
        }
      } finally {
        await sink.close();
      }
      if (r.size > 0 && got != r.size) throw HttpException('Download cut off ($got of ${r.size} bytes)');
      await part.rename(f.path);
      return f;
    } finally {
      if (await part.exists()) await part.delete();
      if (client == null) c.close();
    }
  }

  /// 'yes' when Android can update in place, 'no' when the APK has another signing key, 'unknown' otherwise.
  static Future<String> sameSigner(File apk) async {
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('apkSigner', {'path': apk.path});
      if (m?['package'] != null && m!['package'] != '' && m['package'] != 'com.assimilis.hes') return 'no';
      return '${m?['same'] ?? 'unknown'}';
    } catch (_) {
      return 'unknown';
    }
  }

  /// 'started' or 'needs_permission' (Android opened "Install unknown apps" for HES).
  static Future<String> install(File apk) async => await _ch.invokeMethod<String>('installApk', {'path': apk.path}) ?? 'started';

  static Future<bool> canInstall() async {
    try {
      return await _ch.invokeMethod<bool>('canInstallApks') ?? false;
    } catch (_) {
      return false;
    }
  }
}
