import '../../workstation/features/agent/domain/agent_tool.dart';
import '../../workstation/features/mcp/data/mcp_connection_manager.dart';

/// Bridges PocketStrike's live [McpConnectionManager] into unified HES Core chat so Core can
/// discover external MCP server tools and invoke them through HES's SafetyGate / AutoMode.
class HesMcpBridge {
  HesMcpBridge._();

  static McpConnectionManager? _manager;

  static void attach(McpConnectionManager manager) {
    _manager = manager;
  }

  static McpConnectionManager? get manager => _manager;

  /// All tools from every currently connected MCP server.
  static List<AgentTool> connectedTools() {
    final m = _manager;
    if (m == null) return const [];
    return [
      for (final conn in m.connections.values)
        if (conn.status == McpStatus.connected) ...conn.tools,
    ];
  }

  /// Human/LLM-readable summary of connected MCP servers and their tools for Core prompt/read.
  static String describeTools() {
    final m = _manager;
    if (m == null || m.connections.isEmpty) {
      return 'MCP TOOLS: no external MCP servers connected yet (configure in System → Compute, MCP & Media → MCP Servers).';
    }
    final b = StringBuffer();
    var total = 0;
    for (final conn in m.connections.values) {
      if (conn.status != McpStatus.connected) continue;
      for (final t in conn.tools) {
        total++;
        b.writeln('- ${t.name} [${t.risk.name}] (${conn.server.name}): ${t.description}');
      }
    }
    if (total == 0) {
      return 'MCP TOOLS: ${m.connections.length} server(s) configured, 0 connected right now.';
    }
    return 'CONNECTED MCP TOOLS ($total). Call any with {"type":"mcp_tool","name":"<tool>","args":{...}}:\n$b';
  }

  /// Finds a connected MCP tool by exact full name (`mcp__<id>__<tool>`) or short suffix (`<tool>`).
  static AgentTool? findTool(String name) {
    final needle = name.trim();
    if (needle.isEmpty) return null;
    final tools = connectedTools();
    for (final t in tools) {
      if (t.name == needle) return t;
    }
    final low = needle.toLowerCase();
    for (final t in tools) {
      if (t.name.toLowerCase() == low || t.name.toLowerCase().endsWith('__$low')) return t;
    }
    return null;
  }

  /// Executes a connected MCP tool by name.
  static Future<({bool ok, ToolRisk risk, String output})> callTool(
    String name,
    Map<String, dynamic> args,
  ) async {
    final tool = findTool(name);
    if (tool == null) {
      return (
        ok: false,
        risk: ToolRisk.safe,
        output: 'No connected MCP tool named "$name". Open System → Compute, MCP & Media → MCP Servers to connect one.',
      );
    }
    try {
      final out = await tool.run(args);
      return (ok: true, risk: tool.risk, output: out);
    } catch (e) {
      return (ok: false, risk: tool.risk, output: 'MCP tool ${tool.name} failed: $e');
    }
  }
}
