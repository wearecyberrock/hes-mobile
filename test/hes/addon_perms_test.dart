// Add-on permissions: a forged add-on asks for capabilities, the owner approves each once per add-on, and HES does every
// fetch (logged, rate-limited) so the add-on's page stays off the network.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/engine/addon_builder.dart';
import 'package:hes/hes/engine/addon_perms.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/tools/addon_fetch.dart';
import 'package:hes/hes/ui/addon_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _mapsHtml = '<!DOCTYPE html><html><head></head><body><div id=m></div><script>'
    'hesLocation(function(p){});hesTile(15,9000,14000,function(t){});</script></body></html>';

Uint8List _png([int n = 64]) => Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, ...List.filled(n, 7)]);

class _FakeIo {
  int consents = 0;
  bool? answer = true;
  Completer<bool?>? hold;
  final tiles = <String>[];
  final opened = <Uri>[];
  final images = <String>[];

  AddonIo get io => AddonIo(
        location: () async => {'lat': 18.0179, 'lng': -76.8099, 'accuracyM': 12, 'ageMin': 0},
        tile: (z, x, y) async {
          tiles.add('$z/$x/$y');
          return (bytes: _png(), cached: false);
        },
        image: (url, {allowHost}) async {
          if (allowHost != null && !allowHost(Uri.parse(url))) throw Exception('that host is not allowed for this add-on');
          images.add(url);
          return (dataUrl: 'data:image/jpeg;base64,AAAA', bytes: 3, type: 'image/jpeg');
        },
        youtube: (q) async => [
          {'title': 'How to squat', 'url': 'https://www.youtube.com/watch?v=abc', 'thumbnail': 'https://i.ytimg.com/vi/abc/hq.jpg'},
        ],
        open: (u) async {
          opened.add(u);
          return true;
        },
        camera: () async => (dataUrl: 'data:image/jpeg;base64,BBBB', bytes: 3),
        pickFile: (accept) async => (name: 'places.csv', type: 'text/csv', bytes: 9, dataUrl: 'data:text/csv;base64,YSxi', text: 'a,b'),
        consent: (name, perm) async {
          consents++;
          if (hold != null) return hold!.future;
          return answer;
        },
      );
}

void main() {
  late FixedClock clock;
  late HesState s;
  HesEngine e() => HesEngine(s, clock: clock);

  setUp(() {
    clock = FixedClock(DateTime(2026, 12, 13, 13));
    s = HesEngine.newPlayer(name: 'Shakir', clock: clock);
  });

  group('declaring', () {
    test('perms are normalised, unknown ones dropped, and what the code calls is added', () {
      expect(AddonPerms.declared(['GPS', 'maps', 'telepathy', 'youtube']), ['location', 'map_tiles', 'youtube']);
      expect(AddonPerms.declared(const [], html: _mapsHtml), ['location', 'map_tiles']);
      expect(AddonPerms.declared(['camera'], html: 'hesOpenYoutube(u)'), ['youtube', 'camera']);
      expect(AddonPerms.declared(null), isEmpty);
    });

    test('a forged add-on keeps its perms; an evolution keeps the owner\'s decisions', () {
      final a = Addons(e()).forge({'name': 'Maps', 'kind': 'app', 'html': _mapsHtml, 'perms': ['location']}, exact: true).addon;
      expect(a['perms'], ['location', 'map_tiles']);
      expect(AddonPerms.status(a, 'location'), 'ask');
      expect(AddonPerms.status(a, 'camera'), 'undeclared');
      AddonPerms.decide(a, 'location', allow: true, at: 1);
      AddonPerms.decide(a, 'map_tiles', allow: false, at: 1);
      final b = Addons(e()).forge({'name': 'Maps', 'html': '$_mapsHtml<!-- v2 -->hesYoutube("x",f)'}, exact: true).addon;
      expect(b['perms'], ['location', 'map_tiles', 'youtube']);
      expect(AddonPerms.status(b, 'location'), 'granted');
      expect(AddonPerms.status(b, 'map_tiles'), 'denied');
      expect(AddonPerms.status(b, 'youtube'), 'ask', reason: 'a new capability needs a new approval');
    });

    test('plain trackers get no perms key at all', () {
      final a = Addons(e()).forge({'name': 'Water', 'fields': [{'key': 'glasses', 'kind': 'count'}]}).addon;
      expect(a.containsKey('perms'), isFalse);
    });

    test('sharing carries the perms but never the approvals; an import asks again', () {
      final a = Addons(e()).forge({'name': 'Maps', 'kind': 'app', 'html': _mapsHtml}, exact: true).addon;
      AddonPerms.decide(a, 'location', allow: true, at: 1);
      final shared = Addons.shareable(a);
      expect(shared['perms'], ['location', 'map_tiles']);
      expect(shared.containsKey('grants'), isFalse);
      final imported = Addons(e()).importShared(jsonDecode(jsonEncode(shared)) as Map<String, dynamic>).addon;
      expect(imported['name'], 'Maps (2)');
      expect(AddonPerms.status(imported, 'location'), 'ask');
    });

    test('the page sees its perms and their state, never the approval records', () {
      final a = Addons(e()).forge({'name': 'Maps', 'kind': 'app', 'html': _mapsHtml}, exact: true).addon;
      AddonPerms.decide(a, 'location', allow: true, at: 1);
      final d = Addons(e()).bridgeData(a);
      expect(d['perms'], {'location': 'granted', 'map_tiles': 'ask'});
      expect((d['addon'] as Map).containsKey('grants'), isFalse);
    });

    test('a rollback to older code re-reads what the code needs', () {
      final a = Addons(e()).forge({'name': 'Gym', 'kind': 'app', 'html': '<div>v1</div><script>hesYoutube("squat",f)</script>'}, exact: true).addon;
      Addons(e()).forge({'name': 'Gym', 'html': '<div>v2</div><script>hesCamera(f)</script>'}, exact: true);
      expect(a['perms'], isNot(contains('camera')), reason: 'the old map was replaced');
      final now = Addons(e()).find('Gym')!;
      expect(now['perms'], ['youtube', 'camera']);
      Addons(e()).rollback(now, 0);
      expect(now['perms'], contains('youtube'));
    });
  });

  group('addresses', () {
    test('the phone and the home network are never fetched', () {
      for (final h in ['localhost', '127.0.0.1', '10.0.0.5', '192.168.1.1', '172.20.1.1', '169.254.1.1', '100.101.1.1', 'router', 'printer.local', '[::1]', '0.0.0.0']) {
        expect(AddonPerms.privateHost(h), isTrue, reason: h);
      }
      for (final h in ['upload.wikimedia.org', 'i.ytimg.com', '8.8.8.8', '172.32.0.1']) {
        expect(AddonPerms.privateHost(h), isFalse, reason: h);
      }
    });

    test('pictures: https only, no logins, no odd ports', () {
      expect(AddonPerms.imageUrlProblem('https://upload.wikimedia.org/a.png'), isNull);
      expect(AddonPerms.imageUrlProblem('http://upload.wikimedia.org/a.png'), contains('https'));
      expect(AddonPerms.imageUrlProblem('https://me:pw@x.com/a.png'), contains('login'));
      expect(AddonPerms.imageUrlProblem('https://x.com:8443/a.png'), contains('port'));
      expect(AddonPerms.imageUrlProblem('https://192.168.0.1/a.png'), contains('home network'));
      expect(AddonPerms.imageUrlProblem('javascript:alert(1)'), isNotNull);
    });

    test('tiles must be on the map; YouTube links only', () {
      expect(AddonPerms.tileProblem(15, 9000, 14000), isNull);
      expect(AddonPerms.tileProblem(20, 0, 0), contains('zoom'));
      expect(AddonPerms.tileProblem(2, 4, 0), contains('off the map'));
      expect(AddonPerms.tileProblem(2, 1.5, 0), contains('whole'));
      expect(AddonPerms.tileProblem('2', 1, 0), isNotNull);
      expect(AddonPerms.youtubeLink('https://www.youtube.com/watch?v=abc'), isNotNull);
      expect(AddonPerms.youtubeLink('https://youtu.be/abc'), isNotNull);
      expect(AddonPerms.youtubeLink('https://evil.com/youtube.com'), isNull);
      expect(AddonPerms.youtubeLink('intent://youtube.com'), isNull);
    });
  });

  group('the gate', () {
    test('refuses what is not approved, then counts per minute and per day, and logs', () {
      var now = DateTime(2026, 12, 13, 9).millisecondsSinceEpoch;
      final ext = <String, dynamic>{};
      final g = AddonGate(() => ext, now: () => now);
      final a = <String, dynamic>{'id': 'a1', 'name': 'Maps', 'perms': ['location']};
      expect(g.take(a, 'camera'), contains('not one of'));
      expect(g.take(a, 'location'), contains('approval'));
      AddonPerms.decide(a, 'location', allow: false, at: now);
      expect(g.take(a, 'location'), contains('turned off'));
      AddonPerms.decide(a, 'location', allow: true, at: now);
      for (var i = 0; i < 6; i++) {
        expect(g.take(a, 'location'), isNull);
      }
      expect(g.take(a, 'location'), contains('a minute'));
      now += 61000;
      expect(g.take(a, 'location'), isNull);
      a['permUse'] = {'day': AddonGate.day(now), 'location': 300};
      expect(g.take(a, 'location'), contains('a day'));
      now += const Duration(days: 1).inMilliseconds;
      expect(g.take(a, 'location'), isNull, reason: 'a new day');
      g.log(a, 'location', 'location', ok: true);
      g.log({'id': 'other'}, 'youtube', 'squat', ok: false, result: 'nope');
      expect(g.entries(addon: a).length, 1);
      expect(g.entries().first['perm'], 'youtube', reason: 'newest first');
    });

    test('the log keeps the last 400', () {
      final ext = <String, dynamic>{};
      final g = AddonGate(() => ext);
      for (var i = 0; i < 450; i++) {
        g.log({'id': 'a'}, 'map_tiles', '1/0/$i', ok: true);
      }
      expect((ext['addonFetchLog'] as List).length, AddonGate.keepLog);
    });
  });

  group('capabilities, end to end with a fake phone', () {
    late Map<String, dynamic> ext;
    late _FakeIo fake;
    late AddonCapabilities caps;
    late Map<String, dynamic> maps;
    var changes = 0;

    setUp(() {
      ext = {};
      fake = _FakeIo();
      changes = 0;
      caps = AddonCapabilities(AddonGate(() => ext), fake.io, changed: () => changes++);
      maps = {'id': 'maps', 'name': 'Maps', 'perms': ['location', 'map_tiles', 'web_images', 'youtube', 'camera', 'files']};
    });

    test('the first use asks the owner once; the answer sticks and is logged', () async {
      final r = await caps.handle(maps, {'cap': 'location'});
      expect(r['lat'], 18.0179);
      expect(r['lng'], -76.8099);
      expect(fake.consents, 1);
      expect(AddonPerms.status(maps, 'location'), 'granted');
      await caps.handle(maps, {'cap': 'location'});
      expect(fake.consents, 1, reason: 'approved once per add-on');
      expect(AddonGate(() => ext).entries(addon: maps).length, 2);
      expect(changes, greaterThan(0));
    });

    test('a screenful of tiles asks once, and all of them load after the yes', () async {
      fake.hold = Completer<bool?>();
      final futures = [for (var x = 0; x < 6; x++) caps.handle(maps, {'cap': 'tile', 'z': 12, 'x': 1130 + x, 'y': 1800})];
      await Future<void>.delayed(Duration.zero);
      expect(fake.consents, 1);
      fake.hold!.complete(true);
      final rs = await Future.wait(futures);
      expect(rs.every((r) => '${r['url']}'.startsWith('data:image/png;base64,')), isTrue);
      expect(rs.first['attribution'], contains('OpenStreetMap'));
      expect(fake.tiles.length, 6);
    });

    test('a no is remembered: nothing is fetched and nobody is asked again', () async {
      fake.answer = false;
      expect((await caps.handle(maps, {'cap': 'camera'}))['error'], contains('refused'));
      expect((await caps.handle(maps, {'cap': 'camera'}))['error'], contains('turned off'));
      expect(fake.consents, 1);
    });

    test('dismissing the question is not a no', () async {
      fake.answer = null;
      expect((await caps.handle(maps, {'cap': 'files'}))['error'], contains('not approved yet'));
      expect(AddonPerms.status(maps, 'files'), 'ask');
    });

    test('bad requests are refused before the owner is bothered', () async {
      expect((await caps.handle(maps, {'cap': 'tile', 'z': 25, 'x': 0, 'y': 0}))['error'], contains('zoom'));
      expect((await caps.handle(maps, {'cap': 'image', 'url': 'https://192.168.1.1/cam.jpg'}))['error'], contains('home network'));
      expect((await caps.handle(maps, {'cap': 'youtube_open', 'url': 'https://evil.com'}))['error'], contains('YouTube'));
      expect((await caps.handle(maps, {'cap': 'telepathy'}))['error'], contains('unknown'));
      expect(fake.consents, 0);
      expect(AddonGate(() => ext).entries(addon: maps).where((x) => x['ok'] == false).length, 3);
    });

    test('a capability the add-on never declared is refused', () async {
      final calc = {'id': 'calc', 'name': 'Calculator'};
      expect((await caps.handle(calc, {'cap': 'location'}))['error'], contains('not one of'));
      expect(fake.consents, 0);
    });

    test('YouTube: search, thumbnails with the YouTube permission alone, open only YouTube links', () async {
      final gym = {'id': 'gym', 'name': 'Gym', 'perms': ['youtube']};
      final r = await caps.handle(gym, {'cap': 'youtube', 'q': 'goblet squat form'});
      final hit = (r['results'] as List).first as Map;
      expect(hit['url'], contains('youtube.com'));
      final thumb = await caps.handle(gym, {'cap': 'image', 'url': hit['thumbnail']});
      expect(thumb['url'], startsWith('data:image/'));
      final other = await caps.handle(gym, {'cap': 'image', 'url': 'https://upload.wikimedia.org/x.png'});
      expect(other['error'], contains('not one of'), reason: 'other pictures need web_images');
      expect((await caps.handle(gym, {'cap': 'youtube_open', 'url': hit['url']}))['opened'], isTrue);
      expect(fake.opened.single.host, 'www.youtube.com');
    });

    test('camera and files hand back data the page can show', () async {
      expect((await caps.handle(maps, {'cap': 'camera'}))['url'], startsWith('data:image/jpeg'));
      final f = await caps.handle(maps, {'cap': 'file', 'accept': '.csv'});
      expect(f['name'], 'places.csv');
      expect(f['text'], 'a,b');
    });
  });

  group('HES does the fetching', () {
    test('map tiles: a real User-Agent, cached on the phone, served from the cache next time', () async {
      final dir = await Directory.systemTemp.createTemp('hes_tiles');
      addTearDown(() => dir.delete(recursive: true));
      final seen = <http.BaseRequest>[];
      final client = MockClient((r) async {
        seen.add(r);
        return http.Response.bytes(_png(), 200, headers: {'content-type': 'image/png'});
      });
      final now = DateTime(2026, 12, 13);
      final c = TileCache(dir, client: () => client, now: () => now);
      final a = await c.tile(15, 9000, 14000);
      expect(a.cached, isFalse);
      expect(seen.single.url.toString(), 'https://tile.openstreetmap.org/15/9000/14000.png');
      expect(seen.single.headers['User-Agent'], contains('HES'));
      final b = await c.tile(15, 9000, 14000);
      expect(b.cached, isTrue);
      expect(seen.length, 1, reason: 'a tile is not downloaded again within a week');
      expect((await c.size()).tiles, 1);
      await expectLater(c.tile(25, 0, 0), throwsA(isA<Exception>()));
    });

    test('a failed refresh falls back to the cached tile', () async {
      final dir = await Directory.systemTemp.createTemp('hes_tiles');
      addTearDown(() => dir.delete(recursive: true));
      var up = true;
      final client = MockClient((r) async => up ? http.Response.bytes(_png(), 200) : http.Response('down', 503));
      var now = DateTime(2026, 12, 13);
      final c = TileCache(dir, client: () => client, now: () => now);
      await c.tile(3, 1, 1);
      up = false;
      now = now.add(const Duration(days: 30));
      expect((await c.tile(3, 1, 1)).cached, isTrue);
      await expectLater(c.tile(3, 2, 2), throwsA(isA<Exception>()));
    });

    test('the cache trims the oldest tiles', () async {
      final dir = await Directory.systemTemp.createTemp('hes_tiles');
      addTearDown(() => dir.delete(recursive: true));
      final c = TileCache(dir, client: () => MockClient((r) async => http.Response.bytes(_png(), 200)));
      for (var x = 0; x < 5; x++) {
        await c.tile(4, x, 3);
      }
      expect(await c.trim(keep: 2), 3);
      expect((await c.size()).tiles, 2);
    });

    test('web pictures: only images, size-capped, and a redirect to the home network is refused', () async {
      final old = AddonFetch.client;
      addTearDown(() => AddonFetch.client = old);
      AddonFetch.client = MockClient((r) async => switch (r.url.path) {
            '/ok.png' => http.Response.bytes(_png(), 200, headers: {'content-type': 'image/png'}),
            '/page' => http.Response('<html>', 200, headers: {'content-type': 'text/html'}),
            '/huge.jpg' => http.Response.bytes(Uint8List(3 * 1024 * 1024), 200, headers: {'content-type': 'image/jpeg'}),
            '/hop' => http.Response('', 302, headers: {'location': 'https://192.168.1.1/admin.png'}),
            '/moved' => http.Response('', 301, headers: {'location': '/ok.png'}),
            _ => http.Response('', 404),
          });
      final ok = await AddonFetch.image('https://pics.example.com/ok.png');
      expect(ok.dataUrl, startsWith('data:image/png;base64,'));
      expect((await AddonFetch.image('https://pics.example.com/moved')).type, 'image/png');
      await expectLater(AddonFetch.image('https://pics.example.com/page'), throwsA(predicate((e) => '$e'.contains('not a picture'))));
      await expectLater(AddonFetch.image('https://pics.example.com/huge.jpg'), throwsA(predicate((e) => '$e'.contains('too big'))));
      await expectLater(AddonFetch.image('https://pics.example.com/hop'), throwsA(predicate((e) => '$e'.contains('home network'))));
      await expectLater(AddonFetch.image('https://pics.example.com/nope'), throwsA(predicate((e) => '$e'.contains('404'))));
    });
  });

  group('the forge knows', () {
    test('every page gets the permission bridge before the add-on runs', () {
      final page = AddonScreen.page({'addon': {'name': 'Maps'}}, _mapsHtml);
      for (final f in ['function hesLocation(', 'function hesTile(', 'function hesImage(', 'function hesYoutube(', 'function hesOpenYoutube(', 'function hesCamera(', 'function hesPickFile(', 'function hesPermissions(']) {
        expect(page, contains(f), reason: f);
        expect(page.indexOf(f), lessThan(page.indexOf('<div id=m>')));
      }
      expect(page, contains("connect-src 'none'"), reason: 'the page itself stays off the network');
    });

    test('the builder is told how to ask, and the request names the perms', () {
      expect(AddonBuilder.system, contains('PERMISSIONS'));
      expect(AddonBuilder.system, contains('OpenStreetMap contributors'));
      expect(AddonBuilder.system, contains('hesYoutube'));
      expect(AddonBuilder.newRequest(name: 'Maps', brief: 'b', perms: ['location', 'map_tiles']), contains('location, map_tiles'));
      expect(AddonBuilder.newRequest(name: 'Calc', brief: 'b'), contains('no permissions'));
    });
  });
}
