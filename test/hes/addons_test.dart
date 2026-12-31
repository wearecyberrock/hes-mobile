import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/brain/game_master.dart';
import 'package:hes/hes/brain/skills.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/signals/phone_signals.dart';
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
    expect(sys, contains('- Sugar Tracker [nutrition] v1: sugar:number(g), source:text · 0/25 g today, 25 g left.'));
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
    s.settings.addonAutoInstall = true;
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

  // ── Addons 2.0 ──

  DaySignals day(String date, {int? sleep, int screen = 0, Map<String, int> apps = const {}, int pickups = 0, bool complete = true}) =>
      DaySignals(date: date, sleepMin: sleep, sleepStart: sleep == null ? null : DateTime.parse('${date}T00:30:00'), screenMin: screen, apps: apps, pickups: pickups, complete: complete);

  test('auto fields fill from the phone, a week back, and update in place', () {
    final a = Addons(e()).forge({
      'name': 'Night Owl',
      'fields': [
        {'key': 'sleep', 'kind': 'rating', 'auto': 'sleep_hours'}, // a rating cannot hold hours: becomes a number
        {'key': 'tiktok', 'kind': 'count', 'unit': 'min', 'auto': 'app:TikTok'},
        {'key': 'mood', 'kind': 'rating', 'auto': 'rm -rf'}, // not a source: plain field
      ],
    }).addon;
    final fs = (a['fields'] as List).cast<Map>();
    expect(fs.map((f) => [f['kind'], f['auto']]), [['number', 'sleep_hours'], ['count', 'app:TikTok'], ['rating', null]]);
    final labels = {'com.zhiliaoapp.musically': 'TikTok'};
    final days = [
      day('2026-11-20', sleep: 300), // too old: before the week back-fill
      day('2026-12-01', sleep: 290, apps: {'com.zhiliaoapp.musically': 80, 'x': 5}),
      day('2026-12-04', sleep: 410, apps: {'com.zhiliaoapp.musically': 30}),
      day('2026-12-05', apps: {'com.zhiliaoapp.musically': 12}, complete: false),
    ];
    expect(Addons(e()).autofill(days, labels: labels), 3);
    expect(Addons(e()).dayTotal(a, 'sleep', '2026-12-04'), 6.83);
    expect(Addons(e()).dayTotal(a, 'tiktok', '2026-12-01'), 80);
    expect(Addons(e()).autofill(days, labels: labels), 0); // nothing new
    final later = [day('2026-12-05', apps: {'com.zhiliaoapp.musically': 47}, complete: false)];
    expect(Addons(e()).autofill(later, labels: labels), 1);
    expect(Addons(e()).dayTotal(a, 'tiktok', '2026-12-05'), 47); // replaced, not added
    expect((a['entries'] as List).length, 3);
    final at = (a['entries'] as List).map((en) => (en as Map)['at'] as int).toList();
    expect(at, [...at]..sort()); // kept in time order
  });

  test('automations: daily at a time, on a condition, once a day; after-log ones; quests are capped', () {
    final a = Addons(e()).forge({
      'name': 'Sugar',
      'fields': [{'key': 'g', 'kind': 'number', 'unit': 'g'}],
      'goal': {'field': 'g', 'op': 'max', 'value': 25},
      'rules': [
        {'when': 'daily', 'at': '21:00', 'if': {'field': 'g', 'op': '>', 'value': 25}, 'do': 'notice', 'level': 'urgent', 'title': 'Sugar over', 'body': '{value} g of {target}'},
        {'when': 'log', 'if': {'goal': 'missed'}, 'do': 'quest', 'title': 'Walk 15 min', 'hours': 99},
        {'when': 'daily', 'if': {'field': 'nope', 'op': '>', 'value': 1}, 'title': 'bad field'},
        {'when': 'daily', 'title': ''},
      ],
    }).addon;
    final rules = (a['rules'] as List).cast<Map>();
    expect(rules.length, 2);
    expect(rules[1]['hours'], 48);
    Addons(e()).log(a, {'g': 40});
    expect(Addons(e()).runRules('daily'), isEmpty); // 13:00: not yet
    final q = Addons(e()).runRules('log', only: a);
    expect(q.single.title, 'NEW QUEST');
    expect(s.quests.where((x) => x.title == 'Walk 15 min'), hasLength(1));
    expect(Addons(e()).runRules('log', only: a), isEmpty); // once a day
    clock.t = DateTime(2026, 12, 5, 21, 5);
    final n = Addons(e()).runRules('daily');
    expect(n.single.title, 'SUGAR OVER');
    expect(n.single.body, '40 g of 25');
    expect(n.single.level, NoticeLevel.urgent);
    expect(Addons(e()).runRules('daily'), isEmpty);
    clock.t = DateTime(2026, 12, 6, 21, 5); // next day, under the limit: the condition holds it back
    expect(Addons(e()).runRules('daily'), isEmpty);
  });

  test('suggestions: the System proposes, the player installs or declines (and is not asked again)', () {
    expect(s.settings.addonAutoInstall, isFalse);
    final out = GameMaster(e()).apply([
      const BrainAction('addon', {'name': 'Caffeine', 'fields': [{'key': 'mg', 'kind': 'number'}], 'why': 'Energy drinks before 3 bad nights'}),
    ]);
    expect(out.done, ['Suggested addon: Caffeine']);
    expect(out.notices.single.title, 'ADDON SUGGESTED');
    expect(s.addons, isEmpty);
    final x = Addons(e()).pending.single;
    expect(x['why'], 'Energy drinks before 3 bad nights');
    expect(Addons(e()).brief(), contains('Suggested, waiting for the player: Caffeine'));
    final f = Addons(e()).install('${x['id']}');
    expect(f.created, isTrue);
    expect(Addons(e()).pending, isEmpty);

    Addons(e()).suggest({'name': 'Gaming Hours', 'fields': [{'key': 'h', 'kind': 'number'}]});
    final g = Addons(e()).pending.single;
    Addons(e()).decline('${g['id']}');
    expect(Addons(e()).pending, isEmpty);
    expect(Addons(e()).suggest({'name': 'gaming hours'}), isNull);
    expect(Addons(e()).brief(), contains('Player declined (do not suggest again): Gaming Hours'));
  });

  test('suggestions from the phone\'s own numbers when no AI is reachable', () {
    final labels = {'com.instagram.android': 'Instagram'};
    final days = [
      for (var d = 1; d <= 4; d++) day('2026-12-0$d', sleep: 320, screen: 330, pickups: 120, apps: {'com.instagram.android': 95}),
    ];
    final ideas = Addons(e()).fromData(days, labels: labels);
    expect(ideas.map((x) => x.design['name']), ['Sleep Log', 'Screen Time', 'Instagram Minutes']);
    expect(ideas.first.why, contains('5h20'));
    final screen = Addons.spec(ideas[1].design, now: 0);
    expect(screen['goal'], {'field': 'minutes', 'op': 'max', 'value': 270.0, 'per': 'day'});
    expect((screen['rules'] as List).single['if'], {'goal': 'missed'});
    Addons(e()).forge(ideas.first.design);
    expect(Addons(e()).fromData(days, labels: labels).map((x) => x.design['name']), ['Screen Time', 'Instagram Minutes']);
  });

  test('a custom screen keeps its own data and its powers are limited', () {
    final a = Addons(e()).forge({'name': 'Planner', 'html': '<div></div>'}).addon;
    Addons(e()).save(a, {'todo': ['gym', 'read']});
    expect(Addons(e()).bridgeData(a)['store'], {'todo': ['gym', 'read']});
    expect(() => Addons(e()).save(a, 'x' * (Addons.maxStoreBytes + 1)), throwsArgumentError);
    expect(Addons(e()).screenQuest(a, 'Read 20 pages'), 'Quest added: Read 20 pages');
    Addons(e()).screenQuest(a, 'Gym');
    Addons(e()).screenQuest(a, 'Stretch');
    expect(() => Addons(e()).screenQuest(a, 'One more'), throwsArgumentError);
    expect(Addons(e()).bridgeData(a)['limits'], {'quest': 0, 'notify': 5, 'ask': 60, 'tell': 60});
    clock.t = clock.t.add(const Duration(days: 1));
    expect(Addons(e()).bridgeData(a)['limits'], {'quest': 3, 'notify': 5, 'ask': 60, 'tell': 60}); // a new day
    final page = AddonScreen.page(Addons(e()).bridgeData(a, phone: [day('2026-12-05', sleep: 400)]), '');
    for (final fn in ['hesSave', 'hesQuest', 'hesNotify', 'hesAsk', 'hesLog']) {
      expect(page, contains('function $fn('));
    }
    expect(page, contains('"sleepHours":6.7'));
    expect((Addons(e()).bridgeData(a)['addon'] as Map).containsKey('store'), isFalse);
  });

  test('evolving keeps automations that already fired today quiet', () {
    final a = Addons(e()).forge({'name': 'Water', 'fields': [{'key': 'ml', 'kind': 'number'}], 'rules': [{'when': 'log', 'do': 'notice', 'title': 'Sip logged'}]}).addon;
    Addons(e()).log(a, {'ml': 200});
    expect(Addons(e()).runRules('log', only: a), hasLength(1));
    final b = Addons(e()).forge({'name': 'Water', 'rules': [{'when': 'log', 'do': 'notice', 'title': 'Sip logged'}, {'when': 'log', 'do': 'notice', 'title': 'New one'}]}).addon;
    expect(Addons(e()).runRules('log', only: b).map((n) => n.title), ['NEW ONE']);
  });
}
