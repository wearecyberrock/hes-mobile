import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'linux_packs.dart';
import 'phone_toolkit.dart';

/// One agent CLI HES can install in its own Linux.
class LinuxEngine {
  final String id;
  final String name;
  final String install;
  final String bin;
  final String note;
  const LinuxEngine(this.id, this.name, this.install, this.bin, this.note);
}

/// HES's own Linux: Ubuntu arm64 under proot, inside HES's private storage (android/.../BuiltinLinux.kt). No Termux.
///
/// The agent CLIs (Claude Code, Antigravity, Gemini CLI, Codex) are installed in it and logged in with the owner's own
/// accounts. When the owner picks **Built-in** as the CLI host, every place HES used Termux for (the Agent CLI brain,
/// the Builder, shadow agents, upgrade proposals) runs here instead, through [TermuxCli]'s same entry points.
///
/// The agents reach back into HES through the phone toolkit MCP (tools/android-toolkit/android_toolkit_mcp.py, shipped
/// as an asset): phone_* tools drive the phone, hes_core_* tools read and act on the HES core. Same token, same AUTO
/// MODE gate and kill switch as from Termux; HES writes the token straight into the Linux, no pairing needed.
class BuiltinLinux {
  static const _ch = MethodChannel('com.assimilis.hes/system');
  static const _secure = FlutterSecureStorage();

  /// Ubuntu Base 24.04 arm64 (Canonical's official minimal root filesystem), pinned by checksum.
  static const rootfsUrl = 'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz';
  static const rootfsSha256 = 'a91d5a93010193712d346d761372b7c9db6dfcf093893161c64ca107f05914f2';

  static const kHost = 'hes_cli_host'; // 'termux' | 'builtin'
  static const kClaudeToken = 'hes_linux_claude_token';
  static const kGeminiKey = 'hes_linux_gemini_key';

  static const engines = <String, LinuxEngine>{
    'claude': LinuxEngine('claude', 'Claude Code', 'npm install -g @anthropic-ai/claude-code', 'claude',
        'Your Claude Pro/Max plan: SIGN IN runs `claude setup-token`, HES keeps the token.'),
    'agy': LinuxEngine('agy', 'Antigravity CLI', 'curl -fsSL https://antigravity.google/cli/install.sh | bash', 'agy',
        'Your Google account: SIGN IN runs agy once. Some arm64 phones (39-bit kernels) crash it; Gemini CLI then stands in.'),
    'gemini': LinuxEngine('gemini', 'Gemini CLI', 'npm install -g @google/gemini-cli', 'gemini',
        'Your Google account (SIGN IN) or a Gemini API key.'),
    'codex': LinuxEngine('codex', 'Codex', 'npm install -g @openai/codex', 'codex', 'Your ChatGPT plan: SIGN IN runs codex login.'),
  };

  /// For tests: replaces the native call.
  static Future<Object?> Function(String method, Map<String, Object?> args)? nativeOverride;

  static Future<T?> _call<T>(String method, [Map<String, Object?> args = const {}]) async {
    final o = nativeOverride;
    if (o != null) return await o(method, args) as T?;
    return _ch.invokeMethod<T>(method, args);
  }

  // ── Which host runs the CLIs ──

  static String? _hostCache;

  static Future<bool> selected() async {
    if (_hostCache != null) return _hostCache == 'builtin';
    try {
      _hostCache = (await SharedPreferences.getInstance()).getString(kHost) ?? 'termux';
    } catch (_) {
      _hostCache = 'termux';
    }
    return _hostCache == 'builtin';
  }

  static Future<void> select(bool builtin) async {
    _hostCache = builtin ? 'builtin' : 'termux';
    await (await SharedPreferences.getInstance()).setString(kHost, _hostCache!);
  }

  // ── State ──

  static Future<Map<String, Object?>> status() async {
    try {
      return (await _call<Map>('linuxStatus'))?.cast<String, Object?>() ?? const {};
    } catch (e) {
      return {'supported': false, 'ready': false, 'error': '$e'};
    }
  }

  static Future<String> rootfs() async => '${(await status())['rootfs'] ?? ''}';

  static File _marker(String root, String name) => File('$root/root/.hes/$name');

  /// True once Ubuntu is unpacked AND the base tools (Node.js, Python) are in.
  static Future<bool> baseReady() async {
    final s = await status();
    if (s['ready'] != true) return false;
    return _marker('${s['rootfs']}', 'base-ok').existsSync();
  }

  /// Ready to run agents: unpacked, base installed.
  static Future<({bool installed, bool permitted})> hostStatus() async {
    final ok = await baseReady();
    return (installed: ok, permitted: ok);
  }

  /// Starts the download + unpack. Poll [status] for stage/progress.
  static Future<bool> install() async => await _call<bool>('linuxInstall', {'url': rootfsUrl, 'sha256': rootfsSha256}) ?? false;

  static Future<void> reset() async {
    await _call('linuxReset');
  }

  /// Runs [script] with bash inside the Linux.
  static Future<({String stdout, String stderr, int code, bool timedOut})> sh(String script,
      {String? stdin, int timeoutSec = 600, Map<String, String> env = const {}}) async {
    final m = (await _call<Map>('linuxRun', {'script': script, 'stdin': stdin, 'timeoutSec': timeoutSec, 'env': env}))?.cast<String, Object?>() ?? const {};
    return (
      stdout: '${m['stdout'] ?? ''}',
      stderr: '${m['stderr'] ?? ''}',
      code: (m['exitCode'] as num?)?.toInt() ?? -1,
      timedOut: m['timedOut'] == true,
    );
  }

  // ── Setup ──

  /// Basics every CLI needs: certificates, curl, git, Python (the toolkit MCP), ripgrep, Node.js 22 (official build,
  /// checked against nodejs.org's SHASUMS256).
  static const baseScript = r'''
set -e
export DEBIAN_FRONTEND=noninteractive
echo "HESSTEP Updating package lists"
apt-get update -q
echo "HESSTEP Installing basics"
apt-get install -y -q --no-install-recommends ca-certificates curl git python3 python3-pip xz-utils ripgrep procps less nano unzip bsdutils jq sqlite3 tmux
if ! command -v node >/dev/null 2>&1; then
  echo "HESSTEP Installing Node.js 22"
  cd /tmp
  LINE="$(curl -fsSL https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt | grep -E ' node-v[0-9.]+-linux-arm64\.tar\.xz$' | head -1)"
  NAME="$(echo "$LINE" | awk '{print $2}')"
  [ -n "$NAME" ] || { echo "Could not find the Node.js download" >&2; exit 3; }
  curl -fsSL "https://nodejs.org/dist/latest-v22.x/$NAME" -o "$NAME"
  echo "$LINE" | sha256sum -c - >/dev/null
  tar -xJf "$NAME" -C /usr/local --strip-components=1 --no-same-owner
  rm -f "$NAME"
fi
npm config set fund false >/dev/null 2>&1 || true
npm config set update-notifier false >/dev/null 2>&1 || true
mkdir -p /root/.hes/out /root/.hes/tools /root/.hes/inbox /root/.local/bin
grep -q '.local/bin' /root/.bashrc 2>/dev/null || echo 'export PATH="$HOME/.local/bin:$PATH"' >> /root/.bashrc
touch /root/.hes/base-ok
echo "HESBASE node $(node -v) python $(python3 -V 2>&1)"
''';

  /// Super-App Power Pack: media/video synthesis (ffmpeg, imagemagick), offline PDF/OCR (poppler-utils, tesseract-ocr),
  /// media download (yt-dlp), data & vision Python libs (pillow, numpy), GitHub CLI (gh), fuzzy finder (fzf), zip, socat.
  static const powerPackScript = r'''
set -e
export DEBIAN_FRONTEND=noninteractive
echo "HESSTEP Updating apt"
apt-get update -q
echo "HESSTEP Installing Super-App Linux tools"
apt-get install -y -q --no-install-recommends ffmpeg imagemagick poppler-utils tesseract-ocr jq sqlite3 tmux fzf socat zip gh python3-pip
echo "HESSTEP Installing Python media & data libraries"
pip3 install --break-system-packages -q yt-dlp pillow numpy || true
mkdir -p /root/.hes/tools /root/.hes/out
cat > /root/.hes/tools/README.txt <<'EOF'
HES Super-App Power Pack
- ffmpeg / ffprobe: render, transcode, stitch WebM/MP4 videos and audio
- convert (ImageMagick): edit, resize, composite images
- pdftotext / pdfinfo (poppler-utils): extract text from PDFs
- tesseract: offline CLI OCR on screenshots and scanned documents
- yt-dlp: download audio/video/transcripts from web links
- gh: GitHub CLI for repos, issues, PRs, Actions
- sqlite3, jq, tmux, fzf, socat, zip, pillow, numpy
EOF
touch /root/.hes/powerpack-ok
echo "HESPOWERPACK ready ffmpeg=$(command -v ffmpeg || echo none) gh=$(command -v gh || echo none) ytdlp=$(command -v yt-dlp || echo none)"
''';

  static Future<bool> powerPackReady() async {
    final s = await status();
    if (s['ready'] != true) return false;
    return _marker('${s['rootfs']}', 'powerpack-ok').existsSync();
  }

  static Future<String> installPowerPack() async {
    if (!await baseReady()) throw Exception('Install the built-in Linux first.');
    final r = await sh(powerPackScript, timeoutSec: 3600);
    if (r.code != 0) throw Exception('Super-App Pack install failed: ${_tail(r.stderr.isNotEmpty ? r.stderr : r.stdout)}');
    return RegExp(r'HESPOWERPACK (.*)').firstMatch(r.stdout)?.group(1) ?? 'installed';
  }

  /// The packs that are in ([LinuxPacks]).
  static Future<Set<String>> packs() async {
    final root = await rootfs();
    return root.isEmpty ? {} : {for (final p in LinuxPacks.all) if (_marker(root, 'pack-${p.id}').existsSync()) p.id};
  }

  static Future<String> installPack(String id) async {
    final p = LinuxPacks.byId(id);
    if (p == null) throw Exception('There is no pack called "$id".');
    if (!await baseReady()) throw Exception('Install the built-in Linux first.');
    final r = await sh(p.script, timeoutSec: 3600);
    if (r.code != 0) throw Exception('${p.name} did not install: ${_tail(r.stderr.isNotEmpty ? r.stderr : r.stdout)}');
    await linkToolkit();
    return '${p.name} is in. The agents know about it.';
  }

  static Future<String> setupBase() async {
    final r = await sh(baseScript, timeoutSec: 3600);
    if (r.code != 0) throw Exception('Setting up the Linux failed${r.timedOut ? ' (took over an hour)' : ''}: ${_tail(r.stderr.isNotEmpty ? r.stderr : r.stdout)}');
    return RegExp(r'HESBASE (.*)').firstMatch(r.stdout)?.group(1) ?? 'ready';
  }

  /// Installs one CLI. Returns its version line.
  static Future<String> installEngine(String id) async {
    final e = engines[id];
    if (e == null) throw Exception('Unknown CLI $id');
    if (!await baseReady()) throw Exception('Install the Linux first (step 1 and 2).');
    final r = await sh('set -e\ncd /root\n${e.install}\nexport PATH="/root/.local/bin:\$PATH"\n${e.bin} --version 2>/dev/null | head -1 || true', timeoutSec: 1800);
    if (r.code != 0) throw Exception('${e.name} did not install: ${_tail(r.stderr.isNotEmpty ? r.stderr : r.stdout)}');
    await linkToolkit();
    final v = r.stdout.trim().split('\n').where((l) => l.trim().isNotEmpty).lastOrNull ?? '';
    return v.isEmpty ? 'installed' : v;
  }

  /// Which CLIs are in.
  static Future<Map<String, bool>> installed() async {
    if (!await baseReady()) return {for (final k in engines.keys) k: false};
    final r = await sh('for c in ${engines.values.map((e) => e.bin).join(' ')}; do if command -v "\$c" >/dev/null 2>&1; then echo "HAS \$c"; fi; done', timeoutSec: 60);
    final has = RegExp(r'HAS (\S+)').allMatches(r.stdout).map((m) => m.group(1)).toSet();
    return {for (final e in engines.values) e.id: has.contains(e.bin)};
  }

  // ── Logins (kept by HES in secure storage, passed to the CLI per run via 0600 temp env file) ──

  static Future<void> saveClaudeToken(String t) => _secure.write(key: kClaudeToken, value: sanitizeClaudeToken(t));
  static Future<void> saveGeminiKey(String k) => _secure.write(key: kGeminiKey, value: k.trim());
  static Future<bool> hasClaudeToken() async => ((await _secure.read(key: kClaudeToken)) ?? '').isNotEmpty;
  static Future<bool> hasGeminiKey() async => ((await _secure.read(key: kGeminiKey)) ?? '').isNotEmpty;
  static Future<void> forgetLogins() async {
    await _secure.delete(key: kClaudeToken);
    await _secure.delete(key: kGeminiKey);
  }

  /// Strict pattern matching a Claude OAuth setup-token without swallowing trailing prose.
  static final claudeTokenPattern = RegExp(r'sk-ant-oat01-[A-Za-z0-9_\-]{20,160}');

  static final _proseTail = RegExp(
    r'(?:Store|Please|Keep|Your|This|Note|Copy|Warning|Token|Use|Set|Export|Run|Press|Enter)[a-zA-Z]{2,}.*$',
  );

  /// Strips any accidentally concatenated CLI warning text (e.g. "Storethistokensecurely") from a saved token.
  static String sanitizeClaudeToken(String raw) {
    var t = raw.trim().replaceAll(RegExp(r'[\r\n]+'), '');
    final m = claudeTokenPattern.firstMatch(t);
    if (m != null) t = m.group(0)!;
    // Strip known prose suffixes glued by earlier terminal whitespace-stripping bugs.
    t = t.replaceFirst(_proseTail, '');
    return t.trim();
  }

  /// Extracts a Claude OAuth token from raw terminal output cleanly across soft-wrapped terminal lines
  /// WITHOUT concatenating subsequent prose lines like "Store this token securely".
  static String? extractClaudeToken(String raw) {
    final cleaned = plain(raw);
    final lines = cleaned.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      final start = line.indexOf('sk-ant-oat01-');
      if (start < 0) continue;
      final buf = StringBuffer();
      final head = RegExp(r'^sk-ant-oat01-[A-Za-z0-9_\-]+').firstMatch(line.substring(start));
      if (head == null) continue;
      buf.write(head.group(0)!);
      // Only join immediately following wrapped lines if they consist solely of pure token chars (no spaces/prose).
      final headEndedAtLineEnd = start + head.group(0)!.length == line.length;
      if (headEndedAtLineEnd) {
        for (var j = i + 1; j < lines.length && j <= i + 3; j++) {
          final next = lines[j].trim();
          if (next.isEmpty || next.contains(' ') || next.contains(':')) break;
          if (!RegExp(r'^[A-Za-z0-9_\-]+$').hasMatch(next)) break;
          if (_proseTail.hasMatch(next)) break;
          buf.write(next);
          if (buf.length >= 140) break;
        }
      }
      final tok = sanitizeClaudeToken(buf.toString());
      if (tok.length >= 35 && claudeTokenPattern.hasMatch(tok)) return tok;
    }
    return null;
  }

  /// The command SIGN IN runs in the terminal for [id].
  static String loginCommand(String id) => switch (id) {
        'claude' => 'claude setup-token',
        'agy' => 'agy',
        'gemini' => 'gemini',
        'codex' => 'codex login',
        _ => 'bash',
      };

  static Future<Map<String, String>> _env() async {
    final env = <String, String>{};
    try {
      final t = await _secure.read(key: kClaudeToken);
      if (t != null && t.isNotEmpty) {
        final clean = sanitizeClaudeToken(t);
        if (clean != t && clean.isNotEmpty) {
          // One-time migration: repair any previously corrupted token in secure storage.
          unawaited(_secure.write(key: kClaudeToken, value: clean));
        }
        if (clean.isNotEmpty) env['CLAUDE_CODE_OAUTH_TOKEN'] = clean;
      }
      final g = await _secure.read(key: kGeminiKey);
      if (g != null && g.isNotEmpty) env['GEMINI_API_KEY'] = g.trim();
    } catch (_) {} // no secure storage (tests): the CLI's own login still works
    return env;
  }

  // ── The HES toolkit inside the Linux (phone + core tools) ──

  /// Writes the toolkit MCP, its token and every CLI's MCP config into the Linux, and starts the toolkit server.
  static Future<void> linkToolkit() async {
    final root = await rootfs();
    if (root.isEmpty || !Directory(root).existsSync()) return;
    final hes = Directory('$root/root/.hes')..createSync(recursive: true);
    if (!PhoneToolkit.instance.running) {
      try {
        await PhoneToolkit.instance.start();
      } catch (_) {}
    }
    final py = await rootBundle.loadString('tools/android-toolkit/android_toolkit_mcp.py');
    File('${hes.path}/android_toolkit_mcp.py').writeAsStringSync(py);
    final token = File('${hes.path}/token')..writeAsStringSync(await PhoneToolkit.instance.token());
    try {
      await Process.run('chmod', ['600', token.path]);
    } catch (_) {}
    const server = {
      'command': '/usr/bin/python3',
      'args': ['/root/.hes/android_toolkit_mcp.py'],
      'env': {'PHONE_ROUTE': 'hes', 'HES_TOKEN_FILE': '/root/.hes/token'},
    };
    File('${hes.path}/mcp.json').writeAsStringSync(jsonEncode({'mcpServers': {'hes-android': server}}));
    // Gemini CLI: ~/.gemini/settings.json; Antigravity reads ~/.gemini/antigravity/mcp_config.json.
    void merge(String path, {bool trust = false}) {
      final f = File(path)..parent.createSync(recursive: true);
      Map<String, dynamic> cfg = {};
      try {
        cfg = (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>();
      } catch (_) {}
      final servers = (cfg['mcpServers'] is Map ? (cfg['mcpServers'] as Map).cast<String, dynamic>() : <String, dynamic>{});
      servers['hes-android'] = {...server, if (trust) 'trust': true};
      cfg['mcpServers'] = servers;
      f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(cfg));
    }

    merge('$root/root/.gemini/settings.json', trust: true);
    for (final at in const ['antigravity', 'antigravity-cli', 'config']) {
      merge('$root/root/.gemini/$at/mcp_config.json'); // its versions look in different places
    }
    final codex = File('$root/root/.codex/config.toml')..parent.createSync(recursive: true);
    codex.writeAsStringSync(LinuxPacks.codexConfig(codex.existsSync() ? codex.readAsStringSync() : ''));
    // What is here and how to work, for every CLI. A file the owner wrote themselves is left alone.
    final guide = LinuxPacks.guideFile(await packs(), media: _marker(root, 'powerpack-ok').existsSync());
    for (final at in const ['.claude/CLAUDE.md', '.codex/AGENTS.md', '.gemini/GEMINI.md', 'work/AGENTS.md']) {
      final f = File('$root/root/$at')..parent.createSync(recursive: true);
      if (!f.existsSync() || f.readAsStringSync().startsWith(LinuxPacks.mark)) f.writeAsStringSync(guide);
    }
  }

  // ── Running an agent ──

  static const _bigArg = 120000;

  /// The bash that runs [cli] with the prompt on stdin. [tools]: the HES toolkit MCP is connected.
  static String runScript(String cli, {required bool tools}) {
    const prelude = 'cd /root/.hes 2>/dev/null || cd /root\nexport PATH="/root/.local/bin:\$PATH"\n';
    // agy takes the prompt as an argument: a huge one (a whole add-on) goes through a file instead (Linux caps one
    // argument at 128 KB).
    const argPrompt = 'P="\$(cat)"\n'
        'if [ "\${#P}" -gt $_bigArg ]; then printf "%s" "\$P" > /root/.hes/task.txt; '
        'P="Your full task is in the file /root/.hes/task.txt. Read all of it and do exactly what it says. Reply with the final output only, nothing before or after it."; fi\n';
    final body = switch (cli) {
      'claude' => tools
          ? 'exec claude -p --mcp-config /root/.hes/mcp.json --allowedTools "mcp__hes-android" --output-format text'
          : 'exec claude -p --output-format text',
      'agy' => '${argPrompt}exec agy -p "\$P" --output-format text --disable-slash-commands',
      'gemini' => 'exec gemini',
      'codex' => 'exec codex exec --skip-git-repo-check -',
      _ => 'echo "Unknown CLI: $cli" >&2; exit 2',
    };
    return '$prelude$body\n';
  }

  /// The bash for a whole job in [folder]: the CLI may use the terminal, files and the web in there, not only answer.
  static String jobScript(String cli, String folder) {
    const argPrompt = r'P="$(cat)"' '\n';
    final body = switch (cli) {
      'claude' => 'exec claude -p --mcp-config /root/.hes/mcp.json --allowedTools "Bash,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch,Task,TodoWrite,Skill,mcp__hes-android" --output-format text',
      'codex' => 'exec codex exec --skip-git-repo-check --sandbox danger-full-access -',
      'gemini' => 'exec gemini --yolo',
      // Its flag for "do not ask" changed between versions: use the one this version has.
      _ => '${argPrompt}F="\$(agy --help 2>&1 | grep -oE -- "--(dangerously-skip-permissions|yolo)" | head -1)"\nexec agy -p "\$P" \$F --output-format text',
    };
    return 'mkdir -p /root/work/$folder\ncd /root/work/$folder\ncp -n /root/work/AGENTS.md . 2>/dev/null || true\n'
        'export PATH="/root/.local/bin:\$PATH"\necho \$\$ > /root/.hes/job.pid\n$body\n';
  }

  /// Gives [cli] a whole job. Up to [timeoutSec]; [stopJob] ends it sooner.
  static Future<String> job(String cli, String task, String folder, {int timeoutSec = 3600}) async {
    if (!await baseReady()) throw Exception('HES\'s Linux is not installed: System → Built-in Linux.');
    await linkToolkit();
    final r = await sh(jobScript(cli, folder), stdin: task, timeoutSec: timeoutSec, env: await _env());
    if (r.code == 0 && r.stdout.trim().isNotEmpty) return plain(r.stdout).trim();
    if (r.code == 137 || r.code == 143) throw Exception('Stopped.');
    throw Exception(r.code == 0 ? '${engines[cli]?.name ?? cli} answered with nothing' : explain(cli, r.code, r.stderr.isNotEmpty ? r.stderr : r.stdout, r.timedOut, timeoutSec));
  }

  static Future<void> stopJob() => sh('P="\$(cat /root/.hes/job.pid 2>/dev/null)"; [ -n "\$P" ] && kill "\$P" 2>/dev/null; rm -f /root/.hes/job.pid; true', timeoutSec: 20);

  /// What a job made: the files in its folder, newest first, without tool folders.
  static Future<List<File>> jobFiles(String folder) async {
    final d = Directory('${await rootfs()}/root/work/$folder');
    if (!d.existsSync()) return const [];
    final out = <File>[];
    void walk(Directory at, int deep) {
      for (final x in at.listSync(followLinks: false)) {
        final n = x.path.split('/').last;
        if (n.startsWith('.') || const {'node_modules', 'dist', 'build', '__pycache__', 'AGENTS.md'}.contains(n)) continue;
        if (x is File) out.add(x);
        if (x is Directory && deep < 3) walk(x, deep + 1);
      }
    }

    walk(d, 0);
    out.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return out.take(40).toList();
  }

  /// Plain words for what went wrong, with the fix.
  static String explain(String cli, int code, String stderr, bool timedOut, int timeoutSec) {
    final name = engines[cli]?.name ?? cli;
    final s = stderr.toLowerCase();
    if (timedOut) return '$name took longer than $timeoutSec s.';
    if (code == 127 || s.contains('command not found')) return '$name is not installed in HES\'s Linux yet: System → Built-in Linux → INSTALL.';
    if (s.contains('tcmalloc') || s.contains('virtual address')) {
      return '$name crashed at start: this phone\'s kernel has a smaller address space than it expects (a known agy bug on some arm64 phones). Use Gemini CLI or Claude Code instead.';
    }
    if (s.contains('login') || s.contains('log in') || s.contains('authenticat') || s.contains('api key') || s.contains('oauth') || s.contains('credential')) {
      return '$name is not signed in: System → Built-in Linux → SIGN IN.';
    }
    if (s.contains('not installed yet')) return 'HES\'s Linux is not installed: System → Built-in Linux.';
    return '$name stopped (exit $code)${stderr.trim().isEmpty ? '' : ': ${_tail(stderr, 300)}'}';
  }

  static String _tail(String s, [int n = 600]) {
    final t = s.trim();
    return t.length > n ? '…${t.substring(t.length - n)}' : t;
  }

  static Future<String> _run(String cli, String prompt, {required bool tools, required int timeoutSec}) async {
    final c = engines.containsKey(cli) ? cli : 'claude';
    if (!await baseReady()) throw Exception('HES\'s Linux is not installed: System → Built-in Linux.');
    if (tools) await linkToolkit();
    ({String stdout, String stderr, int code, bool timedOut}) r;
    try {
      r = await sh(runScript(c, tools: tools), stdin: prompt, timeoutSec: timeoutSec, env: await _env());
    } on PlatformException catch (e) {
      throw Exception('Could not start ${engines[c]!.name} in HES\'s Linux: ${e.message}');
    }
    if (r.code == 0 && r.stdout.trim().isNotEmpty) return r.stdout;
    if (r.code == 0) throw Exception('${engines[c]!.name} answered with nothing');
    throw Exception(explain(c, r.code, r.stderr.isNotEmpty ? r.stderr : r.stdout, r.timedOut, timeoutSec));
  }

  /// With tools (the HES toolkit): shadow agents and phone jobs.
  static Future<String> run(String cli, String prompt, {int timeoutSec = 600}) async =>
      (await _run(cli, prompt, tools: true, timeoutSec: timeoutSec)).trim();

  /// No tools, a long text answer (HES's brain, the add-on builder). [trim] false keeps it exactly.
  static Future<String> runLong(String cli, String prompt, {int timeoutSec = 900, bool trim = true}) async {
    final out = await _run(cli, prompt, tools: false, timeoutSec: timeoutSec);
    return trim ? out.trim() : out;
  }

  // ── Out of the box: HES sets itself up on first start ──

  /// What the automatic setup is doing ('' = idle). Shown in System → Built-in Linux and in HES SELF.
  static final autoStatus = ValueNotifier<String>('');
  static bool _autoRunning = false;
  static bool get autoRunning => _autoRunning;
  static const _kAutoDone = 'hes_linux_auto_done';
  static const _kAutoFailedAt = 'hes_linux_auto_failed_at';

  /// Installed by themselves on first start; the owner only signs in.
  static const autoEngines = ['claude', 'agy'];

  static bool get _inTest => !kReleaseMode && Platform.environment.containsKey('FLUTTER_TEST');

  /// Downloads and sets up the Linux, Node.js, Claude Code and Antigravity, once, in the background. A failure retries
  /// an hour later (or at once with [force]). Returns a line for the chat when something finished, else null.
  static Future<String?> autoSetup({bool force = false}) async {
    if (_autoRunning || (nativeOverride == null && _inTest)) return null;
    _autoRunning = true;
    SharedPreferences? p;
    try {
      p = await SharedPreferences.getInstance();
      if (!force) {
        if (p.getBool(_kAutoDone) == true) return null;
        final failedAt = p.getInt(_kAutoFailedAt) ?? 0;
        if (DateTime.now().millisecondsSinceEpoch - failedAt < const Duration(hours: 1).inMilliseconds) return null;
      }
      final s = await status();
      if (s['supported'] != true) {
        autoStatus.value = 'not available on this phone (needs arm64)';
        return null;
      }
      if (s['ready'] != true) {
        autoStatus.value = 'downloading Ubuntu';
        if (s['installing'] != true && !await install()) throw Exception('could not start the download');
        while (true) {
          await Future<void>.delayed(const Duration(seconds: 2));
          final t = await status();
          if (t['stage'] == 'error') throw Exception('${t['error']}');
          if (t['ready'] == true && t['installing'] != true) break;
          autoStatus.value = '${t['stage']} ${(((t['progress'] as num?) ?? 0) * 100).round()}%';
        }
      }
      if (!await baseReady()) {
        autoStatus.value = 'installing Node.js and Python (a few minutes)';
        await setupBase();
      }
      final have = await installed();
      final failed = <String>[];
      for (final id in autoEngines) {
        if (have[id] == true) continue;
        autoStatus.value = 'installing ${engines[id]!.name}';
        try {
          await installEngine(id);
        } catch (e) {
          failed.add('${engines[id]!.name}: ${'$e'.replaceFirst('Exception: ', '')}');
        }
      }
      await linkToolkit();
      // Use HES's own Linux from now on, unless the owner already runs the CLIs in Termux.
      if (p.getString(kHost) == null) {
        var termux = false;
        try {
          termux = ((await _ch.invokeMapMethod<String, Object?>('termuxStatus')) ?? const {})['installed'] == true;
        } catch (_) {}
        if (!termux) await select(true);
      }
      if (failed.length == autoEngines.length) throw Exception(failed.join('; '));
      await p.setBool(_kAutoDone, true);
      autoStatus.value = failed.isEmpty ? 'ready' : 'ready, but ${failed.join('; ')}';
      return failed.isEmpty
          ? 'My built-in Linux is ready: Claude Code and Antigravity are installed. Sign in once in System → Built-in Linux, then pick which one is my brain.'
          : 'My built-in Linux is ready, but ${failed.join('; ')}. The rest works: sign in in System → Built-in Linux.';
    } catch (e) {
      try {
        await p?.setInt(_kAutoFailedAt, DateTime.now().millisecondsSinceEpoch);
      } catch (_) {}
      autoStatus.value = 'setup stopped: ${'$e'.replaceFirst('Exception: ', '')}. It tries again in an hour, or tap SET UP.';
      return null;
    } finally {
      _autoRunning = false;
    }
  }

  // ── Terminal (xterm PTY) ──

  static Future<int> shellStart(String command, {int cols = 80, int rows = 24}) async =>
      await _call<int>('linuxShellStart', {'command': command, 'env': await _env(), 'cols': cols, 'rows': rows}) ?? 0;

  static Future<void> shellResize(int id, int cols, int rows) =>
      _call('linuxShellResize', {'id': id, 'cols': cols, 'rows': rows});

  static Future<({String text, bool done})> shellRead(int id) async {
    final m = (await _call<Map>('linuxShellRead', {'id': id}))?.cast<String, Object?>() ?? const {};
    return (text: '${m['text'] ?? ''}', done: m['done'] == true);
  }

  static Future<void> shellWrite(int id, String text) => _call('linuxShellWrite', {'id': id, 'text': text});
  static Future<void> shellStop(int id) => _call('linuxShellStop', {'id': id});
  static Future<int> shellStopAll() async => await _call<int>('linuxShellStopAll') ?? 0;
  static Future<int> activeShellCount() async => await _call<int>('linuxActiveShells') ?? 0;

  /// Terminal output made readable: colour codes and cursor moves removed, carriage-return redraws collapsed.
  static String plain(String raw) {
    var s = raw
        .replaceAll(RegExp(r'\x1B\][^\x07\x1B]*(\x07|\x1B\\)'), '') // OSC (titles, links)
        .replaceAll(RegExp(r'\x1B\[[0-9;?<>=]*[ -/]*[@-~]'), '') // CSI
        .replaceAll(RegExp(r'\x1B[@-Z\\-_]'), '')
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');
    s = s.split('\n').map((l) => l.contains('\r') ? l.split('\r').lastWhere((p) => p.trim().isNotEmpty, orElse: () => '') : l).join('\n');
    return s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  }
}
