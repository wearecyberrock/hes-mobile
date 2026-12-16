import 'dart:convert';

import 'package:http/http.dart' as http;

import 'serp.dart';

class VideoHit {
  final String id;
  final String title;
  final String channel;
  final String duration;
  const VideoHit(this.id, this.title, this.channel, this.duration);
  String get url => 'https://www.youtube.com/watch?v=$id';
  String get thumb => 'https://i.ytimg.com/vi/$id/mqdefault.jpg';
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'channel': channel, 'duration': duration};
}

class WebHit {
  final String title;
  final String url;
  final String snippet;
  const WebHit(this.title, this.url, this.snippet);
}

/// Video and web search with no API key (YouTube results page + DuckDuckGo HTML, like PocketStrike's web_search).
class SearchTools {
  static const _ua = 'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36';

  static Future<List<VideoHit>> youtube(String query, {int limit = 6}) async {
    try {
      if (await Serp.instance.ready) {
        final hits = await Serp.instance.search(query, engine: 'youtube', limit: limit);
        final out = <VideoHit>[];
        for (final h in hits) {
          final m = RegExp(r'(?:v=|youtu\.be/)([A-Za-z0-9_-]+)').firstMatch(h.url);
          if (m != null) {
            out.add(VideoHit(m.group(1)!, h.title, '${h.extra['channel'] ?? ''}', '${h.extra['length'] ?? ''}'));
          }
        }
        if (out.isNotEmpty) return out;
      }
    } catch (_) {
      // out of searches, offline, or test without secure storage: fall back to free scraper
    }
    final r = await http.get(Uri.https('www.youtube.com', '/results', {'search_query': query, 'hl': 'en'}),
        headers: {'User-Agent': _ua, 'Accept-Language': 'en'}).timeout(const Duration(seconds: 15));
    if (r.statusCode >= 400) throw Exception('YouTube answered ${r.statusCode}');
    return parseYoutube(r.body, limit: limit);
  }

  /// Reads `ytInitialData` from a results page. Separate so it can be tested offline.
  static List<VideoHit> parseYoutube(String html, {int limit = 6}) {
    final m = RegExp(r'ytInitialData\s*=\s*(\{.+?\});\s*</script>', dotAll: true).firstMatch(html);
    final out = <VideoHit>[];
    if (m == null) return out;
    dynamic data;
    try {
      data = jsonDecode(m.group(1)!);
    } catch (_) {
      return out;
    }
    String text(dynamic t) {
      if (t is! Map) return '';
      if (t['simpleText'] != null) return '${t['simpleText']}';
      final runs = t['runs'];
      return runs is List ? runs.map((x) => x is Map ? '${x['text'] ?? ''}' : '').join() : '';
    }

    void walk(dynamic x) {
      if (out.length >= limit) return;
      if (x is Map) {
        final v = x['videoRenderer'];
        if (v is Map && v['videoId'] != null) {
          out.add(VideoHit('${v['videoId']}', text(v['title']), text(v['ownerText'] ?? v['longBylineText']), text(v['lengthText'])));
          return;
        }
        for (final e in x.values) {
          walk(e);
        }
      } else if (x is List) {
        for (final e in x) {
          walk(e);
        }
      }
    }

    walk(data);
    return out;
  }

  /// Web search: SerpApi (Google) when its key is set (cached, counted), else DuckDuckGo with no key.
  static Future<List<WebHit>> web(String query, {int limit = 6}) async {
    if (await Serp.instance.ready) {
      try {
        return (await Serp.instance.search(query, limit: limit)).map((h) => WebHit(h.title, h.url, h.snippet)).toList();
      } catch (_) {
        // out of searches or offline: the free route below
      }
    }
    return duck(query, limit: limit);
  }

  static Future<List<WebHit>> duck(String query, {int limit = 6}) async {
    final r = await http.post(Uri.parse('https://html.duckduckgo.com/html/'),
        headers: {'User-Agent': _ua, 'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'q': query}).timeout(const Duration(seconds: 15));
    if (r.statusCode >= 400) throw Exception('Search answered ${r.statusCode}');
    final out = <WebHit>[];
    final blocks = RegExp(r'<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>.*?class="result__snippet"[^>]*>(.*?)</a>', dotAll: true);
    String clean(String s) => s
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&quot;', '"')
        .replaceAll('&#x27;', "'")
        .replaceAll('&amp;', '&')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    for (final m in blocks.allMatches(r.body)) {
      var url = m.group(1)!;
      final uddg = Uri.tryParse(url.startsWith('//') ? 'https:$url' : url)?.queryParameters['uddg'];
      if (uddg != null) url = uddg;
      out.add(WebHit(clean(m.group(2)!), url, clean(m.group(3)!)));
      if (out.length >= limit) break;
    }
    return out;
  }
}
