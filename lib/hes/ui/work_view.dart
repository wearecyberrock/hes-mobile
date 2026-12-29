import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../brain/skills.dart';
import '../engine/diagram.dart';
import '../engine/plan.dart';
import '../hes_controller.dart';
import 'addon_view.dart';
import 'cards.dart';
import 'diagram_view.dart';
import 'hes_ui.dart';
import 'plan_view.dart';
import 'self_pages.dart';
import 'system_tab.dart';

/// Something HES made that can be opened again: a diagram, a card, a picture, an add-on.
class LibraryItem {
  final String kind, title;
  final int at;
  final String? chatId;
  final Map<String, dynamic>? card;
  final String? image, addon;
  const LibraryItem(this.kind, this.title, this.at, {this.chatId, this.card, this.image, this.addon});

  /// Everything kept in the chats and add-ons, newest first.
  static List<LibraryItem> all(HesController hes) {
    final out = <LibraryItem>[
      for (final a in hes.state.addons)
        LibraryItem('add-on', '${a['name']}', (a['updatedAt'] as num?)?.toInt() ?? (a['createdAt'] as num?)?.toInt() ?? 0, addon: '${a['id']}'),
    ];
    void take(String? chat, Iterable<Map<String, dynamic>> lines) {
      for (final l in lines) {
        final at = (l['at'] as num?)?.toInt() ?? 0;
        for (final c in (l['cards'] is List ? l['cards'] as List : const [])) {
          if (c is! Map) continue;
          final card = c.cast<String, dynamic>(), t = '${card['template']}';
          final name = '${card['title'] ?? ''}'.trim();
          out.add(LibraryItem(t == 'object' ? 'card' : t, name.isEmpty ? 'Untitled $t' : name, at, chatId: chat, card: card));
        }
        if (l['image'] is String) out.add(LibraryItem('picture', '${l['text'] ?? 'Picture'}'.trim(), at, chatId: chat, image: '${l['image']}'));
      }
    }

    final s = hes.sessions, open = s?.currentId;
    take(open, hes.chat.map((l) => l.toJson()));
    for (final c in s?.all ?? const []) {
      if (c.id != open) take(c.id, c.lines);
    }
    return out..sort((a, b) => b.at.compareTo(a.at));
  }
}

/// One place for all the work: start something, find anything, see what is running and what is coming, and open what
/// was made before.
class WorkView extends StatefulWidget {
  const WorkView({super.key});
  @override
  State<WorkView> createState() => _WorkViewState();
}

class _WorkViewState extends State<WorkView> {
  String q = '', kind = '';
  List<BrainSkill> skills = const [];
  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    hes.allSkills().then((s) => mounted ? setState(() => skills = s) : null).catchError((_) {});
  }

  bool _hit(String s) => q.isEmpty || s.toLowerCase().contains(q.toLowerCase());

  /// Goes to the Core with [text] typed, ready to finish and send.
  void _ask(String text) => hes.openCore(draft: text);

  Future<void> _chat(String id) async {
    await hes.openChat(id);
    hes.openCore();
  }

  Widget _row(IconData i, String title, String sub, {Color color = Hes.sysSoft, VoidCallback? onTap, Widget? trailing}) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: SysPanel(
          accent: color,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          onTap: onTap,
          child: Row(children: [
            Icon(i, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(13, w: FontWeight.w600)),
                if (sub.isNotEmpty) Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
              ]),
            ),
            if (trailing != null) trailing,
          ]),
        ),
      );

  static IconData iconOf(String kind) => switch (kind) {
        'diagram' => Icons.account_tree_outlined,
        'picture' => Icons.image_outlined,
        'add-on' => Icons.extension_outlined,
        _ => Icons.dashboard_customize_outlined,
      };

  void _open(LibraryItem x) {
    if (x.addon != null) {
      Get.to(() => AddonView(id: x.addon!));
      return;
    }
    final spec = x.kind == 'diagram' ? DiagramSpec.from(x.card!) : null;
    if (spec != null) {
      Get.to(() => DiagramPage(spec));
      return;
    }
    Get.to(() => HesPage(
          title: x.title,
          actions: [if (x.chatId != null) IconButton(tooltip: 'Open its chat', icon: const Icon(Icons.forum_outlined), onPressed: () => _chat(x.chatId!))],
          body: x.image != null
              ? InteractiveViewer(child: Center(child: Image.file(File(x.image!), errorBuilder: (_, __, ___) => const Text('This picture is no longer on the phone.'))))
              : ListView(padding: const EdgeInsets.all(12), children: [x.kind == 'card' ? ChatObjectView(x.card!) : HesCard(x.card!)]),
        ));
  }

  List<Widget> _running() {
    final out = [
      if (hes.busy.value)
        _row(Icons.psychology_outlined, 'Answering you', hes.waiting.isEmpty ? 'In the Core chat' : '${hes.waiting.length} more waiting after it',
            color: Hes.gold, onTap: () => hes.openCore(), trailing: TextButton(onPressed: hes.stopAnswer, child: const Text('STOP'))),
      for (final b in hes.building.entries) _row(Icons.construction, b.key, b.value, color: Hes.gold, onTap: () => SelfView.open(const AddonsView())),
    ];
    return out.isEmpty ? [_row(Icons.check_circle_outline, 'Nothing is running', 'Work you hand over shows here until it is done.')] : out;
  }

  List<Widget> _scheduled() {
    final p = Plan(hes.e), now = DateTime.now();
    final today = '${now.year}-${'${now.month}'.padLeft(2, '0')}-${'${now.day}'.padLeft(2, '0')}';
    final next = p.on ? p.now : null;
    void plan() => SelfView.open(const PlanView());
    return [
      if (next?.now != null) _row(Icons.play_circle_outline, p.titleOf(next!.now!, p.weekday), 'Now, until your next block', color: Hes.green, onTap: plan),
      if (next?.next != null) _row(Icons.schedule, p.titleOf(next!.next!, p.weekday), 'Next, at ${Plan.hm(next.next!.from!)}', onTap: plan),
      for (final x in p.seasons.where((x) => x.to.compareTo(today) >= 0).take(3))
        _row(Icons.date_range, x.name, x.from.compareTo(today) <= 0 ? 'On now, until ${x.to}' : 'Starts ${x.from}, ends ${x.to}', color: Hes.purple, onTap: plan),
      for (final a in hes.state.alarms.where((a) => a.enabled).take(6))
        _row(Icons.alarm, '${Plan.hm(a.hour * 60 + a.minute)} ${a.label}'.trim(), a.weekdays.isEmpty ? 'Once' : [for (final d in a.weekdays) Plan.dayNames[d - 1].substring(0, 3)].join(' '),
            onTap: () => SelfView.open(const AlarmsView())),
      if (!p.on && hes.state.alarms.every((a) => !a.enabled)) _row(Icons.event_available, 'Nothing is scheduled', 'Tap to make your plan.', onTap: plan),
    ];
  }

  @override
  Widget build(BuildContext context) => HesPage(
        title: 'Work',
        subtitle: 'START · FIND · FOLLOW · OPEN AGAIN',
        body: Obx(() {
          hes.rev.value;
          hes.chatsRev.value;
          hes.busy.value;
          hes.waiting.length;
          hes.building.length;
          final library = LibraryItem.all(hes).where((x) => _hit('${x.title} ${x.kind}')).toList();
          final kinds = {for (final x in library) x.kind}.toList()..sort();
          final shown = library.where((x) => !kinds.contains(kind) || x.kind == kind).take(q.isEmpty ? 12 : 40).toList();
          final chats = q.isEmpty ? const [] : hes.sessions?.search(q).take(12).toList() ?? const [];
          final projects = hes.sessions?.projects ?? const <String, List<dynamic>>{};
          final explore = [
            for (final p in SelfPages.pages.entries)
              if (q.isNotEmpty && _hit(p.value.$1)) _row(Icons.open_in_new, p.value.$1, 'HES page', onTap: () => SelfPages.open(p.key)),
            for (final c in HesController.commands.entries)
              if (_hit('${c.key} ${c.value}')) _row(Icons.bolt, c.key, c.value, onTap: () => _ask('${c.key} ')),
            for (final s in skills)
              if (!s.name.startsWith('addon:') && _hit('${s.name} ${s.when}')) _row(Icons.auto_awesome_outlined, s.name.replaceAll('_', ' '), s.when, color: Hes.purple, onTap: () => _ask('/${s.name} ')),
          ];
          return ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 40), children: [
            TextField(
              onChanged: (v) => setState(() => q = v.trim()),
              decoration: const InputDecoration(hintText: 'Search chats, things made, pages and skills', isDense: true, prefixIcon: Icon(Icons.search, size: 18)),
            ),
            if (q.isEmpty) ...[
              const SysHeader('New'),
              Wrap(spacing: 6, runSpacing: 2, children: [
                for (final (i, t, go) in [
                  (Icons.add_comment_outlined, 'Chat', () async {
                    await hes.newChat();
                    hes.openCore();
                  }),
                  (Icons.account_tree_outlined, 'Diagram', () async => _ask('/diagram ')),
                  (Icons.extension_outlined, 'App', () async => _ask('/build ')),
                ])
                  ActionChip(avatar: Icon(i, size: 16, color: Hes.sysSoft), label: Text(t), onPressed: go),
              ]),
              const SysHeader('Running', color: Hes.gold),
              ..._running(),
              const SysHeader('Scheduled', color: Hes.green),
              ..._scheduled(),
              const SysHeader('Projects', color: Hes.purple),
              if (projects.isEmpty) _row(Icons.folder_outlined, 'No projects yet', 'In Chats, open a chat\'s menu and choose Project to group it.'),
              for (final p in projects.entries)
                ExpansionTile(
                  leading: const Icon(Icons.folder_outlined, size: 18, color: Hes.purple),
                  title: Text(p.key, style: AssimilisBrand.body(13, w: FontWeight.w600)),
                  subtitle: Text('${p.value.length} chat${p.value.length == 1 ? '' : 's'}', style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
                  children: [for (final c in p.value) _row(Icons.chat_bubble_outline, c.title, c.preview, onTap: () => _chat(c.id))],
                ),
            ],
            if (chats.isNotEmpty) ...[
              const SysHeader('Chats'),
              for (final c in chats) _row(c.pinned ? Icons.push_pin : Icons.chat_bubble_outline, c.title, c.preview, onTap: () => _chat(c.id)),
            ],
            SysHeader('Library (${library.length})', color: Hes.sysSoft),
            if (kinds.length > 1)
              Wrap(spacing: 6, children: [
                for (final k in kinds) ChoiceChip(label: Text(k), selected: kind == k, onSelected: (on) => setState(() => kind = on ? k : '')),
              ]),
            if (library.isEmpty) _row(Icons.inventory_2_outlined, q.isEmpty ? 'Nothing made yet' : 'Nothing in your library matches', 'Diagrams, cards, pictures and add-ons land here.'),
            for (final x in shown) _row(iconOf(x.kind), x.title.isEmpty ? x.kind : x.title, x.at == 0 ? x.kind : '${x.kind} · ${DateTime.fromMillisecondsSinceEpoch(x.at).toString().substring(0, 10)}', onTap: () => _open(x)),
            const SysHeader('Explore', color: Hes.gold),
            ...explore.take(q.isEmpty ? 14 : 30),
          ]);
        }),
      );
}
