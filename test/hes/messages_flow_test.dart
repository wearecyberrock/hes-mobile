import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:hes/hes/voice/hes_voice.dart';
import 'package:hes/phone_agent/services/task_executor.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bus = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final native = <MethodCall>[], said = <String>[];
  var hands = true, front = 'com.whatsapp', page = 0;
  var notes = <Map<String, dynamic>>[];
  late HesController hes;

  Map<String, Object?> bubble(String t, bool mine, int top) =>
      {'text': t, 'viewId': 'com.whatsapp:id/message_text', 'bounds': {'left': mine ? 500 : 40, 'top': top, 'right': mine ? 1040 : 560, 'bottom': top + 80}};
  final pages = [
    [('See you at 8', false), ('Ok', true)],
    [('Are you coming?', false), ('Yes', true), ('See you at 8', false)],
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues({'hes_brain_source': 'chatgpt'});
    TaskExecutor.pace = 0;
    native.clear();
    said.clear();
    (hands, front, page) = (true, 'com.whatsapp', 0);
    final at = DateTime.now().millisecondsSinceEpoch;
    notes = [
      for (var i = 0; i < 2; i++) {'app': 'WhatsApp', 'pkg': 'com.whatsapp', 'title': 'Dana Brown', 'text': 'See you at 8', 'at': at - 9000 + i},
      {'app': 'Messages', 'pkg': 'com.google.android.apps.messaging', 'title': 'Bank', 'text': 'Your code is 483920', 'at': at - 5000},
    ];
    bus.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (c) async {
      native.add(c);
      return switch (c.method) { 'notificationAccessOn' => true, 'accessibilityOn' => hands, 'recentNotifications' => jsonEncode(notes), _ => null };
    });
    bus.setMockMethodCallHandler(const MethodChannel('com.privateagent/accessibility'), (c) async => switch (c.method) {
          'getCurrentPackage' => front,
          'scroll' => ++page < pages.length,
          'dumpScreen' => [
              for (final (i, l) in pages[page.clamp(0, 1)].indexed) bubble(l.$1, l.$2, 400 + i * 200),
              {'text': '', 'isEditable': true, 'bounds': {'left': 20, 'top': 2200, 'right': 1060, 'bottom': 2300}},
            ],
          _ => true,
        });
    bus.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => null);
    Get.testMode = true;
    hes = HesController()..state = HesEngine.newPlayer(name: 'Jin');
    Get.put(hes);
    HesVoice.speakerOverride = (t) async => said.add(t);
    HesBrain.fakeSource = null;
  });
  tearDown(() {
    TaskExecutor.pace = 1;
    HesVoice.speakerOverride = null;
    HesBrain.fakeSource = null;
    Get.reset();
  });

  test('"read my messages": each one once, shown in full, said without the code', () async {
    final a = await hes.send('read my messages', aloud: true);
    expect('See you at 8'.allMatches(a!.text), hasLength(1));
    expect(a.text, contains('483920'));
    await pumpEventQueue();
    expect(said.join(' '), contains('Dana Brown says: See you at 8'));
    expect(said.join(' '), isNot(contains('483920')));
    expect('See you at 8'.allMatches(said.join(' ')), hasLength(1), reason: 'never twice');
  });

  test('what an action found is said, not only the first words', () async {
    HesBrain.fakeSource = (s, sys, input) async => '{"actions":[{"type":"messages","from":"Dana"}],"reply":"Here is what Dana wrote."}';
    final a = await hes.send('could you look at what Dana has for me', aloud: true);
    expect(a!.text, startsWith('Here is what Dana wrote.\n'));
    await pumpEventQueue();
    expect(said, ['Here is what Dana wrote.', 'Dana Brown says: See you at 8']);
  });

  test('previous messages: opens the chat, scrolls up, says who wrote what, never types', () async {
    final a = await hes.run(const BrainAction('messages', {'do': 'chat', 'from': '+1 876 555 0100', 'app': 'whatsapp', 'count': 4}));
    expect(a, '+1 876 555 0100: Are you coming?\nYou: Yes\n+1 876 555 0100: See you at 8\nYou: Ok');
    final live = native.where((c) => c.method == 'liveTask').toList();
    expect((live.first.arguments as Map)['hands'], isTrue, reason: 'the STOP button floats while HES is in the app');
    expect((live.last.arguments as Map)['title'], isNull);
  });

  test('without phone control it says what is missing and shows what it has', () async {
    hands = false;
    expect(await hes.run(const BrainAction('messages', {'do': 'chat', 'from': 'Dana'})), allOf(contains('See you at 8'), contains('HES Phone Control')));
  });

  test('two people with the name: one question', () async {
    notes.add({...notes.first, 'title': 'Dana Green', 'text': 'yo'});
    expect(await hes.run(const BrainAction('messages', {'from': 'Dana'})), 'Which Dana: Dana Brown, Dana Green?');
  });

  test('reading out by itself is a rule they set, and stays on the phone', () async {
    expect(hes.readAloudWhen, 'off');
    await hes.send('read my messages from Mom out loud when they come in');
    expect(hes.readAloudWhen, 'always');
    expect((hes.state.ext['aloud'] as Map)['from'], 'Mom');
    await hes.send('stop reading my messages');
    expect(hes.readAloudWhen, 'off');
  });

  test('an unfinished phone job takes the answer to its question', () {
    hes.state.ext['lastPhone'] = {'goal': 'text Sam', 'left': '1. open the chat', 'asked': 'Sam Brown or Sam Green?', 'at': DateTime.now().millisecondsSinceEpoch};
    final sys = HesBrain.systemPrompt(hes.e);
    expect(sys, allOf(contains('Sam Brown or Sam Green?'), contains('keep_going with "answer"'), contains('HOW YOU DECIDE')));
  });
}
