// Popups: the checks on a popup design (brain, add-on or the Popups screen), and the add-on "alerts" permission.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/addon_perms.dart';
import 'package:hes/hes/engine/alerts.dart';
import 'package:hes/hes/tools/addon_fetch.dart';
import 'package:hes/hes/ui/addon_view.dart';

void main() {
  final now = DateTime(2026, 12, 14, 13, 0);

  group('AlertSpec.clean', () {
    test('a title is enough: one card now, done ends it, escalation on', () {
      final s = AlertSpec.clean({'title': 'Drink water'}, now: now);
      expect(s['id'], 'drink-water');
      expect(s['style'], 'card');
      expect(s['every'], 0);
      expect(s['done'], 'end');
      expect(s['at'], greaterThan(now.millisecondsSinceEpoch));
      expect((s['escalate'] as Map)['on'], true);
      expect(s['after'], 15); // ignored, it comes back in 15 min
      expect(s['buttons'], [
        {'id': 'done', 'label': 'DONE', 'as': 'done'}
      ]);
      expect(s['owner'], 'hes');
    });

    test('no title is refused', () {
      expect(() => AlertSpec.clean({'body': 'x'}, now: now), throwsArgumentError);
    });

    test('times: HH:MM is the next one, "in" is minutes, a past ISO time is refused', () {
      final later = AlertSpec.clean({'title': 'a', 'at': '14:30'}, now: now);
      expect(DateTime.fromMillisecondsSinceEpoch(later['at'] as int), DateTime(2026, 12, 14, 14, 30));
      final tomorrow = AlertSpec.clean({'title': 'a', 'at': '9am'}, now: now);
      expect(DateTime.fromMillisecondsSinceEpoch(tomorrow['at'] as int), DateTime(2026, 12, 15, 9, 0));
      final inX = AlertSpec.clean({'title': 'a', 'in': 30}, now: now);
      expect(inX['at'], now.add(const Duration(minutes: 30)).millisecondsSinceEpoch);
      expect(() => AlertSpec.clean({'title': 'a', 'at': '2026-12-01T10:00:00'}, now: now), throwsArgumentError);
    });

    test('repeating: "2h" is 120 min, done means acknowledge, window and days are kept', () {
      final s = AlertSpec.clean({'title': 'Water', 'every': '2h', 'window': '8am-10pm', 'days': 'weekdays'}, now: now);
      expect(s['every'], 120);
      expect(s['done'], 'ack');
      expect(s['window'], '08:00-22:00');
      expect(s['days'], [1, 2, 3, 4, 5]);
      expect(AlertSpec.clean({'title': 'x', 'days': [1, 2, 3, 4, 5, 6, 7]}, now: now).containsKey('days'), isFalse);
    });

    test('a weekly one keeps its hour when today is another day', () {
      final sat = DateTime(2027, 1, 2, 12);
      for (final every in [1440, 10080]) {
        final s = AlertSpec.clean({'title': 'Garbage', 'at': '09:00', 'every': every, 'days': [1]}, now: sat);
        expect(DateTime.fromMillisecondsSinceEpoch(s['at'] as int), DateTime(2027, 1, 4, 9)); // not Monday 00:00
      }
      final a = InstantParser.parse('every monday at 9 remind me take out the garbage', now: sat)!.actions.single;
      expect((a.type, a.str('title'), '${a.args['days']}', a.str('at')), ('alert', 'Take out the garbage', '[1]', DateTime(2027, 1, 4, 9).toIso8601String()));
    });

    test('an add-on\'s popup: its id is prefixed, it can never pop up more than every 5 minutes', () {
      final s = AlertSpec.clean({'title': 'Log your glass', 'every': 1}, now: now, owner: 'addon:addon-1', ownerName: 'Water');
      expect(s['id'], 'addon-1:log-your-glass');
      expect(s['every'], AlertSpec.addonMinGap);
      expect(s['tag'], 'WATER');
      expect((s['escalate'] as Map)['min'], greaterThanOrEqualTo(AlertSpec.addonMinGap));
    });

    test('buttons: at most 3, kinds guessed from the label, logs kept, ids unique', () {
      final b = AlertSpec.buttons([
        {'label': 'Drank it', 'log': {'glasses': 1}},
        '10 min later',
        {'label': 'Skip'},
        {'label': 'Open'},
      ]);
      expect(b.length, 3);
      expect(b[0], {'id': 'drank-it', 'label': 'Drank it', 'as': 'done', 'log': {'glasses': 1}});
      expect(b[1]['as'], 'snooze');
      expect(b[1]['min'], 10);
      expect(b[2]['as'], 'ignore');
      final same = AlertSpec.buttons(['OK', 'OK']);
      expect(same[0]['id'], isNot(same[1]['id']));
      expect(AlertSpec.buttons(null, snooze: 15).map((x) => x['as']), ['done', 'snooze']);
    });

    test('hard: true is a wait and a hold; a map is clamped; the phrase is kept', () {
      expect(AlertSpec.clean({'title': 'a', 'hard': true}, now: now)['hard'], {'wait': 10, 'hold': 2});
      expect(AlertSpec.clean({'title': 'a', 'hard': {'wait': 999, 'hold': 50, 'type': 'I did it'}}, now: now)['hard'], {'wait': 120, 'hold': 10, 'type': 'I did it'});
    });

    test('watch-only: no time and a watched app means it waits for the app', () {
      final s = AlertSpec.clean({'title': 'Study first'}, now: now, watch: ['com.zhiliaoapp.musically', 'not a package']);
      expect(s['at'], 0);
      expect(s['watch'], ['com.zhiliaoapp.musically']);
    });

    test('colours: names and hex, anything else falls back', () {
      expect(AlertSpec.color('red'), '#FF5252');
      expect(AlertSpec.color('#00ff00'), '#00FF00');
      expect(AlertSpec.color('javascript:alert(1)'), isNull);
      expect(AlertSpec.clean({'title': 'a', 'style': 'full'}, now: now)['color'], AlertSpec.colors['red']);
    });

    test('lines for the brain and the log', () {
      final s = AlertSpec.clean({'title': 'Water', 'every': 120}, now: now)
        ..['state'] = {'level': 2, 'ignored': 3, 'next': DateTime(2026, 12, 14, 15).millisecondsSinceEpoch};
      expect(AlertSpec.line(s, now: now), contains('level 2, ignored 3×; next today 15:00'));
      expect(AlertSpec.eventLine({'kind': 'wrong', 'title': 'Study', 'detail': 'You opened TikTok', 'level': 2}), 'Caught: "Study" (You opened TikTok) → level 2');
      expect(AlertSpec.decodeList('not json'), isEmpty);
    });
  });

  group('the brain', () {
    test('knows the popup actions', () {
      expect(BrainAction.types, containsAll(['alert', 'alert_cancel', 'alert_bump']));
    });
  });

  group('add-ons', () {
    test('calling hesAlert needs the alerts permission, and the bridge has it', () {
      expect(AddonPerms.declared(const [], html: '<script>hesAlert({title:"x"})</script>'), ['alerts']);
      expect(AddonPerms.norm('popups'), 'alerts');
      final page = AddonScreen.page({}, '<p>hi</p>');
      expect(page, contains('function hesAlert('));
      expect(page, contains('function hesAlertBump('));
    });

    test('the owner approves once, then HES sets the popup for that add-on', () async {
      final ext = <String, dynamic>{};
      var asked = 0;
      final calls = <String>[];
      final io = AddonIo(
        location: () async => null,
        tile: (z, x, y) async => (bytes: Uint8List(0), cached: false),
        image: (url, {allowHost}) async => (dataUrl: '', bytes: 0, type: ''),
        youtube: (q) async => const [],
        open: (u) async => false,
        camera: () async => null,
        pickFile: (a) async => null,
        consent: (name, perm) async {
          asked++;
          return true;
        },
        popup: (addon, cap, m) async {
          calls.add('$cap ${addon['id']}');
          return {'ok': true};
        },
      );
      final caps = AddonCapabilities(AddonGate(() => ext), io, changed: () {});
      final addon = <String, dynamic>{'id': 'addon-1', 'name': 'Water', 'perms': ['alerts']};
      expect(await caps.handle(addon, {'cap': 'alert', 'spec': {'title': 'Drink'}}), {'ok': true});
      expect(await caps.handle(addon, {'cap': 'alerts'}), {'ok': true});
      expect(asked, 1);
      expect(calls, ['alert addon-1', 'alerts addon-1']);
      // An add-on that never declared it is refused without asking.
      final other = <String, dynamic>{'id': 'addon-2', 'name': 'Chess'};
      expect((await caps.handle(other, {'cap': 'alert', 'spec': {'title': 'x'}}))['error'], contains('not one of'));
      expect(asked, 1);
    });
  });
}
