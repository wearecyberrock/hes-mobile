import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../hub/brand.dart';
import '../hes_controller.dart';
import '../tools/connectors.dart';
import '../tools/post_queue.dart';
import '../tools/phone_toolkit.dart';
import '../tools/serp.dart';
import '../tools/termux_cli.dart';
import '../native/hes_native.dart';
import 'hes_ui.dart';

/// System → Connected apps: the Composio key and user id, and the accounts connected there
/// (Gmail, Calendar, Docs, Drive, Sheets, YouTube, Instagram...). The Core finds and calls their tools.
class ConnectorsView extends StatefulWidget {
  const ConnectorsView({super.key});
  @override
  State<ConnectorsView> createState() => _ConnectorsViewState();
}

class _ConnectorsViewState extends State<ConnectorsView> {
  final _key = TextEditingController();
  final _user = TextEditingController();
  final _sheet = TextEditingController();
  String _termux = '';

  Future<void> _termuxRefresh() async {
    final t = await TermuxCli.status();
    if (!mounted) return;
    setState(() => _termux = !t.installed
        ? 'Termux is not installed. Get it from F-Droid or GitHub (the Play Store build is too old), then tap SET UP TERMUX.'
        : '${t.permitted ? 'HES may start commands in Termux.' : 'Tap ALLOW HES so HES may start commands in Termux.'} '
            'Toolkit ${PhoneToolkit.instance.running ? 'on${PhoneToolkit.instance.lan ? ' (also Tailscale / Wi-Fi)' : ''}' : 'off'}.');
  }

  final _serpKey = TextEditingController();
  bool _serpHas = false;
  String _serpUsage = '';

  Future<void> _serpRefresh({bool account = false}) async {
    var note = '';
    if (account) {
      try {
        await Serp.instance.refreshLeft();
      } catch (err) {
        note = ' · ${'$err'.replaceFirst('Exception: ', '')}';
      }
    }
    final has = await Serp.instance.ready;
    final u = await Serp.instance.usage();
    if (!mounted) return;
    setState(() {
      _serpHas = has;
      _serpUsage = has
          ? '${u.month}: ${u.searches} paid search${u.searches == 1 ? '' : 'es'} · ${u.cached} free from cache${u.left == null ? '' : ' · ${u.left} left on your plan'}$note'
          : 'No key yet.$note';
    });
  }
  String _queue = '';
  bool _hasKey = false;
  String _status = '';
  List<({String toolkit, String status, String id})> _accounts = const [];

  @override
  void initState() {
    super.initState();
    Composio.instance.config().then((c) {
      if (!mounted) return;
      setState(() {
        _hasKey = c.key.isNotEmpty;
        _user.text = c.user;
      });
      if (c.key.isNotEmpty) _check();
    });
    _serpRefresh();
    _termuxRefresh();
  }

  Future<void> _check() async {
    setState(() => _status = 'Checking…');
    try {
      final list = await Composio.instance.accounts();
      final user = (await Composio.instance.config()).user;
      if (!mounted) return;
      setState(() {
        _accounts = list;
        if (user != 'default') _user.text = user; // HES may have found the right user id
        _status = list.isEmpty ? 'The key works, but no app is connected for user "${_user.text}" yet.' : 'Connected: ${list.where((a) => a.status == 'ACTIVE').length} active.';
      });
    } catch (err) {
      if (mounted) setState(() => _status = '$err'.replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _save() async {
    final k = _key.text.trim();
    if (k.isEmpty && !_hasKey) {
      setState(() => _status = 'Paste your Composio API key first.');
      return;
    }
    final hint = Composio.keyHint(k);
    if (hint != null) {
      setState(() => _status = hint);
      return;
    }
    if (Composio.userHint(_user.text) != null) _user.clear(); // a project id in the user field: let CHECK find the user id
    if (k.isNotEmpty) {
      await Composio.instance.save(key: k, user: _user.text);
    } else {
      final c = await Composio.instance.config();
      await Composio.instance.save(key: c.key, user: _user.text);
    }
    _key.clear();
    setState(() => _hasKey = true);
    await _check();
  }

  @override
  Widget build(BuildContext context) {
    return HesPage(
      title: 'Connected apps',
      subtitle: 'GMAIL · CALENDAR · DOCS · DRIVE · SHEETS · YOUTUBE · MORE',
      body: ListView(padding: const EdgeInsets.all(14), children: [
        Text(
            'HES calls your apps through Composio. Connect your own Google, YouTube or Instagram accounts in the Composio '
            'dashboard (composio.dev → Connected accounts), then paste the project API key here. It stays in this '
            'phone\'s secure storage. Then just ask: "what\'s on my calendar tomorrow", "email Dana the invoice", '
            '"add a row to my content sheet".',
            style: AssimilisBrand.label(10)),
        const SizedBox(height: 12),
        TextField(
          controller: _key,
          obscureText: true,
          decoration: InputDecoration(labelText: _hasKey ? 'Composio API key (saved; paste to replace)' : 'Composio API key'),
        ),
        TextField(controller: _user, decoration: const InputDecoration(labelText: 'Composio user id (the one your accounts are connected under)')),
        const SizedBox(height: 10),
        Row(children: [
          FilledButton(onPressed: _save, child: const Text('SAVE')),
          const SizedBox(width: 10),
          if (_hasKey) OutlinedButton(onPressed: _check, child: const Text('CHECK')),
        ]),
        if (_status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_status, style: AssimilisBrand.label(10, color: Hes.sysSoft))),
        if (_accounts.isNotEmpty) const SysHeader('Accounts'),
        for (final a in _accounts)
          ListTile(
            dense: true,
            leading: Icon(a.status == 'ACTIVE' ? Icons.link : Icons.link_off, color: a.status == 'ACTIVE' ? Hes.green : Hes.red),
            title: Text(a.toolkit.toUpperCase()),
            subtitle: Text(a.status, style: AssimilisBrand.label(9)),
          ),
        const SysHeader('Agent CLIs (Termux)'),
        Text(
            'Your own Claude Code or Gemini CLI, logged in inside Termux with your own plan, as the brain of PocketStrike, '
            'PrivateLM or PrivateAgent (Agents → BRAIN → CLI). They drive this phone through the phone toolkit; every '
            'action goes through Auto mode\'s "Call tools" switch and its log, and money or deleting still needs your tap.',
            style: AssimilisBrand.label(9)),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(_termux, key: const ValueKey('termux_status'), style: AssimilisBrand.label(10, color: Hes.sysSoft)),
        ),
        Wrap(spacing: 10, runSpacing: 6, children: [
          OutlinedButton(onPressed: () => TermuxCli.open().then((_) => _termuxRefresh()), child: const Text('OPEN TERMUX')),
          OutlinedButton(onPressed: () => TermuxCli.requestPermission().then((_) => _termuxRefresh()), child: const Text('ALLOW HES')),
          FilledButton(
            onPressed: () async {
              await PhoneToolkit.instance.start();
              PhoneToolkit.instance.openPairing();
              await Clipboard.setData(const ClipboardData(text: TermuxCli.setupCommand));
              await TermuxCli.open();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Setup command copied. Paste it in Termux within 2 minutes, then log in: run claude and gemini once.')));
              }
              await _termuxRefresh();
            },
            child: const Text('SET UP TERMUX'),
          ),
          OutlinedButton(onPressed: HesNative.openBatterySettings, child: const Text('BATTERY: UNRESTRICTED')),
        ]),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Phone toolkit', style: AssimilisBrand.label(11)),
          subtitle: Text('Lets agent CLIs on this phone use the HES navigator (127.0.0.1:${PhoneToolkit.port}).', style: AssimilisBrand.label(9)),
          value: PhoneToolkit.instance.running,
          onChanged: (v) async {
            v ? await PhoneToolkit.instance.start() : await PhoneToolkit.instance.stop();
            await _termuxRefresh();
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Also over Tailscale / Wi-Fi', style: AssimilisBrand.label(11)),
          subtitle: Text('For the laptop when ADB is not connected: only private and Tailscale addresses, with the token.', style: AssimilisBrand.label(9)),
          value: PhoneToolkit.instance.lan,
          onChanged: (v) async {
            await PhoneToolkit.instance.start(overLan: v);
            await _termuxRefresh();
          },
        ),
        Wrap(spacing: 10, runSpacing: 6, children: [
          OutlinedButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: await PhoneToolkit.instance.token()));
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Toolkit token copied: set it as HES_TOKEN on the laptop.')));
            },
            child: const Text('COPY TOKEN'),
          ),
          OutlinedButton(
            onPressed: () async {
              await PhoneToolkit.instance.rotateToken();
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('New token: pair Termux and the laptop again.')));
            },
            child: const Text('NEW TOKEN'),
          ),
        ]),
        const SysHeader('Search (SerpApi)'),
        Text(
            'Google, YouTube, Google News and Google Maps results for research, the morning brief and the agents. '
            'Every answer is cached for a day (news: 3 hours), so asking again costs nothing. Without a key HES uses '
            'free DuckDuckGo for plain web search.',
            style: AssimilisBrand.label(9)),
        TextField(controller: _serpKey, obscureText: true, decoration: InputDecoration(labelText: _serpHas ? 'SerpApi key (saved; paste to replace)' : 'SerpApi key')),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(_serpUsage, key: const ValueKey('serp_usage'), style: AssimilisBrand.label(10, color: Hes.sysSoft)),
        ),
        Wrap(spacing: 10, runSpacing: 6, children: [
          FilledButton(
            onPressed: () async {
              if (_serpKey.text.trim().isNotEmpty) await Serp.instance.saveKey(_serpKey.text);
              _serpKey.clear();
              await _serpRefresh(account: true);
            },
            child: const Text('SAVE + CHECK'),
          ),
          OutlinedButton(
            onPressed: () async {
              await Serp.instance.clearCache();
              await _serpRefresh();
            },
            child: const Text('CLEAR CACHE'),
          ),
        ]),
        const SysHeader('Post queue'),
        Text(
            'Upload finished videos and images to the Drive folder "${PostQueue.folderName}" and add a row to the Google '
            'Sheet "${PostQueue.sheetName}" in it (columns: ${PostQueue.headers.join(', ')}). The laptop posts first '
            'through the websites; the phone is the backup: it posts rows marked "failed: web", and ready rows the laptop '
            'has not posted within an hour. Whoever posts writes "posted" and the link, so nothing goes out twice.',
            style: AssimilisBrand.label(9)),
        TextField(
          controller: _sheet,
          decoration: const InputDecoration(labelText: 'Post queue Sheet link (optional: HES finds it by name)'),
          onSubmitted: (v) => PostQueue.setSheetId(v),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          value: HesController.to.postQueueAuto,
          onChanged: (v) => setState(() => HesController.to.postQueueAuto = v),
          title: const Text('Phone backup checks the queue every 15 min'),
          subtitle: Text('Posts still follow Auto mode → Post (off = it asks you first).', style: AssimilisBrand.label(9)),
        ),
        Row(children: [
          OutlinedButton(
            onPressed: () async {
              if (_sheet.text.trim().isNotEmpty) await PostQueue.setSheetId(_sheet.text);
              final s = await HesController.to.postQueueStatus();
              if (mounted) setState(() => _queue = s);
            },
            child: const Text('CHECK QUEUE'),
          ),
        ]),
        if (_queue.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_queue, style: AssimilisBrand.label(10, color: Hes.sysSoft))),
        const SizedBox(height: 14),
        Text(
            'Reading (calendar, inbox, files) runs at once. Sending, posting and other changes follow System → Auto mode. '
            'Deleting and anything with money always ask you on screen.',
            style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
      ]),
    );
  }
}
