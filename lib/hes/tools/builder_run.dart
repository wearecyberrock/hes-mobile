import '../engine/addon_builder.dart';
import 'termux_cli.dart';

/// One add-on build or change: who writes the code and what happened. Behind build, EVOLVE, FIX IT and self-repair.
///
/// With the Builder setting on a CLI ("claude" / "codex"), the code is written by Claude Code or Codex in Termux, with
/// the same builder instructions. If the CLI fails (Termux missing, no permission, not logged in, a timeout) the
/// normal brain takes over once for the rest of this job, and [note] says why. The answer then goes through the same
/// extraction, cut-off continuation and checks whoever wrote it.
class BuilderRun {
  /// "auto", "claude" or "codex".
  final String builder;
  final Future<String> Function(String cli, String system, List<Map<String, String>> messages) cli;
  /// The normal brain; returns the text and the source that answered (e.g. "assimilis").
  final Future<({String text, String source})> Function(String system, List<Map<String, String>> messages) brain;
  final void Function(String status)? onStatus;
  /// False for a shadow agent's proposal: if the CLI fails, the job fails (no brain writes it instead).
  final bool fallback;
  /// The builder instructions (a shadow upgrade adds its own lines).
  final String system;

  /// Who wrote it ("Claude Code", "My Assimilis"...), once something answered.
  String? by;
  /// Why the CLI did not build it, when it fell back.
  String note = '';
  bool _cliFailed = false;

  BuilderRun({required this.builder, required this.cli, required this.brain, this.onStatus, this.fallback = true, String? system})
      : system = system ?? AddonBuilder.system;

  static const cliNames = {'claude': 'Claude Code', 'agy': 'Antigravity', 'gemini': 'Gemini CLI', 'codex': 'Codex'};
  static const sourceNames = {
    'assimilis': 'My Assimilis',
    'chatgpt': 'ChatGPT',
    'apiKey': 'API key',
    'local': 'On-phone Core',
    'cli': 'Agent CLI',
  };

  bool get usesCli => cliNames.containsKey(builder) && !_cliFailed;

  /// The real thing: Termux for the CLI, [complete] for the brain.
  static BuilderRun phone(String builder, Future<({String text, String source})> Function(String system, List<Map<String, String>> messages) complete, {void Function(String)? onStatus}) =>
      BuilderRun(
        builder: builder,
        cli: (c, s, m) => TermuxCli.runLong(c, s, m, timeoutSec: 900, trim: false),
        brain: complete,
        onStatus: onStatus,
      );

  /// One call to whoever builds. [partial] continues a cut-off answer.
  Future<String> write(String request, {String? partial}) async {
    final msgs = [
      {'role': 'user', 'content': request},
      if (partial != null) {'role': 'assistant', 'content': partial},
      if (partial != null) {'role': 'user', 'content': 'You stopped before the end. Continue EXACTLY where you stopped (do not repeat anything); output only the rest of the file.'},
    ];
    if (usesCli) {
      final name = cliNames[builder]!;
      onStatus?.call(partial == null ? 'writing with $name…' : 'finishing with $name…');
      try {
        final out = await cli(builder, system, msgs);
        by = name;
        return out;
      } catch (err) {
        if (!fallback) throw Exception('$name could not do it: ${'$err'.replaceFirst('Exception: ', '')}');
        _cliFailed = true;
        note = '$name could not build it (${'$err'.replaceFirst('Exception: ', '')}), so the normal brain did';
        onStatus?.call('$name failed; the normal brain is writing it…');
      }
    }
    final r = await brain(system, msgs);
    by = r.source.startsWith('cli:') ? (cliNames[r.source.substring(4)] ?? 'Agent CLI') : (sourceNames[r.source] ?? r.source);
    return r.text;
  }

  /// The model's HTML, continued once if it was cut off (no closing </html>).
  Future<String> finish(String raw, String request) async {
    var html = AddonBuilder.extractHtml(raw);
    if (html == null) throw Exception('the AI answered without an app. Try again, or describe it differently');
    if (!html.toLowerCase().contains('</html>') && html.toLowerCase().contains('<html')) {
      onStatus?.call('finishing the code…');
      final more = await write(request, partial: html);
      final tail = more.replaceAll(RegExp(r'^```(?:html)?\s*|```\s*$'), '');
      html = '$html$tail';
    }
    return html;
  }
}
