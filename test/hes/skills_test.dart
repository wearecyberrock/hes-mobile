import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/skills.dart';

void main() {
  final all = [for (final f in BrainSkill.files) BrainSkill.parse(File('assets/skills/$f.md').readAsStringSync())];

  test('every skill file parses with a role, triggers and a body', () {
    expect(all.map((s) => s.name), BrainSkill.files);
    for (final s in all) {
      expect(s.when, isNotEmpty, reason: s.name);
      expect(s.triggers, isNotEmpty, reason: s.name);
      expect(s.body.length, greaterThan(200), reason: s.name);
      expect(s.body, isNot(startsWith('---')), reason: s.name);
    }
    expect(all.where((s) => s.photo).map((s) => s.name), ['food_scan', 'workout', 'looksmax_scan', 'document_read']);
  });

  List<String> pick(String text, {bool photo = false}) => BrainSkill.pick(all, text, photo: photo).map((s) => s.name).toList();

  test('the message picks the playbook', () {
    expect(pick('ate chicken and rice for lunch'), ['food_scan']);
    expect(pick('bench 60kg 3 sets of 8 then squats'), ['workout']);
    expect(pick('why am I so tired, I slept badly'), ['sleep_coach']);
    expect(pick('give me a weekly review'), ['life_review']);
    expect(pick('how is my skin and haircut'), ['looksmax_scan']);
    expect(pick('hello there'), isEmpty);
    expect(pick('practice'), isEmpty, reason: '"pr" only as a word');
  });

  test('a photo brings the photo playbooks, narrowed by the words', () {
    expect(pick('', photo: true), ['food_scan', 'workout', 'looksmax_scan', 'document_read']);
    expect(pick('my lunch', photo: true), ['food_scan']);
    expect(pick('rate my outfit', photo: true), ['looksmax_scan']);
  });

  test('the prompt carries chosen skills in full, others as an index, and the card spec', () {
    final s = BrainSkill.section(all, [all.first]);
    expect(s, contains('### SKILL food_scan'));
    expect(s, contains('- workout:'));
    expect(s, isNot(contains('### SKILL workout')));
    expect(s, contains('"template":"panel"'));
    expect(BrainSkill.section(all, const []), isNot(contains('CARDS:')));
  });

  test('cards come through the answer parser, junk is dropped', () {
    final raw = 'Here you go\n```json\n${jsonEncode({
      'reply': 'About 650 kcal.',
      'actions': [
        {'type': 'meal', 'label': 'rice bowl', 'calories': 650, 'protein': 45},
      ],
      'cards': [
        {'template': 'food', 'title': 'Rice bowl', 'data': {'total': {'kcal': 650}}},
        {'no': 'template'},
        'junk',
      ],
    })}\n```';
    final r = BrainResult.parse(raw, 'chatgpt', (s) => jsonDecode(s) as Map<String, dynamic>);
    expect(r.reply, 'About 650 kcal.');
    expect(r.actions.single.type, 'meal');
    expect(r.cards.single['template'], 'food');
  });
}
