import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../brain/actions.dart';
import '../engine/calendar.dart';
import '../engine/jobs.dart';
import '../engine/plan.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'hes_ui.dart';

Color calColor(String kind) => switch (kind) {
      'event' => Hes.blue,
      'plan' => Hes.purple,
      'alarm' => Hes.gold,
      'reminder' => const Color(0xFFF472B6),
      'job' => Hes.green,
      _ => AssimilisBrand.faint,
    };

IconData calIcon(String kind) => switch (kind) {
      'event' => Icons.event,
      'plan' => Icons.view_timeline_outlined,
      'alarm' => Icons.alarm,
      'reminder' => Icons.notifications_active_outlined,
      'job' => Icons.schedule_send,
      _ => Icons.check,
    };

String calName(String kind) => switch (kind) {
      'event' => 'Event',
      'plan' => 'From your timetable',
      'alarm' => 'Alarm',
      'reminder' => 'Reminder',
      'job' => 'HES does this',
      _ => 'Done',
    };

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
String _clock(DateTime t) => Plan.clock(t.hour * 60 + t.minute);
DateTime _d(DateTime t, [int add = 0]) => DateTime(t.year, t.month, t.day + add);

/// CALENDAR: day by the hour, week, month and year. Events, reminders, alarms, jobs, the timetable and what was done.
class CalendarBody extends StatefulWidget {
  final int initialView;
  const CalendarBody({super.key, this.initialView = 0});
  @override
  State<CalendarBody> createState() => _CalendarBodyState();
}

class _CalendarBodyState extends State<CalendarBody> {
  static const hour = 58.0;
  late int view = widget.initialView; // day | week | month | year
  DateTime at = _d(DateTime.now());
  bool showPlan = true;
  List<Map<String, dynamic>> events = const [];
  (DateTime, DateTime)? loaded;
  final _scroll = ScrollController(initialScrollOffset: (DateTime.now().hour - 2).clamp(0, 16) * hour);
  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    unawaited(hes.refreshPopups().then((_) => mounted ? setState(() {}) : null).catchError((_) => null));
    unawaited(_load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    final (a, b) = switch (view) {
      3 => (DateTime(at.year), DateTime(at.year + 1)),
      2 => (DateTime(at.year, at.month, -6), DateTime(at.year, at.month + 1, 8)),
      _ => (_d(at, -8), _d(at, 9)),
    };
    final l = loaded;
    if (!force && l != null && !a.isBefore(l.$1) && !b.isAfter(l.$2)) return;
    final got = await HesNative.calendarRange(a, b);
    if (!mounted) return;
    setState(() {
      events = got;
      loaded = (a, b);
    });
  }

  void _go(DateTime d, {int? v}) {
    setState(() {
      at = _d(d);
      view = v ?? view;
    });
    unawaited(_load());
  }

  void _step(int n) => _go(switch (view) {
        3 => DateTime(at.year + n, at.month),
        2 => DateTime(at.year, at.month + n),
        1 => _d(at, 7 * n),
        _ => _d(at, n),
      });

  String get _title => switch (view) {
        3 => '${at.year}',
        2 => '${_months[at.month - 1]} ${at.year}',
        1 => () {
            final a = _d(at, 1 - at.weekday), b = _d(a, 6);
            return '${a.day} ${_months[a.month - 1].substring(0, 3)} – ${b.day} ${_months[b.month - 1].substring(0, 3)}';
          }(),
        _ => '${Plan.dayNames[at.weekday - 1]} ${at.day} ${_months[at.month - 1].substring(0, 3)}',
      };

  @override
  Widget build(BuildContext context) => Obx(() {
        hes.rev.value;
        hes.popupsRev.value;
        final cal = HesCalendar(hes.state, Plan(hes.e), popups: hes.popups, events: events), today = _d(DateTime.now());
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: Row(children: [
              Expanded(
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  segments: const [ButtonSegment(value: 0, label: Text('Day')), ButtonSegment(value: 1, label: Text('Week')), ButtonSegment(value: 2, label: Text('Month')), ButtonSegment(value: 3, label: Text('Year'))],
                  selected: {view},
                  onSelectionChanged: (v) => _go(at, v: v.first),
                ),
              ),
              IconButton(tooltip: 'Add', icon: const Icon(Icons.add_circle_outline, color: Hes.gold), onPressed: () => _add(_defaultTime())),
            ]),
          ),
          Row(children: [
            IconButton(tooltip: 'Earlier', icon: const Icon(Icons.chevron_left), onPressed: () => _step(-1)),
            Expanded(child: Text(_title, textAlign: TextAlign.center, style: AssimilisBrand.display(15, color: Hes.sysSoft))),
            if (at != today) TextButton(onPressed: () => _go(today), child: const Text('TODAY')),
            if (view < 2) IconButton(tooltip: showPlan ? 'Hide the timetable' : 'Show the timetable', icon: Icon(showPlan ? Icons.layers : Icons.layers_outlined, size: 20), onPressed: () => setState(() => showPlan = !showPlan)),
            IconButton(tooltip: 'Later', icon: const Icon(Icons.chevron_right), onPressed: () => _step(1)),
          ]),
          Expanded(
            child: GestureDetector(
              onHorizontalDragEnd: (x) => (x.primaryVelocity ?? 0).abs() > 250 ? _step((x.primaryVelocity ?? 0) < 0 ? 1 : -1) : null,
              child: switch (view) { 0 => _dayView(cal), 1 => _weekView(cal), 2 => _monthView(cal), _ => _yearView(cal) },
            ),
          ),
        ]);
      });

  DateTime _defaultTime() {
    final n = DateTime.now();
    return at == _d(n) ? DateTime(at.year, at.month, at.day, (n.hour + 1).clamp(0, 23)) : DateTime(at.year, at.month, at.day, 9);
  }

  // ── Day ──

  Widget _allDay(CalItem x) => Padding(
        padding: const EdgeInsets.fromLTRB(56, 2, 12, 2),
        child: InkWell(
          onTap: () => _open(x),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(color: calColor(x.kind).withValues(alpha: 0.18), border: Border(left: BorderSide(color: calColor(x.kind), width: 3))),
            child: Row(children: [Expanded(child: Text(x.title, style: AssimilisBrand.body(12.5), maxLines: 1, overflow: TextOverflow.ellipsis))]),
          ),
        ),
      );

  Widget _dayView(HesCalendar cal) {
    final items = cal.on(at, planBlocks: showPlan), now = DateTime.now();
    final placed = HesCalendar.lanes(items);
    double y(DateTime t) => t.isBefore(at) ? 0 : (t.isAfter(_d(at, 1)) || t == _d(at, 1) ? 24 * hour : (t.hour + t.minute / 60) * hour);
    return Column(children: [
      for (final x in items.where((x) => x.allDay).take(4)) _allDay(x),
      Expanded(
        child: SingleChildScrollView(
          controller: _scroll,
          child: LayoutBuilder(builder: (_, box) {
            final w = box.maxWidth - 56 - 10;
            return SizedBox(
              height: 24 * hour + 20,
              child: Stack(children: [
                for (var h = 0; h < 24; h++)
                  Positioned(
                    top: h * hour,
                    left: 0,
                    right: 0,
                    height: hour,
                    child: InkWell(
                      onTap: () => _add(DateTime(at.year, at.month, at.day, h)),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(width: 50, child: Text(h == 0 ? '' : Plan.clock(h * 60), textAlign: TextAlign.right, style: AssimilisBrand.label(9))),
                        const SizedBox(width: 6),
                        Expanded(child: Container(height: 1, color: AssimilisBrand.line)),
                      ]),
                    ),
                  ),
                for (final p in placed)
                  Positioned(
                    top: y(p.item.start),
                    left: 56 + w / p.lanes * p.lane,
                    width: w / p.lanes - 3,
                    height: (y(p.item.until) - y(p.item.start)).clamp(24, 24 * hour).toDouble() - 2,
                    child: _block(p.item),
                  ),
                if (at == _d(now))
                  Positioned(top: y(now), left: 50, right: 8, child: Row(children: [const CircleAvatar(radius: 4, backgroundColor: Hes.red), Expanded(child: Container(height: 1.5, color: Hes.red))])),
              ]),
            );
          }),
        ),
      ),
    ]);
  }

  Widget _block(CalItem x) {
    final c = calColor(x.kind);
    return InkWell(
      onTap: () => _open(x),
      child: Container(
        clipBehavior: Clip.hardEdge,
        padding: const EdgeInsets.fromLTRB(6, 3, 4, 2),
        decoration: BoxDecoration(color: c.withValues(alpha: x.kind == 'plan' ? 0.10 : 0.20), border: Border(left: BorderSide(color: c, width: 3))),
        child: Text('${x.waits ? 'NEEDS YOUR YES · ' : ''}${x.title}  ${_clock(x.start)}', style: AssimilisBrand.body(11.5, color: x.kind == 'done' ? AssimilisBrand.muted : AssimilisBrand.text), overflow: TextOverflow.fade),
      ),
    );
  }

  // ── Week ──

  Widget _weekView(HesCalendar cal) {
    final first = _d(at, 1 - at.weekday), today = _d(DateTime.now());
    return ListView(padding: const EdgeInsets.fromLTRB(14, 4, 14, 40), children: [
      for (var i = 0; i < 7; i++)
        () {
          final d = _d(first, i), l = cal.on(d, planBlocks: showPlan).where((x) => x.kind != 'done').toList();
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SysPanel(
              accent: d == today ? Hes.gold : Hes.sys,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              onTap: () => _go(d, v: 0),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 44,
                  child: Column(children: [
                    Text(Plan.dayNames[i].substring(0, 3).toUpperCase(), style: AssimilisBrand.label(10, color: d == today ? Hes.gold : AssimilisBrand.muted)),
                    Text('${d.day}', style: AssimilisBrand.display(20, color: d == today ? Hes.gold : AssimilisBrand.text)),
                  ]),
                ),
                Expanded(
                  child: l.isEmpty
                      ? Padding(padding: const EdgeInsets.only(top: 12), child: Text('Free', style: AssimilisBrand.body(12, color: AssimilisBrand.faint)))
                      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          for (final x in l.take(8))
                            InkWell(
                              onTap: () => _open(x),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2.5),
                                child: Row(children: [
                                  Container(width: 7, height: 7, decoration: BoxDecoration(color: calColor(x.kind), shape: BoxShape.circle)),
                                  const SizedBox(width: 8),
                                  SizedBox(width: 62, child: Text(x.allDay ? 'All day' : _clock(x.start), style: AssimilisBrand.label(9.5))),
                                  Expanded(child: Text(x.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(12.5))),
                                ]),
                              ),
                            ),
                          if (l.length > 8) Text('and ${l.length - 8} more', style: AssimilisBrand.label(9.5)),
                        ]),
                ),
              ]),
            ),
          );
        }(),
    ]);
  }

  // ── Month and year ──

  Widget _monthView(HesCalendar cal) {
    final grid = HesCalendar.monthGrid(at), today = _d(DateTime.now()), rows = grid.length ~/ 7;
    return Column(children: [
      Row(children: [for (final n in Plan.dayNames) Expanded(child: Text(n.substring(0, 1), textAlign: TextAlign.center, style: AssimilisBrand.label(10)))]),
      const SizedBox(height: 4),
      for (var r = 0; r < rows; r++)
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final d in grid.sublist(r * 7, r * 7 + 7))
              Expanded(
                child: InkWell(
                  onTap: () => _go(d, v: 0),
                  onLongPress: () => _add(DateTime(d.year, d.month, d.day, 9)),
                  child: Container(
                    decoration: BoxDecoration(border: Border.all(color: d == today ? Hes.gold : AssimilisBrand.line, width: d == today ? 1.2 : 0.5), color: Hes.sys.withValues(alpha: 0.14 * cal.load(d))),
                    padding: const EdgeInsets.fromLTRB(3, 2, 2, 1),
                    clipBehavior: Clip.hardEdge,
                    child: SingleChildScrollView(
                      physics: const NeverScrollableScrollPhysics(),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${d.day}', style: AssimilisBrand.label(10.5, color: d.month != at.month ? AssimilisBrand.faint : (d == today ? Hes.gold : AssimilisBrand.text))),
                        for (final x in cal.on(d, planBlocks: false).where((x) => x.kind != 'done' && x.kind != 'alarm').take(4))
                          Container(
                            margin: const EdgeInsets.only(top: 1),
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            width: double.infinity,
                            color: calColor(x.kind).withValues(alpha: 0.25),
                            child: Text(x.title, maxLines: 1, overflow: TextOverflow.clip, softWrap: false, style: AssimilisBrand.body(8.5)),
                          ),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      const SizedBox(height: 8),
    ]);
  }

  Widget _yearView(HesCalendar cal) {
    final today = _d(DateTime.now());
    return GridView.count(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 40),
      crossAxisCount: 3,
      childAspectRatio: 0.82,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [
        for (var m = 1; m <= 12; m++)
          InkWell(
            onTap: () => _go(DateTime(at.year, m), v: 2),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_months[m - 1].substring(0, 3).toUpperCase(), style: AssimilisBrand.label(10.5, color: today.year == at.year && today.month == m ? Hes.gold : Hes.sysSoft)),
              const SizedBox(height: 3),
              Expanded(
                child: Column(children: [
                  for (final w in _chunks(HesCalendar.monthGrid(DateTime(at.year, m))))
                    Expanded(
                      child: Row(children: [
                        for (final d in w)
                          Expanded(
                            child: Container(
                              margin: const EdgeInsets.all(0.5),
                              alignment: Alignment.center,
                              color: d.month != m ? null : (d == today ? Hes.gold.withValues(alpha: 0.6) : Hes.sys.withValues(alpha: 0.05 + 0.6 * cal.load(d))),
                              child: d.month != m ? null : FittedBox(child: Text('${d.day}', style: AssimilisBrand.body(7.5))),
                            ),
                          ),
                      ]),
                    ),
                ]),
              ),
            ]),
          ),
      ],
    );
  }

  static List<List<DateTime>> _chunks(List<DateTime> l) => [for (var i = 0; i < l.length; i += 7) l.sublist(i, i + 7)];

  // ── Open and add ──

  Future<void> _open(CalItem x) async {
    await calItemSheet(context, x);
    await _load(force: true);
  }

  Future<void> _add(DateTime t) async {
    await calAddSheet(context, t);
    await hes.refreshPopups();
    await _load(force: true);
  }
}

Future<void> _sheet(BuildContext context, Widget child) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AssimilisBrand.panel,
      builder: (c) => Theme(data: Hes.theme(), child: SafeArea(child: Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(c).viewInsets.bottom), child: child))),
    );

/// What one thing on the calendar is, with what can be done to it.
Future<void> calItemSheet(BuildContext context, CalItem x) {
  final hes = HesController.to;
  final job = x.kind == 'job' ? Jobs(hes.state.ext).byId(x.id) : null;
  Future<DateTime?> pick() async {
    final d = await showDatePicker(context: context, initialDate: x.start, firstDate: DateTime.now().subtract(const Duration(days: 1)), lastDate: DateTime.now().add(const Duration(days: 730)));
    if (d == null || !context.mounted) return null;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(x.start));
    return t == null ? null : DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  void done(String? err, String ok) {
    Get.back();
    Hes.toast(err ?? ok);
  }

  return _sheet(
    context,
    Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Icon(calIcon(x.kind), color: calColor(x.kind)), const SizedBox(width: 8), Text(calName(x.kind).toUpperCase(), style: AssimilisBrand.label(11, color: calColor(x.kind)))]),
      const SizedBox(height: 8),
      Text(x.title, style: AssimilisBrand.body(16, w: FontWeight.w600)),
      Text('${Plan.dayNames[x.start.weekday - 1]} ${x.start.day} ${_months[x.start.month - 1]}${x.allDay ? '' : ', ${_clock(x.start)}${x.end == null ? '' : ' to ${_clock(x.until)}'}'}', style: AssimilisBrand.body(13, color: AssimilisBrand.muted)),
      if (job != null) ...[
        const SizedBox(height: 8),
        Text(Jobs.describe(job.action), style: AssimilisBrand.body(13)),
        if (job.result.isNotEmpty) Text('Last time: ${job.result}', style: AssimilisBrand.body(12, color: AssimilisBrand.muted)),
      ],
      const SizedBox(height: 14),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (x.waits)
          FilledButton(
              onPressed: () async {
                Get.back();
                await hes.approveJob(x.id);
              },
              child: const Text('APPROVE')),
        if (x.kind == 'event') ...[
          OutlinedButton(
              onPressed: () async {
                final t = await pick();
                if (t != null) done(await HesNative.changeEvent(x.id, start: t, end: t.add(x.until.difference(x.start))), 'Moved.');
              },
              child: const Text('MOVE')),
          OutlinedButton(
              onPressed: () async {
                if (await hes.askYes('Delete this event?', x.title, yes: 'DELETE')) done(await HesNative.changeEvent(x.id, delete: true), 'Deleted.');
              },
              child: const Text('DELETE')),
        ],
        if (job != null && job.open)
          OutlinedButton(
              onPressed: () async {
                final t = await pick();
                if (t == null) return;
                Jobs(hes.state.ext).put(job..at = t.millisecondsSinceEpoch);
                hes.changed();
                await hes.syncJobs();
                done(null, 'Moved.');
              },
              child: const Text('MOVE')),
        if (job != null)
          OutlinedButton(
              onPressed: () async {
                await hes.removeJob(x.id);
                done(null, 'Cancelled.');
              },
              child: Text(job.open ? 'CANCEL IT' : 'REMOVE')),
        if (x.kind == 'reminder') OutlinedButton(onPressed: () async => done(null, await hes.cancelPopup(x.id)), child: const Text('REMOVE')),
        if (x.kind == 'alarm')
          OutlinedButton(
              onPressed: () async {
                hes.state.alarms.where((a) => a.id == x.id).firstOrNull?.enabled = false;
                hes.changed();
                await hes.scheduleAlarms();
                done(null, 'Off.');
              },
              child: const Text('TURN OFF')),
      ]),
    ]),
  );
}

/// Adding something at a time: a reminder, an event, an alarm, or a message that goes out by itself.
Future<void> calAddSheet(BuildContext context, DateTime t, {String kind = 'reminder', String title = ''}) => _sheet(context, _AddForm(t, kind, title));

class _AddForm extends StatefulWidget {
  final DateTime at;
  final String kind, title;
  const _AddForm(this.at, this.kind, this.title);
  @override
  State<_AddForm> createState() => _AddFormState();
}

class _AddFormState extends State<_AddForm> {
  late DateTime at = widget.at;
  late String kind = widget.kind;
  late final title = TextEditingController(text: widget.title);
  final to = TextEditingController();
  String app = 'whatsapp';
  int minutes = 60;
  final days = <int>{};
  bool saving = false;

  Future<void> _save() async {
    final text = title.text.trim();
    if (text.isEmpty && kind != 'alarm') return Hes.toast('Write what it is first.');
    setState(() => saving = true);
    final hes = HesController.to, iso = at.toIso8601String(), week = days.toList()..sort();
    final a = switch (kind) {
      'event' => BrainAction('calendar', {'title': text, 'start': iso, 'minutes': minutes}),
      'alarm' => BrainAction('alarm', {'hour': at.hour, 'minute': at.minute, 'label': text.isEmpty ? 'Alarm' : text, 'days': week, if (text.isEmpty) 'wake': false}),
      'text' => BrainAction('schedule', {'at': iso, if (week.isNotEmpty) 'days': week, 'do': {'type': 'send_message', 'app': app, 'to': to.text.trim(), 'text': text}}),
      _ => BrainAction('alert', {
          'title': text,
          'at': iso,
          if (week.isNotEmpty) ...{'days': week, 'every': 1440},
          'buttons': InstantParser.reminderButtons,
        }),
    };
    final said = await hes.run(a) ?? 'Added.';
    Get.back();
    Hes.toast(said);
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 6, children: [
            for (final (k, n) in const [('reminder', 'Reminder'), ('event', 'Event'), ('text', 'Message someone'), ('alarm', 'Alarm')])
              ChoiceChip(label: Text(n), selected: kind == k, onSelected: (_) => setState(() => kind = k)),
          ]),
          const SizedBox(height: 10),
          if (kind == 'text') ...[
            Row(children: [
              Expanded(child: TextField(controller: to, decoration: const InputDecoration(hintText: 'Who? A contact or a number', isDense: true))),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: app,
                items: const [DropdownMenuItem(value: 'whatsapp', child: Text('WhatsApp')), DropdownMenuItem(value: 'sms', child: Text('Text'))],
                onChanged: (v) => setState(() => app = v ?? app),
              ),
            ]),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: title,
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(hintText: switch (kind) { 'text' => 'The exact words', 'event' => 'What is happening?', 'alarm' => 'Name (optional)', _ => 'What should I remind you about?' }),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ActionChip(
              avatar: const Icon(Icons.calendar_today, size: 14),
              label: Text('${Plan.dayNames[at.weekday - 1].substring(0, 3)} ${at.day} ${_months[at.month - 1].substring(0, 3)}'),
              onPressed: () async {
                final d = await showDatePicker(context: context, initialDate: at, firstDate: _d(DateTime.now()), lastDate: DateTime.now().add(const Duration(days: 730)));
                if (d != null) setState(() => at = DateTime(d.year, d.month, d.day, at.hour, at.minute));
              },
            ),
            ActionChip(
              avatar: const Icon(Icons.schedule, size: 14),
              label: Text(_clock(at)),
              onPressed: () async {
                final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(at));
                if (t != null) setState(() => at = DateTime(at.year, at.month, at.day, t.hour, t.minute));
              },
            ),
            if (kind == 'event')
              for (final m in const [30, 60, 120]) ChoiceChip(label: Text(m < 60 ? '$m min' : '${m ~/ 60} h'), selected: minutes == m, onSelected: (_) => setState(() => minutes = m)),
          ]),
          if (kind != 'event') ...[
            const SizedBox(height: 8),
            Text(days.isEmpty ? 'Once. Tap days to repeat it.' : 'Repeats on these days', style: AssimilisBrand.label(9.5)),
            Wrap(spacing: 4, children: [
              for (var d = 1; d <= 7; d++)
                FilterChip(label: Text(Plan.dayNames[d - 1].substring(0, 2)), selected: days.contains(d), showCheckmark: false, onSelected: (on) => setState(() => on ? days.add(d) : days.remove(d))),
            ]),
          ],
          const SizedBox(height: 14),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: saving ? null : _save, child: const Text('SAVE'))),
        ]),
      );
}

/// What is coming in the next days, on the TODAY tab: jobs that wait for a yes come first.
class ComingUp extends StatelessWidget {
  const ComingUp({super.key});
  @override
  Widget build(BuildContext context) {
    final hes = HesController.to, now = DateTime.now();
    final cal = HesCalendar(hes.state, Plan(hes.e), popups: hes.popups);
    final l = <CalItem>[
      for (var i = 0; i < 7; i++)
        for (final x in cal.on(_d(now, i), planBlocks: false))
          if (x.kind != 'done' && (x.start.isAfter(now) || x.waits) && !(x.kind == 'job' && const {'done', 'failed', 'missed'}.contains(x.note))) x,
    ]..sort((a, b) => a.waits != b.waits ? (a.waits ? -1 : 1) : a.start.compareTo(b.start));
    final seen = <String>{};
    final next = [for (final x in l) if (seen.add('${x.kind}${x.id}')) x].take(6).toList();
    String day(DateTime d) => _d(d) == _d(now) ? 'Today' : (_d(d) == _d(now, 1) ? 'Tomorrow' : Plan.dayNames[d.weekday - 1]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SysHeader('Coming up', color: Hes.green, trailing: TextButton(onPressed: () => calAddSheet(context, DateTime(now.year, now.month, now.day, (now.hour + 1).clamp(0, 23))), child: const Text('+ ADD'))),
      if (next.isEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Nothing yet. Say "remind me to…" or "at 5pm text mom…".', style: AssimilisBrand.body(12.5, color: AssimilisBrand.muted))),
      for (final x in next)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SysPanel(
            accent: x.waits ? Hes.gold : calColor(x.kind),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            onTap: () => calItemSheet(context, x),
            child: Row(children: [
              Icon(calIcon(x.kind), size: 18, color: calColor(x.kind)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(x.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(13, w: FontWeight.w600)),
                  Text('${day(x.start)}, ${_clock(x.start)}', style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
                ]),
              ),
              if (x.waits) TextButton(onPressed: () => hes.approveJob(x.id), child: const Text('APPROVE')),
            ]),
          ),
        ),
    ]);
  }
}
