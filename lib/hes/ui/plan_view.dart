import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../engine/plan.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'calendar_view.dart';
import 'hes_ui.dart';
import 'self_pages.dart';
import 'work_view.dart';

Color _kindColor(BlockKind k) => switch (k) {
      BlockKind.gym => Hes.statColor(StatId.STR),
      BlockKind.study => Hes.statColor(StatId.INT),
      BlockKind.make => Hes.gold,
      BlockKind.work => Hes.purple,
      BlockKind.rest || BlockKind.sleep => Hes.green,
      _ => Hes.sysSoft,
    };

IconData _kindIcon(BlockKind k) => switch (k) {
      BlockKind.wake => Icons.wb_sunny_outlined,
      BlockKind.gym => Icons.fitness_center,
      BlockKind.study => Icons.menu_book_outlined,
      BlockKind.make => Icons.build_outlined,
      BlockKind.meal => Icons.restaurant_outlined,
      BlockKind.home => Icons.home_outlined,
      BlockKind.work => Icons.work_outline,
      BlockKind.rest => Icons.sports_esports_outlined,
      BlockKind.review => Icons.edit_note,
      BlockKind.sleep => Icons.bedtime_outlined,
      BlockKind.other => Icons.circle_outlined,
    };

String _span(PlanBlock b) => b.from == null
    ? 'Any time'
    : b.to == null
        ? Plan.clock(b.from!)
        : '${Plan.clock(b.from!)} – ${Plan.clock(b.to!)}';

Future<int?> _pickTime(BuildContext context, int? now) async {
  final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: (now ?? 540) ~/ 60, minute: (now ?? 540) % 60));
  return t == null ? null : t.hour * 60 + t.minute;
}

/// The hours a first timetable is made from.
class PlanHours {
  final int wake, bed, schoolFrom, schoolTo, workFrom, workTo, travel;
  const PlanHours({this.wake = 360, this.bed = 1320, this.schoolFrom = 540, this.schoolTo = 960, this.workFrom = 540, this.workTo = 1020, this.travel = 45});
  PlanHours copy({int? wake, int? bed, int? schoolFrom, int? schoolTo, int? workFrom, int? workTo, int? travel}) => PlanHours(
      wake: wake ?? this.wake,
      bed: bed ?? this.bed,
      schoolFrom: schoolFrom ?? this.schoolFrom,
      schoolTo: schoolTo ?? this.schoolTo,
      workFrom: workFrom ?? this.workFrom,
      workTo: workTo ?? this.workTo,
      travel: travel ?? this.travel);
  Map<String, dynamic> starter() => Plan.starter(wake: wake, bed: bed, schoolFrom: schoolFrom, schoolTo: schoolTo, workFrom: workFrom, workTo: workTo, travel: travel);
}

class PlanHoursForm extends StatelessWidget {
  final PlanHours h;
  final void Function(PlanHours) onChanged;
  const PlanHoursForm(this.h, this.onChanged, {super.key});

  @override
  Widget build(BuildContext context) {
    Widget t(String label, int v, PlanHours Function(int) set) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ActionChip(
            label: Text('$label ${Plan.clock(v)}', style: AssimilisBrand.label(10.5, color: AssimilisBrand.text)),
            onPressed: () async {
              final n = await _pickTime(context, v);
              if (n != null) onChanged(set(n));
            },
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(children: [t('Wake', h.wake, (v) => h.copy(wake: v)), t('Sleep', h.bed, (v) => h.copy(bed: v))]),
      Wrap(children: [t('School from', h.schoolFrom, (v) => h.copy(schoolFrom: v)), t('to', h.schoolTo, (v) => h.copy(schoolTo: v))]),
      Wrap(children: [t('Work from', h.workFrom, (v) => h.copy(workFrom: v)), t('to', h.workTo, (v) => h.copy(workTo: v))]),
      Text('Travel each way: ${h.travel} min', style: AssimilisBrand.label(10)),
      Slider(value: h.travel.toDouble(), max: 120, divisions: 8, label: '${h.travel} min', onChanged: (v) => onChanged(h.copy(travel: v.round()))),
      Text('No school or no job? Leave those as they are: you pick which kind of day it is.', style: AssimilisBrand.label(9)),
    ]);
  }
}

/// One line on the Quests tab: what now, and today's mode.
class PlanStrip extends StatelessWidget {
  const PlanStrip({super.key});
  @override
  Widget build(BuildContext context) {
    final p = Plan(HesController.to.e);
    if (!p.on) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SysPanel(
        accent: p.mode == Plan.rescue ? Hes.red : Hes.gold,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        onTap: () => SelfView.open(const PlanView()),
        child: Row(children: [
          const Icon(Icons.schedule, size: 18, color: Hes.gold),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${p.modeName(p.mode).toUpperCase()} DAY${p.theme(p.weekday).isEmpty ? '' : ' · ${p.theme(p.weekday).toUpperCase()}'}', style: AssimilisBrand.label(10, color: Hes.gold)),
              Text(p.nowLine(), style: AssimilisBrand.body(12.5), maxLines: 3, overflow: TextOverflow.ellipsis),
            ]),
          ),
          const Icon(Icons.chevron_right, size: 18, color: AssimilisBrand.faint),
        ]),
      ),
    );
  }
}

/// PLAN: one page for everything with a time or a place in the work: today, the calendar, the player's own timetable,
/// skills, gym programme, weekly score, and the library of what was made. All of it is theirs to edit.
class PlanView extends StatefulWidget {
  static const calendar = 1, week = 2, gym = 4, library = 6;
  final int initialTab;
  const PlanView({super.key, this.initialTab = 0});
  @override
  State<PlanView> createState() => _PlanViewState();
}

class _PlanViewState extends State<PlanView> {
  static const _tabs = ['TODAY', 'CALENDAR', 'WEEK', 'SKILLS', 'GYM', 'SCORE', 'LIBRARY'];
  late int _tab = widget.initialTab;
  int? _day;
  String? _mode;
  int? _gymDay;
  PlanHours _hours = const PlanHours();

  HesController get hes => HesController.to;
  Plan get p => Plan(hes.e);

  @override
  Widget build(BuildContext context) => Obx(() {
        hes.rev.value;
        final has = p.exists;
        return HesPage(
          title: 'Plan',
          subtitle: 'TODAY · CALENDAR · TIMETABLE · LIBRARY',
          actions: [_menu(has)],
          fab: !has || !const {0, 2, 3}.contains(_tab)
              ? null
              : FloatingActionButton.small(
                  backgroundColor: Hes.gold,
                  tooltip: _tab == 3 ? 'Add a skill' : 'Add a block',
                  onPressed: () => _tab == 3 ? _editSkill(null) : _editBlock(null, _tab == 0 ? p.weekday : _day ?? p.weekday, _tab == 0 ? p.mode : _mode ?? p.mode),
                  child: const Icon(Icons.add, color: Colors.black),
                ),
          body: Column(children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
              child: Row(children: [
                for (final (i, t) in _tabs.indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: Text(t), selected: _tab == i, onSelected: (_) => setState(() => _tab = i)),
                  ),
              ]),
            ),
            Expanded(
              child: switch (_tab) {
                PlanView.calendar => const CalendarBody(),
                PlanView.library => const LibraryBody(),
                _ => ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 90), children: [
                    if (_tab == 0) const ComingUp(),
                    ...has ? switch (_tab) { 0 => _today(), 2 => _week(), 3 => _skills(), 4 => _gym(), _ => _score() } : _setup(),
                  ]),
              },
            ),
          ]),
        );
      });

  // ── First plan ──

  List<Widget> _setup() => [
        SysPanel(
          accent: Hes.gold,
          child: Text(
            'Tell HES your hours and it makes a first timetable with four kinds of day: normal, school, work, and a short list for when things go wrong. '
            'Its main blocks become your daily quests. Change, rename or delete any of it.',
            style: AssimilisBrand.body(13),
          ),
        ),
        const SysHeader('Your hours'),
        PlanHoursForm(_hours, (h) => setState(() => _hours = h)),
        const SizedBox(height: 14),
        FilledButton(onPressed: () => _install(p.importMap(_hours.starter())), child: const Text('MAKE MY PLAN')),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _paste, child: const Text('PASTE A SHARED PLAN')),
        if (p.canUndo) TextButton(onPressed: _undo, child: const Text('BRING BACK MY LAST PLAN')),
        Text('Or tell the Core about your week and ask it to make your plan.', style: AssimilisBrand.label(10)),
      ];

  Future<void> _install(String? err) async {
    if (err != null) return Hes.toast(err);
    await hes.planChanged();
    if (mounted) setState(() => _tab = 0);
  }

  Future<void> _undo() async {
    p.undo();
    await hes.planChanged();
  }

  Widget _menu(bool has) => PopupMenuButton<String>(
        icon: const Icon(Icons.more_vert),
        onSelected: (v) async {
          switch (v) {
            case 'alarms':
              final on = !p.alarmsOn;
              await hes.syncPlanAlarms(on: on);
              if (on && !await HesNative.canExactAlarm()) {
                Hes.toast('Allow "Alarms & reminders" for HES so they ring on time.');
                await HesNative.openExactAlarmSettings();
              }
            case 'share':
              await _share('hes-plan.json', p.exportText());
            case 'csv':
              await _share('timetable.csv', p.csv());
            case 'paste':
              await _paste();
            case 'undo':
              await _undo();
            case 'off':
              p.on = !p.on;
              await hes.planChanged();
            case 'delete':
              final ok = await _ask('Delete this plan?', 'Your usual daily quests come back. You can bring the plan back from this screen.');
              if (!ok) return;
              await hes.syncPlanAlarms(on: false);
              p.remove();
              await hes.planChanged();
          }
        },
        itemBuilder: (_) => [
          if (has) ...[
            PopupMenuItem(value: 'alarms', child: Text(p.alarmsOn ? 'Turn plan alarms off' : 'Ring my plan alarms')),
            const PopupMenuItem(value: 'csv', child: Text('Timetable for a spreadsheet')),
            const PopupMenuItem(value: 'share', child: Text('Share this plan')),
          ],
          const PopupMenuItem(value: 'paste', child: Text('Paste a shared plan')),
          if (p.canUndo) const PopupMenuItem(value: 'undo', child: Text('Go back to my last plan')),
          if (has) ...[
            PopupMenuItem(value: 'off', child: Text(p.on ? 'Pause the plan' : 'Use the plan again')),
            const PopupMenuItem(value: 'delete', child: Text('Delete the plan')),
          ],
        ],
      );

  Future<void> _share(String name, String text) async {
    final f = File('${(await getTemporaryDirectory()).path}/$name');
    await f.writeAsString(text);
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: 'HES plan'));
  }

  Future<bool> _ask(String title, String body) async =>
      await Get.dialog<bool>(Theme(
        data: Hes.theme(),
        child: AlertDialog(title: Text(title), content: Text(body), actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('YES')),
        ]),
      )) ??
      false;

  Future<void> _paste() async {
    final c = TextEditingController(text: (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '');
    final ok = await Get.dialog<bool>(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: const Text('Paste a plan'),
        content: TextField(controller: c, minLines: 4, maxLines: 8, style: AssimilisBrand.label(10), decoration: const InputDecoration(hintText: 'The text of a hes-plan.json file')),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('USE THIS PLAN')),
        ],
      ),
    ));
    if (ok == true) await _install(p.importText(c.text));
  }

  // ── Today and week ──

  List<Widget> _today() => [
        if (!p.on) const HudNote('The plan is paused. Your usual daily quests are in use.'),
        Wrap(spacing: 6, children: [
          for (final m in p.modes)
            ChoiceChip(
              label: Text(m.name.toUpperCase()),
              selected: p.mode == m.id,
              selectedColor: (m.id == Plan.rescue ? Hes.red : Hes.gold).withValues(alpha: 0.3),
              onSelected: (_) {
                p.setMode(m.id);
                hes.planChanged();
              },
            ),
        ]),
        const SizedBox(height: 8),
        SysPanel(
          accent: Hes.gold,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${Plan.dayNames[p.weekday - 1].toUpperCase()}${p.theme(p.weekday).isEmpty ? '' : ' · ${p.theme(p.weekday).toUpperCase()}'}', style: AssimilisBrand.label(11, color: Hes.gold)),
            const SizedBox(height: 4),
            Text(p.nowLine(), style: AssimilisBrand.body(14)),
          ]),
        ),
        const SizedBox(height: 8),
        ..._rows(p.weekday, p.mode, live: true),
      ];

  List<Widget> _week() {
    final d = _day ?? p.weekday, m = _mode ?? p.defaultMode(d);
    return [
      Wrap(spacing: 6, children: [
        for (var i = 1; i <= 7; i++) ChoiceChip(label: Text(Plan.dayNames[i - 1].substring(0, 3).toUpperCase()), selected: d == i, onSelected: (_) => setState(() => _day = i)),
      ]),
      Wrap(spacing: 6, children: [
        for (final x in p.modes)
          GestureDetector(
            onLongPress: () async {
              final n = await _text('Rename this mode', x.name);
              if (n == null) return;
              p.renameMode(x.id, n);
              hes.changed();
            },
            child: ChoiceChip(label: Text(x.name.toUpperCase()), selected: m == x.id, onSelected: (_) => setState(() => _mode = x.id)),
          ),
      ]),
      Row(children: [
        Expanded(child: Text(p.theme(d).isEmpty ? 'No theme for ${Plan.dayNames[d - 1]}' : 'Theme: ${p.theme(d)}', style: AssimilisBrand.label(11))),
        TextButton(
          onPressed: () async {
            final n = await _text('Theme for ${Plan.dayNames[d - 1]}', p.theme(d));
            if (n == null) return;
            p.setTheme(d, n);
            await hes.planChanged();
          },
          child: const Text('THEME'),
        ),
        if (p.defaultMode(d) != m)
          TextButton(
            onPressed: () {
              p.setDefaultMode(d, m);
              hes.planChanged();
            },
            child: Text('USE FOR ${Plan.dayNames[d - 1].substring(0, 3).toUpperCase()}'),
          ),
      ]),
      ..._rows(d, m),
      if (p.seasonLine.isNotEmpty) Text('${p.seasonLine}. Your week changes by itself.', style: AssimilisBrand.label(10)),
      Text('Tap a line to change it. Hold a mode to rename it.', style: AssimilisBrand.label(9)),
    ];
  }

  List<Widget> _rows(int day, String mode, {bool live = false}) {
    final l = p.day(day, mode);
    if (l.isEmpty) return const [HudNote('Nothing here yet. Tap + to add a block.')];
    final now = live ? p.now.now?.id : null;
    return [
      for (final b in l)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SysPanel(
            accent: b.id == now ? Hes.gold : _kindColor(b.kind).withValues(alpha: 0.55),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            onTap: () => _editBlock(b, day, mode),
            child: Row(children: [
              Icon(_kindIcon(b.kind), size: 18, color: _kindColor(b.kind)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${b.id == now ? 'NOW · ' : ''}${_span(b)}', style: AssimilisBrand.label(9.5, color: b.id == now ? Hes.gold : AssimilisBrand.muted)),
                  Text(p.titleOf(b, day), style: AssimilisBrand.body(13)),
                ]),
              ),
              if (b.alarm) const Icon(Icons.alarm, size: 15, color: AssimilisBrand.muted),
              if (b.quest) ...[const SizedBox(width: 6), _questMark(b, live)],
            ]),
          ),
        ),
    ];
  }

  Widget _questMark(PlanBlock b, bool live) {
    final q = live ? hes.e.todaysDailies.where((q) => q.id == 'p-${b.kind.name}-${b.id}-${hes.e.today}').firstOrNull : null;
    if (q == null) return const Icon(Icons.flag_outlined, size: 17, color: Hes.gold);
    return IconButton(
      visualDensity: VisualDensity.compact,
      tooltip: q.completed ? 'Done' : 'Mark done',
      icon: Icon(q.completed ? Icons.check_circle : Icons.radio_button_unchecked, color: q.completed ? Hes.green : Hes.gold),
      onPressed: q.completed
          ? null
          : () {
              hes.announce(hes.e.completeQuest(q.id));
              hes.changed();
              hes.pushGuard();
            },
    );
  }

  Future<String?> _text(String title, String now, {String hint = '', int lines = 1}) {
    final c = TextEditingController(text: now);
    return Get.dialog<String>(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, minLines: lines, maxLines: lines == 1 ? 1 : 10, decoration: InputDecoration(hintText: hint)),
        actions: [
          TextButton(onPressed: () => Get.back(), child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: c.text.trim()), child: const Text('SAVE')),
        ],
      ),
    ));
  }

  void _editBlock(PlanBlock? had, int day, String mode) {
    final b = had ?? PlanBlock(id: p.newId(), title: '', days: [day], modes: [mode]);
    final title = TextEditingController(text: b.title);
    Get.dialog(Theme(
      data: Hes.theme(),
      child: StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(had == null ? 'New block' : 'Change this block'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: title, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'What you do', helperText: '{theme} becomes the day\'s theme')),
              const SizedBox(height: 8),
              Wrap(spacing: 6, children: [
                ActionChip(
                  label: Text(b.from == null ? 'Any time' : 'From ${Plan.clock(b.from!)}'),
                  onPressed: () async {
                    final v = await _pickTime(ctx, b.from);
                    if (v != null) set(() => b.from = v);
                  },
                ),
                if (b.from != null)
                  ActionChip(
                    label: Text(b.to == null ? 'No end' : 'To ${Plan.clock(b.to!)}'),
                    onPressed: () async {
                      final v = await _pickTime(ctx, b.to ?? b.from! + 60);
                      if (v != null) set(() => b.to = v);
                    },
                  ),
                if (b.from != null) ActionChip(label: const Text('Clear time'), onPressed: () => set(() => b.from = b.to = null)),
              ]),
              Text('DAYS', style: AssimilisBrand.label(9)),
              Wrap(spacing: 4, children: [
                for (var i = 1; i <= 7; i++)
                  FilterChip(label: Text(Plan.dayNames[i - 1].substring(0, 2)), showCheckmark: false, selected: b.days.contains(i), onSelected: (v) => set(() => v ? b.days.add(i) : b.days.remove(i))),
              ]),
              Text('MODES', style: AssimilisBrand.label(9)),
              Wrap(spacing: 4, children: [
                for (final m in p.modes)
                  FilterChip(label: Text(m.name), showCheckmark: false, selected: b.modes.contains(m.id), onSelected: (v) => set(() => v ? b.modes.add(m.id) : b.modes.remove(m.id))),
              ]),
              Text('KIND AND STAT', style: AssimilisBrand.label(9)),
              Row(children: [
                Expanded(
                  child: DropdownButton<BlockKind>(
                    isExpanded: true,
                    value: b.kind,
                    items: [for (final k in BlockKind.values) DropdownMenuItem(value: k, child: Text(k.name))],
                    onChanged: (v) => set(() => b.kind = v ?? b.kind),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButton<StatId>(
                    isExpanded: true,
                    value: b.stat,
                    items: [for (final k in StatId.values) DropdownMenuItem(value: k, child: Text(k.name))],
                    onChanged: (v) => set(() => b.stat = v ?? b.stat),
                  ),
                ),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Daily quest'),
                subtitle: Text('The first ${Plan.maxQuests} of the day count', style: AssimilisBrand.label(9)),
                value: b.quest,
                onChanged: (v) => set(() => b.quest = v),
              ),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Alarm when it starts'), value: b.alarm, onChanged: b.from == null ? null : (v) => set(() => b.alarm = v)),
            ]),
          ),
          actions: [
            if (had != null)
              TextButton(
                onPressed: () {
                  p.drop(b.id);
                  Get.back();
                  hes.planChanged();
                },
                child: const Text('DELETE'),
              ),
            TextButton(onPressed: Get.back, child: const Text('CANCEL')),
            FilledButton(
              onPressed: () {
                b.title = title.text;
                final err = p.save(b);
                if (err != null) return Hes.toast(err);
                Get.back();
                hes.planChanged();
              },
              child: const Text('SAVE'),
            ),
          ],
        ),
      ),
    ));
  }

  // ── Skills ──

  List<Widget> _skills() {
    final e = hes.e, groups = p.skillGroups;
    if (groups.isEmpty) {
      return const [HudNote('List the skills you are building: the share of your time each one gets, the steps in order, and what you will make. Tap +, or ask the Core to write the list with you.')];
    }
    return [
      for (final g in groups.entries) ...[
        SysHeader(g.key),
        for (final k in g.value) _skill(e, k),
      ],
    ];
  }

  Widget _skill(HesEngine e, Skill k) {
    final d = p.skillPlan(k.id), steps = (d['steps'] as List?) ?? const [], done = (d['done'] as num?)?.toInt() ?? 0;
    final share = (d['share'] as num?)?.toDouble() ?? 0, next = p.nextStep(k.id), color = e.isRusty(k) ? Hes.red : Hes.statColor(k.stat);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SysPanel(
        accent: color,
        onTap: () => _editSkill(k),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(k.name, style: AssimilisBrand.body(14, w: FontWeight.w600))),
            Text('LV ${k.level}${share == 0 ? '' : ' · ${share.toStringAsFixed(share == share.roundToDouble() ? 0 : 1)}% OF TIME'}', style: AssimilisBrand.label(9.5, color: color)),
          ]),
          if (e.isRusty(k)) Text('RUSTY: practise to restore', style: AssimilisBrand.label(9, color: Hes.red)),
          if (steps.isNotEmpty) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: (done / steps.length).clamp(0, 1), minHeight: 3, color: color, backgroundColor: AssimilisBrand.line),
            const SizedBox(height: 4),
            Text(next == null ? 'All ${steps.length} steps learned' : 'Step ${done + 1} of ${steps.length}: $next', style: AssimilisBrand.body(12)),
          ],
          if ('${d['make'] ?? ''}'.isNotEmpty) Text('Make: ${d['make']}', style: AssimilisBrand.label(10)),
          Wrap(alignment: WrapAlignment.end, spacing: 6, children: [
            TextButton(
              onPressed: () {
                hes.announce(e.practiceSkill(k.id));
                hes.changed();
              },
              child: const Text('PRACTISED'),
            ),
            if (next != null)
              TextButton(
                onPressed: () {
                  hes.announce(p.finishStep(k.id));
                  hes.changed();
                },
                child: const Text('STEP LEARNED'),
              ),
          ]),
        ]),
      ),
    );
  }

  void _editSkill(Skill? k) {
    final d = k == null ? const <String, dynamic>{} : p.skillPlan(k.id);
    final name = TextEditingController(text: k?.name ?? ''), group = TextEditingController(text: '${d['group'] ?? ''}');
    final share = TextEditingController(text: d['share'] == null || d['share'] == 0 ? '' : '${d['share']}');
    final steps = TextEditingController(text: ((d['steps'] as List?) ?? const []).join('\n'));
    final make = TextEditingController(text: '${d['make'] ?? ''}'), why = TextEditingController(text: '${d['why'] ?? ''}');
    var stat = k?.stat ?? StatId.INT;
    Get.dialog(Theme(
      data: Hes.theme(),
      child: StatefulBuilder(
        builder: (_, set) => AlertDialog(
          title: Text(k == null ? 'New skill' : 'Change this skill'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Skill')),
              TextField(controller: group, decoration: const InputDecoration(labelText: 'Group (e.g. Mastery 1)')),
              TextField(controller: share, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Share of your study time, %')),
              TextField(controller: steps, minLines: 3, maxLines: 8, decoration: const InputDecoration(labelText: 'Learn in this order, one step a line')),
              TextField(controller: make, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'What you will make')),
              TextField(controller: why, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'Why')),
              const SizedBox(height: 8),
              Wrap(spacing: 4, children: [for (final x in StatId.values) ChoiceChip(label: Text(x.name), selected: x == stat, onSelected: (_) => set(() => stat = x))]),
            ]),
          ),
          actions: [
            if (k != null)
              TextButton(
                onPressed: () {
                  p.dropSkill(k.id);
                  hes.changed();
                  Get.back();
                },
                child: const Text('DELETE'),
              ),
            TextButton(onPressed: Get.back, child: const Text('CANCEL')),
            FilledButton(
              onPressed: () {
                final n = name.text.trim();
                if (n.isEmpty) return Hes.toast('Name the skill.');
                final skill = k ?? hes.e.addSkill(n, stat);
                skill
                  ..name = n
                  ..stat = stat;
                p.setSkillPlan(skill.id, {
                  ...d,
                  'group': group.text,
                  'share': double.tryParse(share.text.replaceAll(',', '.')) ?? 0,
                  'steps': steps.text.split('\n'),
                  'make': make.text,
                  'why': why.text,
                });
                hes.changed();
                Get.back();
              },
              child: const Text('SAVE'),
            ),
          ],
        ),
      ),
    ));
  }

  // ── Gym ──

  List<Widget> _gym() {
    final d = _gymDay ?? p.weekday, g = p.gymDay(d), today = d == p.weekday;
    final done = {for (final x in p.gymLog) if (x['day'] == hes.e.today) '${x['ex']}'.toLowerCase()};
    return [
      Wrap(spacing: 6, children: [
        for (var i = 1; i <= 7; i++)
          ChoiceChip(
            label: Text(Plan.dayNames[i - 1].substring(0, 3).toUpperCase(), style: TextStyle(color: p.gymDay(i) == null ? AssimilisBrand.faint : null)),
            selected: d == i,
            onSelected: (_) => setState(() => _gymDay = i),
          ),
      ]),
      SysHeader(g == null ? 'Rest day' : g.name.isEmpty ? 'Training' : g.name, color: Hes.statColor(StatId.STR), trailing: TextButton(onPressed: () => _editGym(d), child: Text(g == null ? 'ADD' : 'CHANGE'))),
      if (g == null) const HudNote('No training on this day. A walk still counts.'),
      if (g != null)
        for (final x in g.items)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: SysPanel(
              accent: today && done.contains('${x['name']}'.toLowerCase()) ? Hes.green : Hes.statColor(StatId.STR),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              onTap: today ? () => _lift(x) : null,
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${x['name']}', style: AssimilisBrand.body(13.5, w: FontWeight.w600)),
                    Text(p.advice(x), style: AssimilisBrand.label(10)),
                  ]),
                ),
                if (today) Icon(done.contains('${x['name']}'.toLowerCase()) ? Icons.check_circle : Icons.add_circle_outline, color: done.contains('${x['name']}'.toLowerCase()) ? Hes.green : Hes.gold),
              ]),
            ),
          ),
      if (g != null && today)
        FilledButton(
          onPressed: done.isEmpty
              ? null
              : () {
                  final out = p.finishGym();
                  if (out.isEmpty) Hes.toast('This session is already counted.');
                  hes.announce(out);
                  hes.changed();
                  hes.pushGuard();
                },
          child: const Text('FINISH SESSION'),
        ),
      const SizedBox(height: 6),
      Text('Stop a set with 1 or 2 good reps left. Pain in a joint means rest, not push. Body photos and measurements stay in your vault on this phone.', style: AssimilisBrand.label(9)),
    ];
  }

  Future<void> _lift(Map<String, dynamic> x) async {
    final last = p.lastLift('${x['name']}');
    final kg = TextEditingController(text: last == null || last['kg'] == 0 ? '' : '${last['kg']}'), reps = TextEditingController();
    await Get.dialog(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: Text('${x['name']}'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p.advice(x), style: AssimilisBrand.label(10)),
          TextField(controller: kg, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Weight in kg (empty = bodyweight)')),
          TextField(controller: reps, autofocus: true, keyboardType: TextInputType.text, decoration: const InputDecoration(labelText: 'Reps of each set', hintText: '12 10 9')),
        ]),
        actions: [
          TextButton(onPressed: Get.back, child: const Text('CANCEL')),
          FilledButton(
            onPressed: () {
              final r = [for (final m in RegExp(r'\d+').allMatches(reps.text)) int.parse(m.group(0)!)];
              if (r.isEmpty) return Hes.toast('Write the reps of each set, like 12 10 9.');
              p.logLift('${x['name']}', double.tryParse(kg.text.replaceAll(',', '.')) ?? 0, r);
              hes.changed();
              Get.back();
            },
            child: const Text('LOG'),
          ),
        ],
      ),
    ));
  }

  void _editGym(int d) {
    final g = p.gymDay(d);
    final name = TextEditingController(text: g?.name ?? '');
    final items = TextEditingController(text: [for (final x in g?.items ?? const <Map<String, dynamic>>[]) '${x['name']}, ${x['sets']}x${x['low']}-${x['high']}'].join('\n'));
    Get.dialog(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: Text('Training on ${Plan.dayNames[d - 1]}'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name (e.g. Upper body)')),
            TextField(controller: items, minLines: 4, maxLines: 10, decoration: const InputDecoration(labelText: 'One exercise a line', hintText: 'Squat, 3x8-12')),
          ]),
        ),
        actions: [
          TextButton(onPressed: Get.back, child: const Text('CANCEL')),
          FilledButton(
            onPressed: () {
              p.setGymDay(d, name.text, [for (final l in items.text.split('\n')) if (l.trim().isNotEmpty) parseExercise(l)]);
              hes.changed();
              Get.back();
            },
            child: const Text('SAVE'),
          ),
        ],
      ),
    ));
  }

  // ── Score ──

  List<Widget> _score() {
    final w = p.week, failing = p.failing.toSet();
    final passed = p.criteria.where((c) => p.score(w, c.id) == true).length;
    return [
      SysHeader('Week of $w', color: Hes.gold, trailing: Text('$passed / ${p.criteria.length}', style: AssimilisBrand.label(11, color: Hes.gold))),
      for (final c in p.criteria)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SysPanel(
            accent: switch (p.score(w, c.id)) { true => Hes.green, false => Hes.red, null => AssimilisBrand.line },
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.text, style: AssimilisBrand.body(13)),
                  if (failing.contains(c.text)) Text('Missed two weeks running: change the plan here.', style: AssimilisBrand.label(9.5, color: Hes.red)),
                ]),
              ),
              IconButton(tooltip: 'Yes', onPressed: () => _mark(w, c.id, true), icon: Icon(Icons.check, color: p.score(w, c.id) == true ? Hes.green : AssimilisBrand.faint)),
              IconButton(tooltip: 'No', onPressed: () => _mark(w, c.id, false), icon: Icon(Icons.close, color: p.score(w, c.id) == false ? Hes.red : AssimilisBrand.faint)),
            ]),
          ),
        ),
      OutlinedButton(
        onPressed: () async {
          final t = await _text('What makes a good week? One a line', p.criteria.map((c) => c.text).join('\n'), lines: 5);
          if (t == null) return;
          p.setCriteria(t.split('\n'));
          hes.changed();
        },
        child: const Text('CHANGE THE LIST'),
      ),
      Text('Score it once a week. A line missed two weeks running means the plan needs changing, not that you need to try harder.', style: AssimilisBrand.label(9)),
    ];
  }

  void _mark(String w, String id, bool v) {
    p.setScore(w, id, p.score(w, id) == v ? null : v);
    hes.changed();
  }
}

/// "Squat, 3x8-12" → name, sets and rep range (3 sets of 8 to 12 when not given).
Map<String, dynamic> parseExercise(String line) {
  final m = RegExp(r'^(.*?)[,:]?\s*(\d{1,2})\s*[x×]\s*(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?\s*$').firstMatch(line.trim());
  if (m == null) return {'name': line.trim(), 'sets': 3, 'low': 8, 'high': 12};
  final low = int.parse(m.group(3)!);
  return {'name': m.group(1)!.trim(), 'sets': int.parse(m.group(2)!), 'low': low, 'high': int.parse(m.group(4) ?? '$low')};
}
