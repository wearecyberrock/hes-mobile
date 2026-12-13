import 'dart:convert';

import 'package:flutter/services.dart';

import 'builtin_linux.dart';

/// The owner's agent CLIs in Termux (Claude Code, Gemini CLI, optionally Codex) as a brain for the shadow agents.
/// HES starts `~/.hes/run-agent.sh <cli>` through Termux's official RUN_COMMAND intent, sends the prompt on stdin and
/// reads the answer from stdout. The CLIs are logged in by the owner, inside Termux, with the owner's own
/// subscriptions; HES never handles those logins. Set up with tools/termux/setup.sh (System → Agent CLIs).
class TermuxCli {
  static const _ch = MethodChannel('com.assimilis.hes/system');
  static const clis = {
    'claude': 'Claude Code',
    'gemini': 'Gemini CLI',
    'agy': 'Antigravity CLI',
    'codex': 'Codex (optional, flaky on Android)',
  };

  /// True when the owner chose HES's own Linux (System → Built-in Linux) over Termux. Tests (with [runOverride])
  /// always use the Termux path.
  static Future<bool> get _builtin async => runOverride == null && await BuiltinLinux.selected();
  static const home = '/data/data/com.termux/files/home';
  static const bash = '/data/data/com.termux/files/usr/bin/bash';
  static const script = '$home/.hes/run-agent.sh';
  static const setupCommand =
      'curl -fsSL https://raw.githubusercontent.com/wearecyberrock/hes-mobile/main/tools/termux/setup.sh | bash';

  /// For tests: replaces the native call.
  static Future<Map<String, Object?>> Function(Map<String, Object?> args)? runOverride;

  static Future<({bool installed, bool permitted})> status() async {
    if (runOverride != null) return (installed: true, permitted: true); // tests: the fake stands in for Termux
    if (await _builtin) return BuiltinLinux.hostStatus();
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
  /// [tools] false: a pure text job (HES's brain, the add-on builder): no tools, no files, just the answer.
  static String prompt(String system, List<Map<String, String>> messages, {bool tools = true}) {
    final b = StringBuffer()
      ..writeln(system.trim())
      ..writeln()
      ..writeln(tools
          ? 'You are running headless for HES on the owner\'s phone. The hes-android tools drive this phone '
              '(phone_screen, phone_tap, phone_type, phone_task, ...) and the HES core (hes_core_state reads the player\'s '
              'System; hes_core_action runs one HES action such as a quest, log or reminder). Money, payments and deleting always need the owner\'s '
              'tap on the phone: never try to get around that. Reply with the final answer only.'
          : 'You are running headless for HES on the owner\'s phone. Do not use any tools, do not read or write files, '
              'do not run commands: answer with the final output only, exactly in the format asked, nothing before or after it.')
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

  // ── Long answers (HES's brain and the add-on builder) ──
  //
  // Termux hands stdout back inside an Android result bundle, which is cut to about 100 KB in all, and run-agent.sh
  // passes the prompt as one argument (Linux caps one argument at 128 KB). A whole add-on is up to 240 KB, so long
  // jobs go another way: the prompt on stdin straight into the CLI, its answer written to a file in Termux's home,
  // then read back in [chunkBytes] pieces (base64, so no character is cut in half). Nothing is truncated, and no
  // storage permission is needed.

  static const chunkBytes = 30000;
  static const outDir = '$home/.hes/out';

  /// The command that runs [cli] with the prompt from stdin and writes its answer to `out/<file>`. Prints
  /// `HESOUT <exit> <bytes>`; on failure the tail of its errors goes to stderr.
  static const _runScript = r'''
CLI="$1"; F="$2"; D="$HOME/.hes/out"; mkdir -p "$D"; cd "$HOME/.hes" 2>/dev/null || cd "$HOME"
termux-wake-lock 2>/dev/null || true
case "$CLI" in
  claude) claude -p --output-format text > "$D/$F" 2> "$D/$F.err" ;;
  codex) codex exec --skip-git-repo-check --output-last-message "$D/$F" - > "$D/$F.log" 2> "$D/$F.err" ;;
  gemini) gemini > "$D/$F" 2> "$D/$F.err" ;;
  agy) P="$(cat)"; if [ "${#P}" -gt 120000 ]; then printf '%s' "$P" > "$D/$F.task"; P="Your full task is in the file $D/$F.task. Read all of it and do exactly what it says. Reply with the final output only."; fi
    agy -p "$P" --output-format text --disable-slash-commands > "$D/$F" 2> "$D/$F.err"; rm -f "$D/$F.task" ;;
  *) echo "Unknown CLI: $CLI" > "$D/$F.err"; false ;;
esac
code=$?
touch "$D/$F"
echo "HESOUT $code $(wc -c < "$D/$F" | tr -d ' ')"
if [ "$code" -ne 0 ]; then tail -c 1500 "$D/$F.err" >&2; rm -f "$D/$F" "$D/$F.err" "$D/$F.log"; fi
exit $code
''';

  static const _chunkScript = r'''
F="$HOME/.hes/out/$1"; tail -c +"$2" "$F" | head -c "$3" | base64 | tr -d '\n'
if [ "$4" = last ]; then rm -f "$F" "$F.err" "$F.log"; fi
''';

  static Future<Map<String, Object?>> _call(Map<String, Object?> args) async {
    final o = runOverride;
    return o != null ? await o(args) : (await _ch.invokeMapMethod<String, Object?>('termuxRun', args) ?? const {});
  }

  static String _platformError(PlatformException e, String c, int timeoutSec) => switch (e.code) {
        'TERMUX_MISSING' => 'Termux is not installed: get it from F-Droid or GitHub (not the Play Store build), then run the HES setup script.',
        'TERMUX_PERMISSION' => 'HES may not run commands in Termux yet: allow it in System → Agent CLIs.',
        'TERMUX_TIMEOUT' => '${clis[c]} took longer than $timeoutSec s. Is Termux allowed to run in the background (Battery: Unrestricted)?',
        _ => 'Could not start ${clis[c]} in Termux: ${e.message}',
      };

  /// Ask [cli] for a long answer (a whole add-on, a brain reply) with no tools. Throws with a plain explanation.
  /// [trim] false keeps the answer exactly (a continued file must not lose the space it starts with).
  static Future<String> runLong(String cli, String system, List<Map<String, String>> messages, {int timeoutSec = 900, bool trim = true}) async {
    final c = clis.containsKey(cli) ? cli : 'claude';
    if (await _builtin) return BuiltinLinux.runLong(c, prompt(system, messages, tools: false), timeoutSec: timeoutSec, trim: trim);
    final file = 'hes-${DateTime.now().microsecondsSinceEpoch}.txt';
    Map<String, Object?> m;
    try {
      m = await _call({
        'path': bash,
        'args': ['-c', _runScript, 'hes-cli', c, file],
        'workdir': home,
        'stdin': prompt(system, messages, tools: false),
        'timeoutSec': timeoutSec,
        'hesRun': {'cli': c, 'file': file},
      });
    } on PlatformException catch (e) {
      throw Exception(_platformError(e, c, timeoutSec));
    }
    final code = (m['exitCode'] as num?)?.toInt() ?? -1;
    final head = RegExp(r'HESOUT (-?\d+) (\d+)').firstMatch('${m['stdout'] ?? ''}');
    if (code != 0 || head == null || head.group(1) != '0') {
      throw Exception(explain(head == null ? code : int.parse(head.group(1)!), '${m['stderr'] ?? ''}', (m['err'] as num?)?.toInt() ?? 0, '${m['errmsg'] ?? ''}'));
    }
    final size = int.parse(head.group(2)!);
    if (size == 0) throw Exception('${clis[c]} answered with nothing');
    final bytes = <int>[];
    for (var off = 0; off < size; off += chunkBytes) {
      final last = off + chunkBytes >= size;
      Map<String, Object?> r;
      try {
        r = await _call({
          'path': bash,
          'args': ['-c', _chunkScript, 'hes-read', file, '${off + 1}', '$chunkBytes', last ? 'last' : 'more'],
          'workdir': home,
          'timeoutSec': 60,
          'hesChunk': {'file': file, 'offset': off, 'length': chunkBytes, 'last': last},
        });
      } on PlatformException catch (e) {
        throw Exception(_platformError(e, c, 60));
      }
      final piece = '${r['stdout'] ?? ''}'.trim();
      if ((r['exitCode'] as num?)?.toInt() != 0 || piece.isEmpty) throw Exception('could not read ${clis[c]}\'s answer back from Termux');
      bytes.addAll(base64Decode(piece));
    }
    final out = utf8.decode(bytes, allowMalformed: true);
    if (out.trim().isEmpty) throw Exception('${clis[c]} answered with nothing');
    return trim ? out.trim() : out;
  }

  /// Ask [cli] and return its answer. Throws with a plain explanation when it can't.
  static Future<String> run(String cli, String system, List<Map<String, String>> messages, {int timeoutSec = 600}) async {
    final c = clis.containsKey(cli) ? cli : 'claude';
    if (await _builtin) return BuiltinLinux.run(c, prompt(system, messages), timeoutSec: timeoutSec);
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
