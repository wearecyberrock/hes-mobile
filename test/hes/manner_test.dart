import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/brain/hes_self.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/manner.dart';
import 'package:hes/hes/engine/team.dart';
import 'package:hes/hes/voice/hes_voice.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final noon = DateTime(2027, 1, 20, 12), night = DateTime(2027, 1, 20, 23, 30);

  /// [done] of 10 quests a day, oldest first, up to the day before [noon].
  Map<String, dynamic> days(List<int> done) => {
        'days': {for (final (i, n) in done.indexed) HesClock.dayKey(noon.subtract(Duration(days: done.length - i))): {'done': n, 'all': 10}}
      };

  test('on auto HES pushes harder when the numbers fall, and lets go when they rise', () {
    expect(Manner({}, noon).push, 'normal');
    expect(Manner(days([8, 8, 8, 8, 8, 8, 8, 2, 2, 2]), noon).push, 'hard');
    expect(Manner(days([8, 8, 8, 8, 8, 8, 8, 0, 0, 0]), noon).push, 'hard');
    expect(Manner(days([4, 4, 4, 4, 4, 4, 4, 9, 9, 9]), noon).push, 'soft');
  });

  test('it is loud and talkative by day, and quiet and short in quiet hours', () {
    final day = Manner({}, noon), late = Manner({}, night);
    expect((day.loudness, day.talk, late.loudness, late.talk), ('loud', 'chatty', 'normal', 'short'));
    expect(day.words, greaterThan(150));
    expect(Manner(days([8, 8, 8, 8, 8, 8, 8, 1, 1, 1]), noon).loudness, 'max');
  });

  test('what the player chose wins over auto, and a wrong word changes nothing', () async {
    final e = HesEngine(HesEngine.newPlayer());
    expect(await HesSelf.set(e.s, 'push', 'hard'), contains('push hard'));
    expect(await HesSelf.set(e.s, 'talk', 'short'), contains('talk short'));
    expect(await HesSelf.set(e.s, 'loudness', 'boom'), contains('auto, normal, loud, max'));
    final m = Manner(e.s.ext, noon);
    expect((m.push, m.talk, m.chosen('loudness')), ('hard', 'short', 'auto'));
    final p = HesBrain.systemPrompt(e);
    expect(p, allOf(contains('PUSH HARD'), contains('at most 40 words'), isNot(contains('under 80 words'))));
  });

  test('it pushes once, then waits before it pushes again', () {
    final ext = days([8, 8, 8, 8, 8, 8, 8, 2, 2, 2]);
    expect(Manner(ext, noon).brief(), contains('PUSH HARD'));
    Manner(ext, noon).answered();
    final soon = Manner(ext, noon.add(const Duration(minutes: 5)));
    expect(soon.brief(), allOf(contains('DO NOT PUSH'), isNot(contains('PUSH HARD'))));
    soon.answered(); // an answer without a push does not make it wait longer
    expect(Manner(ext, noon.add(const Duration(minutes: 31))).brief(), contains('PUSH HARD'));
  });

  test('the phone is turned up only when it stands lower, and never into headphones', () {
    final m = Manner({'manner': {'loudness': 'max'}}, noon);
    expect(m.volumeFor(at: 30, headphones: false), 100);
    expect(m.volumeFor(at: 100, headphones: false), isNull);
    expect(m.volumeFor(at: 30, headphones: true), isNull);
    expect(Manner({'manner': {'loudness': 'normal'}}, noon).volumeFor(at: 10, headphones: false), isNull);
  });

  test('a louder voice is asked of Fish Audio, and not when it is normal', () async {
    final sent = <Map>[];
    HesVoice.client = MockClient((r) async {
      sent.add(jsonDecode(r.body) as Map);
      return http.Response.bytes(List.filled(400, 1), 200);
    });
    addTearDown(() => HesVoice.client = http.Client());
    await HesVoice.instance.fishSpeech('hi', 'k', 'ref', HesVoice.defaultModel, db: 9);
    await HesVoice.instance.fishSpeech('hi', 'k', 'ref', HesVoice.defaultModel);
    expect((sent.first['prosody'] as Map)['volume'], 9);
    expect(sent.last.containsKey('prosody'), isFalse);
  });

  test('each mind has its own token count, and today starts again the next day', () {
    final t = Team({}), a = noon.millisecondsSinceEpoch, b = noon.add(const Duration(days: 1)).millisecondsSinceEpoch;
    t
      ..spend('lawyer', 1200, a)
      ..spend('lawyer', 300, a)
      ..spend('judge1', 500, a);
    expect((t.use('lawyer', a).today, t.use('lawyer', a).calls, t.othersToday(a)), (1500, 2, 2000));
    t.spend('lawyer', 100, b);
    expect((t.use('lawyer', b).today, t.use('lawyer', b).total, t.othersToday(b), t.othersTotal(b)), (100, 1600, 100, 2100));
    t.note('lawyer', 'They like short answers.', b);
    expect(t.use('lawyer', b).total, 1600); // a new memory does not wipe the count
    expect(t.lastActive('crowd', b), 0);
  });
}
