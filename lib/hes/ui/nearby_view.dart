import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';

import '../devices/nearby.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'hes_ui.dart';

/// SHARE: this phone and another HES next to it, over Bluetooth or the same Wi-Fi.
class NearbyView extends StatefulWidget {
  final bool receive;
  final String kind;
  final Map<String, dynamic>? addon;
  const NearbyView({super.key, this.receive = false, this.kind = 'file', this.addon});
  @override
  State<NearbyView> createState() => _NearbyViewState();
}

enum _At { start, looking, waiting, code, offer, moving, end }

class _NearbyViewState extends State<NearbyView> {
  HesController get hes => HesController.to;
  late String kind = widget.kind;
  late Map<String, dynamic>? addon = widget.addon;
  List<File> picked = const [];
  final near = <String, ({String name, bool paired})>{};
  _At at = _At.start;
  bool sending = false, visible = false;
  String code = '', offer = '', said = '';
  int part = 0;
  StreamSubscription<Map<String, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = HesNative.shareEvents.listen(_event);
    if (widget.receive) unawaited(_receive());
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    unawaited(HesNative.shareStop());
    super.dispose();
  }

  Future<void> _event(Map<String, dynamic> x) async {
    final t = '${x['text'] ?? ''}';
    switch (x['event']) {
      case 'near':
        near['${x['at']}'] = (name: '${x['name']}', paired: x['paired'] == true);
      case 'code':
        code = t;
        at = _At.code;
      case 'offer':
        offer = t;
        at = _At.offer;
      case 'progress':
        part = int.tryParse(t) ?? 0;
        at = _At.moving;
      case 'done':
        said = 'They have it.';
        at = _At.end;
      case 'got':
        said = await hes.shareTake('${x['text']}', [for (final f in (x['files'] as List? ?? const [])) '$f']);
        at = _At.end;
      case 'error':
        said = t;
        at = _At.end;
    }
    if (mounted) setState(() {});
  }

  Future<void> _allow() async {
    if (!Platform.isAndroid) return;
    await [Permission.bluetoothConnect, Permission.bluetoothScan, Permission.bluetoothAdvertise, Permission.nearbyWifiDevices].request();
  }

  Future<void> _receive() async {
    await _allow();
    final r = await HesNative.shareReceive(hes.state.profile.name);
    if (!mounted) return;
    setState(() {
      sending = false;
      at = r['ok'] == true ? _At.waiting : _At.end;
      said = '${r['error'] ?? ''}';
      if (r['ok'] == true) code = '${r['name']}';
    });
  }

  Future<void> _look() async {
    if (kind == 'file' && picked.isEmpty) {
      final r = await FilePicker.pickFiles(type: FileType.any, allowMultiple: true);
      picked = [for (final f in r) if (f.path != null) File(f.path!)];
      if (picked.isEmpty) return;
    }
    if (kind == 'card' && '${(hes.state.ext['myCard'] as Map?)?['name'] ?? ''}'.isEmpty && !await _editCard()) return;
    if (kind == 'addon' && addon == null) {
      Hes.toast('Pick the add-on first.');
      return;
    }
    await _allow();
    setState(() {
      near.clear();
      sending = true;
      at = _At.looking;
    });
    await HesNative.shareScan();
  }

  Future<void> _sendTo(String to) async {
    final f = await hes.shareFiles(kind, addon: addon, picked: picked);
    if (f == null) return Hes.toast(kind == 'quests' ? 'You have no open quests to share.' : 'There is nothing to send.');
    setState(() => at = _At.waiting);
    await HesNative.shareSend(to, Nearby.manifest(kind, hes.state.profile.name, f.title, [for (final x in f.files) (name: x.path.split('/').last, size: x.lengthSync())]), [for (final x in f.files) x.path]);
  }

  /// To a phone without HES: Android's own sharing (Quick Share, Bluetooth, WhatsApp).
  Future<void> _other() async {
    if (kind == 'file' && picked.isEmpty) return _look();
    if (kind == 'card' && '${(hes.state.ext['myCard'] as Map?)?['name'] ?? ''}'.isEmpty && !await _editCard()) return;
    final f = await hes.shareFiles(kind, addon: addon, picked: picked);
    if (f == null) return Hes.toast('Pick what to share first.');
    await SharePlus.instance.share(ShareParams(files: [for (final x in f.files) XFile(x.path)], subject: f.title));
  }

  Future<bool> _editCard() async {
    final c = (hes.state.ext['myCard'] as Map?) ?? {'name': hes.state.profile.name}, f = {for (final k in const ['name', 'phone', 'email', 'about']) k: TextEditingController(text: '${c[k] ?? ''}')};
    final ok = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: Text('My card', style: AssimilisBrand.body(16, w: FontWeight.w700)),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final k in f.entries) TextField(controller: k.value, decoration: InputDecoration(labelText: const {'name': 'Name', 'phone': 'Phone', 'email': 'Email', 'about': 'A line about you'}[k.key]))])),
        actions: [TextButton(onPressed: () => Navigator.pop(x), child: const Text('CANCEL')), FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('KEEP'))],
      ),
    );
    if (ok != true || f['name']!.text.trim().isEmpty) return false;
    hes.state.ext['myCard'] = {for (final k in f.entries) if (k.value.text.trim().isNotEmpty) k.key: k.value.text.trim()};
    hes.changed();
    if (mounted) setState(() {});
    return true;
  }

  void _again() {
    unawaited(HesNative.shareStop());
    setState(() {
      at = _At.start;
      code = said = offer = '';
      part = 0;
      picked = const [];
    });
  }

  Widget _text(String t, {double size = 14, Color color = AssimilisBrand.text}) => Text(t, style: AssimilisBrand.body(size, color: color));

  List<Widget> _start() => [
        const SysHeader('Send'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final k in Nearby.kinds.entries)
            ChoiceChip(
              label: Text(k.value, style: AssimilisBrand.body(13)),
              selected: kind == k.key,
              onSelected: (_) => setState(() {
                kind = k.key;
                picked = const [];
              }),
            ),
        ]),
        const SizedBox(height: 10),
        if (kind == 'addon')
          hes.state.addons.isEmpty
              ? _text('You have no add-ons yet.')
              : DropdownButton<String>(
                  isExpanded: true,
                  hint: const Text('Which add-on?'),
                  value: addon?['id'] as String?,
                  items: [for (final a in hes.state.addons) DropdownMenuItem(value: '${a['id']}', child: Text('${a['name']}', overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => addon = hes.state.addons.firstWhere((a) => a['id'] == v)),
                ),
        if (kind == 'card') Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _editCard, child: const Text('EDIT MY CARD'))),
        Wrap(spacing: 8, runSpacing: 4, children: [
          FilledButton.icon(onPressed: _look, icon: const Icon(Icons.radar, size: 18), label: const Text('FIND THEIR PHONE')),
          OutlinedButton(onPressed: _other, child: const Text('NO HES ON THEIRS')),
        ]),
        const SysHeader('Receive', color: Hes.green),
        FilledButton.icon(onPressed: _receive, icon: const Icon(Icons.download_outlined, size: 18), label: const Text('RECEIVE')),
        const SizedBox(height: 14),
        _text('It goes straight from phone to phone, without internet, and only you two can read it. Passwords, places, photos of your body and private memories cannot be sent from here.', size: 12.5, color: AssimilisBrand.muted),
      ];

  List<Widget> _now() => switch (at) {
        _At.start => _start(),
        _At.looking => [
            const LinearProgressIndicator(),
            const SizedBox(height: 14),
            _text('On the other phone: HES, Share, RECEIVE. Then tap it here.'),
            const SizedBox(height: 10),
            for (final n in near.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SysPanel(
                  onTap: () => _sendTo(n.key),
                  child: Row(children: [Icon(n.key.startsWith('ip:') ? Icons.wifi : Icons.bluetooth, color: Hes.sysSoft), const SizedBox(width: 12), Expanded(child: _text(n.value.name)), if (n.value.paired) _text('paired', size: 12, color: AssimilisBrand.muted)]),
                ),
              ),
          ],
        _At.waiting => [
            const LinearProgressIndicator(),
            const SizedBox(height: 14),
            _text(sending ? 'Connecting…' : 'I am open for one phone. On theirs: HES, Share, FIND THEIR PHONE, then pick "$code".'),
            if (!sending) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: visible
                      ? null
                      : () async {
                          final ok = await HesNative.shareVisible();
                          if (mounted) setState(() => visible = ok);
                        },
                  child: const Text('THEY CANNOT SEE ME'),
                ),
              ),
            ],
          ],
        _At.code => [
            _text(sending ? 'Is this the same number on their phone?' : 'Tell them if this is the same number on their phone.'),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(child: FittedBox(child: Text('${code.substring(0, 3)} ${code.substring(3)}', style: AssimilisBrand.display(44, color: Hes.sysSoft)))),
            ),
            if (sending)
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: () => HesNative.shareReply(false), child: const Text('NO, STOP'))),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      HesNative.shareReply(true);
                      setState(() => at = _At.waiting);
                    },
                    child: const Text('SAME, SEND'),
                  ),
                ),
              ])
            else
              _text('Not the same? Press back: nothing has been sent.', size: 12.5, color: AssimilisBrand.muted),
          ],
        _At.offer => _offer(),
        _At.moving => [LinearProgressIndicator(value: part / 100), const SizedBox(height: 14), _text(sending ? 'Sending… $part%' : 'Coming in… $part%')],
        _At.end => [_text(said), const SizedBox(height: 14), FilledButton(onPressed: _again, child: const Text('OK'))],
      };

  List<Widget> _offer() {
    final m = Nearby.read(offer);
    return [
      _text(m == null ? 'Their HES sent something I do not know. Update both.' : '${m.from.isEmpty ? 'They' : m.from} want${m.from.isEmpty ? '' : 's'} to give you:'),
      const SizedBox(height: 10),
      if (m != null)
        SysPanel(
          title: Nearby.kinds[m.kind],
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _text(m.title),
            for (final f in m.files.take(12)) _text('${f.name} · ${Nearby.size(f.size)}', size: 12.5, color: AssimilisBrand.muted),
            if (m.files.length > 12) _text('and ${m.files.length - 12} more', size: 12.5, color: AssimilisBrand.muted),
            if (m.kind == 'addon') _text('An add-on asks you before it uses anything on your phone.', size: 12.5, color: AssimilisBrand.muted),
            if (m.kind == 'hes') _text('Only install it when you know this person.', size: 12.5, color: Hes.gold),
          ]),
        ),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton(onPressed: () => HesNative.shareReply(false), child: const Text('NO'))),
        if (m != null) ...[const SizedBox(width: 10), Expanded(child: FilledButton(onPressed: () => HesNative.shareReply(true), child: const Text('TAKE IT')))],
      ]),
    ];
  }

  @override
  Widget build(BuildContext context) => HesPage(
        title: 'Share',
        subtitle: 'Phone to phone, over Bluetooth or Wi-Fi',
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: _now()),
      );
}
