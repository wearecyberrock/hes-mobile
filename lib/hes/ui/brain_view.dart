import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../assimilis/links/chatgpt_auth.dart';
import '../../assimilis/links/chatgpt_sign_in.dart';
import '../../assimilis/links/hermes_link.dart';
import '../../assimilis/links/links_view.dart';
import '../../services/device_info_service.dart';
import '../../services/download_service.dart';
import '../brain/brain_router.dart';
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
  final _avail = <BrainSource, bool>{};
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
    for (final s in BrainSource.values) {
      if (s != BrainSource.auto) _avail[s] = await b.available(s);
    }
    final core = await b.coreInstalled();
    final gpt = await ChatGptAuth.instance.signedIn ? (await ChatGptAuth.instance.email ?? 'signed in') : null;
    final url = await HermesLink.instance.url;
    if (!mounted) return;
    setState(() {
      _source = src;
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
      };

  static String _desc(BrainSource s) => switch (s) {
        BrainSource.auto => 'Assimilis, then ChatGPT, then API key, then System Core. Falls back by itself when one is offline.',
        BrainSource.assimilis => 'Uses whatever models your Assimilis has (Claude, GPT, Antigravity, local). Easiest: pair once.',
        BrainSource.chatgpt => 'Sign in with your ChatGPT account. No key needed.',
        BrainSource.apiKey => 'Optional. Any OpenAI-compatible provider key.',
        BrainSource.local => 'Private and offline. Download once.',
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
              Text(_name(s), style: AssimilisBrand.body(14)),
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
        const SysHeader('Game Master'),
        const _GameMasterPanel(),
        const SysHeader('My Assimilis'),
        SysPanel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_assimilisUrl.isEmpty ? 'Not paired.' : 'Paired: $_assimilisUrl', style: AssimilisBrand.body(13)),
            const SizedBox(height: 4),
            Text('Your Assimilis answers with the models it is signed in to (Claude, ChatGPT, Antigravity) and receives the HES data folder on schedule. Use its LAN or Tailscale address.',
                style: AssimilisBrand.label(9)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: FilledButton(onPressed: _pair, child: Text(_assimilisUrl.isEmpty ? 'PAIR ASSIMILIS' : 'CHANGE'))),
              const SizedBox(width: 8),
              if (_assimilisUrl.isNotEmpty) OutlinedButton(onPressed: _testAssimilis, child: const Text('TEST')),
            ]),
            if (_test.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_test, style: AssimilisBrand.label(10, color: Hes.sysSoft))),
          ]),
        ),
        const SysHeader('Assimilis HES data link'),
        const _HesApiPanel(),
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
            FilledButton(onPressed: _fish, child: const Text('SET FISH AUDIO VOICE')),
            const SizedBox(height: 6),
            OutlinedButton(onPressed: () => HesVoice.instance.say('System online. All functions nominal.'), child: const Text('TEST VOICE')),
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
          TextField(controller: model, decoration: const InputDecoration(labelText: 'Model')),
        ]),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('SAVE')),
        ],
      ),
    ));
    if (ok != true) return;
    await HesVoice.instance.saveFish(key: key.text.trim().isEmpty ? cfg.key : key.text.trim(), reference: ref.text.trim(), model: model.text.trim());
    Hes.toast('Voice saved.');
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

/// Pairs this phone with the Assimilis HES API: finished days and sleep go up, Assimilis's reflex popups come down.
class _HesApiPanel extends StatefulWidget {
  const _HesApiPanel();
  @override
  State<_HesApiPanel> createState() => _HesApiPanelState();
}

class _HesApiPanelState extends State<_HesApiPanel> {
  HesPairing? _p;
  bool _busy = false;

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
    return SysPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(p == null ? 'Not paired.' : 'Paired: ${p.serverUrl.isEmpty ? p.fallbackUrl : p.serverUrl} (${p.deviceId})', style: AssimilisBrand.body(13)),
        const SizedBox(height: 4),
        Text('Sends each finished day (app time, unlocks, blocked sites) and each night\'s phone-down sleep to your Assimilis HES, '
            'and shows the popups Assimilis sends this phone (signed; unsigned ones are dropped). Password managers and authenticator apps are never sent.',
            style: AssimilisBrand.label(9)),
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
                _load();
              },
              icon: const Icon(Icons.link_off, size: 18),
            ),
          ],
        ]),
        Obx(() => hes.apiStatus.value.isEmpty ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: 6), child: Text(hes.apiStatus.value, style: AssimilisBrand.label(9, color: Hes.sysSoft)))),
      ]),
    );
  }
}
