import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/brain/brain_router.dart';
import 'package:hes/hes/phone/inbox.dart';
import 'package:hes/hes/phone/messenger.dart';
import 'package:hes/hes/tools/links.dart';
import 'package:hes/hes/tools/researcher.dart';
import 'package:hes/hes/voice/hes_voice.dart';
import 'package:hes/hes/voice/speech.dart';
import 'package:hes/hes/voice/talk_loop.dart';
import 'package:hes/phone_agent/services/agent_answer.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> note(String app, String title, String text, int at, {String pkg = '', String sender = '', bool group = false}) => {'app': app, 'pkg': pkg, 'title': title, 'text': text, 'at': at, 'sender': sender, 'group': group};
Map<String, dynamic> node(String text, num left, num top, num right, num bottom, {String id = '', String desc = '', bool edit = false}) =>
    {'text': text, 'contentDescription': desc, 'viewId': id.isEmpty ? '' : 'com.whatsapp:id/$id', 'isEditable': edit, 'bounds': {'left': left, 'top': top, 'right': right, 'bottom': bottom}};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what the phone agent answers', () {
    test('plain words, two objects, fences and cut-off code are all understood', () {
      expect(AgentAnswer.parse('{"action":"click_text","params":{"text":"Dana"}}')!['action'], 'click_text');
      expect(AgentAnswer.parse('Sure.\n```json\n{"action":"scroll","params":{"direction":"up"}}\n```')!['action'], 'scroll');
      expect(AgentAnswer.parse('{"action":"scroll","params":{"direction":"up"}}\n{"action":"done"}')!['action'], 'scroll');
      expect(AgentAnswer.parse('{"action":"wait","params":{"seconds":1},}')!['action'], 'wait');
      final read = AgentAnswer.parse('Dana wrote: see you at 8, bring the charger.', goal: 'Read the last message from Dana');
      expect(read!['answer'], contains('see you at 8'), reason: 'this was "I could not understand the AI response"');
    });
  });

  group('messages', () {
    final now = DateTime(2027, 1, 2, 12).millisecondsSinceEpoch;
    final notes = [
      note('WhatsApp', 'Dana Brown', 'See you at 8', now - 5000, pkg: 'com.whatsapp'),
      note('WhatsApp', 'Dana Brown', 'See you at 8', now - 4000, pkg: 'com.whatsapp'),
      note('WhatsApp', 'WhatsApp', '3 new messages', now - 3000, pkg: 'com.whatsapp'),
      note('WhatsApp', 'Dana Brown', 'Missed voice call', now - 2600, pkg: 'com.whatsapp'),
      note('WhatsApp', 'my bot', 'New messages from 1 chat', now - 2500, pkg: 'com.whatsapp'),
      note('WhatsApp', 'Family', 'Dinner?', now - 2000, pkg: 'com.whatsapp', sender: 'Mom', group: true),
      note('Messages', 'Bank', 'Your code is 483920', now - 1000, pkg: 'com.google.android.apps.messaging'),
      note('Spotify', 'Now playing', 'A song', now),
    ];
    test('each message once, without what apps say about themselves', () {
      final l = Inbox.fromNotes(notes);
      expect(l.map((m) => '${m.app} ${m.from} ${m.text}'), ['whatsapp Dana Brown See you at 8', 'whatsapp Mom Dinner?', 'sms Bank Your code is 483920']);
      expect(l[1].chat, 'Family');
    });
    test('codes and links are shown, not said', () {
      final said = Inbox.aloud(Inbox.fromNotes(notes));
      expect(said, contains('Dana Brown says: See you at 8'));
      expect(said, isNot(contains('483920')));
      expect(Inbox.say('look https://x.com/abc now'), 'look a link now');
    });
    test('by person, by app, and two people with one name', () {
      final l = Inbox.fromNotes([...notes, note('WhatsApp', 'Dana Green', 'yo', now, pkg: 'com.whatsapp')]);
      expect(Inbox.pick(l, who: 'mom').single.text, 'Dinner?');
      expect(Inbox.pick(l, app: 'sms').single.from, 'Bank');
      expect(Inbox.people(l, 'dana'), ['Dana Brown', 'Dana Green']);
      expect(Inbox.appOf('texts'), 'sms');
      expect(Inbox.appOf('WhatsApp'), 'whatsapp');
    });
    test('e-mails in the shape the Gmail tool gives', () {
      final l = Inbox.fromGmail({'messages': [{'messageId': '1', 'subject': 'Invoice', 'sender': '"Juici" <a@b.com>', 'messageTimestamp': '2027-01-02T10:00:00Z', 'preview': {'body': 'Attached'}}]});
      expect(l.single.from, 'Juici');
      expect(l.single.text, 'Invoice. Attached');
    });
    test('an open WhatsApp chat: who said what, and an older screen joined on', () {
      List<Map<String, dynamic>> shot(List<(String, bool)> lines) => [
            node('Dana Brown', 150, 60, 500, 120, id: 'conversation_contact_name'),
            for (final (i, l) in lines.indexed) ...[
              node(l.$1, l.$2 ? 500 : 40, 300 + i * 200, l.$2 ? 1040 : 560, 380 + i * 200, id: 'message_text'),
              node('8:0$i PM', l.$2 ? 950 : 480, 380 + i * 200, l.$2 ? 1040 : 560, 410 + i * 200, id: 'date'),
            ],
            node('', 20, 2200, 900, 2300, edit: true, id: 'entry'),
            node('', 900, 2200, 1080, 2300, desc: 'Voice message, button'),
          ];
      final newer = Inbox.chatLines(shot([('See you at 8', false), ('Ok', true)]), other: 'Dana Brown');
      expect(newer, [(who: 'Dana Brown', text: 'See you at 8', when: '8:00 PM'), (who: 'You', text: 'Ok', when: '8:01 PM')]);
      final older = Inbox.chatLines(shot([('Are you coming?', false), ('Yes', true), ('See you at 8', false)]), other: 'Dana Brown');
      expect(Inbox.join(older, newer).map((x) => x.text), ['Are you coming?', 'Yes', 'See you at 8', 'Ok']);
    });
  });

  group('how people ask for it', () {
    Map<String, dynamic>? args(String s) {
      final r = InstantParser.parse(s);
      return r == null || r.actions.isEmpty || r.actions.single.type != 'messages' ? null : r.actions.single.args;
    }

    for (final (say, want) in <(String, Map<String, dynamic>)>[
      ('read my messages', {}),
      ('Can you read my latest WhatsApp messages to me?', {'app': 'whatsapp'}),
      ('read my last whatsapp message', {'app': 'whatsapp', 'count': 1}),
      ('read my latest email', {'app': 'gmail', 'count': 1}),
      ('read my new messages out loud please', {'new': true}),
      ('read my last 3 messages from Mom', {'count': 3, 'from': 'Mom'}),
      ('read my emails', {'app': 'gmail'}),
      ('read my messages from whatsapp', {'app': 'whatsapp'}),
      ('do I have any new messages?', {'new': true}),
      ('what did Dana say?', {'from': 'Dana'}),
      ('what did mom text me on whatsapp', {'from': 'Mom', 'app': 'whatsapp'}),
      ('who texted me?', {'new': true}),
      ("read Dana's last message", {'do': 'read', 'from': 'Dana'}),
      ('read my chat with Dana Brown', {'do': 'chat', 'from': 'Dana Brown'}),
      ('read the previous whatsapp messages from Dana', {'do': 'chat', 'from': 'Dana', 'app': 'whatsapp'}),
      ("read me Dana's previous whatsapp messages", {'do': 'chat', 'from': 'Dana', 'app': 'whatsapp'}),
      ('read my messages out loud when they come in', {'do': 'aloud', 'when': 'always'}),
      ('read my whatsapp messages from Mom when they come in', {'do': 'aloud', 'when': 'always', 'app': 'whatsapp', 'from': 'Mom'}),
      ('stop reading my messages', {'do': 'aloud', 'when': 'off'}),
    ]) {
      test('"$say"', () => expect(args(say), want));
    }
    test('what is not about reading messages goes to the brain', () {
      for (final s in ['what did you say', 'message Dana that I am late', 'read the article about messages in space', 'what did I say', 'tell mom I love her', 'show me how to delete messages']) {
        expect(args(s), isNull, reason: s);
      }
    });
  });

  group('links', () {
    test('found in a sentence, not in an e-mail address', () {
      expect(Links.find('check (https://a.com/b?x=1), and youtu.be/abc. mail me@site.com'), ['https://a.com/b?x=1', 'https://youtu.be/abc']);
      expect(Links.one('https://A.com/CaseMatters'), 'https://A.com/CaseMatters');
    });
    test('a link is never logged as reading, and "open" keeps its capitals', () {
      expect(InstantParser.parse('read https://site.com/2026/12/05/story and tell me'), isNull);
      expect(InstantParser.parse('https://site.com/a'), isNull);
      final a = InstantParser.parse('open https://youtu.be/AbC_12')!.actions.single;
      expect((a.type, a.str('url')), ('open_link', 'https://youtu.be/AbC_12'));
      expect(InstantParser.parse('block reddit.com')!.actions.single.type, 'block_site');
    });
    test('a page, a script-only page, a video and a refusal', () async {
      PageReader.client = MockClient((r) async => switch (r.url.host) {
            'www.youtube.com' => http.Response(jsonEncode({'title': 'How to focus', 'author_name': 'Ann', 'provider_name': 'YouTube'}), 200),
            'app.com' => http.Response('<head><meta property="og:title" content="Nice App"><meta name="description" content="It does things"></head><body></body>', 200, headers: {'content-type': 'text/html'}),
            'shut.com' => http.Response('no', 403),
            _ => http.Response('<title>News</title><p>${'Rain in Kingston. ' * 40}</p>', 200, headers: {'content-type': 'text/html'}),
          });
      addTearDown(() => PageReader.client = http.Client());
      expect(await Links.look('https://youtu.be/x'), contains('How to focus" by Ann'));
      expect(await Links.look('https://app.com'), contains('It does things'));
      expect(await Links.look('https://shut.com'), contains('wants a login'));
      expect(await Links.look('http://192.168.1.1/admin'), contains('not a public web page'));
      final b = await Links.brief('https://news.com/a');
      expect(b, allOf(contains('Rain in Kingston'), contains('only the link')));
    });
  });

  group('the voice', () {
    test('what is said has no code, links, emoji or signs', () {
      expect(Speech.clean('**Hi** 😀 see [this](https://a.com)\n- one\n- two\n```x```'), 'Hi see this. one. two. The code is on your screen.');
      expect(Speech.clean('word. ' * 600), endsWith('The rest is on your screen.'));
    });
    test('sentences are not cut at "Dr." or "3."', () {
      expect(Speech.sentences('Dr. Brown called. He waits.'), ['Dr. Brown called.', 'He waits.']);
      expect(Speech.parts('Hello there, this is the start. ${'And more words here. ' * 20}').length, inInclusiveRange(2, 6));
    });
    test('the answer is read while it is written, but never a look-up', () {
      String at(String s) => (ReplyStream()..add(s)).text;
      expect(at('{"actions":[],"reply":"Hi Sh'), 'Hi Sh');
      expect(at(r'{"actions":[],"reply":"one\ntwo\'), 'one\ntwo');
      expect(at('{"actions":[{"type":"read","what":"messages"}],"reply":"Looking'), '');
      expect(at('{"reply":"Hi","act'), '', reason: 'not known yet if it only looks something up');
      expect(at('{"reply":"Hi","actions":[]}'), 'Hi');
      expect(at('Plain words'), 'Plain words');
    });
    test('each sentence once, the last one when it is complete', () {
      final said = <String>[];
      final f = SentenceFeed((s) => said.add(s.trim()));
      f.feed('First one. Sec');
      f.feed('First one. Second one. Thi');
      f.finish('First one. Second one. Third.');
      expect(said, ['First one.', 'Second one.', 'Third.']);
    });
    test('a growing answer is spoken in order, and the same words are not said twice', () async {
      final said = <String>[];
      HesVoice.speakerOverride = (t) async {
        said.add(t);
        await Future<void>.delayed(const Duration(milliseconds: 5));
      };
      addTearDown(() => HesVoice.speakerOverride = null);
      final live = HesVoice.instance.begin()
        ..add('This is the first sentence.')
        ..add('This is the second sentence.');
      final after = HesVoice.instance.say('Afterwards.'), twin = HesVoice.instance.say('Afterwards.');
      live
        ..add('This is the third sentence.')
        ..close();
      await Future.wait([after, twin]);
      expect(said, ['This is the first sentence.', 'This is the second sentence.', 'This is the third sentence.', 'Afterwards.']);
    });
    test('it waits longer when the sentence hangs in the air', () {
      expect(TalkLoop.patience('send it to') > TalkLoop.patience('send it to Dana now'), isTrue);
      expect(TalkLoop.patience('yes') < const Duration(seconds: 1), isTrue);
    });
  });

  group('the brain knows its tools', () {
    Map<String, dynamic> dec(String s) => jsonDecode(s) as Map<String, dynamic>;
    test('another name for an action still works, an unknown one is kept to be told', () {
      final r = BrainResult.parse('{"reply":"ok","actions":[{"type":"read_messages","from":"Mom"},{"action":"open_url","url":"https://a.com"},{"type":"fly"}]}', 'x', dec);
      expect(r.actions.map((a) => a.type), ['messages', 'open_link']);
      expect(r.unknown, ['fly']);
    });
    test('an answer that was cut off shows its words, not code', () {
      expect(BrainResult.parse('{"actions":[],"reply":"It is raining","ca', 'x', dec).reply, 'It is raining');
    });
    test('the same action in both answers is done once', () {
      const a = BrainAction('send_message', {'to': 'Mom', 'text': 'hi'});
      expect(HesBrain.followUp(const BrainResult('a', [a], 'x'), const BrainResult('b', [BrainAction('send_message', {'to': 'Mom', 'text': 'hi'})], 'x')).actions, hasLength(1));
    });
    test('the right guide for the app in the goal', () {
      expect(AppPlaybooks.forGoal('message Dana on WhatsApp'), contains('WHATSAPP'));
      expect(AppPlaybooks.forGoal('find the invoice in my email'), contains('GMAIL'));
      expect(AppPlaybooks.forGoal('tidy up'), isEmpty);
    });
  });
}
