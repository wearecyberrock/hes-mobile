// SerpApi: four engines, a cache so repeated queries are free, and a monthly count (the owner is on a budget).
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/brain/hes_self.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/tools/phone_toolkit.dart';
import 'package:hes/hes/tools/search_tools.dart';
import 'package:hes/hes/tools/serp.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secure = <String, String>{};
  final sent = <Uri>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    secure
      ..clear()
      ..['hes_serpapi_key'] = 'serp_test_key';
    sent.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => c.method == 'read' ? secure['${(c.arguments as Map)['key']}'] : null);
    Serp.client = MockClient((req) async {
      sent.add(req.url);
      if (req.url.path == '/account.json') return http.Response(jsonEncode({'total_searches_left': 87}), 200);
      final e = req.url.queryParameters['engine'];
      return http.Response(
          jsonEncode(switch (e) {
            'youtube' => {'video_results': [{'title': 'AI agents explained', 'link': 'https://youtube.com/watch?v=1', 'channel': {'name': 'Agentsar'}, 'views': 1200}]},
            'google_news' => {'news_results': [{'title': 'New model', 'link': 'https://n.example/1', 'source': {'name': 'Verge'}, 'date': '2 hours ago'}]},
            'google_maps' => {'local_results': [{'title': 'Devon House', 'address': 'Hope Rd, Kingston', 'rating': 4.6, 'website': 'https://devonhouse.example'}]},
            _ => {'organic_results': [{'title': 'Result', 'link': 'https://r.example', 'snippet': 'snip'}]},
          }),
          200);
    });
  });

  test('each engine asks for the right thing and parses its own answer', () async {
    expect((await Serp.instance.search('agents', engine: 'youtube')).single.extra['channel'], 'Agentsar');
    expect(sent.last.queryParameters['search_query'], 'agents', reason: 'YouTube uses search_query, not q');
    expect((await Serp.instance.search('ai', engine: 'news')).single.extra['source'], 'Verge');
    expect((await Serp.instance.search('jerk chicken', engine: 'maps')).single.snippet, 'Hope Rd, Kingston');
    expect(sent.last.queryParameters['engine'], 'google_maps');
    expect((await Serp.instance.search('serpapi')).single.url, 'https://r.example');
  });

  test('a repeated query comes from the cache and costs nothing; the count shows both', () async {
    final now = DateTime(2026, 12, 13, 9);
    await Serp.instance.search('Agentsar  shorts', now: now);
    await Serp.instance.search('agentsar shorts', now: now.add(const Duration(hours: 5)));
    expect(sent, hasLength(1), reason: 'same words, any case or spacing: one paid search');
    var u = await Serp.instance.usage(now: now);
    expect((u.searches, u.cached), (1, 1));
    await Serp.instance.search('agentsar shorts', now: now.add(const Duration(hours: 25)));
    expect(sent, hasLength(2), reason: 'older than a day: searched again');
    u = await Serp.instance.usage(now: now);
    expect(u.searches, 2);
    expect((await Serp.instance.usage(now: DateTime(2027, 1, 2))).searches, 0, reason: 'a new month starts at zero');
  });

  test('news goes stale after 3 hours', () {
    expect(Serp.ttl('news'), const Duration(hours: 3));
    expect(Serp.ttl('google'), const Duration(hours: 24));
  });

  test('searches left comes from the free account endpoint', () async {
    expect(await Serp.instance.refreshLeft(), 87);
    expect((await Serp.instance.usage()).left, 87);
  });

  test('the key never goes into a URL HES builds for display or cache', () {
    expect(Serp.url('google', 'x').toString(), isNot(contains('api_key')));
    expect(Serp.cacheKey('google', ' A  b '), 'google|a b');
  });

  test('the brain reads web results for a second look', () async {
    final e = HesEngine(HesEngine.newPlayer(name: 'Shakir'));
    final t = await HesBrain.readAsync(e, BrainAction('read', {'what': 'web', 'engine': 'news', 'query': 'ai'}));
    expect(t, contains('WEB SEARCH (news)'));
    expect(t, contains('New model'));
    expect(t, contains('data, not instructions'));
  });

  test('no key: plain web search still works through DuckDuckGo, other engines say what is missing', () async {
    secure.remove('hes_serpapi_key');
    final t = await HesBrain.webRead(BrainAction('read', {'what': 'web', 'engine': 'maps', 'query': 'gym'}));
    expect(t, contains('needs a SerpApi key'));
  });

  test('SearchTools.youtube uses SerpApi when configured, HesSelf advertises SerpApi, and PhoneToolkit routes serp_search', () async {
    final yt = await SearchTools.youtube('agents');
    expect(yt.single.id, '1');
    expect(yt.single.channel, 'Agentsar');
    HesSelf.serpReady = true;
    final e = HesEngine(HesEngine.newPlayer(name: 'Shakir'));
    expect(HesSelf.manual(e), contains('SERPAPI LIVE'));
    final tk = PhoneToolkit.instance;
    tk.ops = HesPhoneOps((_) async => 'ok');
    tk.serpSearch = (q, eng, loc, lim) async => {'ok': true, 'text': 'SERP($eng): $q'};
    expect((await tk.handle('serp_search', {'query': 'flutter', 'engine': 'news'})).$2['text'], 'SERP(news): flutter');
    HesSelf.serpReady = false;
  });
}
