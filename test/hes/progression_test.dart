import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/brain/game_master.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/engine/progression.dart';

Map<String, dynamic> _decode(String s) => (jsonDecode(s) as Map).cast<String, dynamic>();

void main() {
  late FixedClock clock;
  late HesState s;
  late HesEngine e;

  setUp(() {
    clock = FixedClock(DateTime(2026, 12, 12, 10));
    s = HesEngine.newPlayer(name: 'Shakir', clock: clock);
    e = HesEngine(s, clock: clock);
  });

  group('the bug: a model asked to change the class had no action to do it with', () {
    test('a model answer with a profile action keeps the action (it used to be dropped)', () {
      final r = BrainResult.parse(
          '{"reply":"Class changed.","actions":[{"type":"profile","class":"Shadow Monarch","subclass":"Founder","title":"Agentsar","why":"runs his own AI company"}]}',
          'api',
          _decode);
      expect(r.actions.single.type, 'profile');
      expect(r.actions.single.str('class'), 'Shadow Monarch');
    });

    test('the system prompt tells every brain to use the profile action and shows the profile', () {
      s.profile.bio = 'solo founder in Jamaica, Agentsar YouTube channel';
      final p = HesBrain.systemPrompt(e);
      expect(p, contains('{"type":"profile"'));
      expect(p, contains('ABOUT THE PLAYER: solo founder in Jamaica'));
      expect(p, contains('achievements'));
    });

    test('applying it changes class, subclass, title and bio, and pins them', () {
      final r = Progression(e).applyProfile({'class': 'Shadow Monarch', 'subclass': 'Founder', 'title': 'Agentsar', 'bio': 'solo founder'});
      expect(s.profile.mainClass, 'Shadow Monarch');
      expect(s.profile.subclass, 'Founder');
      expect(s.profile.activeTitle, 'Agentsar');
      expect(s.profile.titles, contains('Agentsar'));
      expect(s.profile.classAuto, isFalse);
      expect(s.profile.titlePinned, isTrue);
      expect(s.profile.bio, 'solo founder');
      expect(r.notices.map((n) => n.tag), containsAll(['SYSTEM // CLASS CHANGE', 'SYSTEM // TITLE']));
      expect(r.done, hasLength(3));
      // Survives a save and load.
      final back = HesState.fromJson(_decode(jsonEncode(s.toJson())));
      expect(back.profile.mainClass, 'Shadow Monarch');
      expect(back.profile.classAuto, isFalse);
      expect(back.profile.titlePinned, isTrue);
      expect(back.profile.bio, 'solo founder');
    });

    test('"class auto" hands the class back to the stats', () {
      Progression(e).applyProfile({'class': 'Shadow Monarch'});
      s.xpTotal = 5000; // level 10+
      s.stats[StatId.INT] = 40;
      s.stats[StatId.WIS] = 30;
      Progression(e).applyProfile({'class': 'auto'});
      expect(s.profile.classAuto, isTrue);
      expect(s.profile.mainClass, 'Scholar');
      expect(s.profile.subclass, 'Strategist');
    });

    test('the Game Master cannot overwrite a class the player chose', () {
      Progression(e).applyProfile({'class': 'Shadow Monarch'});
      final out = GameMaster(e).apply([const BrainAction('class', {'main': 'Night Owl', 'why': 'late nights'})]);
      expect(s.profile.mainClass, 'Shadow Monarch');
      expect(out.refused.single, contains('player chose'));
    });
  });

  group('instant commands (work offline, no model)', () {
    test('change my class / set my title / call me', () {
      final c = InstantParser.parse('Change my class to Shadow Monarch with subclass Night Strategist')!;
      expect(c.actions.single.type, 'profile');
      expect(c.actions.single.str('class'), 'Shadow Monarch');
      expect(c.actions.single.str('subclass'), 'Night Strategist');
      final t = InstantParser.parse('set my title to iron will')!;
      expect(t.actions.single.str('title'), 'Iron Will');
      final n = InstantParser.parse('call me Shak')!;
      expect(n.actions.single.str('name'), 'Shak');
      expect(InstantParser.parse('change my class to auto')!.actions.single.str('class'), 'auto');
    });
  });

  group('continuous achievements', () {
    test('the first log, first clear and level milestones are awarded once, with AP', () {
      final ap = s.ap;
      final n1 = e.logActivity('did 40 push-ups', StatId.STR, xp: 20);
      expect(n1.map((n) => n.title), contains('FIRST STEP'));
      expect(Progression(e).has('first-log'), isTrue);
      expect(s.ap, greaterThan(ap));
      final again = e.logActivity('did 40 more', StatId.STR, xp: 20);
      expect(again.where((n) => n.title == 'FIRST STEP'), isEmpty);
      final q = e.addQuest(title: 'Read 10 pages', stat: StatId.INT);
      e.completeQuest(q.id); // (the first log may already have cleared a daily)
      expect(Progression(e).has('first-clear'), isTrue);
      expect(s.profile.achievements.where((a) => a['id'] == 'first-clear'), hasLength(1));
    });

    test('level 10 grants a title and wears it, unless the player pinned one', () {
      Progression(e).applyProfile({'title': 'Agentsar'});
      e.gain(kind: 'log', summary: 'big day', xp: 100000);
      expect(Progression(e).has('level-10'), isTrue);
      expect(s.profile.titles, contains('Seasoned'));
      expect(s.profile.activeTitle, 'Agentsar');
      s.profile.titlePinned = false;
      s.stats.updateAll((k, v) => 30); // rank C
      e.gain(kind: 'log', summary: 'another', xp: 10);
      expect(s.profile.titles, contains('C-Rank Hunter'));
      expect(s.profile.activeTitle, 'C-Rank Hunter');
    });

    test('the class follows the stats from level 5 while it is automatic', () {
      expect(s.profile.classAuto, isTrue);
      s.stats[StatId.STR] = 30;
      s.stats[StatId.DSC] = 25;
      final out = e.gain(kind: 'log', summary: 'lifted', xp: 3000);
      expect(e.level.level, greaterThanOrEqualTo(5));
      expect(s.profile.mainClass, 'Vanguard');
      expect(s.profile.subclass, 'Ascetic');
      expect(out.map((n) => n.tag), contains('SYSTEM // CLASS CHANGE'));
    });

    test('custom achievements from the Core: deduped and capped at 3 a day', () {
      final p = Progression(e);
      expect(p.awardCustom('First Client', 'Closed the first paying client'), isNotNull);
      expect(p.awardCustom('first client', 'again'), isNull);
      expect(p.awardCustom('Two', ''), isNotNull);
      expect(p.awardCustom('Three', ''), isNotNull);
      expect(p.awardCustom('Four', ''), isNull);
      expect(p.refusal, contains('3'));
    });

    test('an older save is seeded from its log instead of starting at zero', () {
      for (var i = 0; i < 12; i++) {
        e.event('quest', 'Quest cleared: q$i');
      }
      s.ext.remove('tally');
      expect(Progression(e).tally['quest'], 12);
      Progression(e).check();
      expect(Progression(e).has('quests-10'), isTrue);
    });
  });
}
