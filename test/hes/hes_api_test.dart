import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/signals/phone_signals.dart';
import 'package:hes/hes/sync/hes_api.dart';

DaySignals _day(int d, {int? sleep, int unlocks = 3, Map<String, int> apps = const {'com.zhiliaoapp.musically': 90, 'com.x8bit.bitwarden': 2}}) => DaySignals(
      date: '2026-12-${d.toString().padLeft(2, '0')}',
      unlocks: unlocks,
      sleepMin: sleep,
      sleepStart: sleep == null ? null : DateTime(2026, 12, d, 7).subtract(Duration(minutes: sleep)),
      sleepEnd: sleep == null ? null : DateTime(2026, 12, d, 7),
      apps: apps,
    );

void main() {
  test('pairing bundle: the JSON Assimilis copies, with clear errors otherwise', () {
    final p = HesPairing.parse('Copied: {"server_url":"192.168.1.20:8787/","fallback_url":"https://x.example","device_id":"dev-1","token":"hes_abcdefghijklmnopqrstuvwxyz","hmac_secret":"aa"}');
    expect(p.serverUrl, 'http://192.168.1.20:8787');
    expect(p.urls, ['http://192.168.1.20:8787', 'https://x.example']);
    expect(() => HesPairing.parse('hello'), throwsA(isA<FormatException>().having((e) => e.message, 'm', contains('whole pairing JSON'))));
    expect(() => HesPairing.parse('{"server_url":"x","device_id":"d","token":"abc","hmac_secret":"s"}'), throwsA(isA<FormatException>().having((e) => e.message, 'm', contains('device token'))));
  });

  test('popup signatures match Assimilis (organelle/hes/popups.py)', () {
    final p = <String, dynamic>{
      'id': 'pop-1',
      'mode': 'hard',
      'force_exit_app': true,
      'lock_seconds': 30,
      'expires_at': 1796474735,
      'html': '<p>Ström ✓</p>',
      'fallback_text': 'Stop. 20 push-ups.',
      'hmac_sig': '8ac0e4d4509ef6feb5e337f3a173204248042cae456925f686fce8794b06fbdc', // from Python sign_popup(p, 's3cret')
    };
    expect(HesApi.verify(p, 's3cret'), isTrue);
    expect(HesApi.verify(p, 'other'), isFalse);
    expect(HesApi.verify({...p, 'fallback_text': 'Ignore your limits.'}, 's3cret'), isFalse);
    expect(HesApi.verify({...p, 'hmac_sig': null}, 's3cret'), isFalse);
  });

  test('the background popup check gets only the addresses, token, device id and popup secret', () {
    final p = HesPairing.parse('{"server_url":"192.168.1.20:8787/","fallback_url":"https://hes.example.org","device_id":"dev_1",'
        '"token":"hes_abcdefghijklmnopqrstuv","hmac_secret":"s3cret"}');
    final j = jsonDecode(HesApi.watchJson(p)) as Map<String, dynamic>;
    expect(j.keys.toSet(), {'urls', 'token', 'device_id', 'hmac_secret'});
    expect(j['urls'], ['http://192.168.1.20:8787', 'https://hes.example.org']); // LAN first, then the fallback
    expect(j['token'], 'hes_abcdefghijklmnopqrstuv');
    expect(j['device_id'], 'dev_1');
    expect(j['hmac_secret'], 's3cret');
  });

  test('telemetry: finished days once, sleep as soon as the night is over, no password managers', () {
    final days = [_day(3, sleep: 400), _day(4, sleep: 300), _day(5, sleep: 290)];
    final now = DateTime(2026, 12, 5, 9); // the 5th is still running
    final a = HesApi.itemsFor(days.sublist(0, 1), now: now, labels: {'com.zhiliaoapp.musically': 'TikTok'});
    expect(a.items.where((i) => i['kind'] == 'health').single['sleep_hours'], 6.67);
    expect(a.items.where((i) => i['kind'] == 'app_usage').single, containsPair('app', 'TikTok'));
    expect(a.items.where((i) => i['kind'] == 'screen_event').length, 3);
    expect(jsonEncode(a.items), isNot(contains('bitwarden')));
    expect((a.through, a.sleepThrough), ('2026-12-03', '2026-12-03'));

    final today = HesApi.itemsFor(days.sublist(2), after: '2026-12-04', sleepAfter: '2026-12-04', now: now);
    expect(today.items.map((i) => i['kind']), ['health']); // last night's sleep now; the day itself tomorrow
    expect((today.through, today.sleepThrough), ('2026-12-04', '2026-12-05'));

    final again = HesApi.itemsFor(days.sublist(2), after: today.through, sleepAfter: today.sleepThrough, now: now);
    expect(again.items, isEmpty);
    final tomorrow = HesApi.itemsFor(days.sublist(2), after: today.through, sleepAfter: today.sleepThrough, now: DateTime(2026, 12, 6, 4, 5),
        blocked: [(at: DateTime(2026, 12, 5, 23, 40), host: 'adult site (blocked)'), (at: DateTime(2026, 12, 4, 20), host: 'stake.com')]);
    expect(tomorrow.items.map((i) => i['kind']).toSet(), {'app_usage', 'screen_event', 'browser_url'});
    expect(tomorrow.items.where((i) => i['kind'] == 'browser_url').single['domain'], 'adult site (blocked)');
    expect(tomorrow.through, '2026-12-05');
  });

  // Against the real Assimilis HES API code (controlplane + organelle/hes), started by a script that pairs a device
  // and queues one popup, then writes {bundle, revoked_token} to HES_API_INFO.
  final info = Platform.environment['HES_API_INFO'];
  group('live Assimilis HES API', () {
    late Map<String, dynamic> j;
    setUpAll(() => j = jsonDecode(File(info!).readAsStringSync()) as Map<String, dynamic>);

    test('a revoked device token is refused with a re-pair message', () async {
      final b = {...(j['bundle'] as Map), 'token': j['revoked_token']};
      HesApi.instance.debugPairing = HesPairing.parse(jsonEncode(b));
      await expectLater(HesApi.instance.pair(jsonEncode(b)), throwsA(isA<HesApiError>().having((e) => e.message, 'm', contains('Pair it again'))));
    });

    test('a popup signed with another secret is dropped (the real one is still waiting)', () async {
      final b = {...(j['bundle'] as Map), 'hmac_secret': 'not-the-device-secret'};
      HesApi.instance.debugPairing = HesPairing.parse(jsonEncode(b));
      expect(await HesApi.instance.pendingPopups(), isEmpty);
    });

    test('pair, send a week, read it back on the server, get the signed popup', () async {
      HesApi.instance.debugPairing = HesPairing.parse(jsonEncode(j['bundle']));
      expect(await HesApi.instance.pair(jsonEncode(j['bundle'])), 'Paired with Assimilis as Galaxy A14.');

      final now = DateTime.now();
      final days = [
        for (var i = 7; i >= 0; i--)
          () {
            final d = now.subtract(Duration(days: i, hours: 4));
            final key = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
            final wake = DateTime(d.year, d.month, d.day, 7);
            return DaySignals(date: key, unlocks: 140, sleepMin: 300, sleepStart: wake.subtract(const Duration(minutes: 300)), sleepEnd: wake,
                apps: {'com.zhiliaoapp.musically': 95, 'com.instagram.android': 40, 'com.google.android.apps.authenticator2': 1});
          }(),
      ];
      var sent = 0;
      var through = '', sleepThrough = '';
      for (final d in days) {
        final b = HesApi.itemsFor([d], after: through, sleepAfter: sleepThrough, labels: {'com.zhiliaoapp.musically': 'TikTok', 'com.instagram.android': 'Instagram'});
        if (b.items.isEmpty) continue;
        final r = await HesApi.instance.pushTelemetry(b.items);
        expect(r.scrubbed, 0);
        sent += r.accepted;
        through = b.through;
        sleepThrough = b.sleepThrough;
      }
      expect(sent, greaterThan(7 * 140));

      // What Assimilis now knows (read with the same device token).
      final p = HesApi.instance.debugPairing!;
      final r = await HttpClient().getUrl(Uri.parse('${p.serverUrl}/assimilis-api/v1/hes/telemetry?days=14')).then((q) {
        q.headers.set('Authorization', 'Bearer ${p.token}');
        return q.close();
      });
      final t = (jsonDecode(await r.transform(utf8.decoder).join()) as Map)['telemetry'] as Map;
      final text = jsonEncode(t);
      expect(text, contains('TikTok'));
      expect(text, isNot(contains('authenticator')));
      expect(text, contains('distraction'));

      final pops = await HesApi.instance.pendingPopups();
      expect(pops.single.title, 'Bedtime Recovery Guard');
      expect(pops.single.text, 'Past bedtime. Phone down.');
      expect(pops.single.questTitle, 'Lights out now');
      await HesApi.instance.popupAction(pops.single.id, 'accept_quest');
      expect(await HesApi.instance.pendingPopups(), isEmpty);
    });

  }, skip: info == null ? 'set HES_API_INFO (see the comment above)' : false);
}
