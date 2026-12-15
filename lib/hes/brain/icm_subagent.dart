import '../engine/engine.dart';
import '../engine/icm_memory.dart';
import 'brain_router.dart';

/// Focused ICM Subagent runner: instead of juggling separate isolated agent apps with broken delegation,
/// spawns a clean, scoped context window on HES's unified Core brain reading only the relevant ICM folder slice
/// (`00_profile/`, `01_memory/`, `02_skills/`, `03_scripts/`, `04_overlays/`) and returns a concise deliverable.
class IcmSubagent {
  static const scopes = {
    'profile': ['00_profile/'],
    'memory': ['01_memory/', '00_profile/'],
    'skills': ['02_skills/', '00_profile/'],
    'scripts': ['03_scripts/', '02_skills/'],
    'overlays': ['04_overlays/', '00_profile/'],
    'all': ['AGENTS.md', '00_profile/', '01_memory/', '02_skills/', '03_scripts/', '04_overlays/'],
  };

  /// Builds the minimal ICM context bundle for [scope] so tokens stay tight and focused.
  static String contextFor(HesEngine engine, String scope) {
    final files = IcmMemory(engine.s).buildIcmFiles();
    final prefixes = scopes[scope.toLowerCase()] ?? scopes['all']!;
    final b = StringBuffer();
    for (final entry in files.entries) {
      if (prefixes.any((p) => entry.key.startsWith(p))) {
        final content = entry.value.length > 3500 ? '${entry.value.substring(0, 3500)}\n…[truncated]' : entry.value;
        b.writeln('=== ${entry.key} ===\n$content\n');
      }
    }
    return b.toString().trim();
  }

  /// Runs a single focused subagent task using HES's unified Core brain (shares the user's selected model).
  static Future<String> run(
    HesEngine engine, {
    required String role,
    required String task,
    String scope = 'all',
  }) async {
    final icmContext = contextFor(engine, scope);
    final system = '''
You are a focused HES ICM Subagent acting as: $role.
You operate inside the owner's ICM folder architecture and share the unified HES Core model.
Stay strictly within your role, ground every answer in the ICM files provided below, and return a concrete, actionable result.

$icmContext
''';
    final out = await HesBrain.instance.complete(system, [{'role': 'user', 'content': task}], maxTokens: 1600, allowLocal: true);
    return out.text.trim();
  }
}
