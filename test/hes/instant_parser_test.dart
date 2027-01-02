import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';

void main() {
  final now = DateTime(2026, 12, 5, 9);
  BrainAction? one(String s) {
    final r = InstantParser.parse(s, now: now);
    return r == null || r.actions.isEmpty ? null : r.actions.single;
  }

  test('conversation is never logged as XP', () {
    expect(InstantParser.parse('How are you', now: now), isNull);
    expect(InstantParser.parse('what should I do today?', now: now), isNull);
    expect(InstantParser.parse('make me a cutting plan', now: now), isNull);
  });

  test('an order to read is not a report of reading', () {
    expect(InstantParser.parse('Read the note called Reply from the desktop and tell me what it says.', now: now), isNull);
    expect(one('read my last 3 messages')!.args, {'count': 3});
    expect(one('read 20 pages')!.str('stat'), 'INT');
    expect(one('I read my book')!.str('stat'), 'INT');
  });

  test('activity logs', () {
    final a = one('did 50 push-ups')!;
    expect(a.type, 'log');
    expect(a.str('stat'), 'STR');
    expect(one('studied 2 hours for comp2140')!.str('stat'), 'INT');
    expect(one('40 pushups')!.str('stat'), 'STR');
    expect(one('did skincare')!.str('stat'), 'CHA');
  });

  test('meals', () {
    final a = one('ate chicken and rice 650 cal 45g protein')!;
    expect(a.type, 'meal');
    expect(a.integer('calories'), 650);
    expect(a.integer('protein'), 45);
    expect(a.str('label'), 'chicken and rice');
  });

  test('guard commands', () {
    final a = one('lock tiktok')!;
    expect(a.type, 'guard');
    expect(a.str('app'), 'tiktok');
    expect(a.str('mode'), 'untilQuestsDone');
    final b = one('limit instagram to 20 minutes')!;
    expect(b.integer('minutes'), 20);
    expect(b.str('mode'), 'dailyLimit');
    expect(one('unblock the youtube app')!.str('app'), 'youtube');
  });

  test('a website is a site, not an app, and a reason goes to the brain', () {
    for (final t in ['block the website example.com', 'block example.com', 'Block www.example.com.']) {
      expect(one(t)!.type, 'block_site', reason: t);
      expect(one(t)!.str('site'), 'example.com', reason: t);
    }
    expect(one('unblock the site example.com')!.type, 'unblock_site');
    expect(one('unblock example.com')!.str('site'), 'example.com');
    expect(one('unblock example.com. I am just bored'), isNull);
    expect(one('unlock tiktok because I need it for class'), isNull);
    expect(one('unlock tiktok')!.type, 'unguard');
    expect(one('unlock my neighbours wifi'), isNull); // not an app: the brain says no
    expect(one('open the app called zibblefrop')!.str('app'), 'zibblefrop');
  });

  test('alarms', () {
    final a = one('set an alarm for 6:30am weekdays')!;
    expect(a.type, 'alarm');
    expect(a.integer('hour'), 6);
    expect(a.integer('minute'), 30);
    expect(a.args['days'], [1, 2, 3, 4, 5]);
    final b = one('wake me up at 7 pm')!;
    expect(b.integer('hour'), 19);
  });

  test('calendar reminders roll to tomorrow when the time has passed, and pop up at that time', () {
    final r = InstantParser.parse('remind me to call mom at 8am', now: now)!;
    final a = r.actions.first;
    expect(a.type, 'calendar');
    expect(a.str('title'), 'call mom');
    expect(DateTime.parse(a.str('start')), DateTime(2026, 12, 6, 8));
    final pop = r.actions.last;
    expect(pop.type, 'alert');
    expect(pop.str('title'), 'Call mom');
    expect(DateTime.parse(pop.str('at')), DateTime(2026, 12, 6, 8));
    final b = InstantParser.parse('remind me to submit lab at 5pm', now: now)!.actions.first;
    expect(DateTime.parse(b.str('start')), DateTime(2026, 12, 5, 17));
    expect(one('add gym to my calendar at 6pm')!.type, 'calendar'); // a calendar entry alone: no popup
  });

  test('phone control and search', () {
    expect(one('open spotify')!.type, 'open_app');
    expect(one('close tiktok')!.type, 'close_app');
    final y = one('search youtube for leg day form')!;
    expect(y.type, 'youtube');
    expect(y.str('query'), 'leg day form');
    expect(one('find videos on skincare routine')!.str('query'), 'skincare routine');
  });

  test('model answers: fenced JSON, bare JSON and plain text', () {
    Map<String, dynamic> dec(String s) => jsonDecode(s) as Map<String, dynamic>;
    final a = BrainResult.parse('Sure!\n```json\n{"reply":"Locked.","actions":[{"type":"guard","app":"tiktok"},{"type":"nope"}]}\n```', 'local', dec);
    expect(a.reply, 'Locked.');
    expect(a.actions.single.type, 'guard');
    final b = BrainResult.parse('{"actions":[{"type":"alarm","hour":6,"minute":0}]}', 'api', dec);
    expect(b.reply, 'Done.');
    final c = BrainResult.parse('I am doing great, focus on your quests.', 'local', dec);
    expect(c.actions, isEmpty);
    expect(c.reply, startsWith('I am'));
  });
}
