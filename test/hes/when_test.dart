import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/when.dart';
import 'package:hes/hes/engine/alerts.dart';

void main() {
  final now = DateTime(2027, 1, 6, 13); // a Wednesday, one in the afternoon
  BrainAction? pop(String s) => InstantParser.parse(s, now: now)?.actions.where((a) => a.type == 'alert').firstOrNull;
  (String, DateTime) got(String s) => (pop(s)!.str('title'), DateTime.parse(pop(s)!.str('at')));

  test('a day said is the day it is set for', () {
    expect(got('remind me to go to the dentist on January 15 at 10am'), ('Go to the dentist', DateTime(2027, 1, 15, 10)));
    expect(got('remind me to submit my essay on friday at 5pm'), ('Submit my essay', DateTime(2027, 1, 8, 17)));
    expect(got('can you remind me to pay rent on the 1st'), ('Pay rent', DateTime(2027, 2, 1, 9)));
    expect(got('remind me tomorrow morning to submit the essay'), ('Submit the essay', DateTime(2027, 1, 7, 9)));
    expect(got('remind me the day after tomorrow at 10 to pick up the parcel'), ('Pick up the parcel', DateTime(2027, 1, 8, 10)));
    expect(got("don't let me forget to text Dana tonight"), ('Text Dana', DateTime(2027, 1, 6, 20)));
    expect(got('set a reminder for 6:30 pm to study physics'), ('Study physics', DateTime(2027, 1, 6, 18, 30)));
    expect(got('remind me at midnight to sleep'), ('Sleep', DateTime(2027, 1, 7)));
    expect(got('remind me in an hour and a half to leave'), ('Leave', DateTime(2027, 1, 6, 14, 30)));
    expect(got('remind me in 3 days at 4 to call the school'), ('Call the school', DateTime(2027, 1, 9, 16)));
  });

  test('again and again', () {
    final monday = pop('remind me to send the invoice every Monday at 9')!;
    expect((DateTime.parse(monday.str('at')), monday.args['every']), (DateTime(2027, 1, 11, 9), 1440));
    expect(monday.args['days'], [1]);
    expect(pop('remind me on tuesdays and thursdays at 6pm to train')!.args['days'], [2, 4]);
    expect(pop('remind me to drink water every 2 hours')!.args['every'], 120);
    final rent = pop('remind me to pay rent every month on the 31st')!;
    expect((rent.args['monthDay'], DateTime.parse(rent.str('at'))), (31, DateTime(2027, 1, 31, 9)));
    final kept = AlertSpec.clean(rent.args, now: now);
    expect((kept['monthDay'], kept['every'], kept['days']), (31, 1440, null));
    final meds = InstantParser.parse('remind me to take my meds at 8am and 8pm every day', now: now)!.actions;
    expect([for (final a in meds) DateTime.parse(a.str('at')).hour], [8, 20]);
    expect({for (final a in meds) AlertSpec.clean(a.args, now: now)['id']}.length, 2); // neither replaces the other
  });

  test('what needs the brain goes to the brain', () {
    for (final s in ['remind me to buy milk', 'remind me when I get home to feed the dog', 'remind me two hours before my exam', 'remind me tomorrow', 'remind me why I do this', 'set a reminder']) {
      expect(InstantParser.parse(s, now: now)?.actions.any((a) => a.type == 'alert' || a.type == 'calendar') ?? false, isFalse, reason: s);
    }
  });

  test('the calendar takes the day too, and an alarm in 20 minutes is not at 20:00', () {
    final exam = InstantParser.parse('add math exam to my calendar on tuesday at 9', now: now)!.actions.single;
    expect((exam.type, exam.str('title'), DateTime.parse(exam.str('start'))), ('calendar', 'math exam', DateTime(2027, 1, 12, 9)));
    final a = InstantParser.parse('alarm in 20 minutes', now: now)!.actions.single;
    expect((a.args['hour'], a.args['minute']), (13, 20));
  });

  test('a message for later goes on its day, at the hour a person means, to the right person', () {
    (String, DateTime, String) job(String s) {
      final a = InstantParser.parse(s, now: now)!.actions.single;
      expect(a.type, 'schedule', reason: s);
      return ((a.args['do'] as Map)['to'] as String, DateTime.parse(a.str('at')), (a.args['do'] as Map)['text'] as String);
    }

    expect(job("text mom at 5 I'm outside"), ('Mom', DateTime(2027, 1, 6, 17), "I'm outside"));
    expect(job('whatsapp Dana on friday at 5pm happy birthday'), ('Dana', DateTime(2027, 1, 8, 17), 'happy birthday'));
    expect(job('tonight at 8 text dad saying call me'), ('Dad', DateTime(2027, 1, 6, 20), 'call me'));
    expect(job('message Dana on January 15 at 9am: happy birthday'), ('Dana', DateTime(2027, 1, 15, 9), 'happy birthday'));
    expect((InstantParser.parse('text mom every sunday at 6pm I love you', now: now)!.actions.single.args['days']), [7]);
  });

  test('it says back what it set', () {
    String said(String s) => When.find(s, now)!.label(now);
    expect(said('every weekday at 7'), 'every weekday at 07:00');
    expect(said('january 15 at 10am'), 'on Fri 15 Jan at 10:00');
    expect(said('tomorrow at 3'), 'tomorrow at 15:00');
    expect(said('every 2 hours'), 'every 2 hours');
    expect(When.find('nothing here', now), null);
  });
}
