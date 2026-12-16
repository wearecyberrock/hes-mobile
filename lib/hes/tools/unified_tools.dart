import 'dart:convert';

import '../../workstation/features/agent/domain/agent_tool.dart';
import 'connectors.dart';
import 'phone_toolkit.dart';
import 'search_tools.dart';
import 'self_debugger.dart';
import 'serp.dart';

/// Unified HES System, Composio, and SerpApi tools exposed as [AgentTool]s so EVERY brain/model
/// (Assimilis, ChatGPT, API key, Local GGUF, Workstation ReAct loop, and CLI agents) can use the
/// exact same capabilities under HES Auto Mode and SafetyGate.
class HesUnifiedTools {
  const HesUnifiedTools._();

  static List<AgentTool> all() => [
        composioAccounts(),
        composioSearchTools(),
        composioExecute(),
        serpSearch(),
        hesCoreState(),
        hesCoreAction(),
        hesMemoryQuery(),
        hesDiagnose(),
      ];

  static AgentTool composioAccounts() => AgentTool(
        name: 'composio_accounts',
        description:
            'List all connected Composio apps on this phone (gmail, googlecalendar, googledrive, github, instagram, notion, etc.) and their ACTIVE status.',
        inputSchema: const {'type': 'object', 'properties': <String, dynamic>{}},
        risk: ToolRisk.safe,
        run: (_) async {
          final hook = PhoneToolkit.instance.composioAccounts;
          if (hook != null) {
            final res = await hook();
            return '${res['text'] ?? res['error'] ?? jsonEncode(res)}';
          }
          try {
            if (!await Composio.instance.ready) {
              return 'No Composio API key saved (System → Connected apps).';
            }
            final accts = await Composio.instance.accounts(allowEmpty: true);
            if (accts.isEmpty) {
              return 'Composio key is valid, but 0 apps are connected yet.';
            }
            return 'Connected Composio apps:\n${accts.map((x) => '- ${x.toolkit} (${x.status})').join('\n')}';
          } catch (e) {
            return 'Composio accounts error: ${'$e'.replaceFirst('Exception: ', '')}';
          }
        },
      );

  static AgentTool composioSearchTools() => AgentTool(
        name: 'composio_search_tools',
        description:
            'Search available Composio tools for connected apps by query and/or toolkit slug (e.g. toolkit="gmail", query="send email"). Returns exact slugs and required arguments.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'query': {'type': 'string', 'description': 'What you want to do (e.g. "list emails", "create event").'},
            'toolkit': {'type': 'string', 'description': 'App toolkit slug (e.g. "gmail", "googlecalendar", "github").'},
            'limit': {'type': 'integer', 'description': 'Max tools to return (default 10).'},
          },
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final q = '${args['query'] ?? args['q'] ?? ''}'.trim();
          final tk = '${args['toolkit'] ?? args['toolkit_slug'] ?? ''}'.trim();
          final lim = (args['limit'] as num?)?.toInt() ?? 10;
          final hook = PhoneToolkit.instance.composioSearch;
          if (hook != null) {
            final res = await hook(q, tk, lim);
            return '${res['text'] ?? res['error'] ?? jsonEncode(res)}';
          }
          try {
            final list = await Composio.instance.search(q, toolkit: tk, limit: lim);
            return Composio.describe(list);
          } catch (e) {
            return 'Composio search error: ${'$e'.replaceFirst('Exception: ', '')}';
          }
        },
      );

  static AgentTool composioExecute() => AgentTool(
        name: 'composio_execute',
        description:
            'Execute a Composio tool by exact slug (from composio_search_tools) with arguments JSON. Read-only tools run immediately; mutating tools obey HES Auto Mode and SafetyGate.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'slug': {'type': 'string', 'description': 'Exact Composio tool slug (e.g. GMAIL_FETCH_EMAILS).'},
            'args': {'type': 'object', 'description': 'JSON arguments object matching the tool schema.'},
          },
          'required': ['slug'],
        },
        // Checked internally by HES AutoMode + SafetyGate (same pattern as ShadowRunners.delegateTool).
        risk: ToolRisk.safe,
        run: (args) async {
          final slug = '${args['slug'] ?? args['tool'] ?? ''}'.trim().toUpperCase();
          if (slug.isEmpty) return 'Provide a Composio tool slug (call composio_search_tools first).';
          final toolArgs = args['args'] is Map
              ? (args['args'] as Map).cast<String, dynamic>()
              : args['arguments'] is Map
                  ? (args['arguments'] as Map).cast<String, dynamic>()
                  : <String, dynamic>{};
          final hook = PhoneToolkit.instance.composioExecute;
          if (hook != null) {
            final res = await hook(slug, toolArgs);
            return '${res['result'] ?? res['text'] ?? res['error'] ?? jsonEncode(res)}';
          }
          if (Composio.kindOf(slug) != 'read') {
            return 'Mutating Composio tool "$slug" requires HES Core Auto Mode / SafetyGate.';
          }
          try {
            final r = await Composio.instance.execute(slug, toolArgs);
            return Composio.resultText(r, budget: 3500);
          } catch (e) {
            return 'Composio execute error: ${'$e'.replaceFirst('Exception: ', '')}';
          }
        },
      );

  static AgentTool serpSearch() => AgentTool(
        name: 'serp_search',
        description:
            'Live Google, YouTube, Google News, and Google Maps search via HES SerpApi (cached 24h, news 3h; falls back to DuckDuckGo for plain Google search if no key).',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'query': {'type': 'string', 'description': 'Search query.'},
            'engine': {'type': 'string', 'enum': ['google', 'youtube', 'news', 'maps']},
            'location': {'type': 'string', 'description': 'Optional location (e.g. "Kingston, Jamaica").'},
            'limit': {'type': 'integer', 'description': 'Max results (default 8).'},
          },
          'required': ['query'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final q = '${args['query'] ?? args['q'] ?? ''}'.trim();
          if (q.isEmpty) return 'Provide a search query.';
          final engine = '${args['engine'] ?? 'google'}'.trim();
          final loc = '${args['location'] ?? ''}'.trim();
          final limit = (args['limit'] as num?)?.toInt() ?? 8;
          final hook = PhoneToolkit.instance.serpSearch;
          if (hook != null) {
            final res = await hook(q, engine, loc.isEmpty ? null : loc, limit);
            return '${res['text'] ?? res['error'] ?? jsonEncode(res)}';
          }
          try {
            final eng = Serp.normEngine(engine);
            if (await Serp.instance.ready) {
              final hits = await Serp.instance.search(q, engine: eng, location: loc.isEmpty ? null : loc, limit: limit.clamp(1, 10));
              return Serp.asText(eng, q, hits);
            }
            if (eng != 'google') return 'SerpApi key required for $eng search (System → Connected apps).';
            final duck = await SearchTools.duck(q, limit: limit.clamp(1, 10));
            return Serp.asText('web', q, duck.map((h) => SerpHit(h.title, h.url, h.snippet)).toList());
          } catch (e) {
            return 'Search error: ${'$e'.replaceFirst('Exception: ', '')}';
          }
        },
      );

  static AgentTool hesCoreState() => AgentTool(
        name: 'hes_core_state',
        description:
            'Read the live HES Life OS state: level, rank, stats, open quests, dailies, memory, connected apps, addons, alarms, and settings.',
        inputSchema: const {'type': 'object', 'properties': <String, dynamic>{}},
        risk: ToolRisk.safe,
        run: (_) async {
          final hook = PhoneToolkit.instance.coreState;
          if (hook == null) return 'HES Core is still starting.';
          return await hook();
        },
      );

  static AgentTool hesCoreAction() => AgentTool(
        name: 'hes_core_action',
        description:
            'Run one HES Core action JSON (e.g. log, meal, quest, alarm, guard, open_app, send_message, save_overlay, show_overlay, run_script, build, generate_image, set_phone_setting, hes_setting, hes_open, read). Obeys Auto Mode & SafetyGate.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'action': {'type': 'object', 'description': 'HES BrainAction JSON object, e.g. {"type":"quest","title":"...","stat":"INT"}.'},
          },
          'required': ['action'],
        },
        // Checked internally by HES AutoMode + SafetyGate (same pattern as ShadowRunners.delegateTool).
        risk: ToolRisk.safe,
        run: (args) async {
          final hook = PhoneToolkit.instance.coreAct;
          if (hook == null) return 'HES Core is still starting.';
          final act = args['action'] is Map ? (args['action'] as Map).cast<String, dynamic>() : args;
          if ('${act['type'] ?? ''}'.isEmpty) return 'Provide action with a "type" field.';
          try {
            return await hook(act);
          } catch (e) {
            return 'HES action failed: ${'$e'.replaceFirst('Exception: ', '')}';
          }
        },
      );

  static AgentTool hesMemoryQuery() => AgentTool(
        name: 'hes_memory_query',
        description: 'Search HES 3-tier Hermes/ICM memory (facts, episodes, events, screen memory) via BM25 ranked recall.',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'query': {'type': 'string'},
            'limit': {'type': 'integer'},
          },
          'required': ['query'],
        },
        risk: ToolRisk.safe,
        run: (args) async {
          final hook = PhoneToolkit.instance.memoryQuery;
          if (hook == null) return 'HES memory is still starting.';
          final q = '${args['query'] ?? ''}'.trim();
          final lim = (args['limit'] as num?)?.toInt() ?? 10;
          final hits = await hook(q, lim);
          if (hits.isEmpty) return 'No matching HES memories found for "$q".';
          return hits.map((h) => '[${h['kind']}] ${h['text']}').join('\n');
        },
      );

  static AgentTool hesDiagnose() => AgentTool(
        name: 'hes_diagnose',
        description: 'Collect redacted on-phone HES self-diagnostics (Error Vault, active Linux shells, Phone Toolkit status, and scrubbed logcat).',
        inputSchema: const {
          'type': 'object',
          'properties': {
            'logcat': {'type': 'boolean'},
          },
        },
        risk: ToolRisk.safe,
        run: (args) async => SelfDebugger.instance.diagnose(includeLogcat: args['logcat'] != false),
      );
}
