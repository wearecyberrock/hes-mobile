import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connectors.dart';

/// One row of the "Post queue" Sheet.
class PostRow {
  /// The sheet row number (1 = the header row).
  final int row;
  final Map<String, String> cells;
  PostRow(this.row, this.cells);

  String operator [](String k) => cells[k] ?? '';
  String get file => this['file'];
  String get status => this['status'].trim().toLowerCase();
  String get lock => this['lock'].trim();
  String get links => this['posted_links'];

  /// The platforms asked for (youtube, tiktok, instagram), normalised.
  List<String> get platforms => PostQueue.platformsOf(this['platforms']);

  /// The platforms still to post (no link or "posted" note for them yet).
  List<String> get remaining => platforms.where((p) => !PostQueue.linkFor(links, p)).toList();

  DateTime? get postAt => PostQueue.parseWhen(this['post_at']);
}

/// The single posting queue: the Drive folder "Agentsar Posts" (the owner uploads finished videos and images there by
/// hand) and the Google Sheet "Post queue" in it, one row per post. Assimilis on the laptop posts first through the
/// platforms' websites; HES on the phone is the backup (share intent + accessibility, no business accounts): it takes
/// rows Assimilis marked "failed: web", and ready rows that are overdue by [grace] (the laptop is off).
/// Whoever posts first writes "posted" and the link, so a post never goes out twice; a row is locked while posting.
class PostQueue {
  PostQueue({Composio? composio}) : composio = composio ?? Composio.instance;
  final Composio composio;

  static const folderName = 'Agentsar Posts';
  static const sheetName = 'Post queue';
  static const headers = [
    'file', 'platforms', 'youtube_title', 'youtube_description', 'tiktok_caption', 'instagram_caption', 'hashtags', //
    'post_at', 'status', 'posted_links', 'notes', 'lock',
  ];
  static const statuses = ['draft', 'ready', 'posting', 'posted', 'failed'];

  /// A lock older than this is stale (the poster died mid-way).
  static const lockTtl = Duration(minutes: 30);

  /// HES leaves "ready" rows to the laptop for this long after their time, then posts them itself.
  static Duration grace = const Duration(minutes: 60);

  /// The poster name HES writes into locks and links.
  static const me = 'phone';

  static const _kSheetId = 'hes_post_queue_sheet';

  // ── Pure parts (tested) ───────────────────────────────────────

  static String _norm(String h) => h.toLowerCase().trim().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');

  /// Header cell → our key. Accepts the words people actually type ("YouTube title", "Post date/time", "Links").
  static String? keyOf(String header) {
    final h = _norm(header);
    if (headers.contains(h)) return h;
    const alias = {
      'file_name': 'file', 'filename': 'file', 'drive_link': 'file', 'video': 'file', 'media': 'file',
      'platform': 'platforms', 'where': 'platforms',
      'yt_title': 'youtube_title', 'title': 'youtube_title',
      'yt_description': 'youtube_description', 'description': 'youtube_description',
      'tiktok': 'tiktok_caption', 'tt_caption': 'tiktok_caption',
      'instagram': 'instagram_caption', 'ig_caption': 'instagram_caption', 'insta_caption': 'instagram_caption',
      'tags': 'hashtags', 'post_date': 'post_at', 'post_date_time': 'post_at', 'post_time': 'post_at', 'when': 'post_at', 'date': 'post_at',
      'links': 'posted_links', 'post_links': 'posted_links', 'url': 'posted_links', 'note': 'notes', 'error': 'notes',
      'locked': 'lock', 'locked_by': 'lock',
    };
    return alias[h];
  }

  /// Rows from the Sheet's values (first row = headers). Empty rows are skipped.
  static ({Map<String, int> columns, List<PostRow> rows}) parse(List<List<Object?>> values) {
    if (values.isEmpty) return (columns: const {}, rows: const []);
    final cols = <String, int>{};
    for (var i = 0; i < values.first.length; i++) {
      final k = keyOf('${values.first[i] ?? ''}');
      if (k != null) cols.putIfAbsent(k, () => i);
    }
    final rows = <PostRow>[];
    for (var r = 1; r < values.length; r++) {
      final line = values[r];
      final cells = <String, String>{
        for (final c in cols.entries) c.key: c.value < line.length ? '${line[c.value] ?? ''}'.trim() : '',
      };
      if (cells.values.every((v) => v.isEmpty)) continue;
      rows.add(PostRow(r + 1, cells));
    }
    return (columns: cols, rows: rows);
  }

  static List<String> platformsOf(String raw) {
    final out = <String>[];
    for (final p in raw.toLowerCase().split(RegExp(r'[,;/+&\s]+'))) {
      final n = switch (p.trim()) {
        'youtube' || 'yt' || 'shorts' || 'youtube_shorts' => 'youtube',
        'tiktok' || 'tt' || 'tik' => 'tiktok',
        'instagram' || 'ig' || 'insta' || 'reels' || 'reel' => 'instagram',
        _ => '',
      };
      if (n.isNotEmpty && !out.contains(n)) out.add(n);
    }
    return out;
  }

  /// "2026-12-14 18:00", "2026-12-14T18:00", "14/12/2026 18:00", or a Sheets serial number. Local time.
  static DateTime? parseWhen(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    final n = double.tryParse(t);
    if (n != null && n > 20000 && n < 80000) {
      return DateTime(1899, 12, 30).add(Duration(milliseconds: (n * 86400000).round()));
    }
    final iso = DateTime.tryParse(t.replaceFirst(' ', 'T'));
    if (iso != null) return iso;
    final m = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})(?:[ T](\d{1,2}):(\d{2}))?').firstMatch(t);
    if (m != null) {
      return DateTime(int.parse(m.group(3)!), int.parse(m.group(2)!), int.parse(m.group(1)!), int.parse(m.group(4) ?? '0'), int.parse(m.group(5) ?? '0'));
    }
    return null;
  }

  static String lockValue(String who, DateTime now) => '$who ${now.toUtc().toIso8601String()}';

  /// Locked by another poster, and not stale.
  static bool lockedByOther(String lock, String who, DateTime now) {
    if (lock.isEmpty) return false;
    final parts = lock.split(' ');
    if (parts.first == who) return false;
    final at = parts.length > 1 ? DateTime.tryParse(parts[1]) : null;
    return at == null || now.difference(at) < lockTtl;
  }

  /// Rows the phone should post now, oldest first.
  static List<PostRow> dueForPhone(List<PostRow> rows, DateTime now, {Duration? graceTime}) {
    final g = graceTime ?? grace;
    bool due(PostRow r) {
      if (r.remaining.isEmpty || r.file.isEmpty) return false;
      if (lockedByOther(r.lock, me, now)) return false;
      final s = r.status;
      if (s.startsWith('failed') && s.contains('web')) return true; // the laptop tried and handed it over
      if (s != 'ready') return false;
      final at = r.postAt;
      return at == null ? false : !now.isBefore(at.add(g));
    }

    return rows.where(due).toList()..sort((a, b) => (a.postAt ?? now).compareTo(b.postAt ?? now));
  }

  /// The caption for [platform]: its own column (YouTube: title + description), then the hashtags.
  static ({String title, String caption}) captionFor(PostRow r, String platform) {
    final tags = r['hashtags'].trim();
    String withTags(String s) => [s.trim(), if (tags.isNotEmpty && !s.contains(tags)) tags].where((x) => x.isNotEmpty).join('\n\n');
    return switch (platform) {
      'youtube' => (title: r['youtube_title'], caption: withTags(r['youtube_description'])),
      'tiktok' => (title: '', caption: withTags(r['tiktok_caption'].isEmpty ? r['instagram_caption'] : r['tiktok_caption'])),
      _ => (title: '', caption: withTags(r['instagram_caption'].isEmpty ? r['tiktok_caption'] : r['instagram_caption'])),
    };
  }

  /// "youtube: https://… ; tiktok: posted (phone) 2026-12-14 18:02".
  static bool linkFor(String links, String platform) => RegExp('(^|[;\\n])\\s*$platform\\s*:', caseSensitive: false).hasMatch(links);

  static String addLink(String links, String platform, String value) {
    final l = links.trim();
    return l.isEmpty ? '$platform: $value' : '$l; $platform: $value';
  }

  /// A Drive file id from a Drive link (…/file/d/<id>/…, ?id=<id>), or null for a plain file name.
  static String? driveId(String file) {
    final m = RegExp(r'/d/([A-Za-z0-9_-]{10,})').firstMatch(file) ?? RegExp(r'[?&]id=([A-Za-z0-9_-]{10,})').firstMatch(file);
    return m?.group(1);
  }

  /// Column number (0-based) → A1 letters.
  static String col(int i) {
    var n = i + 1, s = '';
    while (n > 0) {
      final r = (n - 1) % 26;
      s = String.fromCharCode(65 + r) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  /// Composio wraps answers differently per tool (and sometimes as a JSON string): find the first list of rows.
  static List<List<Object?>> valuesFrom(Object? data) {
    Object? d = data;
    if (d is String) {
      try {
        d = jsonDecode(d);
      } catch (_) {
        return const [];
      }
    }
    if (d is Map) {
      if (d['values'] is List) return (d['values'] as List).whereType<List>().map((r) => r.cast<Object?>()).toList();
      for (final k in ['valueRanges', 'value_ranges', 'data', 'response_data', 'result']) {
        final v = d[k];
        if (v is List && v.isNotEmpty) return valuesFrom(v.first);
        if (v is Map || v is String) {
          final got = valuesFrom(v);
          if (got.isNotEmpty) return got;
        }
      }
    }
    if (d is List && d.isNotEmpty && d.first is List) return d.whereType<List>().map((r) => r.cast<Object?>()).toList();
    return const [];
  }

  /// The first object with an id among files/spreadsheets in a Composio answer.
  static List<Map<String, dynamic>> filesFrom(Object? data) {
    Object? d = data;
    if (d is String) {
      try {
        d = jsonDecode(d);
      } catch (_) {
        return const [];
      }
    }
    if (d is List) return d.whereType<Map>().map((m) => m.cast<String, dynamic>()).where((m) => m['id'] != null || m['spreadsheet_id'] != null || m['spreadsheetId'] != null).toList();
    if (d is Map) {
      for (final k in ['files', 'spreadsheets', 'items', 'results', 'data', 'response_data']) {
        final got = filesFrom(d[k]);
        if (got.isNotEmpty) return got;
      }
    }
    return const [];
  }

  /// Where a Composio download put the bytes: a URL to fetch, or base64 content.
  static ({String? url, String? base64, String name}) downloadFrom(Object? data) {
    Object? d = data;
    if (d is String) {
      try {
        d = jsonDecode(d);
      } catch (_) {
        return d.toString().startsWith('http') ? (url: d.toString(), base64: null, name: '') : (url: null, base64: null, name: '');
      }
    }
    if (d is Map) {
      final inner = d['downloaded_file_content'] ?? d['file'] ?? d['content'];
      if (inner is Map) {
        final u = inner['s3url'] ?? inner['url'] ?? inner['download_url'];
        if (u is String && u.startsWith('http')) return (url: u, base64: null, name: '${inner['name'] ?? ''}');
        final b = inner['data'] ?? inner['base64'] ?? inner['content'];
        if (b is String && b.length > 40) return (url: null, base64: b, name: '${inner['name'] ?? ''}');
      }
      if (inner is String) {
        if (inner.startsWith('http')) return (url: inner, base64: null, name: '');
        if (inner.length > 40) return (url: null, base64: inner, name: '');
      }
      for (final k in ['s3url', 'url', 'download_url', 'webContentLink']) {
        if (d[k] is String && '${d[k]}'.startsWith('http')) return (url: '${d[k]}', base64: null, name: '${d['name'] ?? ''}');
      }
      if (d['data'] != null) return downloadFrom(d['data']);
    }
    return (url: null, base64: null, name: '');
  }

  // ── Google, through Composio ─────────────────────────────────

  Map<String, dynamic> _ok(Map<String, dynamic> r, String what) {
    if (r['successful'] == false) throw Exception('$what failed: ${r['error'] ?? 'unknown error'} (is Google connected in Composio?)');
    return r;
  }

  /// The "Post queue" spreadsheet id: saved, or found by name once and then saved.
  Future<String> sheetId() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_kSheetId) ?? '';
    if (saved.isNotEmpty) return saved;
    final r = _ok(await composio.execute('GOOGLESHEETS_SEARCH_SPREADSHEETS', {'query': sheetName, 'max_results': 5}), 'Finding the Sheet');
    final hit = filesFrom(r['data']).where((f) => '${f['name'] ?? f['title'] ?? ''}'.toLowerCase().contains('post queue')).firstOrNull ?? filesFrom(r['data']).firstOrNull;
    final id = '${hit?['id'] ?? hit?['spreadsheet_id'] ?? hit?['spreadsheetId'] ?? ''}';
    if (id.isEmpty) throw Exception('I could not find a Google Sheet called "$sheetName" (put it in the "$folderName" Drive folder).');
    await p.setString(_kSheetId, id);
    return id;
  }

  static Future<void> setSheetId(String id) async => (await SharedPreferences.getInstance()).setString(_kSheetId, driveId(id) ?? id.trim());

  ({Map<String, int> columns, List<PostRow> rows})? _last;

  Future<({Map<String, int> columns, List<PostRow> rows})> read() async {
    final id = await sheetId();
    final r = _ok(await composio.execute('GOOGLESHEETS_BATCH_GET', {'spreadsheet_id': id, 'ranges': ['A1:Z500']}), 'Reading the Sheet');
    final v = valuesFrom(r['data']);
    if (v.isEmpty) throw Exception('The Sheet came back empty (or in a shape I do not know yet): ${Composio.resultText(r, budget: 300)}');
    return _last = parse(v);
  }

  /// Write [changes] (key → value) into [row]. Missing columns are skipped.
  Future<void> write(PostRow row, Map<String, String> changes) async {
    final id = await sheetId();
    final cols = _last?.columns ?? (await read()).columns;
    for (final c in changes.entries) {
      final i = cols[c.key];
      if (i == null) continue;
      _ok(await composio.execute('GOOGLESHEETS_VALUES_UPDATE', {
        'spreadsheet_id': id,
        'range': '${col(i)}${row.row}',
        'values': [
          [c.value]
        ],
        'value_input_option': 'RAW',
      }), 'Writing the Sheet');
      row.cells[c.key] = c.value;
    }
  }

  /// Take the row: write our lock, read it back, and only go on if it is still ours (the laptop may race us).
  Future<bool> claim(PostRow row, DateTime now) async {
    await write(row, {'lock': lockValue(me, now), 'status': 'posting'});
    final again = (await read()).rows.where((r) => r.row == row.row).firstOrNull;
    return again != null && again.lock.startsWith('$me ');
  }

  /// Download the row's file from Drive (a Drive link, or a file name in the folder) into the phone's media cache.
  Future<String> download(PostRow row, {int maxBytes = 512 * 1024 * 1024}) async {
    var id = driveId(row.file);
    if (id == null) {
      final name = row.file.replaceAll("'", r"\'");
      final r = _ok(await composio.execute('GOOGLEDRIVE_FIND_FILE', {'q': "name = '$name' and trashed = false", 'pageSize': 5}), 'Finding the file');
      id = '${filesFrom(r['data']).firstOrNull?['id'] ?? ''}';
      if (id.isEmpty) throw Exception('"${row.file}" is not in Drive (check the name in the "$folderName" folder).');
    }
    final r = _ok(await composio.execute('GOOGLEDRIVE_DOWNLOAD_FILE', {'fileId': id}), 'Downloading from Drive');
    final where = downloadFrom(r['data']);
    final dir = Directory('${(await getTemporaryDirectory()).path}/hes_media');
    await dir.create(recursive: true);
    var name = (where.name.isNotEmpty ? where.name : row.file.split('/').last).replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    if (!name.contains('.')) name = '$name.mp4';
    final out = File('${dir.path}/post-${DateTime.now().millisecondsSinceEpoch}-$name');
    if (where.base64 != null) {
      await out.writeAsBytes(base64Decode(where.base64!), flush: true);
    } else if (where.url != null) {
      final req = await http.Client().send(http.Request('GET', Uri.parse(where.url!))).timeout(const Duration(minutes: 2));
      if (req.statusCode >= 400) throw Exception('Drive download HTTP ${req.statusCode}');
      final sink = out.openWrite();
      var n = 0;
      await for (final chunk in req.stream) {
        n += chunk.length;
        if (n > maxBytes) {
          await sink.close();
          await out.delete();
          throw Exception('the file is over ${maxBytes ~/ (1024 * 1024)} MB');
        }
        sink.add(chunk);
      }
      await sink.close();
    } else {
      throw Exception('Drive gave no file content I understand: ${Composio.resultText(r, budget: 300)}');
    }
    return out.path;
  }

  /// A short summary of the queue for the chat.
  static String summary(List<PostRow> rows, DateTime now) {
    int n(String s) => rows.where((r) => r.status.startsWith(s)).length;
    final next = rows.where((r) => r.status == 'ready' && r.postAt != null && r.postAt!.isAfter(now)).toList()..sort((a, b) => a.postAt!.compareTo(b.postAt!));
    return 'POST QUEUE: ${rows.length} rows · ${n('ready')} ready · ${n('posting')} posting · ${n('posted')} posted · ${n('failed')} failed · ${n('draft')} drafts'
        '${next.isEmpty ? '' : '\nNext: "${next.first.file}" ${next.first.platforms.join('+')} at ${next.first.postAt}'}';
  }
}
