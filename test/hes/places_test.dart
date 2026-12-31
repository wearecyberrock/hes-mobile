import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/jobs.dart';
import 'package:hes/hes/engine/places.dart';
import 'package:hes/hes/engine/triggers.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/sync/snapshot.dart';
import 'package:hes/hes/tools/map_search.dart';
import 'package:hes/hes/ui/hes_ui.dart';
import 'package:hes/hes/ui/places_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Made-up spots in the sea, so no real address is in a public repo.
const homeLat = 10.0, homeLng = -70.0, schoolLat = 10.03, schoolLng = -70.0;

void main() {
  final t0 = DateTime(2026, 12, 14, 6).millisecondsSinceEpoch; // a Monday
  const min = 60000;
  Map pt(int m, double lat, double lng, {int? s}) => {'t': t0 + m * min, 'lat': lat, 'lng': lng, 'acc': 20, 's': ?s};

  /// One school day: home until 7:10, there at 7:40, back home at 15:30.
  List<Map> aDay(int d, {int ride = 30}) => [
        pt(d * 1440, homeLat, homeLng, s: d * 9000 + 10),
        pt(d * 1440 + 70, homeLat, homeLng + .0002, s: d * 9000 + 100),
        pt(d * 1440 + 72, 10.004, homeLng),
        pt(d * 1440 + 70 + ride - 2, 10.026, homeLng),
        pt(d * 1440 + 70 + ride, schoolLat, schoolLng, s: d * 9000 + 700),
        pt(d * 1440 + 540, schoolLat, schoolLng + .0002, s: d * 9000 + 2000),
        pt(d * 1440 + 542, 10.026, homeLng),
        pt(d * 1440 + 570, homeLat, homeLng, s: d * 9000 + 2600),
      ];

  test('stops, trips and steps are learned from bare positions', () {
    final p = Places({});
    p.put('Home', homeLat, homeLng, now: 1);
    for (var d = 0; d < 5; d++) {
      p.learn(aDay(d, ride: d == 4 ? 50 : 30), now: t0 + 20 * 1440 * min);
    }
    final school = p.all.singleWhere((x) => !x.named);
    expect(p.guess(school.id), 'school or work');
    expect(p.ask!.place.id, school.id);
    p.rename(school.id, 'School');
    final u = p.usual(p.find('home')!.id, school.id)!;
    expect(u.times, 5);
    expect(u.min, inInclusiveRange(25, 32));
    expect(u.slow, greaterThan(u.min + 10));
    expect(u.steps, 600);
    expect(p.way(p.find('home')!, p.find('school')!), contains('on a slow day'));
    final by = p.leaveBy(p.find('home')!.id, school.id, DateTime(2026, 12, 21, 8))!;
    expect(DateTime(2026, 12, 21, 8).difference(by).inMinutes, inInclusiveRange(45, 60));
    expect(p.dayOf(DateTime(2026, 12, 15)).map((v) => p.byId(v.place)!.name), ['Home', 'School', 'Home']);
  });

  test('points in small pieces give the same result as all at once', () {
    final all = [for (var d = 0; d < 3; d++) ...aDay(d)], a = Places({}), b = Places({});
    a.learn(all, now: t0 + 9999 * min);
    for (final x in all) {
      b.learn([x], now: t0 + 9999 * min);
    }
    expect(b.trips.map((t) => (t.min, t.metres)), a.trips.map((t) => (t.min, t.metres)));
    expect(b.all.length, a.all.length);
  });

  test('passing by is not a stop, and broken points do no harm', () {
    final p = Places({});
    p.learn([for (var i = 0; i < 20; i++) pt(i, 10 + i * .01, -70), {'t': 'x'}, {}], now: t0 + 9999 * min);
    expect(p.all, isEmpty);
    p.learn([{'t': t0 + 99999999 * min, 'lat': 1.0, 'lng': 1.0}], now: t0 + 30 * min); // from the future
    expect(p.all, isEmpty);
  });

  test('forgetting a place forgets its history', () {
    final p = Places({})..put('Home', homeLat, homeLng, now: 1);
    p.learn([...aDay(0), ...aDay(1)], now: t0 + 9999 * min);
    p.remove(p.find('home')!.id);
    expect(p.trips, isEmpty);
    p.wipe();
    expect(p.visits, isEmpty);
    expect(p.all, isEmpty);
  });

  test('rooms: steps, turns, ways through other rooms, and honest doubt', () {
    final r = Rooms({}, 'home');
    r.walk('front door', 'the kitchen', 12, 9, [for (var i = 0; i < 6; i++) 0, for (var i = 0; i < 6; i++) 90]);
    r.walk('front door', 'kitchen', 14, 9, List.filled(14, 0));
    r.walk('kitchen', 'my room', 9, 7, List.filled(9, 0));
    expect(r.path('front door', 'kitchen')!.steps, 13);
    expect(r.path('my room', 'front door')!.steps, 22); // both ways, through the kitchen
    expect(r.way('front door', 'my room'), contains('through kitchen'));
    expect(r.way('garage', 'kitchen'), contains('have not walked'));
    expect(Rooms.turns([for (var i = 0; i < 6; i++) 350, for (var i = 0; i < 6; i++) 80]).single.turn, 'right');
    expect(Rooms.turns([for (var i = 0; i < 6; i++) 10, for (var i = 0; i < 6; i++) 280]).single.turn, 'left');
    expect(Rooms.turns(List.filled(20, 359)), isEmpty);
    r.teach('kitchen', {'a': -40, 'b': -70, 'c': -80});
    r.teach('my room', {'a': -75, 'b': -45, 'c': -60});
    expect(r.where({'a': -43, 'b': -72, 'c': -79}), (room: 'kitchen', sure: true));
    expect(r.where({'x': -40, 'y': -50}), isNull); // somewhere else
    expect(r.where({'a': -57, 'b': -58, 'c': -70}), isNull); // right between: no guess
    expect(r.where({}), isNull);
  });

  group('waiting for something', () {
    ({String id, String name})? place(String q) => q == 'school' || q == 'pl1' ? (id: 'pl1', name: 'School') : null;

    test('only known kinds and known places', () {
      expect(Trigger.parse({'kind': 'arrive', 'place': 'school'}, place), {'kind': 'arrive', 'place': 'pl1', 'placeName': 'School'});
      expect(Trigger.parse(null, place), isNull);
      expect(() => Trigger.parse({'kind': 'arrive', 'place': 'mars'}, place), throwsA(isA<ArgumentError>().having((e) => '${e.message}', 'message', contains('this is mars'))));
      expect(() => Trigger.parse({'kind': 'blood_moon'}, place), throwsArgumentError);
    });

    test('a job that waits is never due or missed by the clock, and runs once', () {
      final now = DateTime(2026, 12, 14, 8), j = Jobs({});
      final job = j.add({'type': 'brief'}, now, when: {'kind': 'arrive', 'place': 'pl1', 'placeName': 'School'}, now: now);
      expect(j.due(now.add(const Duration(days: 9))).run, isEmpty);
      expect(j.due(now.add(const Duration(days: 9))).missed, isEmpty);
      expect(j.brief(now), contains('when you get to School'));
      j.happened(job.id, now.millisecondsSinceEpoch);
      expect(j.due(now).run.single.id, job.id);
      j.start(job.id);
      j.finish(job.id, 'ok', ok: true, now: now);
      expect(j.byId(job.id)!.status, 'done');
      j.happened(job.id, now.millisecondsSinceEpoch + 1);
      expect(j.due(now.add(const Duration(minutes: 1))).run, isEmpty);
    });

    test('"every time" goes back to waiting', () {
      final now = DateTime(2026, 12, 14, 8), j = Jobs({});
      final job = j.add({'type': 'brief'}, now, when: {'kind': 'charge_on'}, always: true, now: now);
      for (var i = 1; i <= 2; i++) {
        final t = now.add(Duration(hours: i));
        j.happened(job.id, t.millisecondsSinceEpoch);
        expect(j.due(t).run, hasLength(1));
        j.start(job.id);
        j.finish(job.id, 'ok', ok: true, now: t);
        expect(j.due(t).run, isEmpty);
      }
      expect(Job.fromJson(jsonDecode(jsonEncode(j.byId(job.id)!.toJson())) as Map).always, isTrue);
    });
  });

  group('the map', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('hesmap');
      MapSearch.debugDir = dir;
      MapSearch.forget();
    });
    tearDown(() {
      dir.deleteSync(recursive: true);
      MapSearch.debugDir = null;
      MapSearch.forget();
    });

    final body = jsonEncode({
      'elements': [
        {'type': 'node', 'lat': 10.0001, 'lon': -70.0, 'tags': {'name': 'Blue Mart', 'shop': 'supermarket'}},
        {'type': 'way', 'center': {'lat': 10.01, 'lon': -70.0}, 'tags': {'name': 'Good Health', 'amenity': 'pharmacy', 'addr:street': 'Sea Road'}},
        {'type': 'node', 'lat': 10.2, 'lon': -70.0, 'tags': {'shop': 'kiosk'}},
      ]
    });

    test('downloaded once, then works offline; the position sent is rounded', () async {
      final sent = <String>[];
      MapSearch.client = MockClient((r) async {
        sent.add(r.body);
        return http.Response(body, 200);
      });
      expect(await MapSearch.download(10.00123456, -70.00654321, km: 5), 2);
      expect(Uri.decodeQueryComponent(sent.single), allOf(contains('10.001,-70.007'), isNot(contains('10.00123456'))));
      MapSearch.client = MockClient((_) async => throw const SocketException('offline'));
      MapSearch.forget();
      expect((await MapSearch.around(10, -70)).single.name, 'Blue Mart');
      expect((await MapSearch.find('find the nearest pharmacy', lat: 10, lng: -70)).single.line(10, -70), 'Good Health · pharmacy · 1.1 km · Sea Road');
    });

    test('a busy map server hands over to the next one', () async {
      var n = 0;
      MapSearch.client = MockClient((r) async => ++n < 2 ? http.Response('<html>busy</html>', 504) : http.Response(body, 200));
      expect(await MapSearch.download(10, -70), 2);
      expect(n, 2);
    });
  });

  group('in the app', () {
    late HesController hes;
    final native = <String, List<Object?>>{};
    Map<String, Object?> here = {};
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      native.clear();
      here = {'lat': homeLat, 'lng': homeLng, 'accuracyM': 15, 'ageMin': 0};
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (c) async {
        (native[c.method] ??= []).add(c.arguments);
        return switch (c.method) { 'currentLocation' => jsonEncode(here), 'alertSet' => 0, 'alertList' => '[]', 'wifiPrint' => {'a': -40, 'b': -60}, 'walkStop' => {'steps': 11, 'seconds': 8, 'headings': List.filled(11, 0), 'climbM': 0.0}, _ => null };
      });
      hes = HesController()..state = HesEngine.newPlayer(name: 'P');
      hes.askYes = (a, b, {yes = 'YES'}) async => true;
      Get.put(hes);
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      Get.reset();
    });

    test('"this is home", then "remind me when I get home"', () async {
      expect(await hes.run(const BrainAction('alert', {'title': 'Buy milk', 'when': {'kind': 'arrive', 'place': 'home'}})), contains('do not know where "home" is'));
      expect(await hes.run(const BrainAction('place', {'do': 'save', 'name': 'Home'})), contains('this is Home'));
      final said = await hes.run(const BrainAction('alert', {'title': 'Buy milk', 'when': {'kind': 'arrive', 'place': 'my home'}}));
      expect(said, contains('when you get to Home'));
      final spec = jsonDecode('${(native['alertSet']!.last as Map)['spec']}') as Map;
      expect(spec['when'], {'kind': 'arrive', 'place': hes.places.find('home')!.id, 'placeName': 'Home'});
      expect(spec['at'], 0);
      expect(jsonEncode(HesSnapshot.shareableExt(hes.state.ext)), isNot(contains('$homeLat')));
      debugDefaultTargetPlatformOverride = null;
    });

    test('an old or rough position is not "here"', () async {
      here['ageMin'] = 90;
      expect(await hes.run(const BrainAction('place', {'do': 'save', 'name': 'X'})), contains('cannot tell where you are'));
      here = {...here, 'ageMin': 0, 'accuracyM': 900};
      expect(await hes.run(const BrainAction('place', {'do': 'save', 'name': 'X'})), contains('too rough'));
      expect(hes.places.all, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the page opens with history on it', (t) async {
      debugDefaultTargetPlatformOverride = null;
      t.view.physicalSize = const Size(1080, 7000);
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      final p = hes.places..on = true;
      p.put('Home', homeLat, homeLng, now: 1);
      p.put('School', schoolLat, schoolLng, now: 2);
      final d = DateTime.now(), shift = DateTime(d.year, d.month, d.day - 1, 6).millisecondsSinceEpoch - t0;
      p.learn([for (final x in [...aDay(0), ...aDay(1)]) {...x, 't': (x['t'] as int) + shift}], now: DateTime.now().millisecondsSinceEpoch + 2 * 86400000);
      Rooms(hes.state.ext, p.find('home')!.id).walk('kitchen', 'my room', 9, 7, List.filled(9, 0));
      await t.pumpWidget(GetMaterialApp(theme: Hes.theme(), home: const PlacesView()));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.textContaining('Home → School'), findsOneWidget);
      await t.tap(find.byTooltip('Day before'));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.textContaining('kitchen to my room'), findsOneWidget);
    });
  });
}
