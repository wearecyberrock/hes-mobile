import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hub/shadow_brain.dart';
import 'package:hes/hub/shadow_runners.dart';
import 'package:hes/phone_agent/services/ai_service.dart';
import 'package:hes/workstation/core/models/chat_models.dart';
import 'package:hes/workstation/features/providers/data/core_brain_provider.dart';
import 'package:hes/workstation/features/providers/domain/ai_provider.dart';
import 'package:hes/workstation/features/providers/domain/provider_types.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ShadowBrain.reset();
    await ShadowBrain.load();
  });

  group('model source', () {
    test('a fresh install: every shadow agent is "Same as HES core"', () {
      for (final a in ShadowBrain.agents) {
        expect(ShadowBrain.sourceOf(a.id), ShadowSource.core, reason: a.id);
        expect(ShadowBrain.usesCore(a.id), isFalse, reason: 'no core brain yet');
      }
      ShadowBrain.core = (s, m) async => 'ok';
      for (final a in ShadowBrain.agents) {
        expect(ShadowBrain.usesCore(a.id), isTrue, reason: a.id);
      }
    });

    test('"Own model" is kept and survives a restart', () async {
      ShadowBrain.core = (s, m) async => 'ok';
      await ShadowBrain.setSource('pocketstrike', ShadowSource.own);
      ShadowBrain.reset();
      await ShadowBrain.load();
      ShadowBrain.core = (s, m) async => 'ok';
      expect(ShadowBrain.usesCore('pocketstrike'), isFalse);
      expect(ShadowBrain.usesCore('privateagent'), isTrue);
    });

    test('PrivateAgent with no key answers through the core: no "API Key is not configured"', () async {
      String? sys;
      ShadowBrain.core = (s, m) async {
        sys = s;
        return '<think>hmm</think>{"action":"done"}';
      };
      final ai = AiService();
      await ai.init();
      expect(ai.isConfigured, isTrue);
      expect(ai.usesCore, isTrue);
      final r = await ai.sendTaskMessage('PHONE AGENT RULES', 'open settings');
      expect(r.content, '{"action":"done"}');
      expect(sys, 'PHONE AGENT RULES');
    });

    test('PrivateAgent with its own key still uses the core while the source is "Same as core"', () async {
      SharedPreferences.setMockInitialValues({'api_key': 'sk-own'});
      ShadowBrain.core = (s, m) async => 'core answer';
      final ai = AiService();
      await ai.init();
      expect(ai.hasOwnKey, isTrue);
      expect(ai.usesCore, isTrue);
      await ShadowBrain.setSource('privateagent', ShadowSource.own);
      expect(ai.usesCore, isFalse);
    });
  });

  group('routing and delegation', () {
    test('route by strength', () {
      expect(ShadowBrain.route('turn on wifi and open whatsapp').id, 'privateagent');
      expect(ShadowBrain.route('summarize this pdf and calculate the totals').id, 'pocketstrike');
      expect(ShadowBrain.route('draw a picture of a cat, privately and offline').id, 'privatelm');
      expect(ShadowBrain.route('hmm').id, 'pocketstrike');
      expect(ShadowBrain.byId('Pocket Strike')?.id, 'pocketstrike');
      expect(ShadowBrain.byId('auto'), isNull);
    });

    test('a delegation runs on the chosen agent and is logged (who did what)', () async {
      final seen = <String>[];
      ShadowBrain.runner = (a, task, from) async {
        seen.add('${a.id}:$from:$task');
        return 'done';
      };
      final r = await ShadowBrain.delegate('turn on bluetooth');
      expect(r.agent.id, 'privateagent');
      expect(r.ok, isTrue);
      expect(seen, ['privateagent:core:turn on bluetooth']);
      expect(ShadowBrain.log.first['to'], 'privateagent');
      expect(ShadowBrain.log.first['from'], 'core');
      ShadowBrain.reset();
      await ShadowBrain.load();
      expect(ShadowBrain.log.first['task'], 'turn on bluetooth', reason: 'the log is saved');
    });

    test('no self-delegation and no endless chains', () async {
      ShadowBrain.runner = (a, task, from) async => (await ShadowBrain.delegate(task, to: 'privatelm', from: a.id)).result;
      final self = await ShadowBrain.delegate('x', to: 'pocketstrike', from: 'pocketstrike');
      expect(self.ok, isFalse);
      // core -> pocketstrike -> privatelm -> (privatelm again: refused as self) ...
      final chain = await ShadowBrain.delegate('x', to: 'pocketstrike');
      expect(chain.result, isNot(contains('Stack Overflow')));
      ShadowBrain.runner = (a, task, from) async => (await ShadowBrain.delegate(task,
              to: a.id == 'pocketstrike' ? 'privateagent' : 'pocketstrike', from: a.id))
          .result;
      final bounce = await ShadowBrain.delegate('x', to: 'pocketstrike');
      expect(bounce.result, contains('Too many hand-offs'));
    });

    test('"ask PocketStrike to …" is an instant delegate action', () {
      final r = InstantParser.parse('Ask PocketStrike to summarize my Notes.pdf')!;
      expect(r.actions.single.type, 'delegate');
      expect(r.actions.single.args['to'], 'pocketstrike');
      expect(r.actions.single.args['task'], 'summarize my Notes.pdf');
      expect(InstantParser.parse('have private agent turn on wifi')!.actions.single.args['to'], 'privateagent');
    });
  });

  group('PocketStrike on the core brain', () {
    ChatRequest req(List<ChatMessage> m, {bool tools = true}) => ChatRequest(
          messages: m,
          model: 'hes-core',
          params: const GenerationParams(),
          tools: tools
              ? const [ProviderToolSpec(name: 'calculator', description: 'math', parameters: {'type': 'object'})]
              : const [],
        );

    test('tool calls in text become real tool calls', () {
      final p = CoreBrainProvider.parse('Let me check.\n<tool_call>{"name":"calculator","arguments":{"expression":"2+2"}}</tool_call>', {'calculator'});
      expect(p.text, 'Let me check.');
      expect(p.calls.single.name, 'calculator');
      expect(p.calls.single.argumentsJson, '{"expression":"2+2"}');
      final bare = CoreBrainProvider.parse('```json\n{"name":"calculator","arguments":{"expression":"3*3"}}\n```', {'calculator'});
      expect(bare.calls.single.argumentsJson, '{"expression":"3*3"}');
      expect(CoreBrainProvider.parse('<tool_call>{"name":"rm_rf","arguments":{}}</tool_call>', {'calculator'}).calls, isEmpty,
          reason: 'only tools that exist');
    });

    test('system prompt lists the tools; tool results come back as text', () {
      final r = req([
        const ChatMessage(id: '1', role: MessageRole.system, content: 'PERSONA'),
        const ChatMessage(id: '2', role: MessageRole.user, content: 'what is 2+2'),
        const ChatMessage(id: '3', role: MessageRole.assistant, content: '', toolCalls: [
          ToolCallInfo(id: 'c', name: 'calculator', argumentsJson: '{"expression":"2+2"}'),
        ]),
        const ChatMessage(id: '4', role: MessageRole.tool, content: '4', toolName: 'calculator'),
      ]);
      final sys = CoreBrainProvider.systemFor(r);
      expect(sys, startsWith('PERSONA'));
      expect(sys, contains('- calculator: math'));
      final turns = CoreBrainProvider.turnsFor(r);
      expect(turns.map((t) => t['role']), ['user', 'assistant', 'user']);
      expect(turns[1]['content'], contains('<tool_call>'));
      expect(turns[2]['content'], 'TOOL RESULT (calculator):\n4');
    });

    test('a core -> PocketStrike hand-off runs its own ReAct loop and tools end to end', () async {
      var calls = 0;
      ShadowBrain.core = (sys, msgs) async {
        calls++;
        if (msgs.last['content']!.startsWith('TOOL RESULT')) return 'The answer is ${msgs.last['content']!.split('\n').last}.';
        return '<tool_call>{"name":"calculator","arguments":{"expression":"6*7"}}</tool_call>';
      };
      ShadowBrain.runner = (a, task, from) => ShadowRunners.pocketStrike(task, from: from);
      final r = await ShadowBrain.delegate('calculate 6*7', to: 'pocketstrike');
      expect(r.ok, isTrue);
      expect(r.result, 'The answer is 6*7 = 42.'); // the real calculator tool ran
      expect(calls, 2);
      expect(ShadowBrain.log.first['to'], 'pocketstrike');
    });

    test('a core error shows as a stream error, not a crash', () async {
      final events = await const CoreBrainProvider().streamMessage(req(const [], tools: false)).toList();
      expect(events.single, isA<StreamErrorEvent>());
      expect(ProviderType.mock.keyOptional, isTrue);
    });
  });
}
