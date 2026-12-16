import 'package:get/get.dart';

import '../controllers/settings_controller.dart';
import '../services/inference_service.dart';
import '../workstation/core/models/chat_models.dart';
import '../workstation/features/agent/data/agent_engine.dart';
import '../workstation/features/agent/data/built_in_tools.dart';
import '../workstation/features/agent/domain/agent_event.dart';
import '../workstation/features/agent/domain/agent_tool.dart';
import '../workstation/features/providers/data/core_brain_provider.dart';
import '../workstation/shared/widgets/confirm_action_sheet.dart' show ConfirmResult;
import '../hes/tools/mcp_bridge.dart';
import 'shadow_brain.dart';

/// Runs delegated work on PocketStrike and PrivateLM without opening their screens.
/// (PrivateAgent work runs as a HES phone task, which HesController starts.)
class ShadowRunners {
  const ShadowRunners._();

  static const _pocketStrikeSystem =
      'You are HES Core\'s integrated workstation & tool engine on the owner\'s Android phone. '
      'You have direct tools for Composio apps (composio_accounts, composio_search_tools, composio_execute), '
      'SerpApi live search (serp_search for Google/YouTube/News/Maps), connected MCP servers, '
      'HES Life OS state/actions/memory/diagnostics (hes_core_state, hes_core_action, hes_memory_query, hes_diagnose), '
      'and device/file/document tools. Use them whenever they help, then give a concise, complete answer.';

  /// ReAct loop over built-in workstation tools + connected MCP tools on the unified HES Core brain.
  /// Safe/read tools execute automatically; destructive tools remain blocked unless explicitly confirmed.
  static Future<String> pocketStrike(String task, {String from = 'core'}) async {
    final tools = [
      ...BuiltInTools.all().where((t) => t.risk != ToolRisk.destructive),
      ...HesMcpBridge.connectedTools().where((t) => t.risk != ToolRisk.destructive),
      delegateTool(ShadowBrain.pocketStrike.id),
    ];
    final history = [
      ChatMessage(id: 'd_sys', role: MessageRole.system, content: _pocketStrikeSystem),
      ChatMessage(id: 'd_task', role: MessageRole.user, content: from == 'core' ? task : 'From $from: $task'),
    ];
    var answer = '';
    String? error;
    await for (final ev in AgentEngine(maxSteps: 8).run(
      provider: const CoreBrainProvider(),
      history: history,
      model: 'hes-core',
      params: const GenerationParams(maxTokens: 1500),
      tools: tools,
      policy: ConfirmationPolicy.destructiveOnly,
      requestConfirmation: (_, __) async => ConfirmResult.deny,
    )) {
      switch (ev) {
        case AgentAssistantMessageEvent(:final message):
          answer = message.content.trim();
        case AgentRunErrorEvent(:final message):
          error = message;
        default:
          break;
      }
    }
    if (answer.isEmpty && error != null) throw Exception(error);
    return answer.isEmpty ? 'PocketStrike finished without an answer.' : answer;
  }

  /// PrivateLM: its loaded on-phone model when its source is its own and one is loaded (private, offline);
  /// otherwise PrivateLM's own system prompt on the core brain.
  static Future<String> privateLM(String task) async {
    final system = Get.isRegistered<SettingsController>()
        ? Get.find<SettingsController>().globalSystemPrompt.value.trim()
        : '';
    final sys = system.isEmpty ? 'You are PrivateLM, a private assistant. Answer clearly and briefly.' : system;
    if (ShadowBrain.sourceOf(ShadowBrain.privateLM.id) == ShadowSource.own && Get.isRegistered<InferenceService>()) {
      final inf = Get.find<InferenceService>();
      if (inf.isModelLoaded.value) {
        final out = await inf.generate(prompt: task, systemPrompt: sys, conversationHistory: const [], source: 'delegate');
        if (!out.startsWith('ERROR:')) return out.trim();
      }
    }
    return (await ShadowBrain.think(sys, [
      {'role': 'user', 'content': task},
    ], agent: ShadowBrain.privateLM.id))
        .trim();
  }

  /// A PocketStrike tool that hands work to another agent (PrivateAgent for phone-screen work, PrivateLM for private
  /// or offline answers). The hand-off itself is checked by HES (auto mode, Allow cards), so the tool is "safe" here.
  static AgentTool delegateTool(String from) => AgentTool(
        name: 'delegate_agent',
        description: 'Hand a task to another agent that is better at it. '
            '${ShadowBrain.agents.where((a) => a.id != from).map((a) => '${a.id}: ${a.best}').join('; ')}. '
            'Returns what that agent did or answered.',
        inputSchema: {
          'type': 'object',
          'properties': {
            'agent': {
              'type': 'string',
              'enum': ShadowBrain.agents.where((a) => a.id != from).map((a) => a.id).toList(),
            },
            'task': {'type': 'string', 'description': 'The whole task, in plain words.'},
          },
          'required': ['agent', 'task'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final r = await ShadowBrain.delegate('${args['task'] ?? ''}', to: '${args['agent'] ?? ''}', from: from);
          return '${r.agent.name}${r.ok ? '' : ' (failed)'}: ${r.result}';
        },
      );
}
