import 'dart:convert';

import '../../../../hub/shadow_brain.dart';
import '../../../core/models/chat_models.dart';
import '../domain/ai_provider.dart';

/// "Same as HES core": PocketStrike thinks with the brain the HES core uses (no key or provider of its own).
///
/// The core brain answers in plain text, so tools work through a small text protocol: the tool list goes into the
/// system prompt and the model calls one with `<tool_call>{"name":..,"arguments":{..}}</tool_call>`. That turns back
/// into a normal [ToolCallsEvent], so PocketStrike's own ReAct loop, tools and confirmations run unchanged.
class CoreBrainProvider implements AIProvider {
  const CoreBrainProvider();

  static const configIdValue = 'hes_core';

  @override
  String get configId => configIdValue;

  @override
  String get displayName => 'Same as HES core';

  @override
  bool get supportsTools => true;

  @override
  bool get supportsVision => false;

  @override
  Future<List<String>> listModels() async => const ['hes-core'];

  /// The system prompt for one turn: the agent's own system text, plus the tool protocol when tools are offered.
  static String systemFor(ChatRequest r) {
    final own = [
      if ((r.params.systemPrompt ?? '').trim().isNotEmpty) r.params.systemPrompt!.trim(),
      ...r.messages.where((m) => m.role == MessageRole.system).map((m) => m.content.trim()).where((s) => s.isNotEmpty),
    ].join('\n\n');
    if (r.tools.isEmpty) return own.isEmpty ? 'You are PocketStrike, a capable AI workstation agent.' : own;
    final tools = r.tools.map((t) => '- ${t.name}: ${t.description}\n  arguments: ${jsonEncode(t.parameters)}').join('\n');
    return '''
${own.isEmpty ? 'You are PocketStrike, a capable AI workstation agent.' : own}

TOOLS. To use one, reply with ONLY this line and nothing after it:
<tool_call>{"name":"tool_name","arguments":{...}}</tool_call>
Call one tool at a time; you get its result back as a TOOL RESULT message. When you have what you need, answer normally with no tool_call.
$tools''';
  }

  /// The chat turns as plain role/content pairs (tool calls and results written out as text).
  static List<Map<String, String>> turnsFor(ChatRequest r) {
    final out = <Map<String, String>>[];
    for (final m in r.messages) {
      switch (m.role) {
        case MessageRole.system:
          break;
        case MessageRole.user:
          out.add({'role': 'user', 'content': m.content});
        case MessageRole.assistant:
          final calls = m.toolCalls
              .map((c) => '<tool_call>{"name":"${c.name}","arguments":${c.argumentsJson.isEmpty ? '{}' : c.argumentsJson}}</tool_call>')
              .join('\n');
          final text = [m.content.trim(), calls].where((s) => s.isNotEmpty).join('\n');
          if (text.isNotEmpty) out.add({'role': 'assistant', 'content': text});
        case MessageRole.tool:
          out.add({'role': 'user', 'content': 'TOOL RESULT (${m.toolName ?? 'tool'}):\n${m.content}'});
      }
    }
    if (out.isEmpty || out.last['role'] != 'user') out.add({'role': 'user', 'content': 'Continue.'});
    return out;
  }

  /// Splits a reply into its text and the tool calls in it (only tools that exist).
  static ({String text, List<ToolCallInfo> calls}) parse(String reply, Set<String> toolNames) {
    final calls = <ToolCallInfo>[];
    var text = reply;
    final tagged = RegExp(r'<tool_call>\s*(\{.*?\})\s*</tool_call>', dotAll: true);
    for (final m in tagged.allMatches(reply)) {
      final c = _call(m.group(1)!, toolNames, calls.length);
      if (c != null) calls.add(c);
    }
    if (calls.isNotEmpty) {
      text = reply.replaceAll(tagged, '').trim();
    } else {
      // Some models drop the tags and answer with the bare JSON object.
      final bare = reply.trim().replaceAll(RegExp(r'^```(?:json)?\s*|\s*```$'), '');
      if (bare.startsWith('{') && bare.endsWith('}')) {
        final c = _call(bare, toolNames, 0);
        if (c != null) {
          calls.add(c);
          text = '';
        }
      }
    }
    return (text: text, calls: calls);
  }

  static ToolCallInfo? _call(String json, Set<String> toolNames, int i) {
    try {
      final o = jsonDecode(json);
      if (o is! Map) return null;
      final name = (o['name'] ?? o['tool'] ?? '').toString();
      if (!toolNames.contains(name)) return null;
      final args = o['arguments'] ?? o['args'] ?? o['input'] ?? const {};
      return ToolCallInfo(
        id: 'core_${DateTime.now().microsecondsSinceEpoch}_$i',
        name: name,
        argumentsJson: args is String ? args : jsonEncode(args),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<ChatStreamEvent> streamMessage(ChatRequest request) async* {
    final String reply;
    try {
      reply = await ShadowBrain.think(systemFor(request), turnsFor(request), agent: ShadowBrain.pocketStrike.id);
    } catch (e) {
      yield StreamErrorEvent(e.toString().replaceFirst('Exception: ', '').replaceFirst('Bad state: ', ''));
      return;
    }
    final clean = reply.replaceAll(RegExp(r'<think>.*?</think>', dotAll: true), '').trim();
    final p = parse(clean, request.tools.map((t) => t.name).toSet());
    if (p.text.isNotEmpty) yield TextDeltaEvent(p.text);
    if (p.calls.isNotEmpty) yield ToolCallsEvent(p.calls);
    yield UsageEvent(UsageInfo(promptTokens: null, completionTokens: (clean.length / 4).ceil()));
    yield const StreamDoneEvent();
  }
}
