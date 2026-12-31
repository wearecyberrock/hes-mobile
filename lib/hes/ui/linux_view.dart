import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:xterm/xterm.dart';

import '../brain/brain_router.dart';
import '../brain/hes_self.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../tools/builtin_linux.dart';
import '../tools/linux_packs.dart';
import 'hes_ui.dart';
import 'self_pages.dart';

/// System → Built-in Linux: HES's own Ubuntu (no Termux) with Claude Code and Antigravity. It sets itself up on first
/// start; here the owner watches that, signs in, picks which CLI is the Core's brain, and tests it.
class LinuxView extends StatefulWidget {
  const LinuxView({super.key});
  @override
  State<LinuxView> createState() => _LinuxViewState();
}

class _LinuxViewState extends State<LinuxView> {
  Map<String, Object?> _s = const {};
  bool _base = false;
  bool _powerPack = false;
  Set<String> _packs = const {};
  bool _builtin = false;
  Map<String, bool> _clis = const {};
  bool _claudeToken = false;
  bool _geminiKey = false;
  String _brainCli = 'claude';
  bool _brainIsCli = false;
  String _busy = '';
  String _note = '';
  Timer? _poll;

  int _activeShells = 0;

  @override
  void initState() {
    super.initState();
    BuiltinLinux.autoStatus.addListener(_onAuto);
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_s['installing'] == true || BuiltinLinux.autoRunning) _refresh(light: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    BuiltinLinux.autoStatus.removeListener(_onAuto);
    super.dispose();
  }

  void _onAuto() {
    if (mounted) setState(() {});
    if (!BuiltinLinux.autoRunning) _refresh();
  }

  Future<void> _refresh({bool light = false}) async {
    final s = await BuiltinLinux.status();
    final base = await BuiltinLinux.baseReady();
    final packs = base ? await BuiltinLinux.packs() : <String>{};
    final pack = base ? await BuiltinLinux.powerPackReady() : false;
    final builtin = await BuiltinLinux.selected();
    final clis = light || !base || BuiltinLinux.autoRunning ? _clis : await BuiltinLinux.installed();
    final ct = await BuiltinLinux.hasClaudeToken();
    final gk = await BuiltinLinux.hasGeminiKey();
    final bc = await HesBrain.instance.cli;
    final src = await HesBrain.instance.source;
    final shells = await BuiltinLinux.activeShellCount();
    if (!mounted) return;
    setState(() {
      _s = s;
      _base = base;
      _powerPack = pack;
      _packs = packs;
      _builtin = builtin;
      _clis = clis;
      _claudeToken = ct;
      _geminiKey = gk;
      _brainCli = bc;
      _brainIsCli = src == BrainSource.cli;
      _activeShells = shells;
    });
  }

  Future<void> _work(String what, Future<String?> Function() job) async {
    if (_busy.isNotEmpty) return;
    setState(() {
      _busy = what;
      _note = '';
    });
    try {
      final r = await job();
      if (mounted) setState(() => _note = r ?? '');
    } catch (e) {
      if (mounted) setState(() => _note = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = '');
      await _refresh();
      unawaited(HesSelf.refresh());
    }
  }

  /// The packs, and the jobs the agents did here with what they made.
  List<Widget> _toolbox() {
    final hes = HesController.to, jobs = hes.terminal.all.reversed.take(5).toList();
    return [
      const SysHeader('Toolbox for the agents'),
      for (final p in LinuxPacks.all)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SysPanel(
            accent: _packs.contains(p.id) ? Hes.green : Hes.sys,
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.name, style: AssimilisBrand.body(13, w: FontWeight.w600)),
                  Text('${p.what}. About ${p.mb} MB.', style: AssimilisBrand.label(9)),
                ]),
              ),
              TextButton(
                onPressed: _busy.isNotEmpty ? null : () => _work('Installing ${p.name}', () => BuiltinLinux.installPack(p.id)),
                child: Text(_packs.contains(p.id) ? 'UPDATE' : 'INSTALL'),
              ),
            ]),
          ),
        ),
      if (LinuxPacks.all.any((p) => !_packs.contains(p.id)))
        OutlinedButton(
          onPressed: _busy.isNotEmpty
              ? null
              : () => _work('Installing the whole toolbox', () async {
                    final said = <String>[];
                    for (final p in LinuxPacks.all.where((p) => !_packs.contains(p.id))) {
                      if (mounted) setState(() => _busy = 'Installing ${p.name}');
                      try {
                        await BuiltinLinux.installPack(p.id);
                        said.add('${p.name}: in');
                      } catch (err) {
                        said.add('$err'.replaceFirst('Exception: ', ''));
                      }
                    }
                    return said.join('\n');
                  }),
          child: const Text('INSTALL ALL'),
        ),
      const SysHeader('Terminal jobs'),
      Text('Say "in the terminal, build me …". An agent works on it by itself for up to an hour and leaves notes, so "carry on" works later.', style: AssimilisBrand.label(9)),
      const SizedBox(height: 6),
      for (final j in jobs)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SysPanel(
            accent: j['status'] == 'running' ? Hes.gold : j['status'] == 'done' ? Hes.green : Hes.red,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${j['task']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(12)),
              Text('${j['status']} · ${HesBrain.brainClis[j['cli']] ?? j['cli']} · ${j['folder']}', style: AssimilisBrand.label(9)),
              if (j['result'] != null) Text('${j['result']}', maxLines: 4, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(10, color: Hes.sysSoft)),
              Wrap(spacing: 8, children: [
                if (j['status'] == 'running') TextButton(onPressed: () => BuiltinLinux.stopJob(), child: const Text('STOP')),
                if (j['status'] != 'running') TextButton(onPressed: () => _files('${j['folder']}'), child: const Text('FILES')),
                TextButton(
                  onPressed: () => SelfView.open(LinuxTerminalView(command: 'mkdir -p /root/work/${j['folder']}; cd /root/work/${j['folder']}; exec bash', title: '${j['folder']}')),
                  child: const Text('TERMINAL'),
                ),
              ]),
            ]),
          ),
        ),
    ];
  }

  /// What a job made. Tap one to share it or open it in another app.
  Future<void> _files(String folder) async {
    final l = await BuiltinLinux.jobFiles(folder);
    if (l.isEmpty) return Hes.toast('It made no files.');
    await Get.dialog<void>(AlertDialog(
      title: const Text('Files'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(shrinkWrap: true, children: [
          for (final f in l)
            ListTile(
              dense: true,
              title: Text(f.path.split('/work/$folder/').last),
              subtitle: Text('${(f.lengthSync() / 1024).ceil()} KB'),
              onTap: () => SharePlus.instance.share(ShareParams(files: [XFile(f.path)])),
            ),
        ]),
      ),
    ));
  }

  String get _stateLine {
    if (_s['supported'] != true) return 'Not available: this phone is not arm64, or this HES build has no built-in Linux.';
    final auto = BuiltinLinux.autoStatus.value;
    if (_s['installing'] == true) return 'Installing: ${_s['stage']} ${((((_s['progress'] as num?) ?? 0) * 100).round())}%';
    if (BuiltinLinux.autoRunning && auto.isNotEmpty) return 'Setting itself up: $auto';
    if (_s['stage'] == 'error') return 'Last install failed: ${_s['error']}';
    if (_base) return 'Installed: Ubuntu 24.04 with Node.js and Python.${auto.isNotEmpty && auto != 'ready' ? ' $auto' : ''}';
    if (_s['ready'] == true) return 'Ubuntu is unpacked; the base tools are not in yet. Tap SET UP.';
    return auto.isNotEmpty ? auto : 'Not installed yet. It sets itself up on first start, or tap SET UP.';
  }

  Future<void> _setBrain(String cli) async {
    await HesBrain.instance.setCli(cli);
    await HesBrain.instance.setSource(BrainSource.cli);
    if (!_builtin && _base) await BuiltinLinux.select(true);
    HesController.to.changed();
    await _refresh();
    unawaited(HesSelf.refresh());
    Hes.toast('The Core now thinks with ${HesBrain.brainClis[cli]}.');
  }

  Future<void> _pasteToken(String id) async {
    final c = TextEditingController();
    final isClaude = id == 'claude';
    final v = await Get.dialog<String>(AlertDialog(
      title: Text(isClaude ? 'Claude Code token' : 'Gemini API key'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            isClaude
                ? 'The long-lived token from `claude setup-token` (starts with sk-ant-oat01-). SIGN IN gets it for you; paste one here if you made it elsewhere.'
                : 'Optional: a key from aistudio.google.com, for Gemini CLI without the Google sign-in.',
            style: AssimilisBrand.label(10)),
        TextField(controller: c, obscureText: true, autocorrect: false, decoration: const InputDecoration(hintText: 'Paste here')),
      ]),
      actions: [
        TextButton(onPressed: () => Get.back(), child: const Text('CANCEL')),
        FilledButton(onPressed: () => Get.back(result: c.text.trim()), child: const Text('SAVE')),
      ],
    ));
    if (v == null || v.isEmpty) return;
    if (isClaude && !BuiltinLinux.claudeTokenPattern.hasMatch(v)) {
      Hes.toast('That is not a Claude Code token (it starts with sk-ant-oat01-).');
      return;
    }
    isClaude ? await BuiltinLinux.saveClaudeToken(v) : await BuiltinLinux.saveGeminiKey(v);
    await _refresh();
    Hes.toast('Saved.');
  }

  Widget _engine(LinuxEngine e) {
    final has = _clis[e.id] == true;
    final signed = switch (e.id) { 'claude' => _claudeToken, 'gemini' => _geminiKey, _ => false };
    final isBrain = _brainIsCli && _brainCli == e.id && _builtin;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SysPanel(
        accent: isBrain ? Hes.gold : (has ? Hes.green : AssimilisBrand.faint),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(has ? Icons.check_circle : Icons.circle_outlined, size: 16, color: has ? Hes.green : AssimilisBrand.faint),
            const SizedBox(width: 8),
            Expanded(child: Text(e.name, style: AssimilisBrand.body(14, w: FontWeight.w600))),
            if (isBrain) Text('CORE BRAIN', style: AssimilisBrand.label(9, color: Hes.gold)),
          ]),
          const SizedBox(height: 4),
          Text('${has ? 'Installed' : 'Not installed'}${signed ? ' · token saved' : ''}. ${e.note}', style: AssimilisBrand.label(9)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: [
            if (!has)
              OutlinedButton(
                onPressed: !_base || _busy.isNotEmpty ? null : () => _work('Installing ${e.name}', () => BuiltinLinux.installEngine(e.id).then((v) => '${e.name}: $v')),
                child: const Text('INSTALL'),
              ),
            if (has)
              FilledButton(
                onPressed: () => SelfView.open(LinuxTerminalView(command: BuiltinLinux.loginCommand(e.id), title: 'Sign in: ${e.name}', engine: e.id))
                    ?.then((_) => _refresh()),
                child: const Text('SIGN IN'),
              ),
            if (has && (e.id == 'claude' || e.id == 'gemini'))
              OutlinedButton(onPressed: () => _pasteToken(e.id), child: Text(e.id == 'claude' ? 'PASTE TOKEN' : 'API KEY')),
            if (has && HesBrain.brainClis.containsKey(e.id) && !isBrain)
              OutlinedButton(onPressed: () => _setBrain(e.id), child: const Text('USE AS CORE BRAIN')),
            if (has)
              OutlinedButton(
                onPressed: _busy.isNotEmpty
                    ? null
                    : () => _work('Testing ${e.name}', () async {
                          final out = await BuiltinLinux.runLong(e.id, 'Reply with exactly: HES LINK OK', timeoutSec: 180);
                          return '${e.name} answered: ${out.length > 200 ? '${out.substring(0, 200)}…' : out}';
                        }),
                child: const Text('TEST'),
              ),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final installing = _s['installing'] == true || BuiltinLinux.autoRunning;
    return HesPage(
      title: 'Built-in Linux',
      subtitle: 'CLAUDE CODE · ANTIGRAVITY · INSIDE HES · NO TERMUX',
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(padding: const EdgeInsets.all(14), children: [
          Text(
              'HES carries its own Ubuntu (run with proot, in HES\'s private storage). It set itself up with Claude Code and '
              'Antigravity on first start; you only sign in. The CLI you pick becomes the Core\'s brain, writes add-ons, '
              'and drives the phone and the HES core through the HES toolkit, under Auto mode and the kill switch.',
              style: AssimilisBrand.label(9)),
          const SizedBox(height: 10),
          SysPanel(
            accent: _base ? Hes.green : (installing ? Hes.gold : Hes.sys),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_stateLine, key: const ValueKey('linux_state'), style: AssimilisBrand.body(12)),
              if (installing) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
              if (_busy.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 8),
                    Expanded(child: Text('$_busy… (keep HES open)', style: AssimilisBrand.label(10, color: Hes.gold))),
                  ]),
                ),
              if (_note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText(_note, style: AssimilisBrand.label(10, color: Hes.sysSoft))),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                if (!_base || BuiltinLinux.autoStatus.value.startsWith('setup stopped'))
                  FilledButton(
                    onPressed: installing || _busy.isNotEmpty || _s['supported'] != true
                        ? null
                        : () => _work('Setting up', () async {
                              final said = await BuiltinLinux.autoSetup(force: true);
                              if (said != null) HesController.to.chat.add(ChatLine(false, said, source: 'system'));
                              return said ?? BuiltinLinux.autoStatus.value;
                            }),
                    child: const Text('SET UP'),
                  ),
                OutlinedButton(onPressed: HesNative.openBatterySettings, child: const Text('BATTERY: UNRESTRICTED')),
                if (_base)
                  OutlinedButton(
                    onPressed: () => SelfView.open(const LinuxTerminalView(command: 'bash', title: 'Terminal'))?.then((_) => _refresh()),
                    child: const Text('TERMINAL'),
                  ),
                if (_activeShells > 0)
                  OutlinedButton(
                    onPressed: () async {
                      final n = await BuiltinLinux.shellStopAll();
                      Hes.toast('Stopped $n active shell${n == 1 ? '' : 's'}.');
                      await _refresh();
                    },
                    child: Text('KILL SHELLS ($_activeShells)', style: AssimilisBrand.label(10, color: Hes.red)),
                  ),
                if (_base)
                  OutlinedButton(
                    onPressed: _busy.isNotEmpty
                        ? null
                        : () => _work('Installing Super-App Power Pack (ffmpeg, yt-dlp, tesseract, gh…)', () => BuiltinLinux.installPowerPack()),
                    child: Text(_powerPack ? 'SUPER-APP PACK ✓' : 'INSTALL SUPER-APP PACK'),
                  ),
              ]),
            ]),
          ),
          if (_base) ...[
            const SizedBox(height: 8),
            SysPanel(
              accent: _powerPack ? Hes.green : Hes.purple,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_powerPack ? 'SUPER-APP TOOLCHAIN READY' : 'SUPER-APP LINUX TOOLCHAIN (OPTIONAL 1-TAP)', style: AssimilisBrand.label(10, color: _powerPack ? Hes.green : Hes.purple)),
                const SizedBox(height: 4),
                Text('Pre-installs ffmpeg (video/audio synthesis), ImageMagick, poppler-utils (PDFs), tesseract-ocr, yt-dlp, gh (GitHub CLI), sqlite3, jq, tmux, fzf, pillow & numpy for your AI agents.',
                    style: AssimilisBrand.label(9)),
              ]),
            ),
          ],
          if (_base) ..._toolbox(),
          const SysHeader('Agent CLIs'),
          for (final e in BuiltinLinux.engines.values) _engine(e),
          const SysHeader('Where the CLIs run'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Use HES\'s built-in Linux', style: AssimilisBrand.label(11)),
            subtitle: Text(
                _builtin
                    ? 'On: the Core brain, Builder, Shadow Army and Upgrades use the CLIs here.'
                    : 'Off: they use Termux (System → Connected apps → Agent CLIs).',
                style: AssimilisBrand.label(9)),
            value: _builtin,
            onChanged: (v) async {
              await BuiltinLinux.select(v);
              await _refresh();
              unawaited(HesSelf.refresh());
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Let HES see and use its own screens', style: AssimilisBrand.label(11)),
            subtitle: Text(
                'The navigator can open and work HES pages ("In HES, …"). Never the Allow card, locks or overlays; '
                'Auto mode, Security, Upgrades and this page stay hidden from it while open.',
                style: AssimilisBrand.label(9)),
            value: SelfView.wanted,
            onChanged: (v) async {
              await SelfView.setWanted(v);
              if (mounted) setState(() {});
            },
          ),
          const SysHeader('Core brain'),
          Text(
              _brainIsCli
                  ? 'The Core thinks with ${HesBrain.brainClis[_brainCli] ?? _brainCli} first, then the normal order if it fails or is slow.'
                  : 'The Core uses the normal order (Brain & Voice). Tap USE AS CORE BRAIN on a CLI above to switch.',
              style: AssimilisBrand.label(10, color: Hes.sysSoft)),
          if (_brainIsCli)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () async {
                  await HesBrain.instance.setSource(BrainSource.auto);
                  await _refresh();
                  unawaited(HesSelf.refresh());
                },
                child: const Text('BACK TO AUTO'),
              ),
            ),
          const SizedBox(height: 18),
          if (_s['ready'] == true)
            TextButton(
              onPressed: _busy.isNotEmpty
                  ? null
                  : () async {
                      final ok = await Get.dialog<bool>(AlertDialog(
                        title: const Text('Remove the built-in Linux?'),
                        content: const Text('Deletes Ubuntu, every CLI and their sign-ins from this phone. Tokens HES keeps stay.'),
                        actions: [
                          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
                          FilledButton(onPressed: () => Get.back(result: true), child: const Text('REMOVE')),
                        ],
                      ));
                      if (ok == true) {
                        await _work('Removing', () async {
                          await BuiltinLinux.reset();
                          return 'Removed.';
                        });
                      }
                    },
              child: Text('REMOVE THE LINUX', style: AssimilisBrand.label(10, color: Hes.red)),
            ),
        ]),
      ),
    );
  }
}

/// Full VT100 / xterm-256color terminal into HES's built-in Linux (Ubuntu 24.04 under proot).
/// Type directly into interactive TUIs (`agy`, `claude`, `gemini`, `codex`, `htop`, `nano`), select & copy cleanly,
/// zoom text, and use sticky CTRL/ALT + Termux-style quick keys. Sign-in URLs & Claude tokens are still auto-detected.
class LinuxTerminalView extends StatefulWidget {
  final String command;
  final String title;
  final String engine;
  const LinuxTerminalView({super.key, required this.command, required this.title, this.engine = ''});
  @override
  State<LinuxTerminalView> createState() => _LinuxTerminalViewState();
}

class _LinuxTerminalViewState extends State<LinuxTerminalView> {
  late final Terminal _terminal;
  final _termCtrl = TerminalController();
  final _focus = FocusNode();
  String _raw = '';
  int _id = 0;
  bool _done = false;
  bool _tokenSaved = false;
  bool _ctrl = false;
  bool _alt = false;
  bool _selectMode = false;
  double _fontSize = 12;
  int _cols = 80;
  int _rows = 24;
  Timer? _t;
  final _opened = <String>{};
  Future<void> _writeChain = Future<void>.value();

  static final _url = RegExp(r'https?://[^\s<>"]+');

  static const _hesTermTheme = TerminalTheme(
    cursor: Color(0xFF00E5FF),
    selection: Color(0x6600E5FF),
    foreground: Color(0xFFE6F4F1),
    background: Color(0xFF070A12),
    black: Color(0xFF0B111E),
    red: Color(0xFFFF5370),
    green: Color(0xFF34D399),
    yellow: Color(0xFFFBBF24),
    blue: Color(0xFF38BDF8),
    magenta: Color(0xFFC084FC),
    cyan: Color(0xFF22D3EE),
    white: Color(0xFFE2E8F0),
    brightBlack: Color(0xFF64748B),
    brightRed: Color(0xFFFF758F),
    brightGreen: Color(0xFF6EE7B7),
    brightYellow: Color(0xFFFDE68A),
    brightBlue: Color(0xFF7DD3FC),
    brightMagenta: Color(0xFFD8B4FE),
    brightCyan: Color(0xFF67E8F9),
    brightWhite: Color(0xFFFFFFFF),
    searchHitBackground: Color(0xFF38BDF8),
    searchHitBackgroundCurrent: Color(0xFFFBBF24),
    searchHitForeground: Color(0xFF070A12),
  );

  @override
  void initState() {
    super.initState();
    _terminal = Terminal(
      maxLines: 10000,
      onOutput: _handleTerminalOutput,
      onResize: (w, h, pw, ph) {
        _cols = w.clamp(20, 300);
        _rows = h.clamp(6, 120);
        if (_id != 0 && !_done) {
          BuiltinLinux.shellResize(_id, _cols, _rows);
        }
      },
    );
    _start();
  }

  void _handleTerminalOutput(String data) {
    if (_done || _id == 0 || data.isEmpty) return;
    var out = data;
    if (_ctrl && data.length == 1) {
      final code = data.toUpperCase().codeUnitAt(0);
      if (code >= 64 && code <= 95) {
        out = String.fromCharCode(code - 64);
      }
      if (mounted) setState(() => _ctrl = false);
    } else if (_alt && data.length == 1) {
      out = '\x1B$data';
      if (mounted) setState(() => _alt = false);
    }
    _send(out);
  }

  Future<void> _start() async {
    try {
      _id = await BuiltinLinux.shellStart(widget.command, cols: _cols, rows: _rows);
    } catch (e) {
      _terminal.write('Could not start: $e\r\n');
      if (mounted) setState(() => _done = true);
      return;
    }
    _t = Timer.periodic(const Duration(milliseconds: 60), (_) => _read());
  }

  Future<void> _read() async {
    if (_id == 0) return;
    final r = await BuiltinLinux.shellRead(_id);
    if (!mounted) return;
    if (r.text.isNotEmpty) {
      _terminal.write(r.text);
      _raw += r.text;
      if (_raw.length > 200000) _raw = _raw.substring(_raw.length - 150000);
      await _catchToken();
      if (_url.hasMatch(r.text)) setState(() {});
    }
    if (r.done && !_done) {
      _t?.cancel();
      _terminal.write('\r\n\x1B[36m[Session finished]\x1B[0m\r\n');
      setState(() => _done = true);
    }
  }

  Future<void> _catchToken() async {
    if (widget.engine != 'claude' || _tokenSaved) return;
    final tok = BuiltinLinux.extractClaudeToken(_raw);
    if (tok == null || tok.isEmpty) return;
    await BuiltinLinux.saveClaudeToken(tok);
    _tokenSaved = true;
    if (mounted) setState(() {});
    Hes.toast('Claude Code is signed in: HES saved the token.');
  }

  /// FIFO write queue so rapid typing or pastes never drop or reorder trailing characters over the MethodChannel.
  Future<void> _send(String text) {
    if (_done || _id == 0 || text.isEmpty) return Future<void>.value();
    final id = _id;
    _writeChain = _writeChain.then((_) async {
      if (_done || _id != id) return;
      try {
        await BuiltinLinux.shellWrite(id, text);
      } catch (_) {}
    });
    return _writeChain;
  }

  Future<void> _copySelection() async {
    final sel = _termCtrl.selection;
    final text = sel == null ? BuiltinLinux.plain(_raw).trim() : _terminal.buffer.getText(sel);
    if (text.isEmpty) {
      Hes.toast('Select text in the terminal first.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    _termCtrl.clearSelection();
    Hes.toast(sel == null ? 'Copied terminal log.' : 'Copied selection.');
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text ?? '';
    if (t.isEmpty) return;
    await _send(t);
  }

  @override
  void dispose() {
    _t?.cancel();
    if (_id != 0 && !_done) {
      unawaited(BuiltinLinux.shellStop(_id));
    }
    _termCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final plainText = BuiltinLinux.plain(_raw);
    final urls = _url.allMatches(plainText).map((m) => m.group(0)!.replaceAll(RegExp(r'[).,]+$'), '')).toSet().toList();
    Widget keyBtn(String label, VoidCallback onTap, {bool active = false, Color? color, IconData? icon}) => Padding(
          padding: const EdgeInsets.only(right: 4),
          child: InkWell(
            onTap: onTap,
            child: Container(
              height: 30,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: active ? Hes.sys.withValues(alpha: 0.25) : AssimilisBrand.panel,
                border: Border.all(color: active ? Hes.sys : AssimilisBrand.line),
                borderRadius: BorderRadius.circular(4),
              ),
              child: icon != null
                  ? Icon(icon, size: 15, color: color ?? (active ? Hes.sys : AssimilisBrand.text))
                  : Text(label, style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: 10.5, height: 1.0, fontWeight: FontWeight.w600, color: color ?? (active ? Hes.sys : AssimilisBrand.text))),
            ),
          ),
        );

    return HesPage(
      title: widget.title,
      subtitle: '\$ ${widget.command} · $_cols×$_rows'.toUpperCase(),
      actions: [
        IconButton(icon: const Icon(Icons.text_decrease, size: 18), tooltip: 'Smaller text', onPressed: () => setState(() => _fontSize = (_fontSize - 1).clamp(8, 22))),
        IconButton(icon: const Icon(Icons.text_increase, size: 18), tooltip: 'Larger text', onPressed: () => setState(() => _fontSize = (_fontSize + 1).clamp(8, 22))),
        IconButton(icon: const Icon(Icons.copy, size: 18), tooltip: 'Copy selection', onPressed: _copySelection),
        IconButton(icon: const Icon(Icons.paste, size: 18), tooltip: 'Paste', onPressed: _paste),
      ],
      body: Column(children: [
        if (_tokenSaved)
          Container(
            width: double.infinity,
            color: Hes.green.withValues(alpha: 0.15),
            padding: const EdgeInsets.all(10),
            child: Text('Signed in: HES saved your Claude Code token. You can go back.', style: AssimilisBrand.label(11, color: Hes.green)),
          ),
        if (urls.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), children: [
              for (final u in urls.reversed.take(3))
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilledButton.tonal(
                    onPressed: () {
                      _opened.add(u);
                      launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication);
                    },
                    child: Text(_opened.contains(u) ? 'OPEN LINK AGAIN' : 'OPEN SIGN-IN LINK'),
                  ),
                ),
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: urls.last));
                  Hes.toast('Link copied.');
                },
                child: const Text('COPY LINK'),
              ),
            ]),
          ),
        Expanded(
          child: Container(
            color: _hesTermTheme.background,
            width: double.infinity,
            child: TerminalView(
              _terminal,
              controller: _termCtrl,
              focusNode: _focus,
              autofocus: !_selectMode,
              readOnly: _selectMode,
              autoResize: true,
              alwaysShowCursor: true,
              deleteDetection: true,
              theme: _hesTermTheme,
              padding: const EdgeInsets.all(6),
              textStyle: TerminalStyle(fontFamily: 'JetBrainsMono', fontSize: _fontSize, height: 1.25),
            ),
          ),
        ),
        if (_done)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('SESSION FINISHED', style: AssimilisBrand.label(10, color: Hes.sysSoft)),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: () {
                  setState(() {
                    _done = false;
                    _raw = '';
                  });
                  _start();
                },
                child: const Text('RESTART'),
              ),
            ]),
          ),
        if (!_done)
          Container(
            color: const Color(0xFF0C1220),
            padding: const EdgeInsets.fromLTRB(6, 6, 10, 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                keyBtn(
                  'SELECT',
                  () {
                    setState(() => _selectMode = !_selectMode);
                    if (_selectMode) {
                      _focus.unfocus();
                      Hes.toast('Select mode ON: drag to highlight text, then tap Copy.');
                    } else {
                      _focus.requestFocus();
                    }
                  },
                  active: _selectMode,
                  color: _selectMode ? Hes.gold : null,
                ),
                keyBtn('ESC', () => _send('\x1B')),
                keyBtn('TAB', () => _send('\t')),
                keyBtn('CTRL', () => setState(() => _ctrl = !_ctrl), active: _ctrl),
                keyBtn('ALT', () => setState(() => _alt = !_alt), active: _alt),
                keyBtn('', () => _send('\x1B[A'), icon: Icons.arrow_upward),
                keyBtn('', () => _send('\x1B[B'), icon: Icons.arrow_downward),
                keyBtn('', () => _send('\x1B[D'), icon: Icons.arrow_back),
                keyBtn('', () => _send('\x1B[C'), icon: Icons.arrow_forward),
                keyBtn('ENTER', () => _send('\r'), color: Hes.green),
                keyBtn('PGUP', () => _send('\x1B[5~')),
                keyBtn('PGDN', () => _send('\x1B[6~')),
                keyBtn('HOME', () => _send('\x1B[H')),
                keyBtn('END', () => _send('\x1B[F')),
                keyBtn('PASTE', _paste, color: Hes.sys),
                keyBtn('CTRL-C', () => _send('\x03'), color: Hes.red),
              ]),
            ),
          ),
      ]),
    );
  }
}
