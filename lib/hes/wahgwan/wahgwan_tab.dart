import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../ui/hes_ui.dart';
import 'laptop_link.dart';

String jmd(Object? v, [Object? currency]) {
  final n = (v is num ? v : num.tryParse('$v') ?? 0).round();
  final s = '${n.abs()}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
  return '${n < 0 ? '-' : ''}${currency == 'USD' ? 'US' : 'J'}\$$s';
}

String _clock(Object? at) {
  final t = DateTime.fromMillisecondsSinceEpoch((((at as num?) ?? 0) * 1000).round()), now = DateTime.now();
  final time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  return t.day == now.day && t.month == now.month ? time : '${t.day}/${t.month} $time';
}

String _line(Map<String, dynamic> m) {
  final b = '${m['body'] ?? ''}'.trim(), kind = '${m['mkind'] ?? m['kind'] ?? 'text'}';
  return b.isNotEmpty ? b : kind == 'text' ? '' : '[$kind]';
}

/// WAHGWAN: clients, chats, money and what waits for a yes. The work happens on the laptop; this is its other screen.
class WahgwanTab extends StatefulWidget {
  final bool active;
  const WahgwanTab({super.key, this.active = true});
  @override
  State<WahgwanTab> createState() => _WahgwanTabState();
}

class _WahgwanTabState extends State<WahgwanTab> with WidgetsBindingObserver {
  final link = LaptopLink.instance;
  final _quick = TextEditingController();
  Timer? _tick;
  bool? _paired;
  bool _busy = false;
  String _space = '', _problem = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _begin();
  }

  Future<void> _begin() async {
    final p = await link.paired;
    if (!mounted) return;
    setState(() => _paired = p);
    _watch();
  }

  @override
  void didUpdateWidget(covariant WahgwanTab old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _watch();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) => s == AppLifecycleState.resumed ? _watch() : _tick?.cancel();

  void _watch() {
    _tick?.cancel();
    if (!widget.active || _paired != true) return;
    unawaited(_refresh());
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
  }

  Future<void> _refresh() async {
    try {
      await link.refresh();
      _problem = '';
    } catch (e) {
      _problem = '$e';
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _quick.dispose();
    super.dispose();
  }

  Future<void> _do(Future<String?> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final said = await work();
      if (said != null) Hes.toast(said);
    } catch (e) {
      Hes.toast('$e'.replaceFirst('FormatException: ', ''));
    }
    if (mounted) setState(() => _busy = false);
    await _refresh();
  }

  Future<void> _pair(String? code) async {
    if (code == null || code.trim().isEmpty) return;
    await _do(() async {
      await link.pair(code);
      _paired = true;
      return 'Linked to ${link.computer}.';
    });
    _watch();
  }

  Future<void> _paste() async {
    final c = TextEditingController();
    final ok = await Get.dialog<bool>(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: const Text('Paste the code'),
        content: TextField(controller: c, maxLines: 4, minLines: 3, style: AssimilisBrand.label(10), decoration: const InputDecoration(hintText: 'wahgwan:{…}')),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('LINK')),
        ],
      ),
    ));
    if (ok == true) await _pair(c.text);
  }

  Future<void> _answer(Map<String, dynamic> a, bool yes, String? words) => _do(() async {
        final r = await link.run('decide', {'id': a['id'], 'yes': yes, if (words != null) 'body': words});
        if (!yes) return 'Turned down.';
        final open = r is Map ? r['link'] : null;
        if (open is String && open.isNotEmpty) {
          await launchUrl(Uri.parse(open), mode: LaunchMode.externalApplication);
          return 'Opening it with the words typed. You press send.';
        }
        return a['kind'] == 'send' ? 'Sent.' : 'Done.';
      });

  @override
  Widget build(BuildContext context) {
    if (_paired == null) return const SizedBox.shrink();
    if (_paired == false) return _unpaired();
    return Obx(() {
      final h = link.home.value, spaces = LaptopLink.maps(h?['spaces']);
      final s = spaces.where((x) => x['id'] == _space).firstOrNull ?? spaces.where((x) => x['kind'] == 'business').firstOrNull ?? spaces.firstOrNull;
      final cards = LaptopLink.cards(h), names = {for (final x in spaces) x['id']: x['name']};
      final safe = s?['safe'];
      return RefreshIndicator(
        color: Hes.sys,
        onRefresh: _refresh,
        child: ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 24), children: [
          Row(children: [
            Icon(Icons.laptop, size: 16, color: link.away.value ? AssimilisBrand.muted : Hes.green),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                h == null
                    ? (link.away.value ? 'Laptop is off' : 'Connecting')
                    : link.away.value
                        ? 'Laptop is off. This is from ${_clock(h['at'])}'
                        : link.computer,
                style: AssimilisBrand.label(10),
              ),
            ),
            IconButton(tooltip: 'Unlink this laptop', onPressed: _unlink, icon: const Icon(Icons.link_off, size: 18, color: AssimilisBrand.muted)),
          ]),
          if (_problem.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_problem, style: AssimilisBrand.body(13, color: Hes.red))),
          FilledButton.icon(
            onPressed: () => Get.to(() => const WahgwanPage())?.then((_) => _refresh()),
            icon: const Icon(Icons.open_in_full, size: 16),
            label: const Text('OPEN ALL OF WAHGWAN'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Get.to(() => const WahgwanPage(title: 'Learn', page: 'learn/')),
            icon: const Icon(Icons.school_outlined, size: 18),
            label: const Text('LEARN: BOOKS, QUESTIONS, PAST PAPERS'),
          ),
          if (cards.isNotEmpty) SysHeader('Waiting for your yes (${cards.length})', color: Hes.gold),
          for (final a in cards)
            _Card(key: ValueKey(a['id']), a: a, space: spaces.length > 1 ? '${names[a['space']] ?? ''}' : '', busy: _busy || link.away.value, onAnswer: (yes, words) => _answer(a, yes, words)),
          if (spaces.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                for (final x in spaces)
                  ChoiceChip(
                    label: Text('${x['name']}'),
                    selected: x['id'] == s?['id'],
                    onSelected: (_) => setState(() => _space = '${x['id']}'),
                    selectedColor: Hes.sys.withValues(alpha: 0.35),
                    backgroundColor: AssimilisBrand.panel,
                    labelStyle: AssimilisBrand.body(13),
                    side: const BorderSide(color: AssimilisBrand.line),
                  ),
              ]),
            ),
          if (s != null) ...[
            const SysHeader('Money'),
            SysPanel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: _figure('Owed to you', jmd(s['owed']))),
                  Expanded(child: _figure('Safe to spend today', safe is Map ? jmd(safe['day']) : 'Add income first')),
                ]),
                const SizedBox(height: 12),
                TextField(
                  controller: _quick,
                  style: AssimilisBrand.body(14),
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    hintText: 'lunch 1200, or paid 15000 by Marcia',
                    suffixIcon: IconButton(tooltip: 'Add it', onPressed: _busy ? null : () => _add(s), icon: const Icon(Icons.add, color: Hes.sysSoft)),
                  ),
                  onSubmitted: (_) => _add(s),
                ),
              ]),
            ),
            if (LaptopLink.maps(s['chats']).isNotEmpty) const SysHeader('Chats'),
            for (final c in LaptopLink.maps(s['chats']))
              _row('${c['name']}', '${c['out'] == 1 ? 'You: ' : ''}${_line(c)}', _clock(c['at']),
                  dot: ((c['unread'] as num?) ?? 0) > 0, onTap: () => Get.to(() => ChatPage(space: '${s['id']}', person: '${c['id']}', name: '${c['name']}'))?.then((_) => _refresh())),
            if (_today(s).isNotEmpty) const SysHeader('Coming up'),
            for (final d in _today(s)) _row(d.$1, d.$2, d.$3),
          ],
        ]),
      );
    });
  }

  static List<(String, String, String)> _today(Map<String, dynamic> s) => [
        for (final a in LaptopLink.maps(s['alerts'])) ('${a['what']}', '${a['detail'] ?? ''}', ''),
        for (final c in LaptopLink.maps(s['contact'])) ('Contact ${c['name']}', '${c['what'] ?? ''}', c['late'] == true ? 'late' : 'today'),
        for (final d in LaptopLink.maps(s['duties'])) ('${d['what']}', '${d['place'] ?? ''}', '${d['due'] ?? ''}'),
        for (final b in LaptopLink.maps(s['bills'])) ('${b['name']}', jmd(b['amount'], b['currency']), '${b['due'] ?? ''}'),
      ];

  Future<void> _add(Map<String, dynamic> s) async {
    final t = _quick.text.trim();
    if (t.isEmpty) return;
    await _do(() async {
      final r = await link.run('add', {'space': s['id'], 'text': t});
      _quick.clear();
      return r is Map ? '${r['direction'] == 'in' ? 'In' : 'Out'}: ${jmd(r['amount'], r['currency'])}' : 'Added.';
    });
  }

  Future<void> _unlink() async {
    final ok = await Get.dialog<bool>(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: const Text('Unlink this laptop?'),
        content: const Text('The phone forgets it. Nothing on the laptop is deleted.'),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('UNLINK')),
        ],
      ),
    ));
    if (ok != true) return;
    await link.forget();
    _tick?.cancel();
    if (mounted) setState(() => _paired = false);
  }

  Widget _figure(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
        const SizedBox(height: 2),
        Text(value, style: AssimilisBrand.body(19, w: FontWeight.w700)),
      ]);

  Widget _row(String title, String sub, String end, {bool dot = false, VoidCallback? onTap}) => InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AssimilisBrand.line, width: 0.6))),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(14.5, w: dot ? FontWeight.w700 : FontWeight.w600)),
                if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(12.5, color: AssimilisBrand.muted)),
              ]),
            ),
            const SizedBox(width: 10),
            Text(end, style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
            if (dot) Container(width: 9, height: 9, margin: const EdgeInsets.only(left: 8), decoration: const BoxDecoration(shape: BoxShape.circle, color: Hes.sys)),
          ]),
        ),
      );

  Widget _unpaired() => ListView(padding: const EdgeInsets.fromLTRB(18, 30, 18, 24), children: [
        const Icon(Icons.laptop, size: 46, color: Hes.sysSoft),
        const SizedBox(height: 16),
        Text('Link your laptop', textAlign: TextAlign.center, style: AssimilisBrand.display(17)),
        const SizedBox(height: 10),
        Text('Your clients, chats, money and posts live in HES on your laptop. Link it once to see them here and answer what waits for your yes.',
            textAlign: TextAlign.center, style: AssimilisBrand.body(14, color: AssimilisBrand.muted)),
        const SizedBox(height: 22),
        SysPanel(
          child: Text('1. On the laptop open HES, then Wahgwan.\n2. Press Settings, then Your phone, then Pair a phone.\n3. Scan the code it shows.', style: AssimilisBrand.body(14).copyWith(height: 1.7)),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : () async => _pair(await Get.to<String>(() => const _Scan())),
          icon: const Icon(Icons.qr_code_scanner, size: 18),
          label: Text(_busy ? 'LINKING' : 'SCAN THE CODE'),
        ),
        const SizedBox(height: 6),
        TextButton(onPressed: _busy ? null : _paste, child: const Text('Paste the code instead')),
      ]);
}

/// Something HES wants to do. Nothing leaves until the player presses it.
class _Card extends StatefulWidget {
  final Map<String, dynamic> a;
  final String space;
  final bool busy;
  final void Function(bool yes, String? words) onAnswer;
  const _Card({super.key, required this.a, required this.space, required this.busy, required this.onAnswer});
  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> {
  late final _words = TextEditingController(text: '${widget.a['body'] ?? ''}');
  bool get _message => widget.a['kind'] == 'send';

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.a, note = '${a['result'] ?? ''}';
    final yes = switch ('${a['kind']}') {
      'post' => 'YES, POST IT',
      'article' => 'YES, PUBLISH IT',
      'send' => a['direct'] == true ? 'SEND IT' : 'OPEN AND SEND',
      _ => 'YES',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SysPanel(
        accent: Hes.gold,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${a['title']}', style: AssimilisBrand.body(15, w: FontWeight.w700)),
          if (widget.space.isNotEmpty) Text(widget.space, style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
          const SizedBox(height: 8),
          if (_message)
            TextField(controller: _words, minLines: 2, maxLines: 8, style: AssimilisBrand.body(14), decoration: const InputDecoration(isDense: true))
          else if ('${a['body'] ?? ''}'.isNotEmpty)
            Text('${a['body']}', style: AssimilisBrand.body(14)),
          if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(note, style: AssimilisBrand.body(13, color: Hes.red))),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: FilledButton(onPressed: widget.busy ? null : () => widget.onAnswer(true, _message ? _words.text : null), child: Text(yes))),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: widget.busy ? null : () => widget.onAnswer(false, null), child: const Text('NO')),
          ]),
        ]),
      ),
    );
  }
}

/// One conversation. What you send here leaves from the business number on the laptop.
class ChatPage extends StatefulWidget {
  final String space, person, name;
  const ChatPage({super.key, required this.space, required this.person, required this.name});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _text = TextEditingController();
  List<Map<String, dynamic>> _messages = const [];
  String _problem = '';
  bool _busy = false, _loading = true;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 8), (_) => _load());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await LaptopLink.instance.run('chat', {'space': widget.space, 'contact': widget.person});
      _messages = LaptopLink.maps(r is Map ? r['messages'] : null);
      _problem = '';
    } catch (e) {
      _problem = '$e';
    }
    _loading = false;
    if (mounted) setState(() {});
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await LaptopLink.instance.run('say', {'space': widget.space, 'contact': widget.person, 'body': t});
      _text.clear();
    } catch (e) {
      Hes.toast('$e');
    }
    _busy = false;
    await _load();
  }

  @override
  Widget build(BuildContext context) => HesPage(
        title: widget.name,
        body: Column(children: [
          if (_problem.isNotEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(_problem, style: AssimilisBrand.body(13, color: Hes.red))),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(reverse: true, padding: const EdgeInsets.all(14), children: [
                    for (final m in _messages.reversed)
                      Align(
                        alignment: m['out'] == 1 ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(color: m['out'] == 1 ? const Color(0xFF3B2468) : AssimilisBrand.raised, borderRadius: BorderRadius.circular(10)),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text(_line(m), style: AssimilisBrand.body(14)),
                            Text('${_clock(m['at'])}${m['status'] == 'failed' ? '  not sent' : ''}',
                                style: AssimilisBrand.body(10.5, color: m['status'] == 'failed' ? Hes.red : AssimilisBrand.muted)),
                          ]),
                        ),
                      ),
                  ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 6, 10),
            child: Row(children: [
              Expanded(child: TextField(controller: _text, minLines: 1, maxLines: 5, style: AssimilisBrand.body(14), decoration: const InputDecoration(hintText: 'Message', isDense: true))),
              IconButton(tooltip: 'Send', onPressed: _busy ? null : _send, icon: const Icon(Icons.send, color: Hes.sysSoft)),
            ]),
          ),
        ]),
      );
}

/// A whole page of the laptop's HES: all of Wahgwan, or Learn.
class WahgwanPage extends StatefulWidget {
  final String title, page;
  const WahgwanPage({super.key, this.title = 'Wahgwan', this.page = 'wg/'});
  @override
  State<WahgwanPage> createState() => _WahgwanPageState();
}

class _WahgwanPageState extends State<WahgwanPage> {
  LaptopPages? _pages;
  WebViewController? _web;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    final pages = await LaptopPages.open();
    if (!mounted) return unawaited(pages.close());
    final c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Hes.bg)
      ..setNavigationDelegate(NavigationDelegate(onNavigationRequest: (r) {
        if (r.url.startsWith('${pages.origin}/') || r.url.startsWith('about:') || r.url.startsWith('blob:')) return NavigationDecision.navigate;
        final u = Uri.tryParse(r.url);
        if (u != null && const {'https', 'http', 'mailto', 'tel'}.contains(u.scheme)) unawaited(launchUrl(u, mode: LaunchMode.externalApplication));
        return NavigationDecision.prevent;
      }))
      ..loadRequest(Uri.parse(pages.at(widget.page)));
    final p = c.platform;
    if (p is AndroidWebViewController) {
      await p.setOnShowFileSelector((_) async {
        final got = await FilePicker.pickFiles(type: FileType.any);
        return [for (final f in got) if (f.path != null) Uri.file(f.path!).toString()];
      });
    }
    if (mounted) {
      setState(() {
        _pages = pages;
        _web = c;
      });
    } else {
      unawaited(pages.close());
    }
  }

  @override
  void dispose() {
    unawaited(_pages?.close() ?? Future<void>.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HesPage(
        title: widget.title,
        actions: [IconButton(tooltip: 'Reload', onPressed: () => _web?.reload(), icon: const Icon(Icons.refresh, size: 20))],
        body: _web == null ? const Center(child: CircularProgressIndicator()) : WebViewWidget(controller: _web!),
      );
}

class _Scan extends StatefulWidget {
  const _Scan();
  @override
  State<_Scan> createState() => _ScanState();
}

class _ScanState extends State<_Scan> {
  final _camera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HesPage(
        title: 'Scan the code',
        body: MobileScanner(
          controller: _camera,
          onDetect: (c) {
            final v = c.barcodes.map((b) => b.rawValue ?? '').where((v) => v.startsWith('wahgwan:')).firstOrNull;
            if (_done || v == null) return;
            _done = true;
            Get.back(result: v);
          },
        ),
      );
}
