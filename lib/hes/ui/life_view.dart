import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:get/get.dart';

import '../brain/actions.dart';
import '../engine/engine.dart';
import '../engine/life.dart';
import '../hes_controller.dart';
import '../sync/drive_memory.dart';
import 'hes_ui.dart';

/// LIFE: the people who matter, decisions with their reasons, messages from past you, and HES's memory in Drive.
class LifeView extends StatefulWidget {
  final int tab;
  final String letter; // opened on this message (from its popup)
  const LifeView({super.key, this.tab = 0, this.letter = ''});
  @override
  State<LifeView> createState() => _LifeViewState();
}

class _LifeViewState extends State<LifeView> {
  HesController get hes => HesController.to;
  static TextStyle get dim => AssimilisBrand.body(12.5, color: AssimilisBrand.muted);
  bool busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.letter.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _read(widget.letter));
  }

  Future<void> _run(String type, Map<String, dynamic> args) async {
    setState(() => busy = true);
    final r = await hes.run(BrainAction(type, args), player: 'button').catchError((Object e) => '$e');
    if (!mounted) return;
    setState(() => busy = false);
    if ((r ?? '').isNotEmpty) Hes.toast(r!);
  }

  static String _day(Object? ms) {
    final d = DateTime.fromMillisecondsSinceEpoch((ms as num?)?.toInt() ?? 0);
    return '${d.day}/${d.month}/${d.year}';
  }

  /// A small form: [fields] = key → (label, first value).
  Future<Map<String, String>?> _form(String title, Map<String, (String, String)> fields, {String ok = 'KEEP', Widget? extra}) {
    final c = {for (final f in fields.entries) f.key: TextEditingController(text: f.value.$2)};
    return Get.dialog<Map<String, String>>(AlertDialog(
      title: Text(title, style: AssimilisBrand.body(16, w: FontWeight.w700)),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final f in fields.entries) TextField(controller: c[f.key], minLines: 1, maxLines: 4, decoration: InputDecoration(labelText: f.value.$1)),
          ?extra,
        ]),
      ),
      actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), FilledButton(onPressed: () => Get.back(result: {for (final x in c.entries) x.key: x.value.text.trim()}), child: Text(ok))],
    ));
  }

  // ── People ──

  Future<void> _person([Map<String, dynamic>? p]) async {
    final v = await _form(p == null ? 'Someone who matters' : '${p['name']}', {
      if (p == null) 'name': ('Name', ''),
      'who': ('Who they are (sister, friend, coach)', '${p?['who'] ?? ''}'),
      'born': ('Birthday (12 March)', '${p?['born'] ?? ''}'),
      'every': ('Talk at least every … days', '${p?['every'] ?? ''}'),
      'like': ('Something they like', ''),
      'text': ('Something to remember about them', ''),
    });
    if (v != null) await _run('person', {'do': 'add', 'name': p?['name'] ?? v['name'], ...v..remove('name')});
  }

  Future<void> _fromContacts() async {
    try {
      final c = await FlutterContacts.openExternalPick();
      if (c == null) return;
      final b = c.events.where((x) => x.label == EventLabel.birthday).firstOrNull;
      await _run('person', {'do': 'add', 'name': c.displayName, if (b != null) 'born': '${b.month}-${b.day}'});
    } catch (_) {
      Hes.toast('I could not open your contacts. Add them by name.');
    }
  }

  Widget _people() {
    final l = hes.life, now = DateTime.now(), due = l.due(now);
    return _list([
      Wrap(spacing: 8, children: [
        FilledButton(onPressed: _person, child: const Text('ADD SOMEONE')),
        OutlinedButton(onPressed: _fromContacts, child: const Text('FROM CONTACTS')),
      ]),
      if (due.isNotEmpty) const SysHeader('Now', color: Hes.gold),
      for (final d in due) Padding(padding: const EdgeInsets.only(bottom: 6), child: SysPanel(accent: Hes.gold, child: Text('${d.title}. ${d.body}', style: AssimilisBrand.body(13.5)))),
      const SysHeader('People you keep'),
      if (l.people.isEmpty) Text('Who matters to you? I remember birthdays, what they told you, what you promised, and when you last talked.', style: dim),
      for (final p in l.people)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SysPanel(
            onTap: () => _person(p),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('${p['name']}${p['who'] == null ? '' : ' · ${p['who']}'}', style: AssimilisBrand.body(15, w: FontWeight.w700))),
                if (p['born'] is String) Text(LifeBook.daysTo('${p['born']}', now) == 0 ? 'birthday today' : 'birthday in ${LifeBook.daysTo('${p['born']}', now)} days', style: dim),
              ]),
              Text(p['last'] == null ? 'No contact seen yet.' : 'Last contact ${_day(p['last'])}${((p['every'] as num?) ?? 0) > 0 ? ', every ${p['every']} days' : ''}.', style: dim),
              for (final w in ((p['promises'] as List?) ?? const []).whereType<Map>())
                Row(children: [
                  Expanded(child: Text('You promised: ${w['t']}', style: AssimilisBrand.body(13, color: Hes.gold))),
                  TextButton(
                      onPressed: () {
                        l.kept('${p['id']}', '${w['id']}');
                        hes.changed();
                      },
                      child: const Text('DONE')),
                ]),
              for (final n in ((p['notes'] as List?) ?? const []).whereType<Map>().toList().reversed.take(3)) Text('• ${n['t']}', style: AssimilisBrand.body(13)),
              Wrap(spacing: 4, children: [
                TextButton(onPressed: () => hes.openCore(draft: 'Write to ${p['name']} on WhatsApp: '), child: const Text('WRITE')),
                TextButton(onPressed: () => _run('person', {'do': 'talked', 'name': p['name']}), child: const Text('WE TALKED')),
                TextButton(onPressed: () => _run('person', {'do': 'remove', 'name': p['name']}), child: const Text('REMOVE')),
              ]),
            ]),
          ),
        ),
    ]);
  }

  // ── Decisions ──

  Widget _decisions() {
    final l = hes.life;
    return _list([
      FilledButton(
          onPressed: () async {
            var private = false;
            final v = await _form('What did you decide?', {'what': ('I decided to…', ''), 'why': ('Because…', ''), 'instead': ('Instead of…', ''), 'expect': ('What should come of it?', ''), 'days': ('Ask me again in … days', '30')},
                extra: StatefulBuilder(builder: (_, set) => CheckboxListTile(contentPadding: EdgeInsets.zero, value: private, onChanged: (x) => set(() => private = x == true), title: Text('Private: never in Drive', style: AssimilisBrand.body(13)))));
            if (v != null) await _run('decision', {...v, 'private': private});
          },
          child: const Text('KEEP A DECISION')),
      if (l.record.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(l.record, style: AssimilisBrand.body(15, w: FontWeight.w700))),
      const SysHeader('Your decisions'),
      if (l.decisions.isEmpty) Text('Keep what you decide and why. I ask later if it was right, and remind you of your own reason when you are about to turn back.', style: dim),
      for (final d in l.decisions.reversed)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SysPanel(
            accent: switch (d['result']) { 'yes' => Hes.green, 'no' => Hes.red, 'mixed' => Hes.gold, _ => Hes.sys },
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_day(d['at'])}${d['private'] == true ? ' · private' : ''}', style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
              Text('${d['what']}', style: AssimilisBrand.body(14.5, w: FontWeight.w700)),
              if (d['why'] != null) Text('Because ${d['why']}', style: AssimilisBrand.body(13)),
              if (d['expect'] != null) Text('Expected: ${d['expect']}', style: dim),
              if (d['result'] != null) Text('It was ${d['result'] == 'yes' ? 'right' : d['result'] == 'no' ? 'wrong' : 'mixed'}.${d['lesson'] == null ? '' : ' ${d['lesson']}'}', style: AssimilisBrand.body(13, w: FontWeight.w600)) else Text('I ask on ${_day(d['back'])}.', style: dim),
              Wrap(spacing: 4, children: [
                if (d['result'] == null) for (final r in const [('yes', 'IT WAS RIGHT'), ('no', 'IT WAS WRONG')]) TextButton(onPressed: () => _judge(d, r.$1), child: Text(r.$2)),
                TextButton(onPressed: () => _run('decision', {'do': 'remove', 'id': d['id']}), child: const Text('REMOVE')),
              ]),
            ]),
          ),
        ),
    ]);
  }

  Future<void> _judge(Map d, String r) async {
    final v = await _form('What did you learn?', {'lesson': ('In one line (you can leave it empty)', '')});
    if (v != null) await _run('decision', {'do': 'judge', 'id': d['id'], 'result': r, ...v});
  }

  // ── Letters ──

  Future<void> _read(String id) async {
    final l = hes.life, x = l.letters.where((x) => x['id'] == id).firstOrNull;
    if (x == null || !mounted) return;
    l.open(id, DateTime.now().millisecondsSinceEpoch);
    hes.changed();
    await Get.dialog<void>(AlertDialog(
      title: Text('From you, ${_day(x['at'])}', style: AssimilisBrand.body(16, w: FontWeight.w700, color: Hes.gold)),
      content: SingleChildScrollView(child: Text('${x['text']}', style: AssimilisBrand.body(16))),
      actions: [TextButton(onPressed: Get.back, child: const Text('THANK YOU, ME'))],
    ));
  }

  Future<void> _write() async {
    var when = 'bad_day';
    final v = await _form('To the future you', {'text': ('What do you want to say?', '')},
        extra: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: StatefulBuilder(
            builder: (c, set) => Wrap(spacing: 6, runSpacing: 6, children: [
              for (final o in const [('bad_day', 'On a bad day'), ('rank_up', 'When I rank up')]) ChoiceChip(label: Text(o.$2), selected: when == o.$1, onSelected: (_) => set(() => when = o.$1)),
              ChoiceChip(
                label: Text(when.startsWith('2') ? 'On $when' : 'On a date'),
                selected: when.startsWith('2'),
                onSelected: (_) async {
                  final now = DateTime.now(), d = await showDatePicker(context: c, firstDate: now.add(const Duration(days: 1)), lastDate: DateTime(now.year + 20), initialDate: now.add(const Duration(days: 30)));
                  if (d != null) set(() => when = HesClock.dayKey(d));
                },
              ),
            ]),
          ),
        ));
    if (v != null) await _run('letter', {...v, 'when': when});
  }

  Widget _letters() {
    final l = hes.life.letters, open = l.where((x) => x['opened'] != null).toList(), wait = l.where((x) => x['opened'] == null).toList();
    return _list([
      FilledButton(onPressed: _write, child: const Text('WRITE TO MYSELF')),
      const SysHeader('Waiting for you', color: Hes.gold),
      if (wait.isEmpty) Text('Write on a good day. You get it back on a bad one, on a date, or when you rank up.', style: dim),
      for (final x in wait)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.mail_lock_outlined, color: Hes.gold),
          title: Text(switch (x['when']) { 'bad_day' => 'For a bad day', 'rank_up' => 'For when you rank up', final d => 'For $d' }, style: AssimilisBrand.body(14)),
          subtitle: Text('Written ${_day(x['at'])}', style: dim),
          trailing: TextButton(onPressed: () => _read('${x['id']}'), child: const Text('OPEN NOW')),
        ),
      if (open.isNotEmpty) const SysHeader('Read'),
      for (final x in open.reversed) Padding(padding: const EdgeInsets.only(bottom: 6), child: SysPanel(child: Text('${x['text']}\n${_day(x['at'])}', style: AssimilisBrand.body(13.5)))),
    ]);
  }

  // ── Drive ──

  Widget _drive() {
    final on = hes.state.ext['cloudOn'] == true, err = hes.state.ext['cloudErr'], at = hes.state.ext['cloudAt'], notes = hes.agentNotes;
    return _list([
      if (notes.isNotEmpty) const SysHeader('Agents left you a note', color: Hes.gold),
      for (final x in notes)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SysPanel(
            accent: Hes.gold,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('From ${x['from']}, ${_day(x['came'])}', style: dim),
              Text('${x['title']}', style: AssimilisBrand.body(14.5, w: FontWeight.w700)),
              if ('${x['text']}'.isNotEmpty && x['text'] != x['title']) Text('${x['text']}', maxLines: 12, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(13)),
              Wrap(spacing: 6, children: [
                if (x['type'] != 'note')
                  FilledButton(
                      onPressed: () async => Hes.toast(await hes.answerAgentNote('${x['name']}', yes: true)),
                      child: Text(switch (x['type']) { 'memory' => 'REMEMBER IT', 'quest' => 'MAKE IT A QUEST', _ => 'REMIND ME ${x['at']}' })),
                TextButton(onPressed: () => hes.answerAgentNote('${x['name']}', yes: false), child: Text(x['type'] == 'note' ? 'OK, READ' : 'NO')),
              ]),
            ]),
          ),
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('Keep my memory in Google Drive', style: AssimilisBrand.body(15, w: FontWeight.w600)),
        subtitle: Text('Small text files in the folder you share with your laptop, so your other agents know what I know. The phone writes them itself when Google Drive is connected, or over the laptop.', style: dim),
        value: on,
        onChanged: busy ? null : (v) => _run('cloud_memory', {'do': v ? 'on' : 'off'}),
      ),
      if (busy) const LinearProgressIndicator(),
      if (err != null && on) Text('$err', style: AssimilisBrand.body(13, color: Hes.red)) else if (at != null) Text('Last time: ${_day(at)} ${TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch((at as num).toInt())).format(context)}', style: dim),
      Wrap(spacing: 8, children: [
        OutlinedButton(onPressed: on && !busy ? () => _run('cloud_memory', {'do': 'now'}) : null, child: const Text('DO IT NOW')),
        TextButton(
            onPressed: () async {
              final v = await _form('Which Drive folder?', {'folder': ('Paste its link', '')}, ok: 'USE IT');
              if ((v?['folder'] ?? '').isNotEmpty) await _run('cloud_memory', {'do': 'on', ...v!});
            },
            child: const Text('USE ANOTHER FOLDER')),
      ]),
      const SysHeader('What goes there'),
      for (final t in cloudTopics.entries)
        SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text(t.key, style: AssimilisBrand.body(14)), subtitle: Text(t.value, style: dim), value: hes.cloudHas(t.key), onChanged: (v) => hes.cloudSet(t.key, v)),
      Text('Never: passwords, the vault, where you were, your body, photos, messages from past you, notes about people.', style: AssimilisBrand.body(12.5, color: Hes.green)),
    ]);
  }

  Widget _list(List<Widget> l) => ListView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 40), children: l);

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 4,
        initialIndex: widget.tab.clamp(0, 3),
        child: HesPage(
          title: 'Life',
          subtitle: 'PEOPLE, DECISIONS, PAST YOU, MEMORY',
          body: Column(children: [
            const TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [Tab(text: 'PEOPLE'), Tab(text: 'DECISIONS'), Tab(text: 'PAST ME'), Tab(text: 'DRIVE')]),
            Expanded(
              child: Obx(() {
                hes.rev.value;
                return TabBarView(children: [_people(), _decisions(), _letters(), _drive()]);
              }),
            ),
          ]),
        ),
      );
}
