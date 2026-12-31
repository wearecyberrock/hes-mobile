import '../engine/jobs.dart';

/// The newer actions, told to every brain (brain_router.dart puts this in both prompts). One short line each.
class ActionGuide {
  static const text = '''
LATER & REMINDERS: a reminder is ALWAYS "alert" (it pops up once at its time with DONE and SNOOZE). "alarm" is only for waking up or when they say the word alarm.
{"type":"schedule","at":"2026-12-06T17:00:00","days":[1,2,3,4,5],"do":{"type":"send_message","app":"whatsapp","to":"Mom","text":"the exact words"}}  (HES does "do" by itself at that time; "days" only when it repeats. "do" can be send_message, voice_note, post, phone_task, run_script, tool, brief, research, quest, laptop, open_app, set_phone_setting. HES shows them the exact words for one yes: do not ask again in the chat)
{"type":"unschedule","match":"words from it"}  {"type":"quiet_hours","from":"22:30","to":"06:30","on":true,"per_day":6}
{"type":"read","what":"calendar","days":7}  {"type":"read","what":"free","days":3}  (their events, reminders, alarms and jobs; when they are free)
''';

  /// What "read" can ask the phone for, live (HesController._liveRead).
  static const liveReads = {'sensors', 'notifications', 'security', 'location', 'wahgwan', 'alerts', 'popups', 'reminders', 'calendar', 'free'};

  /// What is coming and running, for the prompt.
  static String now(Map<String, dynamic> ext, DateTime now) {
    final out = [Jobs(ext).brief(now)].where((x) => x.isNotEmpty);
    return out.isEmpty ? '' : '${out.join('\n')}\n';
  }
}
