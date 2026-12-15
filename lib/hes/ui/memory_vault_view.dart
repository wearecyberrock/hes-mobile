import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:share_plus/share_plus.dart';

import '../engine/icm_memory.dart';
import '../engine/screen_memory.dart';
import '../hes_controller.dart';
import 'hes_ui.dart';

/// System → Memory & Soul Vault:
/// 1) Searchable, editable, pinnable Hermes/ICM Facts + one-tap Consolidate
/// 2) Chronological Timeline + Screen Memory inspector
/// 3) Soul & Body Deep Profile questionnaire
/// 4) ICM Workspace browser + `.zip` export
class MemoryVaultView extends StatefulWidget {
  final int initialTab;
  const MemoryVaultView({super.key, this.initialTab = 0});
  @override
  State<MemoryVaultView> createState() => _MemoryVaultViewState();
}

class _MemoryVaultViewState extends State<MemoryVaultView> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _search = TextEditingController();
  String _category = 'all';

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this, initialIndex: widget.initialTab.clamp(0, 3));
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _addOrEditFact([MemoryFact? existing]) async {
    final ctrl = TextEditingController(text: existing?.text ?? '');
    var cat = existing?.category ?? 'general';
    var pinned = existing?.pinned ?? false;
    final ok = await Get.dialog<bool>(StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        backgroundColor: AssimilisBrand.panel,
        title: Text(existing == null ? 'ADD MEMORY FACT' : 'EDIT MEMORY FACT', style: AssimilisBrand.label(12, color: Hes.sys)),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: ctrl,
              maxLines: 3,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'e.g. I train PPL 4x/week; allergic to peanuts'),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: cat,
              decoration: const InputDecoration(labelText: 'Category', isDense: true),
              items: [for (final c in MemoryFact.categories) DropdownMenuItem(value: c, child: Text(c.toUpperCase()))],
              onChanged: (v) => setS(() => cat = v ?? 'general'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pin to every prompt'),
              value: pinned,
              onChanged: (v) => setS(() => pinned = v),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('SAVE')),
        ],
      ),
    ));
    if (ok != true || ctrl.text.trim().isEmpty) return;
    final mem = IcmMemory(hes.state);
    if (existing == null) {
      mem.remember(ctrl.text.trim(), category: cat, pinned: pinned, source: 'user');
    } else {
      mem.updateFact(existing.id, text: ctrl.text.trim(), category: cat, pinned: pinned);
    }
    hes.changed();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return HesPage(
      title: 'Memory & Soul Vault',
      subtitle: 'HERMES 3-TIER MEMORY · SOUL & BODY · ICM WORKSPACE',
      actions: [
        IconButton(
          icon: const Icon(Icons.auto_fix_high, size: 18),
          tooltip: 'Consolidate duplicate facts',
          onPressed: () {
            final n = IcmMemory(hes.state).consolidate();
            hes.changed();
            setState(() {});
            Hes.toast(n == 0 ? 'Memory is already clean.' : 'Merged $n duplicate fact${n == 1 ? '' : 's'}.');
          },
        ),
        IconButton(
          icon: const Icon(Icons.ios_share, size: 18),
          tooltip: 'Export ICM workspace (.zip)',
          onPressed: () async {
            try {
              final f = await IcmMemory(hes.state).exportZip();
              await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: 'HES ICM Workspace'));
            } catch (e) {
              Hes.toast('Export failed: $e');
            }
          },
        ),
      ],
      fab: FloatingActionButton.small(
        backgroundColor: Hes.sys,
        onPressed: () => _addOrEditFact(),
        child: const Icon(Icons.add, color: Colors.black),
      ),
      body: Column(children: [
        TabBar(
          controller: _tabs,
          isScrollable: true,
          labelColor: Hes.sys,
          unselectedLabelColor: AssimilisBrand.muted,
          indicatorColor: Hes.sys,
          labelStyle: AssimilisBrand.label(10),
          tabs: const [
            Tab(text: 'FACTS'),
            Tab(text: 'TIMELINE'),
            Tab(text: 'SOUL & BODY'),
            Tab(text: 'ICM FILES'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _factsTab(),
              _timelineTab(),
              _soulBodyTab(),
              _icmTab(),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _factsTab() {
    return Obx(() {
      hes.rev.value;
      final mem = IcmMemory(hes.state);
      final q = _search.text.trim().toLowerCase();
      final all = mem.facts.where((f) {
        if (_category != 'all' && f.category != _category) return false;
        if (q.isNotEmpty && !f.text.toLowerCase().contains(q) && !f.category.contains(q)) return false;
        return true;
      }).toList()
        ..sort((a, b) {
          final p = (b.pinned ? 1 : 0).compareTo(a.pinned ? 1 : 0);
          return p != 0 ? p : b.updatedAt.compareTo(a.updatedAt);
        });

      return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            controller: _search,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search, size: 18), hintText: 'Search facts, people, rules…', isDense: true),
          ),
        ),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final c in ['all', ...MemoryFact.categories])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(c.toUpperCase(), style: AssimilisBrand.label(9)),
                    selected: _category == c,
                    onSelected: (_) => setState(() => _category = c),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: all.isEmpty
              ? const HudNote('No memory facts match. Tap + to add one, or tell HES "remember that…".')
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 90),
                  itemCount: all.length,
                  itemBuilder: (_, i) {
                    final f = all[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SysPanel(
                        accent: f.pinned ? Hes.gold : Hes.sys,
                        padding: const EdgeInsets.all(10),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          IconButton(
                            icon: Icon(f.pinned ? Icons.push_pin : Icons.push_pin_outlined, size: 18, color: f.pinned ? Hes.gold : AssimilisBrand.faint),
                            tooltip: f.pinned ? 'Unpin' : 'Pin to every turn',
                            onPressed: () {
                              mem.updateFact(f.id, pinned: !f.pinned);
                              hes.changed();
                              setState(() {});
                            },
                          ),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Text('[${f.category.toUpperCase()}]', style: AssimilisBrand.label(9, color: Hes.sysSoft)),
                                const SizedBox(width: 6),
                                Text('src: ${f.source}', style: AssimilisBrand.label(8, color: AssimilisBrand.faint)),
                              ]),
                              const SizedBox(height: 4),
                              Text(f.text, style: AssimilisBrand.body(13)),
                            ]),
                          ),
                          IconButton(icon: const Icon(Icons.edit_outlined, size: 18, color: Hes.sysSoft), onPressed: () => _addOrEditFact(f)),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18, color: Hes.red),
                            onPressed: () {
                              mem.deleteFact(f.id);
                              hes.changed();
                              setState(() {});
                            },
                          ),
                        ]),
                      ),
                    );
                  },
                ),
        ),
      ]);
    });
  }

  Widget _timelineTab() {
    return Obx(() {
      hes.rev.value;
      final mem = IcmMemory(hes.state);
      final q = _search.text.trim();
      final hits = mem.recall(q, limit: 50, includeScreen: true);
      return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _search,
                decoration: const InputDecoration(prefixIcon: Icon(Icons.history, size: 18), hintText: 'Search timeline & screen memory…', isDense: true),
              ),
            ),
            const SizedBox(width: 6),
            OutlinedButton(
              onPressed: () async {
                await ScreenMemory.instance.forget();
                setState(() {});
                Hes.toast('Screen memory wiped.');
              },
              child: const Text('WIPE SCREEN'),
            ),
          ]),
        ),
        Expanded(
          child: hits.isEmpty
              ? const HudNote('No memories found yet. HES records facts, events and screen notes as you use it.')
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 90),
                  itemCount: hits.length,
                  itemBuilder: (_, i) {
                    final h = hits[i];
                    final d = DateTime.fromMillisecondsSinceEpoch(h.at).toLocal();
                    final stamp = '${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: SysPanel(
                        accent: h.kind.startsWith('screen') ? Hes.purple : Hes.sys,
                        padding: const EdgeInsets.all(10),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Text(h.kind.toUpperCase(), style: AssimilisBrand.label(9, color: Hes.sysSoft)),
                            const Spacer(),
                            Text(stamp, style: AssimilisBrand.label(8, color: AssimilisBrand.faint)),
                          ]),
                          const SizedBox(height: 4),
                          Text(h.text, style: AssimilisBrand.body(12)),
                        ]),
                      ),
                    );
                  },
                ),
        ),
      ]);
    });
  }

  Widget _soulBodyTab() {
    return Obx(() {
      hes.rev.value;
      final sb = SoulBodyProfile(hes.state.ext);
      return ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 90), children: [
        SysPanel(
          accent: Hes.gold,
          child: Row(children: [
            const Icon(Icons.fingerprint, color: Hes.gold, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('SOUL & BODY DOSSIER (${sb.filledCount}/${sb.totalFields})', style: AssimilisBrand.label(11, color: Hes.gold)),
                const SizedBox(height: 2),
                Text('Stays in your local Privacy Vault. HES injects a compact brief so every quest, meal, alarm, and coaching line fits you.', style: AssimilisBrand.body(11)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        for (final sec in SoulBodyProfile.sections.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
            child: Text('[ ${sec.key} ]', style: AssimilisBrand.label(10, color: Hes.sys)),
          ),
          for (final field in sec.value)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SysPanel(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                onTap: () => _editProfileField(sb, field.key, field.label, field.hint),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(field.label.toUpperCase(), style: AssimilisBrand.label(9, color: Hes.sysSoft)),
                      const SizedBox(height: 3),
                      Text(
                        sb.get(field.key).isEmpty ? field.hint : sb.get(field.key),
                        style: AssimilisBrand.body(13, color: sb.get(field.key).isEmpty ? AssimilisBrand.faint : AssimilisBrand.text),
                      ),
                    ]),
                  ),
                  const Icon(Icons.edit_outlined, size: 16, color: AssimilisBrand.faint),
                ]),
              ),
            ),
        ],
      ]);
    });
  }

  Future<void> _editProfileField(SoulBodyProfile sb, String key, String label, String hint) async {
    final c = TextEditingController(text: sb.get(key));
    final v = await Get.dialog<String>(AlertDialog(
      backgroundColor: AssimilisBrand.panel,
      title: Text(label.toUpperCase(), style: AssimilisBrand.label(12, color: Hes.sys)),
      content: TextField(controller: c, maxLines: 3, autofocus: true, decoration: InputDecoration(hintText: hint)),
      actions: [
        TextButton(onPressed: Get.back, child: const Text('CANCEL')),
        FilledButton(onPressed: () => Get.back(result: c.text), child: const Text('SAVE')),
      ],
    ));
    if (v == null) return;
    sb.set(key, v);
    hes.changed();
    setState(() {});
  }

  Widget _icmTab() {
    return Obx(() {
      hes.rev.value;
      final files = IcmMemory(hes.state).buildIcmFiles();
      return ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 90), children: [
        SysPanel(
          accent: Hes.green,
          child: Row(children: [
            Expanded(child: Text('ICM FOLDER WORKSPACE (${files.length} FILES)\nPlain Markdown + JSON readable by HES, Claude Code, Antigravity & Assimilis.', style: AssimilisBrand.body(11))),
            FilledButton.tonal(
              onPressed: () async {
                final dir = await IcmMemory(hes.state).syncToDisk();
                Hes.toast('Synced ICM workspace to ${dir.path}');
              },
              child: const Text('SYNC DISK'),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        for (final entry in files.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SysPanel(
              onTap: () {
                Get.dialog(AlertDialog(
                  backgroundColor: AssimilisBrand.panel,
                  title: Text(entry.key, style: AssimilisBrand.label(11, color: Hes.sys)),
                  content: SizedBox(
                    width: double.maxFinite,
                    height: 360,
                    child: SingleChildScrollView(child: SelectableText(entry.value, style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 11))),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: entry.value));
                        Hes.toast('Copied ${entry.key}');
                      },
                      child: const Text('COPY'),
                    ),
                    FilledButton(onPressed: Get.back, child: const Text('CLOSE')),
                  ],
                ));
              },
              child: Row(children: [
                const Icon(Icons.description_outlined, color: Hes.sysSoft, size: 18),
                const SizedBox(width: 10),
                Expanded(child: Text(entry.key, style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12))),
                Text('${entry.value.length} B', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
              ]),
            ),
          ),
      ]);
    });
  }
}
