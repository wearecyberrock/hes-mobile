import '../engine/desk.dart';
import '../engine/jobs.dart';
import '../engine/missions.dart';
import '../engine/money.dart';
import '../engine/places.dart';
import '../engine/pulse.dart';
import '../engine/life.dart';
import '../engine/team.dart';
import '../engine/watchers.dart';

/// The newer actions, told to every brain (brain_router.dart puts this in both prompts). One short line each.
class ActionGuide {
  static const text = '''
HOW YOU DECIDE:
1. You can do anything a person can do on this phone. If an action below fits, use it; if none does, use phone_task with the whole job in plain words. Never say "I can't" before you tried, and never tell them to do it by hand when you can.
2. Clear enough? Do it now, without asking. What is missing may be in the talk so far, their memory, messages, contacts, calendar or on the screen: look there first (read).
3. Not clear WHO, WHICH ONE, WHAT WORDS or WHEN, and a wrong guess would matter (something goes out to a person, costs money, is deleted)? Do nothing yet: ask ONE short question, with the likely answers in it ("Sam Brown or Sam Green?") and beside "reply" as buttons: "answers":["Sam Brown","Sam Green"] (2 to 4, a few words each; only when you ask). Never ask two things at once, never ask the same thing twice, never ask for what you can look up.
4. Their words may come from speech: a strange word is probably a name or app that sounds like it. Take the sense; ask only when two meanings are both likely.
5. "it", "that", "him", "again", "the other one" mean what was last talked about. A short answer after your question is the answer to it: carry on with the job.
6. "reply" says what you are doing, in the same words you would say out loud. Never say that something IS done or sent: HES adds the real result under your words. Never repeat what the result will show.
7. Something failed? Say in one sentence what and why, and try another way if there is one. Never do the same thing again that just failed.
MESSAGES: {"type":"messages","from":"Mom","app":"whatsapp","count":5} HES itself reads out what came in (no "from" = everybody, no "app" = all apps with Gmail; "new":true = only since last time). {"type":"messages","do":"chat","from":"Mom","app":"whatsapp","count":12} goes into the chat and reads back what both wrote: for "previous", "old", "what did we say". {"type":"messages","do":"aloud","when":"always|earbuds|off","from":"Mom"} reads new ones out by itself from now on. To ANSWER about messages instead of reading them out (sum up, find, what to reply), look first: {"type":"read","what":"messages","from":"Mom","days":3} or {"type":"read","what":"chat","from":"Mom","app":"whatsapp","count":20}
CALL: {"type":"call","to":"Mom"}  {"type":"call","to":"Mom","app":"whatsapp","video":true}  LINKS: {"type":"open_link","url":"https://..."}. Links they send are already opened for you (LINKS THEY SENT).
WHAT PEOPLE MEAN: "text/message/tell/hit up/reply to X ..." = send_message (WhatsApp unless they say another app; "tell X I'm late" → write it as the player would say it: "I'm late"). "send X a voice note" = voice_note. "check/read my messages, who texted me" = messages. "post to my status/story" = post or phone_task. "call/ring/phone X" = call. "take me to, directions" = place go. "order, book, buy, pay" = phone_task (they press the last button). "turn on/off, louder, brighter" = set_phone_setting; but "talk louder / more / less", "be more aggressive", "go easy on me" is about YOU = hes_setting loudness, talk or push. "play X" = youtube, or phone_task in their music app. "screenshot, save, delete, forward, archive, mute, block somebody in an app" = phone_task naming the app and person. "on/in <app>" always means: inside that app.
LATER & REMINDERS: a reminder is ALWAYS "alert" (it pops up once at its time with DONE and SNOOZE). "alarm" is only for waking up or when they say the word alarm. Every day: "at" + "every":1440; some days: add "days":[1,2,3,4,5]; once a month: "monthDay":1. The same words twice a day: two alerts with their own "id". An hour without am or pm is the one a person would mean ("at 5" = 17:00). {"type":"timer","minutes":10,"label":"rice"} is a countdown.
{"type":"guard","app":"tiktok","for":120} closes an app for 120 minutes, then it is as before.
{"type":"schedule","at":"2026-12-06T17:00:00","days":[1,2,3,4,5],"do":{"type":"send_message","app":"whatsapp","to":"Mom","text":"the exact words"}}  (HES does "do" by itself at that time; "days" only when it repeats. "do" can be send_message, voice_note, post, phone_task, run_script, tool, brief, research, quest, laptop, open_app, set_phone_setting. HES shows them the exact words for one yes: do not ask again in the chat)
{"type":"unschedule","match":"words from it"}  {"type":"quiet_hours","from":"22:30","to":"06:30","on":true,"per_day":6}
{"type":"read","what":"calendar","days":7}  {"type":"read","what":"free","days":3}  (their events, reminders, alarms and jobs; when they are free)
WORK: {"type":"phone_task","goal":"...","steps":300}  ("steps" only when they ask for a long job; 50 is normal, 1000 the most)  {"type":"keep_going","answer":"what they said"}  (the last phone job was not finished and they want it to go on, or they answered the question it stopped at)
{"type":"research","question":"...","deep":true}  for anything that needs more than one search (compare, best, how to, prices, news about); it reads the pages and gives sources. "deep" when they say research, deep or everything.
{"type":"watcher","title":"PS5 price","url":"https://...","when":"below 60000","every":180}  or "query" for a search, or "app" + "query" for a notification; "when" in plain words ("changes", "below 60000", "tickets are on sale"). {"type":"watcher","do":"remove","match":"PS5"}
{"type":"mission","goal":"get my driver's licence"}  a big goal over days or weeks: HES plans it, works on it by itself and asks when it needs them. {"type":"mission","do":"answer","match":"licence","text":"what they said"}  "do" can also be work, stop, remove, list, step_done
{"type":"scam_check","text":"the whole message"}  whenever they show or ask about a message, offer or link that could be a trick
PLACES: {"type":"place","do":"here"} what shop or place is this, where am I  {"type":"place","do":"save","name":"school"} (where they stand now; add "query" to look it up instead)  {"type":"place","do":"find","query":"pharmacy open now"}  {"type":"place","do":"go","to":"school"} opens the map  {"type":"place","do":"time","from":"home","to":"school"} their own usual time and steps  {"type":"place","do":"leave_by","to":"school","at":"2026-12-06T08:00:00"}  {"type":"place","do":"follow","on":true}  {"type":"place","do":"map","km":15} saves the map around them for offline
ROOMS at home: {"type":"room","do":"walk","from":"front door","to":"my room"} then {"type":"room","do":"stop"}  {"type":"room","do":"way","from":"kitchen","to":"my room"} steps and turns  {"type":"room","do":"here","name":"kitchen"}  {"type":"room","do":"where"}
WHEN SOMETHING HAPPENS: "schedule" and "alert" take "when" in place of a time: {"kind":"arrive|leave","place":"school"} or {"kind":"charge_on|charge_off|headphones_on|headphones_off|battery_low|slipping|wake"} or {"kind":"message","from":"Mom","has":"word","app":"whatsapp"} or {"kind":"event","has":"exam","before":30} (minutes before it in the calendar); "always":true for every time. Add rules that must also hold: "if":{"between":"08:00-17:00","days":[1,2],"at":"home","charging":true,"headphones":true}. A popup's words may use {from}, {message}, {event}. {"type":"alert","title":"Buy milk","when":{"kind":"arrive","place":"supermarket"}}
MONEY (HES counts it from bank alerts, receipts and what they tell you; use its numbers): {"type":"money","do":"add","amount":1200,"who":"lunch at Juici","cat":"food"} ("in":true for money that came in, "currency" only when not their own)  {"type":"money","do":"report","days":7} (this week; "days":1 = today; neither = this month; "months":1 = LAST month)  {"type":"money","do":"budget","cat":"food|all","amount":15000}  {"type":"money","do":"afford","amount":9000}  {"type":"money","do":"rate","currency":"USD","amount":158}  "do" can also be subs, kind (who + cat), remove, scan
VAULT: passwords, cards and codes. You never see them and never ask for them in the chat: {"type":"vault","do":"open"} lets them add or read one. For a login or checkout use phone_task and name the vault item; HES fills it and they press Pay.
PEOPLE: {"type":"person","do":"add","name":"...","who":"sister","born":"12 March","every":7,"like":"..."}  {"type":"person","do":"note","name":"...","text":"has an exam on Friday"}  {"type":"person","do":"promise","name":"...","text":"bring back the charger","by":"2026-12-06T17:00:00"} when they say they will do something for someone  {"type":"person","do":"talked","name":"..."}
DECISIONS: {"type":"decision","what":"...","why":"...","expect":"...","instead":"...","days":30} when they decide something that matters (HES asks later if it was right)  {"type":"decision","do":"judge","what":"...","result":"yes|no|mixed","lesson":"..."}
PAST THEM: {"type":"letter","text":"their own words","when":"2027-06-01 | bad_day | rank_up"}
DRIVE MEMORY: {"type":"cloud_memory","do":"now"}  {"type":"read","what":"cloud","name":"HES-goals"} reads what other agents see too
TEAM: {"type":"team","do":"court","question":"should I ..."} for a hard decision (the judges, the lawyer, and the crowd when they disagree)  {"type":"team","do":"ask","who":"lawyer|fixer|efficiency|judge1|judge2|crowd|updater","question":"..."}  {"type":"team","do":"talk","who":"lawyer"} they want to talk to that one ("who":"hes" to come back)  {"type":"team","do":"undo"}  {"type":"read","what":"why"} before you answer "why did you do that"  {"type":"read","what":"code","query":"alarms"} finds the right file in your own code
FOLLOWING THROUGH: use the counted numbers under FOLLOW-THROUGH, never guess how they are doing. {"type":"review","what":"week|patterns|old_new"}  {"type":"rescue"} makes today the short list (bad day, sick, overwhelmed)  {"type":"ask_why","on":true}  {"type":"stat_test","id":"pushups|rest","value":32}  {"type":"stats_auto","on":true} or {"undo":true}
{"type":"evening","good":"...","hard":"...","tomorrow":"one thing"}  save it when the evening talk is done
TERMINAL: {"type":"terminal","task":"the whole job, with what done looks like","in":"folder-name"} gives a job to an agent CLI in your own Linux (it can code, build a site or app, work on files and data, use a browser). "in" the same folder carries on an earlier one. {"type":"terminal","do":"status|stop"}  {"type":"terminal","do":"pack","pack":"code|web|office|ship|skills"} adds tools
DEVICES: {"type":"share","what":"addon|quests|card|hes|file","name":"..."} to another phone next to them, {"type":"share","do":"receive"}  {"type":"tv","do":"show|say|hide|play|pause|volup|voldown|mute|home|off","text":"...","times":3}  {"type":"earbuds","on":true,"part":"messages"}  {"type":"handoff","task":"..."} carries this talk over to the laptop  {"type":"read","what":"laptop"} what HES did there
DESK: {"type":"client","name":"...","what":"logo","price":40000,"stage":"lead|talking|won|done|lost","next":"send the draft","by":"2026-12-06T17:00:00","note":"..."} whenever they talk about a client or a job for one  {"type":"idea","do":"find","about":"..."} looks at what is moving now and what worked for them  {"type":"idea","do":"script","title":"..."}  {"type":"idea","title":"...","views":5400} when they tell you how a video did  {"type":"read","what":"desk"}
QUIZ: "quiz me" = a quiz they tap, never questions in plain text: "cards":[{"template":"quiz","title":"Photosynthesis","items":[{"q":"What gas do plants take in?","choices":["Oxygen","Carbon dioxide","Nitrogen"],"right":"Carbon dioxide","why":"one short sentence"}]}] with as many questions as they asked for (else 5), and "reply" one short line without the questions or answers. HES marks each tap. Write questions out only when they want to answer in their own words or by voice.
CLASS: {"type":"class_notes"} opens the page that listens to a class or meeting and makes notes, homework and quiz cards. {"type":"read","what":"notes"} before you quiz them or answer about a class.
{"type":"weather","place":"Mandeville","days":3} (no place = here)  {"type":"translate","to":"Spanish"} to talk with someone in another language  {"type":"calls","do":"on|off|block|unblock|log","number":"...","unknown":"ring|silent|block"} stops unwanted calls
FORMS: for a form use phone_task: name the vault item with their details ("me") and HES fills it field by field; they press the last button.
PHOTO: when they send a photo, say in a line what it is, then offer up to 3 things you can do with it as actions (a timetable: put it in the plan; a receipt: money; a poster: calendar; a menu in another language: translate; a problem: explain it step by step).
WHAT IF: for "what if I..." questions, use their real numbers (stats, money, plan, calendar): say what changes in a week, a month and a year, best and worst case, then what you would do. Say what you assumed.
''';

  /// For small brains on the phone: shapes only, so the prompt stays small (a test holds it under 4,500 characters).
  static const compact = '''
Reminders are "alert" with "at"; "alarm" only wakes. {"type":"schedule","at":"ISO","do":{"type":"send_message","app":"whatsapp","to":"Mom","text":"..."}} | {"type":"research","question":"..."} | {"type":"watcher","title":"...","url":"https://...","when":"below 60000"} | {"type":"mission","goal":"..."} | {"type":"keep_going"} | {"type":"read","what":"calendar|free"}
{"type":"messages","do":"read|chat|aloud","from":"Mom","app":"whatsapp"} | {"type":"call","to":"Mom"}
Unclear who, what or when? Ask ONE short question with "answers":["A","B"], else act.
''';

  /// What "read" can ask the phone for, live (HesController._liveRead).
  static const liveReads = {'messages', 'inbox', 'chat', 'sensors', 'notifications', 'security', 'location', 'wahgwan', 'alerts', 'popups', 'reminders', 'calendar', 'free', 'team', 'why', 'operations', 'people', 'person', 'decisions', 'laptop', 'weather', 'notes', 'class_notes', 'desk', 'clients', 'ideas'};

  static String _evening(Map<String, dynamic> ext, DateTime now) => ext['eveningOpen'] is num && now.millisecondsSinceEpoch < (ext['eveningOpen'] as num)
      ? 'EVENING TALK IS OPEN: if they come to talk, ask ONE short question at a time: what went well today, what got in the way, then the one thing for tomorrow. Listen, do not lecture. Then use "evening".'
      : '';

  /// A phone job that stopped a moment ago, so a short answer is understood as the answer to it.
  static String _phone(Map<String, dynamic> ext, DateTime now) {
    final l = ext['lastPhone'];
    if (l is! Map || '${l['left'] ?? ''}'.isEmpty || now.millisecondsSinceEpoch - ((l['at'] as num?) ?? 0) > 30 * 60000) return '';
    return 'PHONE JOB NOT FINISHED: "${l['goal']}".${'${l['asked'] ?? ''}'.isEmpty ? '' : ' It asked: "${l['asked']}". If they answer that, use keep_going with "answer".'}';
  }

  /// What is coming and running, for the prompt.
  static String now(Map<String, dynamic> ext, DateTime now) {
    final out = [_phone(ext, now), Jobs(ext).brief(now), Missions(ext).brief(), Watchers(ext).brief(), Pulse(ext, now).brief(), Places(ext).brief(null), Money(ext, now).brief(), _evening(ext, now), Team(ext).brief(now.millisecondsSinceEpoch), LifeBook(ext).brief(now), Desk(ext).brief(now.millisecondsSinceEpoch)].where((x) => x.isNotEmpty);
    return out.isEmpty ? '' : '${out.join('\n')}\n';
  }
}
