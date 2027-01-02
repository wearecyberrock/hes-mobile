import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/engine/alerts.dart';
import 'package:hes/hes/engine/engine.dart';
import 'package:hes/hes/engine/models.dart';
import 'package:hes/hes/hes_controller.dart';

/// The instant commands answer without asking a brain, so a wrong guess there does the wrong thing at once. Real
/// sentences, as people say them: what HES may do by itself, and what it has to leave to the brain.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2027, 1, 4, 12); // a Monday at noon
  List<BrainAction> all(String s) => InstantParser.parse(s, now: now)?.actions ?? const [];
  DateTime at(BrainAction a) => DateTime.parse(a.str('at', a.str('start')));

  test('a whole job, their own things and questions go to the brain', () {
    for (final s in [
      'open whatsapp and read my messages', 'open instagram and like Dana\'s last post', 'open youtube and play some music', 'open my notes',
      'start my workout', 'start studying with me', 'start a new chat', 'close all my apps', 'close the tab', 'kill the music', 'lock my phone',
      'search my notes for the wifi password', 'search my email for the letter', 'search messages from Dana about the party', 'look up Dana\'s number',
      'search instagram for barbers in kingston', 'block Dana\'s number', 'call me when you are done', 'call me tomorrow',
      'did mom text me', 'did I hit my goals today', 'did you text mom', 'did it rain yesterday', 'did the package come', 'read chapter 3 with me',
      '2 hours until my exam what should I revise', 'help me with my calculus homework', 'plan my day for tomorrow', 'what do I have tomorrow',
    ]) {
      expect(all(s), isEmpty, reason: s);
    }
  });

  test('said politely it is the same order', () {
    for (final s in ['open tiktok', 'Hey HES, can you please open TikTok for me', 'could you open tiktok please?', 'hes open tiktok']) {
      expect(all(s).single.type, 'open_app', reason: s);
      expect(all(s).single.str('app'), 'tiktok', reason: s);
    }
    expect(all('can you check my messages').single.type, 'messages');
  });

  test('reminders: an hour means the one a person means', () {
    expect(at(all('remind me to call mom at 5').last), DateTime(2027, 1, 4, 17));
    expect(at(all('remind me to call mom at 9').last), DateTime(2027, 1, 4, 21));
    expect(at(all('remind me to call mom at 05:00').last), DateTime(2027, 1, 5, 5));
    expect(at(all('remind me to call the bank tomorrow at 9').last), DateTime(2027, 1, 5, 9));
    expect(at(all('remind me tomorrow at 3 to call the bank').last), DateTime(2027, 1, 5, 15));
    expect(at(all('remind me at 5 to pick up the kids').last), DateTime(2027, 1, 4, 17));
    expect(at(all('remind me tonight at 8 to pray').last), DateTime(2027, 1, 4, 20));
    final d = all('remind me every day at 8am to drink water').single;
    expect((at(d), d.args['every'], d.str('title')), (DateTime(2027, 1, 5, 8), 1440, 'Drink water'));
    final w = all('remind me to pack lunch every weekday at 7am').single;
    expect(w.args['days'], [1, 2, 3, 4, 5]);
    expect(AlertSpec.clean(w.args, now: now)['every'], 1440);
  });

  test('the same words at another time are a second reminder, not a new time for the first', () {
    String id(String s) => AlertSpec.clean(all(s).last.args, now: now)['id'] as String;
    expect(id('remind me to take my pills at 9'), isNot(id('remind me to take my pills at 5')));
    expect(id('remind me to take my pills tomorrow at 9am'), isNot(id('remind me to take my pills on friday at 9am')));
    expect(id('remind me every day at 8am to take my pills'), isNot(id('remind me every day at 8pm to take my pills')));
    expect(id('remind me to take my pills at 9'), id('remind me to take my pills at 9pm'));
    final long = 'remind me to ${'really ' * 12}call mom';
    expect(id('$long at 5'), isNot(id('$long at 9')));
  });

  test('a popup with days of the week comes back, also when "every" was forgotten', () {
    final c = AlertSpec.clean({'title': 'Gym', 'at': '2027-01-05T18:00:00', 'days': [2, 4]}, now: now);
    expect(c['every'], 1440);
    expect(c['days'], [2, 4]);
    expect(AlertSpec.clean({'title': 'Once', 'at': '2027-01-05T18:00:00', 'days': []}, now: now)['every'], 0);
  });

  test('timers', () {
    for (final (s, sec, label) in [('set a timer for 10 minutes', 600, ''), ('10 minute timer', 600, ''), ('half an hour timer', 1800, ''), ('set a 90 second timer for plank', 90, 'Plank'), ('pasta timer for 8 minutes', 480, 'Pasta'), ('start a timer for an hour', 3600, '')]) {
      final a = all(s).single;
      expect((a.type, a.integer('seconds'), a.str('label')), ('timer', sec, label), reason: s);
    }
  });

  test('effort is counted from the effort', () {
    expect(all('hit the gym for an hour').single.args['amount'], 60);
    expect(all('finished my shift at 5').single.args['amount'], 0);
    expect(all('saved 5000 this week').single.integer('xp'), 15);
    expect(all('did the dishes').single.type, 'log');
  });

  test('stop words', () {
    for (final s in ['stop', 'Stop talking.', 'shut up', 'hes stop', 'cancel that', 'never mind', 'ok stop it']) {
      expect(InstantParser.isStop(s), isTrue, reason: s);
    }
    for (final s in ['stop blocking tiktok', 'stop everything', 'cancel my 3pm meeting', 'stop reading my messages']) {
      expect(InstantParser.isStop(s), isFalse, reason: s);
    }
  });

  test('"block tiktok for 2 hours" ends by itself and leaves the old rule as it was', () {
    final a = all('block tiktok for 2 hours').single;
    expect((a.type, a.str('app'), a.integer('for')), ('guard', 'tiktok', 120));
    final r = GuardRule(id: 'r', packageName: 'p', label: 'TikTok', mode: GuardMode.always)
      ..until = 1000
      ..was = {'enabled': true, 'mode': 'dailyLimit'};
    final back = GuardRule.fromJson(r.toJson());
    expect(back.lapse(999), isFalse);
    expect(back.lapse(1000), isTrue);
    expect((back.enabled, back.mode, back.until), (true, GuardMode.dailyLimit, null));
  });

  test('stop does not wait behind the answer it wants to end', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.assimilis.hes/system'), (_) async => null);
    final c = HesController()..state = HesEngine.newPlayer(name: 'Jin');
    c.thinkOverride = (_, _) => Future.delayed(const Duration(minutes: 5), () => 'late');
    final asked = c.send('write me a long story');
    await Future<void>.delayed(Duration.zero);
    expect(c.busy.value, isTrue);
    expect(await c.send('stop').timeout(const Duration(seconds: 2)), isNull);
    expect((await asked.timeout(const Duration(seconds: 2)))!.text, 'Stopped.');
    expect(c.busy.value, isFalse);
  }, timeout: const Timeout(Duration(seconds: 20)));
}
