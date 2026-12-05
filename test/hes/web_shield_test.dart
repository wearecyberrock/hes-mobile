import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';

void main() {
  late FixedClock clock;
  late HesEngine e;
  setUp(() {
    clock = FixedClock(DateTime(2026, 12, 5, 12));
    e = HesEngine(HesEngine.newPlayer(name: 'Jin', paths: [MaxPath.looksmax]), clock: clock);
  });

  test('adult sites are blocked by default, also for saved states from before', () {
    expect(e.s.settings.blockAdultSites, isTrue);
    expect(HesSettings.fromJson({}).blockAdultSites, isTrue);
  });

  test('turning the adult shield off waits 24 hours; turning it on cancels', () {
    expect(e.setAdultFilter(false), contains('24 hours'));
    expect(e.s.settings.blockAdultSites, isTrue);
    clock.t = clock.t.add(const Duration(hours: 23));
    e.settlePacts();
    expect(e.s.settings.blockAdultSites, isTrue, reason: 'still inside the wait');

    expect(e.setAdultFilter(true), isNull);
    clock.t = clock.t.add(const Duration(hours: 2));
    e.settlePacts();
    expect(e.s.settings.blockAdultSites, isTrue, reason: 'the request was cancelled');

    e.setAdultFilter(false);
    clock.t = clock.t.add(const Duration(hours: 24));
    e.settlePacts();
    expect(e.s.settings.blockAdultSites, isFalse);
    expect(e.s.settings.adultOffRequestedAt, isNull);
  });

  test('own sites: normalised, no duplicates, survive save and load', () {
    expect(e.blockSite('https://www.Reddit.com/r/all'), 'reddit.com is blocked in every browser.');
    expect(e.blockSite('reddit.com'), 'reddit.com is already blocked.');
    expect(e.blockSite('not a site'), contains('not a website'));
    final back = HesSettings.fromJson(jsonDecode(jsonEncode(e.s.settings.toJson())) as Map<String, dynamic>);
    expect(back.blockedSites, ['reddit.com']);
    expect(e.unblockSite('www.reddit.com'), 'reddit.com is unblocked.');
    expect(e.s.settings.blockedSites, isEmpty);
  });

  test('a browser block report becomes an event without a penalty', () {
    final n = e.ingestGuardReport({'step': 'site_blocked', 'package': 'com.sec.android.app.sbrowser', 'label': 'adult site', 'minutes': 0});
    expect(n, isEmpty);
    expect(e.s.events.first.summary, 'Website shield: blocked adult site in a browser');
  });
}
