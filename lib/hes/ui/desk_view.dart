import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../brain/actions.dart';
import '../engine/desk.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'hes_ui.dart';

/// DESK: clients with their next step, and content ideas with how they did.
class DeskView extends StatefulWidget {
  const DeskView({super.key});
  @override
  State<DeskView> createState() => _DeskViewState();
}

class _DeskViewState extends State<DeskView> {
  HesController get hes => HesController.to;
  bool busy = false;
  String said = '';

  Future<void> _do(String type, Map<String, dynamic> a) async {
    if (busy) return;
    setState(() => busy = true);
    final r = await hes.run(BrainAction(type, a), player: 'button').catchError((Object e) => '$e');
    if (mounted) {
      setState(() {
        busy = false;
        said = r ?? '';
      });
    }
  }

  Future<Map<String, String>?> _form(String title, Map<String, (String, String)> fields, {String? drop}) {
    final c = {for (final f in fields.entries) f.key: TextEditingController(text: f.value.$2)};
    return Get.dialog<Map<String, String>>(AlertDialog(
      title: Text(title, style: AssimilisBrand.body(16, w: FontWeight.w700)),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final f in fields.entries) TextField(controller: c[f.key], minLines: 1, maxLines: 4, decoration: InputDecoration(labelText: f.value.$1))])),
      actions: [
        if (drop != null) TextButton(onPressed: () => Get.back(result: {'drop': 'yes'}), child: Text(drop)),
        TextButton(onPressed: Get.back, child: const Text('CANCEL')),
        FilledButton(onPressed: () => Get.back(result: {for (final x in c.entries) if (x.value.text.trim().isNotEmpty) x.key: x.value.text.trim()}), child: const Text('KEEP')),
      ],
    ));
  }

  Future<void> _client([Map<String, dynamic>? c]) async {
    final v = await _form(c == null ? 'A client' : '${c['name']}', {
      if (c == null) 'name': ('Name', ''),
      'what': ('What they need', '${c?['what'] ?? ''}'),
      'price': ('Price', '${c?['price'] ?? ''}'),
      'next': ('Next step', '${c?['next'] ?? ''}'),
      'note': ('A note', ''),
    }, drop: c == null ? null : 'REMOVE');
    if (v == null) return;
    if (v['drop'] != null) return _do('client', {'do': 'remove', 'name': c!['id']});
    if (c == null && v['name'] == null) return;
    DateTime? by;
    if (v['next'] != null && mounted) {
      by = await showDatePicker(context: context, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 730)), initialDate: DateTime.now().add(const Duration(days: 1)), helpText: 'When is that due?');
    }
    await _do('client', {...v, 'name': v['name'] ?? c!['name'], if (by != null) 'by': by.add(const Duration(hours: 9)).toIso8601String()});
  }

  Future<void> _idea(Map<String, dynamic> x) async {
    final v = await _form('${x['title']}', {'views': ('Views, when it is posted', '${x['views'] ?? ''}'), 'hook': ('Hook', '${x['hook'] ?? ''}')}, drop: 'REMOVE');
    if (v == null) return;
    await _do('idea', v['drop'] != null ? {'do': 'remove', 'title': x['id']} : {...v, 'title': x['title']});
  }

  Widget _stages(Map<String, dynamic> x, List<String> all, void Function(String) go) => PopupMenuButton<String>(
        tooltip: 'Change',
        onSelected: go,
        itemBuilder: (_) => [for (final s in all) PopupMenuItem(value: s, child: Text(s))],
        child: Padding(padding: const EdgeInsets.all(8), child: Text('${x['stage']}'.toUpperCase(), style: AssimilisBrand.label(10, color: Hes.sysSoft))),
      );

  Widget _empty(String t) => Text(t, style: AssimilisBrand.body(13, color: AssimilisBrand.muted));
  Widget _card(Widget child, {Color accent = Hes.sys, VoidCallback? onTap}) => Padding(padding: const EdgeInsets.only(bottom: 8), child: SysPanel(accent: accent, onTap: onTap, child: child));

  Widget _clients() {
    final now = DateTime.now().millisecondsSinceEpoch, due = {for (final d in hes.desk.due(now)) d.c['id']: d.why}, l = hes.desk.clients.reversed.toList()..sort((a, b) => (due.containsKey(b['id']) ? 1 : 0) - (due.containsKey(a['id']) ? 1 : 0));
    return _list([
      Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: _client, child: const Text('ADD A CLIENT'))),
      if (l.isEmpty) _empty('Who asked you for work? I keep what they need, the price and the next step, and tell you when it is time.'),
      for (final c in l)
        _card(
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${c['name']}', style: AssimilisBrand.body(14.5, w: FontWeight.w600)),
                if (c['what'] != null || c['price'] != null) Text([?c['what'], ?c['price']].join(' · '), style: AssimilisBrand.body(12.5, color: AssimilisBrand.muted)),
                if (due[c['id']] != null) Text('Now: ${due[c['id']]}', style: AssimilisBrand.body(13, color: Hes.gold)) else if (c['next'] != null) Text('Next: ${c['next']}', style: AssimilisBrand.body(13)),
              ]),
            ),
            _stages(c, Desk.stages, (s) => _do('client', {'name': c['name'], 'stage': s})),
          ]),
          accent: due.containsKey(c['id']) ? Hes.gold : Hes.sys,
          onTap: () => _client(c),
        ),
    ]);
  }

  Widget _ideas() {
    final l = hes.desk.ideas.where((x) => x['stage'] != 'dropped').toList().reversed;
    return _list([
      Wrap(spacing: 8, children: [
        FilledButton(onPressed: busy ? null : () => _do('idea', {'do': 'find'}), child: const Text('FIND IDEAS')),
        OutlinedButton(
          onPressed: () async {
            final v = await _form('An idea', {'title': ('The idea', ''), 'hook': ('Hook', '')});
            if (v?['title'] != null) await _do('idea', v!);
          },
          child: const Text('MY OWN'),
        ),
        TextButton(onPressed: () => _do('idea', {'do': 'lessons'}), child: const Text('WHAT WORKS')),
      ]),
      if (l.isEmpty) _empty('I look at what is moving this week and at your own results, and give you five ideas with the first sentence written.'),
      for (final x in l)
        _card(
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text('${x['title']}', style: AssimilisBrand.body(14.5, w: FontWeight.w600))), _stages(x, Desk.ideaStages, (s) => _do('idea', {'title': x['title'], 'stage': s}))]),
            if (x['hook'] != null) Text('"${x['hook']}"', style: AssimilisBrand.body(13)),
            if (x['views'] != null) Text('${x['views']} views', style: AssimilisBrand.body(12.5, color: Hes.green)),
            Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: busy ? null : () => x['script'] == null ? _do('idea', {'do': 'script', 'title': x['id']}) : setState(() => said = '${x['script']}'), child: Text(x['script'] == null ? 'WRITE THE SCRIPT' : 'SCRIPT'))),
          ]),
          onTap: () => _idea(x),
        ),
    ]);
  }

  Widget _list(List<Widget> c) => ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
        if (busy) const LinearProgressIndicator(),
        if (said.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: SysPanel(child: SelectableText(said, style: AssimilisBrand.body(13.5)))),
        for (final x in c) ...[x, const SizedBox(height: 6)],
      ]);

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: HesPage(
          title: 'Desk',
          subtitle: 'Clients and content',
          body: Column(children: [
            const TabBar(tabs: [Tab(text: 'CLIENTS'), Tab(text: 'CONTENT')]),
            Expanded(child: TabBarView(children: [_clients(), _ideas()])),
          ]),
        ),
      );
}

/// UNWANTED CALLS.
class CallsView extends StatefulWidget {
  const CallsView({super.key});
  @override
  State<CallsView> createState() => _CallsViewState();
}

class _CallsViewState extends State<CallsView> {
  HesController get hes => HesController.to;
  List<Map<String, dynamic>> log = const [];
  String said = '';

  @override
  void initState() {
    super.initState();
    HesNative.callLogBlocked().then((l) => mounted ? setState(() => log = l) : null).catchError((_) {});
  }

  Future<void> _set(Map<String, dynamic> by) async {
    final r = await hes.setCalls(by);
    if (mounted) setState(() => said = r);
  }

  @override
  Widget build(BuildContext context) {
    final r = hes.callRules, numbers = [for (final n in r['numbers'] as List) '$n'];
    return HesPage(
      title: 'Unwanted calls',
      subtitle: 'Your contacts always ring',
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: Text('Look at calls for me', style: AssimilisBrand.body(14.5)), value: r['on'] == true, onChanged: (v) => _set({'on': v})),
        if (said.isNotEmpty) Text(said, style: AssimilisBrand.body(13, color: Hes.sysSoft)),
        if (r['on'] == true) ...[
          SwitchListTile(contentPadding: EdgeInsets.zero, title: Text('Block hidden numbers', style: AssimilisBrand.body(14)), value: r['hidden'] == true, onChanged: (v) => _set({'hidden': v})),
          Text('Numbers I do not know', style: AssimilisBrand.body(14)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            style: SegmentedButton.styleFrom(selectedBackgroundColor: Hes.sys.withValues(alpha: .35), selectedForegroundColor: AssimilisBrand.text, foregroundColor: AssimilisBrand.text),
            segments: const [ButtonSegment(value: 'ring', label: Text('Ring')), ButtonSegment(value: 'silent', label: Text('No sound')), ButtonSegment(value: 'block', label: Text('Block'))],
            selected: {'${r['unknown']}'},
            onSelectionChanged: (v) => _set({'unknown': v.first}),
          ),
          const SizedBox(height: 8),
          Text('A number that calls twice in five minutes rings: it may be urgent. A hospital, school or delivery can be a number you do not know, so "No sound" is safer than "Block".', style: AssimilisBrand.body(12.5, color: AssimilisBrand.muted)),
          if (numbers.isNotEmpty) const SysHeader('Always blocked', color: Hes.red),
          for (final n in numbers) Row(children: [Expanded(child: Text(n, style: AssimilisBrand.body(14))), TextButton(onPressed: () => _set({'numbers': [...numbers]..remove(n)}), child: const Text('LET THROUGH'))]),
        ],
        if (log.isNotEmpty) const SysHeader('Stopped'),
        for (final c in log.take(30))
          Row(children: [
            Expanded(child: Text('${c['number'] == '' ? 'Hidden number' : c['number']}\n${DateTime.fromMillisecondsSinceEpoch((c['at'] as num).toInt()).toString().substring(0, 16)} · ${c['did']}', style: AssimilisBrand.body(13))),
            if (c['number'] != '' && !numbers.contains(c['number'])) TextButton(onPressed: () => _set({'numbers': [...numbers, '${c['number']}']}), child: const Text('BLOCK')),
          ]),
      ]),
    );
  }
}
