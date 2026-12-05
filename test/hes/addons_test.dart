import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/brain/game_master.dart';
import 'package:hes/hes/brain/skills.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/ui/addon_view.dart';

/// What the forge_addon skill tells the AI to answer for "I need to watch my sugar, I just had a coke".
const _answer = '''{"reply":"Sugar Tracker online. That coke was 35 g.","actions":[
 {"type":"addon","name":"Sugar Tracker","domain":"nutrition","description":"Free sugar per day, aiming under 25 g","accent":"red",
  "fields":[{"key":"sugar","label":"Sugar","kind":"number","unit":"g"},{"key":"source","label":"From","kind":"text"},{"key":"Sugar","kind":"number"},{"key":"when","kind":"choice","options":[]}],
  "goal":{"field":"sugar","op":"max","value":25,"per":"day"},
  "views":[{"kind":"today"},{"kind":"bars","field":"sugar","days":7},{"kind":"streak"},{"kind":"list"},{"kind":"rocket"}],
  "log_words":["sugar","soda","coke","candy","ok"],
  "skill":"330 ml coke 35 g, Snickers 27 g."},
 {"type":"track","addon":"Sugar Tracker","values":{"sugar":35,"source":"can of coke","hack":"x"}}]}''';

void main() {
  late FixedClock clock;
  late HesState s;
  HesEngine e() => HesEngine(s, clock: clock);

  setUp(() {
    clock = FixedClock(DateTime(2026, 12, 5, 13));
    s = HesEngine.newPlayer(name: 'Jin', clock: clock);
  });

  test('"track my sugar": the AI answer becomes a checked tracker, and the first log lands', () {
    final r = BrainResult.parse(_answer, 'chatgpt', (x) => jsonDecode(x) as Map<String, dynamic>);
    expect(r.actions.map((a) => a.type), ['addon', 'track']);
    final f = Addons(e()).forge(r.actions[0].args);
    expect(f.created, isTrue);
    final a = f.addon;
    expect((a['fields'] as List).map((x) => x['key']), ['sugar', 'source']); // duplicate key and empty choice dropped
    expect(a['goal'], {'field': 'sugar', 'op': 'max', 'value': 25.0, 'per': 'day'});
    expect((a['views'] as List).map((v) => v['kind']), ['today', 'bars', 'streak', 'list']); // unknown view dropped
    expect(a['log_words'], ['sugar', 'soda', 'coke', 'candy']); // too-short words dropped

    final line = Addons(e()).log(Addons(e()).find('sugar tracker')!, (r.actions[1].args['values'] as Map).cast<String, dynamic>());
    expect(line, 'Logged to Sugar Tracker. Over the limit today: 35/25 g.');
    expect((a['entries'] as List).single['v'], {'sugar': 35.0, 'source': 'can of coke'});
    expect(s.events.first.summary, 'Sugar Tracker: Sugar 35 g, From can of coke');
    expect(e().unlocked(HesFeature.addons), isTrue); // Fog of War opens once the System forged one
  });

  test('evolving keeps the entries and bumps the version', () {
    Addons(e()).forge({'name': 'Water', 'fields': [{'key': 'ml', 'kind': 'number', 'unit': 'ml'}], 'goal': {'field': 'ml', 'op': 'min', 'value': 2500}});
    final w = Addons(e()).find('water')!;
    Addons(e()).log(w, {'ml': 500});
    final f = Addons(e()).forge({
      'name': 'water',
      'fields': [
        {'key': 'ml', 'kind': 'number', 'unit': 'ml'},
        {'key': 'cold', 'kind': 'check'},
      ],
    });
    expect(f.created, isFalse);
    expect(s.addons.length, 1);
    expect(f.addon['version'], 2);
    expect((f.addon['entries'] as List).length, 1);
    expect(f.addon['goal'], isNotNull); // not sent, so kept
    expect(Addons(e()).log(f.addon, {'ml': '750 ml', 'cold': 'yes'}), 'Logged to Water. 1250 ml to go today (1250/2500).');
    expect(() => Addons(e()).log(f.addon, {'nope': 1}), throwsArgumentError);
  });

  test('daily totals follow the 04:00 day; bars, streak and goal read them', () {
    Addons(e()).forge({'name': 'Sugar', 'fields': [{'key': 'g', 'kind': 'number'}], 'goal': {'field': 'g', 'op': 'max', 'value': 25}});
    final a = Addons(e()).find('sugar')!;
    a['createdAt'] = DateTime(2026, 11, 30).millisecondsSinceEpoch;
    for (final (d, g) in [(2, 20.0), (3, 10.0), (4, 24.0)]) {
      Addons(e()).log(a, {'g': g}, at: DateTime(2026, 12, d, 15));
    }
    Addons(e()).log(a, {'g': 30}, at: DateTime(2026, 12, 5, 2)); // 02:00 on the 5th still counts for the 4th
    expect(Addons(e()).dayTotal(a, 'g', '2026-12-04'), 54);
    expect(Addons(e()).series(a, 'g', days: 4).map((d) => d.value), [20, 10, 54, 0]);
    expect(Addons(e()).streak(a), 0); // the 4th broke it, today has nothing logged yet
    Addons(e()).log(a, {'g': 5});
    expect(Addons(e()).streak(a), 1);
    expect(Addons(e()).goalStatus(a)!.line, '5/25 today, 20 left.');
    Addons(e()).log(a, {'g': 1}, at: DateTime(2026, 11, 30, 12)); // older kept days do not matter once today is over
    Addons(e()).log(a, {'g': 25});
    expect(Addons(e()).streak(a), 0);
    Addons(e()).find('sugar')!['entries'].removeLast();

    final panel = addonPanel(e(), a);
    final kinds = (panel['sections'] as List).map((x) => x['kind']).toList();
    expect(kinds, ['metrics', 'bars', 'table']);
    final bars = (panel['sections'] as List)[1]['items'] as List;
    expect(bars.map((b) => b['tone']), ['good', 'good', 'good', 'good', 'good', 'bad', 'good']);
  });

  test('custom screens: size limit, the bridge data, and a page that cannot reach the network', () {
    final big = 'x' * (Addons.maxHtmlBytes + 1);
    final small = Addons(e()).forge({'name': 'Mood', 'fields': [{'key': 'mood', 'kind': 'rating', 'max': 5}], 'html': '<div id=r></div><script>function hesRender(H){r.textContent=H.today.mood}</script>'}).addon;
    expect((small['views'] as List).first['kind'], 'html');
    expect(Addons(e()).forge({'name': 'Mood', 'html': big}).addon['html'], small['html']); // too big: the old screen stays
    Addons(e()).log(Addons(e()).find('mood')!, {'mood': 9});
    final data = Addons(e()).bridgeData(Addons(e()).find('mood')!);
    expect(data['today'], {'mood': 5.0}); // clamped to the field's max
    expect((data['addon'] as Map).containsKey('html'), isFalse);
    final page = AddonScreen.page(data, '<p>hi</p>');
    expect(page, contains("default-src 'none'"));
    expect(page, contains("connect-src 'none'"));
    expect(AddonScreen.page({'x': '</script><script>alert(1)</script>'}, ''), isNot(contains('</script><script>alert(1)')));
  });

  test('the brain sees installed addons, and their words bring their playbook', () {
    Addons(e()).forge(BrainResult.parse(_answer, 'x', (x) => jsonDecode(x) as Map<String, dynamic>).actions.first.args);
    final sys = HesBrain.systemPrompt(e());
    expect(sys, contains('INSTALLED ADDONS'));
    expect(sys, contains('- Sugar Tracker [nutrition]: sugar:number(g), source:text · 0/25 g today, 25 g left.'));
    final skills = BrainSkill.fromAddons(s.addons);
    final picked = BrainSkill.pick(skills, 'just had a coke and some candy');
    expect(picked.single.name, 'addon: Sugar Tracker');
    expect(picked.single.body, contains('330 ml coke 35 g'));
    expect(BrainSkill.pick(skills, 'went for a run'), isEmpty);
  });

  test('the forge skill is picked for tracking requests', () {
    final forge = BrainSkill.parse('---\nname: forge_addon\nwhen: x\ntriggers: track, tracker, keep track, intake\n---\nbody');
    expect(BrainSkill.pick([forge], 'I need to keep track of my sugar intake').single.name, 'forge_addon');
  });

  test('the Game Master can forge one addon every 3 days', () {
    final gm = GameMaster(e());
    final out = gm.apply([
      const BrainAction('addon', {'name': 'Caffeine Tracker', 'fields': [{'key': 'mg', 'kind': 'number', 'unit': 'mg'}], 'why': 'Energy drinks before 3 bad nights'}),
    ]);
    expect(out.done, ['Addon: Caffeine Tracker']);
    expect(out.notices.single.title, 'NEW ADDON INSTALLED');
    clock.t = clock.t.add(const Duration(days: 2));
    expect(GameMaster(e()).apply([const BrainAction('addon', {'name': 'Screen Mood'})]).refused.single, contains('last 3 days'));
    expect(GameMaster(e()).brief(const []), contains('Caffeine Tracker [custom]'));
  });

  test('old checklist addons still load and show', () {
    s.addons.add({'id': 'addon-1', 'name': 'Skincare', 'domain': 'looksmax', 'description': 'AM/PM', 'items': [{'label': 'Cleanser', 'done': false}], 'createdAt': 1});
    final back = HesState.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
    expect(Addons(HesEngine(back, clock: clock)).find('skincare')!['items'], isNotEmpty);
    expect(addonPanel(HesEngine(back, clock: clock), back.addons.single)['sections'], isEmpty);
  });
}
