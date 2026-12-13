import 'package:flutter/services.dart';

/// The owner's agent CLIs in Termux (Claude Code, Gemini CLI, optionally Codex) as a brain for the shadow agents.
/// HES starts `~/.hes/run-agent.sh <cli>` through Termux's official RUN_COMMAND intent, sends the prompt on stdin and
/// reads the answer from stdout. The CLIs are logged in by the owner, inside Termux, with the owner's own
/// subscriptions; HES never handles those logins. Set up with tools/termux/setup.sh (System → Agent CLIs).
class TermuxCli {
  static const _ch = MethodChannel('com.assimilis.hes/system');
  static const clis = {
    'claude': 'Claude Code',
    'gemini': 'Gemini CLI',
    'codex': 'Codex (optional, flaky on Android)',
  };
  static const home = '/data/data/com.termux/files/home';
  static const bash = '/data/data/com.termux/files/usr/bin/bash';
  static const script = '$home/.hes/run-agent.sh';
  static const setupCommand =
      'curl -fsSL https://raw.githubusercontent.com/wearecyberrock/hes-mobile/main/tools/termux/setup.sh | bash';

  /// For tests: replaces the native call.
  static Future<Map<String, Object?>> Function(Map<String, Object?> args)? runOverride;

  static Future<({bool installed, bool permitted})> status() async {
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('termuxStatus') ?? const {};
      return (installed: m['installed'] == true, permitted: m['permitted'] == true);
    } catch (_) {
      return (installed: false, permitted: false);
    }
  }

  static Future<void> requestPermission() => _ch.invokeMethod('termuxRequestPermission');
  static Future<void> open() => _ch.invokeMethod('termuxOpen');

  /// One prompt for a non-interactive CLI run: the agent's own system prompt, then the conversation.
  static String prompt(String system, List<Map<String, String>> messages) {
    final b = StringBuffer()
      ..writeln(system.trim())
      ..writeln()
      ..writeln('You are running headless for HES on the owner\'s phone. The hes-android tools drive this phone '
          '(phone_screen, phone_tap, phone_type, phone_task, ...). Money, payments and deleting always need the owner\'s '
          'tap on the phone: never try to get around that. Reply with the final answer only.')
      ..writeln();
    for (final m in messages) {
      b.writeln('${(m['role'] ?? 'user').toUpperCase()}: ${m['content'] ?? ''}');
    }
    return b.toString();
  }

  /// Plain words for what went wrong, with the fix.
  static String explain(int exitCode, String stderr, int err, String errmsg) {
    final s = '$stderr $errmsg'.toLowerCase();
    if (s.contains('allow-external-apps')) return 'Termux does not let other apps run commands yet: run the HES setup script in Termux (System → Agent CLIs).';
    if (s.contains('no such file') && s.contains('run-agent')) return 'HES is not set up in Termux yet: run the setup script (System → Agent CLIs → SET UP TERMUX).';
    if (s.contains('command not found') || exitCode == 127) return 'That CLI is not installed in Termux: run the setup script again.';
    if (s.contains('login') || s.contains('log in') || s.contains('authenticat') || s.contains('api key') || s.contains('/login')) {
      return 'The CLI is not logged in: open Termux, run it once and log in with your own account.';
    }
    final tail = (stderr.trim().isNotEmpty ? stderr.trim() : errmsg.trim());
    return 'The CLI stopped (exit $exitCode)${tail.isEmpty ? '' : ': ${tail.length > 300 ? tail.substring(tail.length - 300) : tail}'}';
  }

  /// Ask [cli] and return its answer. Throws with a plain explanation when it can't.
  static Future<String> run(String cli, String system, List<Map<String, String>> messages, {int timeoutSec = 600}) async {
    final c = clis.containsKey(cli) ? cli : 'claude';
    final args = <String, Object?>{
      'path': bash,
      'args': [script, c],
      'workdir': home,
      'stdin': prompt(system, messages),
      'timeoutSec': timeoutSec,
    };
    Map<String, Object?> m;
    try {
      final o = runOverride;
      m = o != null ? await o(args) : (await _ch.invokeMapMethod<String, Object?>('termuxRun', args) ?? const {});
    } on PlatformException catch (e) {
      throw Exception(switch (e.code) {
        'TERMUX_MISSING' => 'Termux is not installed: get it from F-Droid or GitHub (not the Play Store build), then run the HES setup script.',
        'TERMUX_PERMISSION' => 'HES may not run commands in Termux yet: allow it in System → Agent CLIs.',
        'TERMUX_TIMEOUT' => '${clis[c]} took longer than $timeoutSec s. Is Termux allowed to run in the background (Battery: Unrestricted)?',
        _ => 'Could not start ${clis[c]} in Termux: ${e.message}',
      });
    }
    final code = (m['exitCode'] as num?)?.toInt() ?? -1;
    final out = '${m['stdout'] ?? ''}'.trim();
    if (code == 0 && out.isNotEmpty) return out;
    throw Exception(explain(code, '${m['stderr'] ?? ''}', (m['err'] as num?)?.toInt() ?? 0, '${m['errmsg'] ?? ''}'));
  }
}
