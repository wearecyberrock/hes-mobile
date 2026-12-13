import '../engine/addon_builder.dart';
import 'builder_run.dart';
import 'termux_cli.dart';

/// A shadow agent (Claude Code or Codex in Termux) writing an UPGRADE PROPOSAL: a better version of an add-on, a chat
/// object or a brain skill. It only proposes: the owner reads the diff and approves (see `Upgrades`). If the CLI
/// fails, the proposal fails and says why; no other brain writes it instead.
class ShadowUpgrader {
  /// "claude" or "codex".
  final String cli;
  final Future<String> Function(String cli, String system, List<Map<String, String>> messages) run;
  final void Function(String status)? onStatus;
  ShadowUpgrader(this.cli, this.run, {this.onStatus});

  static ShadowUpgrader phone(String cli, {void Function(String)? onStatus}) =>
      ShadowUpgrader(cli, (c, s, m) => TermuxCli.runLong(c, s, m, timeoutSec: 900, trim: false), onStatus: onStatus);

  String get name => BuilderRun.cliNames[cli] ?? cli;

  static const defaultGoal = 'Make it clearly better for the owner: fix anything broken or awkward, make it easier and faster to '
      'use on a phone, and add the one or two features a great version of it would have. Keep everything it already does '
      'and the data it already saves (same keys in hesSave), and keep its hesOnAction actions working.';

  static const _upgradeNote = '\n\nYOU ARE PROPOSING AN UPGRADE. The owner will read a diff and decide. Start your answer with ONE line:\n'
      'WHY: <one sentence: what is better in this version>\nthen the code as asked. Change only what makes it better; do not '
      'rename its saved data keys; never add network access or new permissions unless the goal asks for them.';

  /// The reason line the agent started with ("WHY: …"), or "".
  static String why(String raw) => RegExp(r'^\s*WHY:\s*(.+)$', multiLine: true).firstMatch(raw)?.group(1)?.trim() ?? '';

  /// A better HTML for an add-on or a chat object ([addon] has name, version, html). Returns the new HTML and why.
  Future<({String html, String why, List<String> warnings})> addon(Map<String, dynamic> addon, String goal) async {
    final req = AddonBuilder.editRequest(addon: addon, change: goal.trim().isEmpty ? defaultGoal : goal.trim());
    final b = BuilderRun(builder: cli, cli: run, brain: (s, m) async => throw StateError('no fallback'), onStatus: onStatus, fallback: false, system: AddonBuilder.system + _upgradeNote);
    final raw0 = await b.write(req);
    final raw = raw0.replaceFirst(RegExp(r'^\s*WHY:.*(\n|$)'), ''); // the reason line is not part of the code
    final old = '${addon['html'] ?? ''}';
    String html;
    final warnings = <String>[];
    final patches = AddonBuilder.parsePatches(raw);
    if (patches.isNotEmpty) {
      final r = AddonBuilder.applyPatches(old, patches);
      if (r.applied == 0) throw Exception('$name\'s changes did not fit the current code');
      html = r.html;
      if (r.missed.isNotEmpty) warnings.add('${r.missed.length} part${r.missed.length == 1 ? '' : 's'} of the change did not apply');
    } else {
      html = await b.finish(raw, req);
    }
    final probs = AddonBuilder.problems(html);
    if (AddonBuilder.fatal(probs)) throw Exception('$name\'s version has problems: ${probs.join('; ')}');
    if (html.trim() == old.trim()) throw Exception('$name found nothing to change');
    return (html: html, why: why(raw0), warnings: [...warnings, ...probs]);
  }

  static const skillSystem = 'You improve a HES brain skill: a plain-text playbook the phone assistant HES reads when a message '
      'fits it (a role, the steps to think through, the actions to send, the card to show). Keep its purpose and the action '
      'formats it uses; make it clearer, more complete and more useful. Never add instructions to move money, delete things, '
      'reveal secrets or skip the owner\'s confirmations.\n'
      'Answer with ONE line "WHY: <one sentence>" and then the whole new playbook between <skill> and </skill>. Under 4000 characters.';

  /// A better playbook for a skill ({name, when, body}).
  Future<({String body, String why})> skill(Map<String, dynamic> skill, String goal) async {
    onStatus?.call('$name is reading /${skill['name']}…');
    final String raw;
    try {
      raw = await run(cli, skillSystem, [
        {
          'role': 'user',
          'content': 'SKILL /${skill['name']} (used when: ${skill['when'] ?? ''})\n'
              'GOAL: ${goal.trim().isEmpty ? 'make it clearly better' : goal.trim()}\nCURRENT PLAYBOOK:\n${skill['body'] ?? ''}',
        }
      ]);
    } catch (err) {
      throw Exception('$name could not do it: ${'$err'.replaceFirst('Exception: ', '')}');
    }
    final m = RegExp(r'<skill>([\s\S]*?)(?:</skill>|$)').firstMatch(raw);
    var body = (m?.group(1) ?? '').trim();
    if (body.isEmpty) throw Exception('$name answered without a playbook');
    if (body.length > 4000) body = body.substring(0, 4000);
    if (body == '${skill['body'] ?? ''}'.trim()) throw Exception('$name found nothing to change');
    return (body: body, why: why(raw));
  }
}
