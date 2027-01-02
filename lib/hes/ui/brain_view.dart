import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get/get.dart';

import '../../assimilis/links/chatgpt_auth.dart';
import '../../assimilis/links/chatgpt_sign_in.dart';
import '../../assimilis/links/hermes_link.dart';
import '../../assimilis/links/links_view.dart';
import '../../controllers/server_controller.dart';
import '../../services/device_info_service.dart';
import '../../services/download_service.dart';
import '../brain/brain_router.dart';
import '../engine/manner.dart';
import '../hes_controller.dart';
import '../sync/hes_api.dart';
import '../voice/hes_voice.dart';
import 'hes_ui.dart';

/// BRAIN: where the System thinks. Your Assimilis (any model it has: Claude, GPT, Antigravity…), a ChatGPT sign-in,
/// an API key (optional), or the System Core that runs on the phone with no internet.
class BrainView extends StatefulWidget {
  const BrainView({super.key});
  @override
  State<BrainView> createState() => _BrainViewState();
}

class _BrainViewState extends State<BrainView> {
  BrainSource _source = BrainSource.auto;
  String _cli = 'claude';
  final _avail = <BrainSource, bool>{};
  List<BrainSource> _order = HesBrain.defaultOrder;
  Set<BrainSource> _off = {};
  bool _coreInstalled = false;
  String? _chatgpt;
  String _assimilisUrl = '';
  String _test = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final b = HesBrain.instance;
    final src = await b.source;
    final cli = await b.cli;
    final order = await b.fullOrder;
    final off = await b.switchedOff;
    for (final s in BrainSource.values) {
      if (s != BrainSource.auto) _avail[s] = await b.available(s);
    }
    final core = await b.coreInstalled();
    final gpt = await ChatGptAuth.instance.signedIn ? (await ChatGptAuth.instance.email ?? 'signed in') : null;
    final url = await HermesLink.instance.url;
    if (!mounted) return;
    setState(() {
      _source = src;
      _cli = cli;
      _order = order;
      _off = off;
      _coreInstalled = core;
      _chatgpt = gpt;
      _assimilisUrl = url;
    });
  }

  static String _name(BrainSource s) => switch (s) {
        BrainSource.auto => 'Auto (best available)',
        BrainSource.assimilis => 'My Assimilis',
        BrainSource.chatgpt => 'ChatGPT account',
        BrainSource.apiKey => 'API key',
        BrainSource.local => 'System Core (on this phone)',
        BrainSource.cli => 'Agent CLI',
      };

  static String _desc(BrainSource s) => switch (s) {
        BrainSource.auto => 'Asks in the order below. One that is missing is passed over; one that fails or is too slow is left alone for 5 minutes. To use no order at all, pick one brain here instead.',
        BrainSource.assimilis => 'Uses whatever models your Assimilis has (Claude, GPT, Antigravity, local). Easiest: pair once.',
        BrainSource.chatgpt => 'Sign in with your ChatGPT account. No key needed.',
        BrainSource.apiKey => 'Optional. Any OpenAI-compatible provider key.',
        BrainSource.local => 'Private and offline. Download once.',
        BrainSource.cli => 'Claude Code, Antigravity, Gemini CLI or Codex (in HES\'s built-in Linux or in Termux), logged in with your own account. Used for Core chat and builds; '
            'commands, voice replies and photos stay on the faster sources. Falls back to Auto when it fails or takes over 90 s. '
            'Set up in System → Connected apps → Agent CLIs.',
      };

  @override
  Widget build(BuildContext context) {
    final ram = Get.isRegistered<DeviceInfoService>() ? Get.find<DeviceInfoService>().totalRamGB.value : 0.0;
    final rec = CoreModel.recommended((ram * 1024).round());
    return HesPage(
      title: 'Brain',
      subtitle: 'WHERE THE SYSTEM THINKS',
      body: ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 40), children: [
        const SysHeader('Source'),
        for (final s in BrainSource.values)
          RadioListTile<BrainSource>(
            value: s,
            groupValue: _source,
            dense: true,
            title: Row(children: [
              Flexible(child: Text(_name(s), style: AssimilisBrand.body(14))),
              const SizedBox(width: 8),
              if (s != BrainSource.auto)
                Icon(_avail[s] == true ? Icons.circle : Icons.circle_outlined, size: 9, color: _avail[s] == true ? Hes.green : AssimilisBrand.faint),
            ]),
            subtitle: Text(_desc(s), style: AssimilisBrand.label(9)),
            onChanged: (v) async {
              if (v == null) return;
              await HesBrain.instance.setSource(v);
              setState(() => _source = v);
            },
          ),
        if (_source == BrainSource.auto || _source == BrainSource.cli) ...[
          const SysHeader('Who answers first'),
          for (final (i, s) in _order.indexed)
            ListTile(
              dense: true,
              leading: Text('${i + 1}', style: AssimilisBrand.body(14)),
              title: Text(_name(s), style: AssimilisBrand.body(14)),
              subtitle: Text(_off.contains(s) ? 'Off: never asked' : _avail[s] == true ? 'Ready' : 'Not set up: passed over', style: AssimilisBrand.label(9)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (i > 0)
                  IconButton(
                    tooltip: 'Ask ${_name(s)} sooner',
                    icon: const Icon(Icons.arrow_upward, size: 18),
                    onPressed: () async {
                      final next = [..._order]..removeAt(i);
                      next.insert(i - 1, s);
                      setState(() => _order = next);
                      await HesBrain.instance.setAutoOrder(next);
                    },
                  ),
                Switch(
                  value: !_off.contains(s),
                  onChanged: (on) async {
                    if (!await HesBrain.instance.setSwitch(s, on)) return Hes.toast('One brain must stay on');
                    final off = await HesBrain.instance.switchedOff;
                    if (mounted) setState(() => _off = off);
                  },
                ),
              ]),
            ),
        ],
        if (_source == BrainSource.cli)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 0, 8),
            child: Wrap(spacing: 8, children: [
              for (final c in HesBrain.brainClis.entries)
                ChoiceChip(
                  label: Text(c.value),
                  selected: _cli == c.key,
                  onSelected: (_) async {
                    await HesBrain.instance.setCli(c.key);
                    setState(() => _cli = c.key);
                  },
                ),
            ]),
          ),
        const SysHeader('Builder (who writes add-ons)'),
        const _BuilderPanel(),
        const SysHeader('Game Master'),
        const _GameMasterPanel(),
        const SysHeader('Assimilis Connection (Link & Shared Brain)'),
        _UnifiedAssimilisPanel(
          legacyUrl: _assimilisUrl,
          testNote: _test,
          onPairLegacy: _pair,
          onTestLegacy: _testAssimilis,
          onChanged: _load,
        ),
        const SysHeader('Lend this phone\'s Core'),
        const _LendPanel(),
        const SysHeader('ChatGPT account'),
        SysPanel(
          child: Row(children: [
            Expanded(child: Text(_chatgpt == null ? 'Not signed in.' : 'Signed in: $_chatgpt', style: AssimilisBrand.body(13))),
            if (_chatgpt == null)
              FilledButton(
                onPressed: () async {
                  final r = await signInWithChatGpt();
                  Hes.toast(r);
                  _load();
                },
                child: const Text('SIGN IN'),
              )
            else
              TextButton(
                onPressed: () async {
                  await ChatGptAuth.instance.signOut();
                  _load();
                },
                child: const Text('SIGN OUT'),
              ),
          ]),
        ),
        const SysHeader('System Core (offline brain)'),
        SysPanel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_coreInstalled ? 'Installed. HES thinks offline when nothing else is reachable.' : 'Not installed.', style: AssimilisBrand.body(13)),
            if (ram > 0) Text('This phone: ${ram.toStringAsFixed(1)} GB RAM, recommended: ${rec.name}', style: AssimilisBrand.label(9)),
            const SizedBox(height: 8),
            for (final m in CoreModel.all)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: OutlinedButton(
                  onPressed: () async {
                    final r = await HesBrain.instance.installCore(m);
                    Hes.toast(r);
                    _load();
                  },
                  child: Row(children: [
                    Expanded(child: Text('${m.name} · ${m.size}${m == rec ? '  ★' : ''}')),
                    const Icon(Icons.download, size: 16),
                  ]),
                ),
              ),
            Obx(() {
              final dl = Get.find<DownloadService>();
              final active = dl.activeDownloads.values.where((d) => CoreModel.all.any((m) => m.filename == d.filename)).toList();
              if (active.isEmpty) return const SizedBox.shrink();
              final d = active.first;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 6),
                HudBar(d.progress.value, color: Hes.sys),
                const SizedBox(height: 3),
                Text('${(d.progress.value * 100).toStringAsFixed(0)}% · ${d.status.value}', style: AssimilisBrand.label(9)),
              ]);
            }),
          ]),
        ),
        const SysHeader('Voice'),
        SysPanel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Fish Audio gives the System its Jarvis voice. Without a key it uses your Assimilis voice, then the phone voice.', style: AssimilisBrand.label(9)),
            const SizedBox(height: 8),
            for (final k in Manner.choices.keys) _manner(k),
            FilledButton(onPressed: _fish, child: const Text('SET FISH AUDIO VOICE')),
            const SizedBox(height: 6),
            OutlinedButton(
                onPressed: () async {
                  if ((await HesVoice.instance.fishConfig()).key.isEmpty) {
                    await HesVoice.instance.say('System online. All functions nominal.');
                    return;
                  }
                  Hes.toast(await HesVoice.instance.testFish());
                },
                child: const Text('TEST VOICE')),
            Obx(() => HesVoice.instance.fishError.value.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('Fish Audio: ${HesVoice.instance.fishError.value}', style: AssimilisBrand.label(9, color: Hes.red)),
                  )),
          ]),
        ),
        const SysHeader('Advanced', color: AssimilisBrand.faint),
        ListTile(
          leading: const Icon(Icons.key_outlined),
          title: const Text('API keys & other providers'),
          subtitle: Text('Optional. Stored only in this phone\'s secure storage.', style: AssimilisBrand.label(9)),
          onTap: () => Get.to(() => const LinksView()),
        ),
      ]),
    );
  }

  Future<void> _pair() async {
    final url = TextEditingController(text: _assimilisUrl.isEmpty ? 'http://' : _assimilisUrl);
    final pw = TextEditingController();
    final ok = await Get.dialog<bool>(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: const Text('Pair Assimilis'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: url, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Address (LAN or Tailscale)', hintText: 'http://100.x.y.z:8787')),
          const SizedBox(height: 8),
          TextField(controller: pw, obscureText: true, decoration: const InputDecoration(labelText: 'Assimilis password')),
        ]),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('PAIR')),
        ],
      ),
    ));
    if (ok != true) return;
    await HermesLink.instance.configure(url.text, pw.text);
    await _load();
    await _testAssimilis();
  }

  Future<void> _testAssimilis() async {
    setState(() => _test = 'Testing…');
    try {
      final link = await HermesLink.instance.test();
      if (mounted) setState(() => _test = '$link Asking the brain…');
      final r = await HermesLink.instance.chat('Reply with exactly: HES link online.', fresh: true);
      if (mounted) setState(() => _test = '$link Reply: ${r.trim()}');
    } catch (e) {
      if (mounted) setState(() => _test = 'Failed: ${'$e'.replaceFirst('Exception: ', '')}');
    }
  }

  /// How loud, how much and how hard HES talks. "auto" says what it is right now.
  Widget _manner(String key) => Obx(() {
        final hes = HesController.to;
        hes.rev.value;
        final m = Manner(hes.state.ext, DateTime.now()), on = m.chosen(key);
        final now = switch (key) { 'loudness' => m.loudness, 'talk' => m.talk, _ => m.push };
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${switch (key) { 'loudness' => 'How loud', 'talk' => 'How much I say', _ => 'How hard I push you' }}${on == 'auto' ? ' · auto, now $now' : ''}', style: AssimilisBrand.body(13)),
            const SizedBox(height: 4),
            Wrap(spacing: 6, children: [
              for (final v in Manner.choices[key]!)
                ChoiceChip(
                    label: Text(v),
                    selected: on == v,
                    onSelected: (_) {
                      m.choose(key, v);
                      hes.changed();
                    }),
            ]),
          ]),
        );
      });

  Future<void> _fish() async {
    final cfg = await HesVoice.instance.fishConfig();
    final key = TextEditingController();
    final ref = TextEditingController(text: cfg.reference);
    final model = TextEditingController(text: cfg.model);
    final ok = await Get.dialog<bool>(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: const Text('Fish Audio voice'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: key, obscureText: true, decoration: InputDecoration(labelText: 'API key', hintText: cfg.key.isEmpty ? 'not set' : 'saved (leave empty to keep)')),
          const SizedBox(height: 8),
          TextField(controller: ref, decoration: const InputDecoration(labelText: 'Voice reference id')),
          const SizedBox(height: 8),
          TextField(controller: model, decoration: InputDecoration(labelText: 'Model', helperText: HesVoice.models.join(' · '))),
        ]),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('SAVE')),
        ],
      ),
    ));
    if (ok != true) return;
    await HesVoice.instance.saveFish(key: key.text.trim().isEmpty ? cfg.key : key.text.trim(), reference: ref.text.trim(), model: model.text.trim());
    Hes.toast('Voice saved. Testing it…');
    Hes.toast(await HesVoice.instance.testFish());
  }
}

/// The AI that reviews the player every few hours and acts within limits (see `GameMaster`).
class _GameMasterPanel extends StatefulWidget {
  const _GameMasterPanel();
  @override
  State<_GameMasterPanel> createState() => _GameMasterPanelState();
}

class _GameMasterPanelState extends State<_GameMasterPanel> {
  bool _running = false;

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final last = hes.state.gmLastRun;
    final at = last == 0 ? null : DateTime.fromMillisecondsSinceEpoch(last);
    String two(int v) => v.toString().padLeft(2, '0');
    return SysPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: hes.state.settings.gameMaster,
          title: Text('Review me every 3 hours', style: AssimilisBrand.body(13)),
          subtitle: Text('The brain reads your day, sleep and phone use, then may pop a notice, set a quest, move a stat, or change your class or title. '
              'Hard limits: 2 quests a day, ±1 per stat a day, class and title once a week.', style: AssimilisBrand.label(9)),
          onChanged: (v) {
            hes.state.settings.gameMaster = v;
            hes.changed();
            setState(() {});
          },
        ),
        Row(children: [
          Expanded(
            child: Text(at == null ? 'No review yet.' : 'Last review ${at.month}/${at.day} ${two(at.hour)}:${two(at.minute)}', style: AssimilisBrand.label(10)),
          ),
          OutlinedButton(
            onPressed: _running
                ? null
                : () async {
                    setState(() => _running = true);
                    final out = await hes.review(force: true);
                    if (!mounted) return;
                    setState(() => _running = false);
                    Hes.toast(out == null ? hes.gmStatus.value : (out.acted ? out.done.join(' · ') : 'Reviewed: no move needed.'));
                  },
            child: Text(_running ? 'REVIEWING…' : 'REVIEW NOW'),
          ),
        ]),
        Obx(() => hes.gmStatus.value.isEmpty ? const SizedBox.shrink() : Text(hes.gmStatus.value, style: AssimilisBrand.label(9, color: Hes.sysSoft))),
      ]),
    );
  }
}

/// Unified Assimilis Connection card: combines Assimilis Link (pairing code + shared models + telemetry)
/// with optional direct LAN/Tailscale login so the user never sees contradictory "Not paired" vs "Paired" states.
class _UnifiedAssimilisPanel extends StatefulWidget {
  final String legacyUrl;
  final String testNote;
  final Future<void> Function() onPairLegacy;
  final Future<void> Function() onTestLegacy;
  final Future<void> Function() onChanged;
  const _UnifiedAssimilisPanel({
    required this.legacyUrl,
    required this.testNote,
    required this.onPairLegacy,
    required this.onTestLegacy,
    required this.onChanged,
  });
  @override
  State<_UnifiedAssimilisPanel> createState() => _UnifiedAssimilisPanelState();
}

class _UnifiedAssimilisPanelState extends State<_UnifiedAssimilisPanel> {
  HesPairing? _p;
  bool _busy = false;
  bool _showLegacy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await HesApi.instance.pairing;
    if (mounted) setState(() => _p = p);
  }

  Future<void> _pair() async {
    final c = TextEditingController();
    final ok = await Get.dialog<bool>(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: const Text('Pair with Assimilis'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('In Assimilis open HES → Connect, pair a device named after this phone, tap Copy Pairing JSON, and paste it here. It is shown only once.',
              style: AssimilisBrand.label(10)),
          const SizedBox(height: 8),
          TextField(controller: c, maxLines: 6, minLines: 4, style: AssimilisBrand.label(10), decoration: const InputDecoration(hintText: '{"server_url": …, "token": "hes_…"}')),
        ]),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('PAIR')),
        ],
      ),
    ));
    if (ok != true || c.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      Hes.toast(await HesApi.instance.pair(c.text));
      await _load();
      await widget.onChanged();
      unawaited(HesController.to.apiSync(force: true));
    } catch (e) {
      Hes.toast('$e'.replaceFirst('FormatException: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    final p = _p;
    final hasLegacy = widget.legacyUrl.trim().isNotEmpty;
    final paired = p != null || hasLegacy;
    final statusLine = p != null
        ? 'Connected via Assimilis Link: ${p.serverUrl.isEmpty ? p.fallbackUrl : p.serverUrl} (${p.deviceId})'
        : hasLegacy
            ? 'Connected via Direct Address: ${widget.legacyUrl}'
            : 'Not paired yet.';
    return SysPanel(
      accent: paired ? Hes.green : Hes.sys,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(statusLine, style: AssimilisBrand.body(13)),
        const SizedBox(height: 4),
        Text(
          'One connection powers both your shared Assimilis AI models and daily telemetry/popups (Desktop or VPS). '
          'Password managers and authenticator apps are never sent.',
          style: AssimilisBrand.label(9),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: FilledButton(onPressed: _busy ? null : _pair, child: Text(p == null ? 'PAIR WITH CODE' : 'RE-PAIR'))),
          if (p != null) ...[
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      final r = await hes.apiSync(force: true);
                      if (!mounted) return;
                      setState(() => _busy = false);
                      Hes.toast(r ?? 'Busy, try again in a moment.');
                    },
              child: const Text('SYNC NOW'),
            ),
            IconButton(
              tooltip: 'Unpair',
              onPressed: () async {
                await HesApi.instance.unpair();
                await _load();
                await widget.onChanged();
              },
              icon: const Icon(Icons.link_off, size: 18),
            ),
          ],
        ]),
        Obx(() => hes.apiStatus.value.isEmpty
            ? const SizedBox.shrink()
            : Padding(padding: const EdgeInsets.only(top: 6), child: Text(hes.apiStatus.value, style: AssimilisBrand.label(9, color: Hes.sysSoft)))),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            onPressed: () => setState(() => _showLegacy = !_showLegacy),
            icon: Icon(_showLegacy ? Icons.expand_less : Icons.expand_more, size: 16),
            label: Text(hasLegacy ? 'DIRECT ADDRESS (${widget.legacyUrl})' : 'ADVANCED: DIRECT LAN / TAILSCALE LOGIN', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
          ),
        ),
        if (_showLegacy) ...[
          const SizedBox(height: 4),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: widget.onPairLegacy, child: Text(hasLegacy ? 'CHANGE ADDRESS' : 'SET ADDRESS'))),
            if (hasLegacy) ...[
              const SizedBox(width: 8),
              OutlinedButton(onPressed: widget.onTestLegacy, child: const Text('TEST')),
              IconButton(
                tooltip: 'Disconnect direct address',
                onPressed: () async {
                  await HermesLink.instance.configure('', '');
                  await widget.onChanged();
                },
                icon: const Icon(Icons.link_off, size: 18),
              ),
            ],
          ]),
          if (widget.testNote.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(widget.testNote, style: AssimilisBrand.label(9, color: Hes.sysSoft))),
        ],
      ]),
    );
  }
}

/// Lend the on-phone Core to your Assimilis: the phone serves its loaded model on the Wi-Fi/Tailscale network at the
/// Assimilis Link path, behind a token only the code carries. In Assimilis: Settings → Assimilis Link → paste the code.
class _LendPanel extends StatefulWidget {
  const _LendPanel();
  @override
  State<_LendPanel> createState() => _LendPanelState();
}

class _LendPanelState extends State<_LendPanel> {
  static const _secure = FlutterSecureStorage();
  static const _kToken = 'hes_lend_token';
  bool _busy = false;

  ServerController get _server => Get.find<ServerController>();

  Future<String> _token({bool fresh = false}) async {
    var t = fresh ? null : await _secure.read(key: _kToken);
    if (t == null || !t.startsWith('hes_')) {
      final r = Random.secure();
      t = 'hes_${base64Url.encode(List<int>.generate(32, (_) => r.nextInt(256))).replaceAll('=', '')}';
      await _secure.write(key: _kToken, value: t);
    }
    return t;
  }

  Future<void> _toggle(bool on) async {
    setState(() => _busy = true);
    try {
      final s = _server;
      if (!on) {
        await s.stopServer();
        return;
      }
      s.allowNetwork.value = true;
      s.useApiKey.value = true;
      s.apiKey.value = await _token();
      s.apiKeyCtrl.text = s.apiKey.value;
      await s.startServer();
      if (s.isRunning.value) await _showCode();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showCode() async {
    final s = _server;
    final url = s.localUrl.value;
    if (url == null) return;
    final code = HesApi.lendCode(url: url, token: await _token(), deviceId: 'hes-phone');
    await Get.dialog(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: const Text('Lend code'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('In Assimilis open Settings → Assimilis Link → "Use another Assimilis\'s models", name it (e.g. Phone) and paste this. '
              'Keep it private: it lets that Assimilis use this phone\'s Core.', style: AssimilisBrand.label(10)),
          const SizedBox(height: 8),
          SelectableText(code, style: AssimilisBrand.label(10)),
        ]),
        actions: [
          TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                Hes.toast('Lend code copied');
              },
              child: const Text('COPY')),
          FilledButton(onPressed: () => Get.back(), child: const Text('DONE')),
        ],
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = _server;
    return SysPanel(
      child: Obx(() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.isRunning.value,
              onChanged: _busy || s.isStarting.value ? null : _toggle,
              title: Text(s.isRunning.value ? 'Lending: ${s.modelName}' : 'Lend the on-phone Core to my Assimilis', style: AssimilisBrand.body(13)),
              subtitle: Text('Your Desktop or VPS Assimilis can then think with this phone\'s model over Wi-Fi or Tailscale. '
                  'Load the Core first. The phone stays awake while lending.', style: AssimilisBrand.label(9)),
            ),
            if (s.lastError.value != null) Text(s.lastError.value!, style: AssimilisBrand.label(9, color: Hes.sysSoft)),
            if (s.isRunning.value)
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: _showCode, child: const Text('SHOW LEND CODE'))),
                const SizedBox(width: 8),
                OutlinedButton(
                    onPressed: () async {
                      await _token(fresh: true);
                      await s.stopServer();
                      Hes.toast('New lend code made: the old one no longer works. Switch lending on again.');
                    },
                    child: const Text('NEW CODE')),
              ]),
          ])),
    );
  }
}

/// Who writes add-ons (build, EVOLVE, FIX IT, self-repair): the brain order, or Claude Code / Codex in Termux.
class _BuilderPanel extends StatelessWidget {
  const _BuilderPanel();

  static const _opts = {
    'auto': ('Auto', 'The brain order above writes them.'),
    'claude': ('Claude Code', 'Your Claude Code (built-in Linux or Termux) writes them. If it fails, the normal brain takes over once and says why.'),
    'agy': ('Antigravity', 'Your Antigravity CLI (built-in Linux or Termux) writes them. If it fails, the normal brain takes over once and says why.'),
    'gemini': ('Gemini CLI', 'Your Gemini CLI (built-in Linux or Termux) writes them. If it fails, the normal brain takes over once and says why.'),
    'codex': ('Codex', 'Your Codex (built-in Linux or Termux) writes them. If it fails, the normal brain takes over once and says why.'),
  };

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return Obx(() {
      hes.rev.value;
      final v = hes.state.settings.builder;
      return SysPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final o in _opts.entries)
            RadioListTile<String>(
              value: o.key,
              groupValue: v,
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(o.value.$1, style: AssimilisBrand.body(13)),
              subtitle: Text(o.value.$2, style: AssimilisBrand.label(9)),
              onChanged: (x) {
                if (x == null) return;
                hes.state.settings.builder = x;
                hes.changed();
              },
            ),
          Text('Versions shows who built each version. Set up the CLIs in System → Built-in Linux (no Termux) or System → Connected apps → Agent CLIs.', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
        ]),
      );
    });
  }
}
