import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/engine/fixer.dart';
import 'package:hes/hes/engine/missions.dart';
import 'package:hes/hes/engine/scam.dart';
import 'package:hes/hes/engine/watchers.dart';
import 'package:hes/hes/tools/researcher.dart';
import 'package:hes/hes/tools/search_tools.dart';
import 'package:hes/phone_agent/services/ai_service.dart';
import 'package:hes/phone_agent/services/app_launcher_service.dart';
import 'package:hes/phone_agent/services/screen_automation_service.dart';
import 'package:hes/phone_agent/services/shizuku_service.dart';
import 'package:hes/phone_agent/services/task_executor.dart';
import 'package:hes/phone_agent/services/task_plan.dart';

class _Brain extends AiService {
  final List<String Function(String prompt)> script;
  final prompts = <String>[], plans = <String>[];
  final List<String> planAnswers;
  _Brain(this.script, this.planAnswers);
  @override
  int get maxSteps => 50;
  @override
  bool get useScreenCompression => false;
  @override
  Future<AiResponse> sendTaskMessage(String systemPrompt, String prompt) async {
    if (systemPrompt == TaskPlan.system) {
      plans.add(prompt);
      return AiResponse(planAnswers[(plans.length - 1).clamp(0, planAnswers.length - 1)], 10);
    }
    prompts.add(prompt);
    return AiResponse(script[(prompts.length - 1).clamp(0, script.length - 1)](prompt), 10);
  }
}

class _Apps extends AppLauncherService {
  final void Function(String) onOpen;
  _Apps(this.onOpen);
  @override
  Future<String> openApp(String appName) async {
    onOpen(appName);
    return 'Opened $appName';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bus = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  var screen = 'home';
  final taps = <String>[];

  // A pretend phone: which words each screen shows, and where a tap leads.
  final screens = {
    'home': ['WhatsApp', 'Chrome'],
    'whatsapp': ['Chats', 'Dana Brown', 'Search'],
    'chat': ['Dana Brown', 'online', 'Message', 'Send'],
    'sent': ['Dana Brown', 'See you at 8', 'Delivered', 'Send'],
  };

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('phone_plan');
    TaskExecutor.pace = 0;
    screen = 'home';
    taps.clear();
    bus.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
    bus.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (c) async => true);
    bus.setMockMethodCallHandler(const MethodChannel('com.privateagent/accessibility'), (c) async {
      switch (c.method) {
        case 'isServiceRunning' || 'isServiceEnabled':
          return true;
        case 'dumpScreen':
          return [
            for (final (i, w) in screens[screen]!.indexed)
              {'text': w, 'className': 'android.widget.TextView', 'clickable': true, 'bounds': {'left': 0, 'top': i * 100, 'right': 500, 'bottom': i * 100 + 90}},
          ];
        case 'getCurrentPackage':
          return 'com.$screen';
        case 'clickByText' || 'clickText':
          final t = '${(c.arguments as Map)['text']}';
          if (!screens[screen]!.contains(t)) return false;
          taps.add(t);
          if (t == 'Dana Brown') screen = 'chat';
          if (t == 'Send') screen = 'sent';
          return true;
        default:
          return true;
      }
    });
  });
  tearDown(() {
    TaskExecutor.pace = 1;
    tmp.deleteSync(recursive: true);
  });

  String act(String a, Map<String, Object?> p, {bool part = false, String proof = '', bool done = false}) =>
      '{"action":"$a","params":${p.entries.map((e) => '"${e.key}":"${e.value}"').toList().join(',').let((x) => '{$x}')},"reasoning":"r","part_done":$part,"proof":"$proof","is_complete":$done}';

  (TaskExecutor, _Brain) agent(List<String Function(String)> script, List<String> plans, {List<String>? said}) {
    final b = _Brain(script, plans);
    return (TaskExecutor(aiService: b, screenService: ScreenAutomationService(), appLauncher: _Apps((a) => screen = 'whatsapp'), shizukuService: ShizukuService(), onProgress: (m) => said?.add(m)), b);
  }

  const plan = '{"parts":[{"do":"open the chat with Dana","check":"her chat is open"},{"do":"send the message","check":"it shows as sent"}]}';

  test('plans first, checks each part and only then goes on', () async {
    final (ex, b) = agent([
      (_) => act('open_app', {'app_name': 'WhatsApp'}),
      (_) => act('wait', {}, part: true, proof: 'Typing now'), // a lie: not on the screen
      (_) => act('click_text', {'text': 'Dana Brown'}),
      (_) => act('click_text', {'text': 'Send'}, part: true, proof: 'online'),
      (_) => act('done', {}),
    ], [plan]);
    final r = await ex.executeTask('Find Dana Brown in WhatsApp and send her: See you at 8');
    expect(r, 'r');
    expect(ex.report.ok, isTrue);
    expect(ex.report.sent, isTrue);
    expect(b.plans, hasLength(1));
    expect(b.prompts[2], contains('NOT PROVEN'));
    expect(b.prompts[2], contains('[NOW]  1.'));
    expect(b.prompts[4], contains('[NOW]  2.'));
    expect(b.prompts[4], contains('SOMETHING MAY ALREADY BE SENT'));
    expect(taps, ['Dana Brown', 'Send']);
  });

  test('a tap that does nothing is not repeated for ever: it is told, replanned, and then it stops and says so', () async {
    final (ex, b) = agent([
      (_) => act('open_app', {'app_name': 'WhatsApp'}),
      (_) => act('click_text', {'text': 'Search'}), // on this phone it does nothing
    ], [plan, '{"parts":[{"do":"search for Dana","check":""}]}']);
    final r = await ex.executeTask('Find Dana Brown in WhatsApp and send her: hi');
    expect(b.prompts.length, lessThan(25), reason: 'it went on until the step limit before');
    expect(taps.where((t) => t == 'Search').length, lessThan(10));
    expect(b.prompts.join(), contains('BLOCKED'));
    expect(b.plans.length, greaterThan(1), reason: 'it looked for another way');
    expect(r, anyOf(contains('not working'), contains('Stopped at')));
    expect(ex.report.ok, isFalse);
  });

  test('a reading job gives the words back, also when the agent answers in plain words', () async {
    final (ex, _) = agent([
      (_) => act('open_app', {'app_name': 'WhatsApp'}),
      (_) => act('click_text', {'text': 'Dana Brown'}),
      (_) => 'The last message from Dana Brown says: see you at 8.',
    ], ['{"parts":[{"do":"read it","check":""}]}']);
    final r = await ex.executeTask('Open WhatsApp and read me the last message from Dana Brown');
    expect(r, contains('see you at 8'));
    expect(r, isNot(contains('could not understand')));
  });

  test('stuck: tries another way, up to three times, then says where it stopped', () async {
    final said = <String>[];
    final (ex, b) = agent([(_) => act('stuck', {})], [plan, '{"parts":[{"do":"search for Dana","check":""}]}'], said: said);
    final r = await ex.executeTask('Find Dana Brown in WhatsApp and send her: hi');
    expect(b.plans, hasLength(4));
    expect(b.plans[1], contains('TRIED AND FAILED'));
    expect(r, contains('Stopped at'));
    expect(ex.report.ok, isFalse);
    expect(ex.report.left, isNotEmpty);
    expect(said.where((s) => s.startsWith('Stuck')), hasLength(3));
  });

  test('after a possible send the new plan may only look', () async {
    final (ex, b) = agent([
      (_) => act('open_app', {'app_name': 'WhatsApp'}),
      (_) => act('click_text', {'text': 'Dana Brown'}),
      (_) => act('click_text', {'text': 'Send'}),
      (_) => act('stuck', {}),
      (_) => act('done', {}),
    ], [plan, '{"parts":[{"do":"look whether the message is in the chat","check":""}]}']);
    await ex.executeTask('Find Dana Brown in WhatsApp and send her: hi');
    expect(b.plans[1], contains('must not send'));
    expect(taps.where((t) => t == 'Send'), hasLength(1));
  });

  test('a stop is a stop: no other way is tried', () async {
    late TaskExecutor ex;
    final (x, b) = agent([
      (_) {
        ex.cancel();
        return act('stuck', {});
      }
    ], [plan]);
    ex = x;
    expect(await ex.executeTask('Find Dana Brown in WhatsApp and send her: hi'), 'Task cancelled.');
    expect(b.plans, hasLength(1));
  });

  test('runs out of steps honestly', () async {
    final (ex, _) = agent([(_) => act('wait', {})], [plan]);
    final r = await ex.executeTask('open WhatsApp', steps: 4);
    expect(r, contains('all 4 steps'));
    expect(r, contains('keep going'));
  });

  test('plan parsing, proof and final buttons', () {
    expect(TaskPlan.parse('nonsense'), isNull);
    expect(TaskPlan.parse('```json\n$plan\n```')!.parts, hasLength(2));
    expect(TaskPlan.worthIt('open WhatsApp'), isFalse);
    expect(TaskPlan.worthIt('open WhatsApp and text mom'), isTrue);
    expect(TaskPlan.proven('Message sent', 'x Message sent at 9'), isTrue);
    expect(TaskPlan.proven('', 'anything'), isFalse);
    expect(TaskPlan.proven('the order is placed', 'your cart'), isFalse);
    for (final l in ['Send', 'Place order', 'Pay \$20', 'Delete', 'Post']) {
      expect(TaskPlan.isFinal(l), isTrue, reason: l);
    }
    for (final l in ['Search', 'Postal code', 'Settings', 'Dana Brown']) {
      expect(TaskPlan.isFinal(l), isFalse, reason: l);
    }
    expect(TaskPlan.sameWords(['good morning'], 'text mom good night'), isFalse);
  });

  test('the Fixer keeps what worked and offers it for a like job', () {
    final ext = <String, dynamic>{};
    final f = Fixer(ext);
    f.learn(goal: 'post a photo on Instagram', app: 'com.instagram.android', trouble: 'the plus button was not on the screen', worked: 'swipe right to open the camera', now: 1);
    f.learn(goal: 'post a reel on Instagram', app: 'com.instagram.android', trouble: 'the plus button was not on this screen', now: 2);
    expect(f.all, hasLength(1));
    expect(f.all.single['n'], 2);
    expect(f.hints('post this photo on Instagram'), contains('swipe right'));
    expect(f.hints('order pizza'), isEmpty);
  });

  test('watchers: conditions, one telling per change, slower after errors', () {
    expect(Watchers.judge('below 60000', 'PS5 J\$ 58,500 in stock'), isTrue);
    expect(Watchers.judge('below 60000', 'PS5 J\$ 61,000'), isFalse);
    expect(Watchers.judge('contains "in stock"', 'Now in stock'), isTrue);
    expect(Watchers.judge('tickets are on sale', 'x'), isNull);
    final ext = <String, dynamic>{}, w = Watchers(ext);
    expect(() => w.add(title: 'x', url: 'http://a.com', now: 1), throwsArgumentError);
    final x = w.add(title: 'PS5', url: 'https://a.com/ps5', when: 'below 60000', now: 1);
    const h = 3600000;
    expect(w.due(4 * h), hasLength(1));
    expect(w.saw(x.id, true, text: 'a', now: 4 * h), isTrue);
    expect(w.saw(x.id, true, text: 'a', now: 8 * h), isFalse);
    expect(w.saw(x.id, false, text: 'b', now: 12 * h), isFalse);
    expect(w.saw(x.id, true, text: 'a', now: 16 * h), isTrue);
    w.failed(x.id, 'no net', 20 * h);
    expect(w.due(24 * h), isEmpty);
    expect(w.due(27 * h), hasLength(1));
    final page = w.add(title: 'News', url: 'https://b.com', now: 1);
    expect(Watchers.judge('', 'same text 10:30', before: Watchers.fingerprint('same text 11:45')), isFalse);
    expect(Watchers.judge('changes', 'new text', before: Watchers.fingerprint('old')), isTrue);
    expect(page.kind, 'page');
  });

  test('missions: steps, asking, giving up politely', () {
    final m = Missions({});
    final x = m.add('Get my licence', now: 1);
    m.setSteps(x.id, [{'do': 'find the test dates', 'who': 'hes'}, {'do': 'go to the office', 'who': 'you'}]);
    m.note(x.id, 'Dates found', 2, stepDone: true);
    expect(m.byId(x.id)!.next!['who'], 'you');
    m.ask(x.id, 'Your part', 3);
    expect(m.due(1 << 50), isNull);
    m.answer(x.id, 'done', 4);
    expect(m.due(1 << 50)!.id, x.id);
    for (var i = 0; i < Missions.maxFails; i++) {
      m.note(x.id, 'no', 5 + i, failed: true);
    }
    expect(m.byId(x.id)!.status, 'waiting');
    m.note(x.id, 'went', 20, stepDone: true);
    expect(m.byId(x.id)!.status, 'done');
  });

  test('scam check', () {
    expect(ScamCheck.of('Hi mom, I lost my phone, this is my new number. Please send the 6-digit code you get, urgent').score, greaterThan(60));
    expect(ScamCheck.of('Congratulations! You have won \$5000. Pay the processing fee first by gift card').score, greaterThan(60));
    expect(ScamCheck.of('Are you coming to class at 9?').signs, isEmpty);
    expect(ScamCheck.of('Your package fee: https://dhl-delivery-track.xyz/pay within 24 hours').score, greaterThanOrEqualTo(30));
  });

  test('research reads pages, notes sources and never opens the home network', () async {
    final asked = <String>[];
    final r = await Researcher(
      ask: (s, i, m) async {
        asked.add(i);
        if (s.startsWith('You plan')) return '["ferry times", "ferry price"]';
        if (s.startsWith('Take notes')) return i.contains('page two') ? 'NONE' : '- leaves at 9';
        if (s.startsWith('Given')) return '[]';
        return 'It leaves at 9 [1].';
      },
      search: (q) async => [WebHit('One', 'https://a.com/$q', 's'), WebHit('Two', 'https://b.com', 'snippet two')],
      read: (u) async => (title: 't', text: '${u.contains('b.com') ? 'page two ' : 'page one '}${'words ' * 60}'),
    ).run('When is the ferry?');
    expect(r.report, contains('9'));
    expect(r.sources.map((s) => s.title), ['One', 'One']);
    expect(r.read, 3);
    for (final bad in ['http://192.168.1.1/x', 'http://localhost', 'https://x.local', 'file:///etc', 'https://a.com:8780', 'http://[::1]/', 'https://pc.tail1.ts.net']) {
      expect(PageReader.public(Uri.parse(bad)), isFalse, reason: bad);
    }
    expect(PageReader.public(Uri.parse('https://example.com/a')), isTrue);
    final p = PageReader.strip('<title>A &amp; B</title><script>var x=1</script><p>Hi</p><p>there</p>');
    expect(p.title, 'A & B');
    expect(p.text, contains('Hi\nthere'));
    expect(p.text, isNot(contains('var x')));
  });
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
