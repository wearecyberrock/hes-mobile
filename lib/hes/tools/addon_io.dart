import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../engine/addon_perms.dart';
import '../native/hes_native.dart';
import 'addon_fetch.dart';
import 'search_tools.dart';
import 'serp.dart';

/// The real phone behind [AddonIo]: the GPS, the OSM tile cache, the picture fetcher, YouTube (SerpApi, or the
/// keyless search when there is no key), the camera, the file picker, and the owner's approval dialog.
class PhoneAddonIo {
  PhoneAddonIo._();

  static Future<TileCache>? _tiles;
  static Future<TileCache> tiles() => _tiles ??= getApplicationSupportDirectory().then((d) => TileCache(Directory('${d.path}/osm_tiles')));

  static const maxFileBytes = 2 * 1024 * 1024;
  static const _textExt = {'txt', 'csv', 'json', 'md', 'tsv', 'xml', 'html', 'htm', 'ics', 'gpx', 'kml', 'geojson', 'log'};
  static const _mime = {
    'png': 'image/png', 'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'gif': 'image/gif', 'webp': 'image/webp', 'pdf': 'application/pdf',
    'txt': 'text/plain', 'csv': 'text/csv', 'json': 'application/json', 'md': 'text/markdown', 'tsv': 'text/tab-separated-values',
    'xml': 'application/xml', 'html': 'text/html', 'htm': 'text/html', 'ics': 'text/calendar', 'gpx': 'application/gpx+xml',
    'kml': 'application/vnd.google-earth.kml+xml', 'geojson': 'application/geo+json', 'mp3': 'audio/mpeg', 'wav': 'audio/wav', 'log': 'text/plain',
  };

  static Future<List<Map<String, dynamic>>> youtube(String q) async {
    if (await Serp.instance.ready) {
      final hits = await Serp.instance.search(q, engine: 'youtube', limit: 8);
      return [
        for (final h in hits)
          {
            'title': h.title,
            'url': h.url,
            'channel': h.extra['channel'],
            'views': h.extra['views'],
            'length': h.extra['length'],
            'published': h.extra['published'],
            'thumbnail': h.extra['thumbnail'],
            'snippet': h.snippet,
          },
      ];
    }
    final hits = await SearchTools.youtube(q, limit: 8);
    return [for (final v in hits) {'title': v.title, 'url': v.url, 'channel': v.channel, 'length': v.duration, 'thumbnail': v.thumb}];
  }

  static Future<bool?> consent(String name, String perm) => Get.dialog<bool>(
        AlertDialog(
          title: Text('$name asks for ${AddonPerms.labels[perm] ?? perm}'),
          content: Text('It wants ${AddonPerms.all[perm] ?? perm}.\n\n'
              '${perm == 'location' || perm == 'camera' || perm == 'files' ? 'Only this add-on gets it, only while it is open.' : const {'web_images', 'youtube', 'map_tiles'}.contains(perm) ? 'HES does the download and hands the add-on the result; the add-on itself stays off the internet.' : 'HES does it for the add-on; the add-on itself stays off the internet.'} '
              'Every use is logged and limited. You can turn it off any time in the add-on\'s settings (PERMISSIONS).'),
          actions: [
            TextButton(onPressed: () => Get.back(result: false), child: const Text('DENY')),
            FilledButton(onPressed: () => Get.back(result: true), child: const Text('ALLOW')),
          ],
        ),
        barrierDismissible: true,
      );

  static Future<({String dataUrl, int bytes})?> camera() async {
    final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1280, imageQuality: 75);
    if (x == null) return null;
    final b = await x.readAsBytes();
    return (dataUrl: AddonFetch.dataUrl('image/jpeg', b), bytes: b.length);
  }

  static Future<({String name, String type, int bytes, String dataUrl, String? text})?> pickFile(String accept) async {
    final want = accept.split(',').map((e) => e.trim().toLowerCase().replaceFirst('.', '')).where((e) => RegExp(r'^[a-z0-9]{1,8}$').hasMatch(e)).toList();
    final picked = want.isEmpty ? await FilePicker.pickFiles(type: FileType.any) : await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: want);
    if (picked.isEmpty) return null;
    final f = picked.single;
    List<int> bytes;
    try {
      bytes = await f.readAsBytes();
    } catch (_) {
      if (f.path == null) throw Exception('could not read that file');
      bytes = await File(f.path!).readAsBytes();
    }
    if (bytes.length > maxFileBytes) throw Exception('that file is ${(bytes.length / 1048576).toStringAsFixed(1)} MB; add-ons can take 2 MB');
    final ext = f.name.contains('.') ? f.name.split('.').last.toLowerCase() : '';
    final type = _mime[ext] ?? 'application/octet-stream';
    String? text;
    if (_textExt.contains(ext) && bytes.length <= 256 * 1024) {
      text = utf8.decode(bytes, allowMalformed: true);
    }
    return (name: f.name, type: type, bytes: bytes.length, dataUrl: AddonFetch.dataUrl(type, bytes), text: text);
  }

  static Future<Map<String, dynamic>> peer(String action, Map<String, dynamic> m) async {
    switch (action) {
      case 'peer_host':
        return HesNative.peerHost('${m['game'] ?? 'HES Game'}', code: '${m['code'] ?? ''}');
      case 'peer_scan':
        return HesNative.peerScan();
      case 'peer_join':
        return HesNative.peerJoin('${m['target'] ?? ''}', port: (m['port'] as num?)?.toInt() ?? 0);
      case 'peer_send':
        final data = m['data'] is Map ? (m['data'] as Map).cast<String, dynamic>() : {'data': m['data']};
        final ok = await HesNative.peerSend(data);
        return {'ok': ok};
      case 'peer_leave':
        await HesNative.peerLeave();
        return {'ok': true};
      default:
        return {'ok': false, 'error': 'Unknown peer action: $action'};
    }
  }

  static AddonIo build({Future<Map<String, dynamic>> Function(Map<String, dynamic> addon, String cap, Map<String, dynamic> m)? popup, Future<Map<String, dynamic>> Function(Map<String, dynamic> addon, String cap, Map<String, dynamic> m)? power}) => AddonIo(
        location: HesNative.currentLocation,
        tile: (z, x, y) async => (await tiles()).tile(z, x, y),
        image: (url, {allowHost}) => AddonFetch.image(url, allowHost: allowHost),
        youtube: youtube,
        open: (u) => launchUrl(u, mode: LaunchMode.externalApplication),
        camera: camera,
        pickFile: pickFile,
        consent: consent,
        peer: peer,
        popup: popup,
        power: power,
      );
}
