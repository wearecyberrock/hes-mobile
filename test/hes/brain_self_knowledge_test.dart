// The System knows its own data: what was entered into the addons (numbers, text answers, a screen's own storage),
// what it was told to remember, the day's log and settings, how HES works, and can ask to read more.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/engine/addons.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';

void main() {
  late FixedClock clock;
  late HesState s;
  HesEngine e() => HesEngine(s, clock: clock);

  setUp(() {
    clock = FixedClock(DateTime(2026, 12, 6, 13));
    s = HesEngine.newPlayer(name: 'Jin', clock: clock);
    final a = Addons(e());
    a.forge({
      'name': 'Sugar Tracker',
      'domain': 'nutrition',
      'fields': [
        {'key': 'sugar', 'label': 'Sugar', 'kind': 'number', 'unit': 'g'},
        {'key': 'source', 'label': 'From', 'kind': 'text'},
      ],
      'goal': {'field': 'sugar', 'op': 'max', 'value': 25, 'per': 'day'},
    });
    a.forge({'name': 'Journal', 'domain': 'mind', 'fields': [{'key': 'entry', 'label': 'Entry', 'kind': 'text'}]});
    final sugar = a.find('sugar tracker')!;
    a.log(sugar, {'sugar': 20, 'source': 'juice'}, at: DateTime(2026, 12, 4, 9));
    a.log(sugar, {'sugar': 35, 'source': 'can of coke'}, note: 'after gym', at: DateTime(2026, 12, 6, 12));
    a.log(a.find('journal')!, {'entry': 'Felt sharp after the run'}, at: DateTime(2026, 12, 6, 8));
    sugar['store'] = {'favourite': 'dark chocolate'};
    s.facts.add('Exams start on 2026-12-14');
  });

  test('the brief carries what was entered, not only the addon design', () {
    final brief = Addons(e()).dataBrief();
    expect(brief, contains('Sugar Tracker: 2 entries'));
    expect(brief, contains('today Sugar 35 g'));
    expect(brief, contains('sugar 0/0/0/0/20/0/35')); // last 7 days, oldest → today
    expect(brief, contains('"after gym"'));
    expect(brief, contains('From can of coke'));
    expect(brief, contains('Felt sharp after the run')); // text answers are visible too
    expect(brief, contains('its screen saved: {"favourite":"dark chocolate"}'));
    expect(brief.length, lessThan(5000));
    expect(Addons(e()).dataBrief(budget: 120), contains('more addons: read them by name'));
  });

  test('the System prompt holds memory, the log, settings and the manual; the on-phone one stays short', () {
    final full = HesBrain.systemPrompt(e());
    expect(full, contains('MEMORY'));
    expect(full, contains('Exams start on 2026-12-14'));
    expect(full, contains('RECENT LOG'));
    expect(full, contains('Sugar Tracker: Sugar 35 g'));
    expect(full, contains('HOW HES WORKS'));
    expect(full, contains('SETTINGS: voice'));
    expect(full, contains('ADDON DATA'));
    expect(full, contains('{"type":"read"'));
    final small = HesBrain.systemPrompt(e(), compact: true);
    expect(small, contains('Exams start on 2026-12-14'));
    expect(small, contains('Sugar Tracker'));
    expect(small, isNot(contains('HOW HES WORKS')));
    expect(small.length, lessThan(full.length));
  });

  test('a read action returns every entry of an addon, or the log, meals and memory', () {
    final sugar = HesBrain.readFor(e(), const BrainAction('read', {'addon': 'sugar tracker', 'days': 30}));
    expect(sugar, contains('ADDON Sugar Tracker'));
    expect(sugar, contains('entries in the last 30 days: 2'));
    expect(sugar, contains('2026-12-04 09:00 Sugar 20 g, From juice'));
    expect(sugar, contains('12-06=35'));
    expect(HesBrain.readFor(e(), const BrainAction('read', {'addon': 'nope'})), allOf(contains('No addon called "nope"'), contains('Sugar Tracker'), contains('Journal')));
    final log = HesBrain.readFor(e(), const BrainAction('read', {'what': 'events', 'days': 7}));
    expect(log.indexOf('Journal'), lessThan(log.indexOf('Sugar 35'))); // oldest first
    expect(HesBrain.readFor(e(), const BrainAction('read', {'what': 'facts'})), contains('Exams start'));
  });

  test('read actions are kept by the parser and dropped from what runs after the second look', () {
    Map<String, dynamic> d(String x) => jsonDecode(x) as Map<String, dynamic>;
    final first = BrainResult.parse('{"reply":"","actions":[{"type":"read","addon":"Sugar Tracker","days":30},{"type":"block_site","site":"reddit.com"}]}', 'chatgpt', d);
    expect(first.actions.map((a) => a.type), ['read', 'block_site']);
    final second = BrainResult.parse('{"reply":"You averaged 27 g this month.","actions":[{"type":"read","what":"meals"},{"type":"remember","fact":"cut soda"}]}', 'chatgpt', d);
    final out = HesBrain.followUp(first, second);
    expect(out.reply, 'You averaged 27 g this month.');
    expect(out.actions.map((a) => a.type), ['block_site', 'remember']);
  });
}
