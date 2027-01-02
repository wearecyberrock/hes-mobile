// "make it 11" and "cancel that" right after a reminder or an alarm are about that one thing, and the phone agrees.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/act_log.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/last_made.dart';
import 'package:hes/hes/hes_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.assimilis.hes/system');
  final phone = <String, Map<String, dynamic>>{}; // what Android holds
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.testMode = true;
    phone.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      switch (c.method) {
        case 'alertSet':
          final m = jsonDecode('${(c.arguments as Map).values.first}') as Map<String, dynamic>;
          phone['${m['id']}'] = m;
          return m['at'];
        case 'alertList':
          return jsonEncode(phone.values.toList());
        case 'alertCancel':
          phone.remove('${(c.arguments as Map)['id']}');
      }
      return null;
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    Get.reset();
  });

  final now = DateTime(2027, 1, 2, 12);
  LastMade at(DateTime t) => LastMade(kind: 'alert', id: 'x', title: 'Call the dentist', at: t, setAt: now);

  test('it knows what belongs to the last thing and what does not', () {
    final ten = at(DateTime(2027, 1, 15, 10));
    expect(ten.wants('actually make it 11', now), DateTime(2027, 1, 15, 11));
    expect(at(DateTime(2027, 1, 15, 11)).wants('make it 1', now), DateTime(2027, 1, 15, 13));
    expect(ten.wants('no change it to 3:30 pm please', now), DateTime(2027, 1, 15, 15, 30));
    expect(ten.wants('move it to tomorrow at 9am', now), DateTime(2027, 1, 3, 9));
    for (final t in ['cancel that', 'ok cancel it', 'nah delete that one']) {
      expect(ten.wants(t, now), 'cancel', reason: t);
    }
    for (final t in ['make it shorter', 'make it 5 slides', 'cancel my subscription', 'delete it from my phone', 'change it to dark mode', 'stop', 'make it 45']) {
      expect(ten.wants(t, now), isNull, reason: t);
    }
    expect(ten.wants('cancel that', now.add(const Duration(minutes: 11))), isNull);
  });

  test('moving a reminder leaves one, cancelling leaves none', () async {
    final hes = Get.put(HesController()..state = HesEngine.newPlayer(name: 'Player One'));
    hes.state.settings.voiceOn = false;
    final day = DateTime.now().add(const Duration(days: 9)), ten = DateTime(day.year, day.month, day.day, 10);
    await hes.run(BrainAction('alert', {'id': 'dentist-10', 'title': 'Call the dentist', 'at': ten.toIso8601String()}), player: 'remind me');
    await hes.send('actually make it 11');
    expect(phone.values.map((p) => p['at']), [DateTime(day.year, day.month, day.day, 11).millisecondsSinceEpoch]);
    await hes.send('cancel that');
    expect(phone, isEmpty);
    expect(hes.chat.last.text, 'Reminder "Call the dentist" is cancelled.');
    expect(ActLog(hes.state.ext).all.last['changed'].toString(), contains('removed'));
  });

  test('"cancel that" after an alarm removes the alarm, not only the voice', () async {
    final hes = Get.put(HesController()..state = HesEngine.newPlayer(name: 'Player One'));
    hes.state.settings.voiceOn = false;
    await hes.run(const BrainAction('alarm', {'hour': 6, 'minute': 0}), player: 'wake me up at 6 tmrw');
    expect(hes.state.alarms.length, 1);
    await hes.send('make it 7');
    expect((hes.state.alarms.single.hour, hes.state.alarms.single.minute), (7, 0));
    await hes.send('cancel that');
    expect(hes.state.alarms, isEmpty);
  });
}
