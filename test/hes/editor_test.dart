import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/engine/editor.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/icm_memory.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/engine/overlay_engine.dart';
import 'package:hes/hes/engine/plan.dart';
import 'package:hes/hes/engine/script_engine.dart';

/// The agent can change or remove anything the player keeps, every change can be undone, and nothing else moves.
void main() {
  late HesEngine e;
  late HesEditor ed;
  setUp(() {
    final clock = FixedClock(DateTime(2026, 12, 21, 9));
    e = HesEngine(HesEngine.newPlayer(clock: clock), clock: clock);
    e.rollover();
    ed = HesEditor(e);
  });

  test('every kind can be changed, removed and brought back', () {
    e.addQuest(title: 'Ship the page', stat: StatId.INT);
    e.s.dailies.add(DailyTemplate(id: 'd-user-1', title: 'Drink water', stat: StatId.VIT));
    e.addAlarm(6, 30, label: 'Gym bus', weekdays: [1]);
    e.logMeal('Rice bowl', 650, protein: 30);
    ed.apply({'what': 'reward', 'add': true, 'set': {'name': 'Cinema', 'cost': 300}});
    e.addSkill('Spanish', StatId.INT);
    IcmMemory(e.s).remember('Sister is called Kay');
    OverlayEngine(e.s.ext).upsert(HesOverlayRule.fromJson({'id': 'o1', 'name': 'Water nudge', 'mode': 'card'}));
    ScriptEngine(e.s.ext).upsert(HesScript.fromJson({'id': 's1', 'name': 'Morning mix', 'steps': [{'kind': 'wait'}]}));
    e.event('log', 'did 20 pushups');
    final a = Addons(e)..forge({'name': 'Sugar', 'domain': 'food', 'fields': [{'key': 'sugar', 'label': 'Sugar', 'kind': 'number'}]});
    a.log(a.find('Sugar')!, {'sugar': 30});

    Object? name(String what, String key) => switch (what) {
          'quest' => e.s.quests.where((q) => q.title == key).firstOrNull,
          'daily' => e.s.dailies.where((d) => d.title == key).firstOrNull,
          'alarm' => e.s.alarms.where((x) => x.label == key).firstOrNull,
          'meal' => e.s.meals.where((m) => m.label == key).firstOrNull,
          'reward' => e.s.shop.where((x) => x.name == key).firstOrNull,
          'skill' => e.s.skills.where((x) => x.name == key).firstOrNull,
          'memory' => IcmMemory(e.s).facts.where((f) => f.text == key).firstOrNull,
          'popup' => OverlayEngine(e.s.ext).byName(key),
          'script' => ScriptEngine(e.s.ext).byName(key),
          'addon' => e.s.addons.where((x) => x['name'] == key).firstOrNull,
          _ => e.s.events.where((x) => x.summary == key).firstOrNull,
        };
    for (final (what, was, field) in [
      ('quest', 'Ship the page', 'title'), ('daily', 'Drink water', 'title'), ('alarm', 'Gym bus', 'label'), ('meal', 'Rice bowl', 'label'), ('reward', 'Cinema', 'name'), ('skill', 'Spanish', 'name'), //
      ('memory', 'Sister is called Kay', 'text'), ('popup', 'Water nudge', 'name'), ('script', 'Morning mix', 'name'), ('log', 'did 20 pushups', 'summary'), ('addon', 'Sugar', 'name'),
    ]) {
      ed.apply({'what': what, 'match': was, 'set': {field: 'Zebra $what'}});
      expect(name(what, 'Zebra $what'), isNotNull, reason: '$what changed');
      expect(name(what, was), isNull, reason: '$what renamed');
      ed.apply({'undo': true});
      expect(name(what, was), isNotNull, reason: '$what undone');
      ed.apply({'what': what, 'match': was, 'remove': true});
      expect(ed.failed, isFalse, reason: what);
      expect(name(what, was), isNull, reason: '$what removed');
      ed.apply({'undo': true});
      expect(name(what, was), isNotNull, reason: '$what brought back');
    }

    final n = e.s.events.length;
    ed.apply({'what': 'entry', 'addon': 'Sugar', 'match': 'last', 'set': {'values': {'sugar': '25', 'ghost': 1}}});
    expect((a.find('Sugar')!['entries'] as List).single['v'], {'sugar': 25.0});
    expect(e.s.events.length, n);
  });

  test('the gym, the weekly score and the body profile', () {
    ed.apply({'what': 'gym', 'day': 3, 'set': {'items': ['Squat']}});
    expect(ed.failed, isTrue); // no plan yet
    final p = Plan(e)..importMap(Plan.starter());
    ed.apply({'what': 'gym', 'day': 3, 'set': {'name': 'Core', 'items': [{'name': 'Plank', 'sets': 3, 'low': 30, 'high': 60}]}});
    expect(p.gymDay(3)!.name, 'Core');
    ed.apply({'undo': true});
    expect(p.gymDay(3), isNull);
    ed.apply({'what': 'score', 'match': 'real rest', 'set': {'passed': true}});
    expect(p.score(p.week, p.criteria.last.id), isTrue);
    ed.apply({'what': 'criteria', 'set': {'items': ['Slept', 'Studied']}});
    expect(p.criteria.map((c) => c.text), ['Slept', 'Studied']);
    ed.apply({'what': 'about', 'set': {'height': '180 cm', 'pin': '1234'}});
    expect(SoulBodyProfile(e.s.ext).raw.keys, isNot(contains('pin')));
    expect(SoulBodyProfile(e.s.ext).get('height'), '180 cm');
  });

  test('a removal counts however the model writes it', () {
    for (final a in <Map<String, dynamic>>[
      {'remove': 'true'},
      {'set': <String, dynamic>{'remove': true}},
      {'set': const <String, bool>{'remove': true}},
    ]) {
      e.logActivity('Read the note called Reply', StatId.INT);
      expect(ed.apply({'what': 'log', 'match': 'Read the note', ...a}), startsWith('Removed the log'), reason: '$a');
      expect(e.s.events.where((x) => x.summary.contains('Read the note')), isEmpty);
    }
  });

  test('what is earned, protected or unclear does not move', () {
    e.addQuest(title: 'Read A', stat: StatId.INT);
    e.addQuest(title: 'Read B', stat: StatId.INT);
    e.s.quests.add(Quest(id: 'rec', title: '20 push-ups', kind: QuestKind.recovery, stat: StatId.STR));
    final was = e.s.toJson().toString();
    for (final a in <Map<String, dynamic>>[
      {'what': 'coins', 'set': {'coins': 9999}},
      {'what': 'security', 'set': {'pin': ''}},
      {'what': 'quest', 'match': 'read', 'remove': true}, // two of them
      {'what': 'quest', 'match': 'push-ups', 'remove': true},
      {'what': 'quest', 'match': 'Read A', 'set': {'xp': 5000, 'completed': true}},
      {'what': 'quest', 'match': 'nothing like it', 'remove': true},
      {'what': 'alarm'},
      {'undo': true},
      {},
    ]) {
      expect(ed.apply(a), isNotEmpty);
      expect(ed.failed, isTrue, reason: '$a');
    }
    expect(e.s.toJson().toString(), was);
  });

  test('a popup that changed asks for its permissions again', () {
    final o = OverlayEngine(e.s.ext)..upsert(HesOverlayRule.fromJson({'id': 'o1', 'name': 'Nudge', 'mode': 'card', 'perms': ['overlay']}));
    o.grantAll('o1');
    ed.apply({'what': 'popup', 'match': 'Nudge', 'set': {'html': '<b>new</b>'}});
    expect(OverlayEngine(e.s.ext).byId('o1')!.grants, isEmpty);
  });

  test('"undo that" works with no brain', () => expect(InstantParser.parse('undo that')!.actions.single.args, {'undo': true}));
}
