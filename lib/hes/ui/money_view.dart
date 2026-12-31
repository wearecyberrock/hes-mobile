import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../brain/actions.dart';
import '../engine/money.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'hes_ui.dart';

TextStyle _dim([double size = 12.5]) => AssimilisBrand.body(size, color: AssimilisBrand.muted);

/// MONEY: this month, budgets, what comes back every month, and every payment. Counting only: HES never moves money.
class MoneyView extends StatefulWidget {
  const MoneyView({super.key});
  @override
  State<MoneyView> createState() => _MoneyViewState();
}

class _MoneyViewState extends State<MoneyView> {
  HesController get hes => HesController.to;
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  String said = '';
  bool busy = false;

  Future<void> _do(Map<String, dynamic> args) async {
    if (busy) return;
    setState(() => busy = true);
    final r = await hes.run(BrainAction('money', args), player: 'button').catchError((Object e) => '$e');
    if (mounted) {
      setState(() {
        busy = false;
        said = r ?? '';
      });
    }
  }

  Future<void> _add() async {
    final amount = TextEditingController(), who = TextEditingController();
    var income = false, cat = '';
    final m = hes.money;
    final ok = await Get.dialog<bool>(StatefulBuilder(
      builder: (_, set) => AlertDialog(
        title: Text(income ? 'Money in' : 'Money out', style: AssimilisBrand.body(16, w: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, children: [
              ChoiceChip(label: const Text('OUT'), selected: !income, onSelected: (_) => set(() => income = false)),
              ChoiceChip(label: const Text('IN'), selected: income, onSelected: (_) => set(() => income = true)),
            ]),
            TextField(controller: amount, autofocus: true, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Amount in ${m.home}')),
            TextField(controller: who, decoration: InputDecoration(labelText: income ? 'From' : 'For what, or where')),
            if (!income) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 6, children: [for (final c in Money.cats) ChoiceChip(label: Text(c), selected: cat == c, onSelected: (v) => set(() => cat = v ? c : ''))]),
            ],
          ]),
        ),
        actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), FilledButton(onPressed: () => Get.back(result: true), child: const Text('SAVE'))],
      ),
    ));
    if (ok == true) await _do({'do': 'add', 'amount': amount.text, 'who': who.text.trim(), 'cat': cat, 'in': income});
  }

  Future<void> _budget([String cat = 'all']) async {
    final amount = TextEditingController(text: hes.money.budgets[cat]?.toStringAsFixed(0) ?? '');
    var c = cat;
    final ok = await Get.dialog<bool>(StatefulBuilder(
      builder: (_, set) => AlertDialog(
        title: Text('Budget for a month', style: AssimilisBrand.body(16, w: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 6, children: [for (final x in ['all', ...Money.cats]) ChoiceChip(label: Text(x == 'all' ? 'everything' : x), selected: c == x, onSelected: (_) => set(() => c = x))]),
            TextField(controller: amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Amount in ${hes.money.home}, 0 to remove')),
          ]),
        ),
        actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), FilledButton(onPressed: () => Get.back(result: true), child: const Text('SAVE'))],
      ),
    ));
    if (ok == true && double.tryParse(amount.text.replaceAll(',', '')) != null) await _do({'do': 'budget', 'cat': c, 'amount': amount.text});
  }

  Future<void> _payment(Txn t) async {
    final v = await Get.dialog<String>(SimpleDialog(
      title: Text('${Money.show(t.amt, t.cur)} ${t.who}', style: AssimilisBrand.body(16, w: FontWeight.w700)),
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), child: Text('What was it for? I remember it for next time.', style: _dim())),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Wrap(spacing: 6, children: [for (final c in Money.cats) ChoiceChip(label: Text(c), selected: t.cat == c, onSelected: (_) => Get.back(result: c))])),
        TextButton(onPressed: () => Get.back(result: '-'), child: const Text('REMOVE THIS PAYMENT')),
      ],
    ));
    if (v == null) return;
    v == '-' ? hes.money.remove(t.id) : hes.money.teach(t.id, v);
    hes.changed();
  }

  @override
  Widget build(BuildContext context) => HesPage(
        title: 'Money',
        subtitle: 'STAYS ON THIS PHONE',
        actions: [IconButton(tooltip: 'Add a payment', onPressed: _add, icon: const Icon(Icons.add))],
        body: Obx(() {
          hes.rev.value;
          final m = hes.money, l = m.month(month), t = m.totals(l), now = DateTime.now(), current = month.year == now.year && month.month == now.month;
          final days = DateTime(month.year, month.month + 1, 0).day, all = m.budgets['all'];
          return ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 40), children: [
            Row(children: [
              IconButton(tooltip: 'Month before', onPressed: () => setState(() => month = DateTime(month.year, month.month - 1)), icon: const Icon(Icons.chevron_left)),
              Expanded(child: Text('${const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][month.month - 1]} ${month.year}', textAlign: TextAlign.center, style: AssimilisBrand.body(15, w: FontWeight.w700))),
              IconButton(tooltip: 'Month after', onPressed: current ? null : () => setState(() => month = DateTime(month.year, month.month + 1)), icon: const Icon(Icons.chevron_right)),
            ]),
            SysPanel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: _big('OUT', Money.show(t.out, m.home), Hes.sys)),
                  Expanded(child: _big('IN', Money.show(t.income, m.home), Hes.green)),
                ]),
                if (all != null) ...[const SizedBox(height: 10), _bar('everything', t.out, all, current, days)],
                for (final o in t.other.entries) Padding(padding: const EdgeInsets.only(top: 6), child: Text('and ${Money.show(o.value, o.key)}. Tell me "a ${o.key} is …" and I add it in.', style: _dim())),
              ]),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton(onPressed: busy ? null : _add, child: const Text('ADD')),
              OutlinedButton(onPressed: busy ? null : _budget, child: const Text('BUDGET')),
              OutlinedButton(onPressed: busy ? null : () => _do({'do': 'scan'}), child: const Text('CHECK BANK AND GMAIL')),
            ]),
            if (busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
            if (said.isNotEmpty && !busy) Padding(padding: const EdgeInsets.only(top: 10), child: SysPanel(child: SelectableText(said, style: AssimilisBrand.body(13.5)))),
            if (t.cats.isNotEmpty || m.budgets.length > (all == null ? 0 : 1)) const SysHeader('Where it went'),
            for (final c in {...t.cats.keys, ...m.budgets.keys.where((x) => x != 'all')})
              InkWell(onTap: () => _budget(c), child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: _bar(c, t.cats[c] ?? 0, m.budgets[c], current, days, of: t.out))),
            if (current && m.subs.isNotEmpty) const SysHeader('Comes back by itself', color: Hes.purple),
            if (current)
              for (final s in m.subs) _line(s.who, 'Next ${s.next.day}/${s.next.month}${s.yearly ? ', once a year' : ''}', Money.show(s.amt, s.cur)),
            const SysHeader('Payments'),
            if (l.isEmpty) Text('Nothing for this month yet. I read alerts from your bank (allow notifications in Permissions), receipts in Gmail, and what you tell me.', style: _dim(13)),
            for (final x in l.reversed.take(200))
              InkWell(onTap: () => _payment(x), child: _line(x.who.isEmpty ? x.cat : x.who, '${x.when.day}/${x.when.month} · ${x.cat}${switch (x.src) { 'bank' => ' · bank alert', 'gmail' => ' · Gmail', 'addon' => ' · add-on', _ => '' }}', '${x.income ? '+' : ''}${Money.show(x.amt, x.cur)}', color: x.income ? Hes.green : Colors.white)),
            const SizedBox(height: 14),
            Text('A plain \$ from a Jamaican bank counts as ${m.home}. In other emails it counts as US dollars. The AI only gets your totals, never single payments, unless you type them in the chat.', style: _dim(12)),
          ]);
        }),
      );

  Widget _big(String label, String v, Color c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: _dim(11)),
        FittedBox(child: Text(v, style: AssimilisBrand.body(22, w: FontWeight.w700, color: c))),
      ]);

  /// Spent against the budget, or against all spending when there is none. The line shows today.
  Widget _bar(String name, double v, double? budget, bool current, int days, {double of = 0}) {
    final top = budget ?? of, part = top <= 0 ? 0.0 : min(1.0, v / top), over = budget != null && v > budget;
    final ahead = budget != null && current && !over && part > DateTime.now().day / days + .1;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(name, style: AssimilisBrand.body(13.5, w: FontWeight.w600))),
        Text('${Money.show(v, hes.money.home)}${budget == null ? '' : ' of ${Money.show(budget, hes.money.home)}'}${over ? ' · over' : ahead ? ' · fast' : ''}', style: _dim()),
      ]),
      const SizedBox(height: 5),
      LayoutBuilder(
        builder: (_, box) => Stack(children: [
          Container(height: 6, decoration: BoxDecoration(color: Hes.sys.withValues(alpha: .12), borderRadius: BorderRadius.circular(3))),
          Container(height: 6, width: box.maxWidth * part, decoration: BoxDecoration(color: over ? Hes.red : ahead ? Hes.gold : Hes.sys, borderRadius: BorderRadius.circular(3))),
          if (budget != null && current) Positioned(left: box.maxWidth * DateTime.now().day / days - 1, child: Container(width: 2, height: 6, color: Colors.white70)),
        ]),
      ),
    ]);
  }

  Widget _line(String a, String b, String v, {Color color = Colors.white}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(a, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(13.5, w: FontWeight.w600)), Text(b, style: _dim(12))])),
          const SizedBox(width: 10),
          Text(v, style: AssimilisBrand.body(13.5, w: FontWeight.w700, color: color)),
        ]),
      );
}

/// THE VAULT page. A protected page: no agent can see or tap it, and Android takes no picture of it.
class VaultView extends StatefulWidget {
  const VaultView({super.key});
  @override
  State<VaultView> createState() => _VaultViewState();
}

class _VaultViewState extends State<VaultView> {
  ({bool lock, List<({String id, String name, String kind, List<String> fields})> items})? v;
  String? openId;
  Map<String, String> shown = const {};
  String said = '';

  static const icons = {'login': Icons.person_outline, 'card': Icons.credit_card, 'bank': Icons.account_balance_outlined, 'code': Icons.pin_outlined, 'id': Icons.badge_outlined, 'me': Icons.assignment_ind_outlined, 'note': Icons.notes};

  @override
  void initState() {
    super.initState();
    HesNative.secureScreen(true);
    _load();
  }

  @override
  void dispose() {
    HesNative.secureScreen(false);
    super.dispose();
  }

  Future<void> _load() async {
    final x = await HesNative.vaultState();
    if (mounted) setState(() => v = x);
  }

  Future<void> _show(String id) async {
    if (openId == id) return _hide();
    final r = await HesNative.vaultShow(id);
    if (!mounted) return;
    setState(() {
      said = r.why ?? '';
      openId = r.fields == null ? null : id;
      shown = r.fields ?? const {};
    });
    if (r.fields == null) return;
    await Future<void>.delayed(const Duration(seconds: 40));
    if (mounted && openId == id) _hide();
  }

  void _hide([String? why]) => setState(() {
        openId = null;
        shown = const {};
        if (why != null) said = why;
      });

  /// 18 letters, digits and signs from the phone's safe random source, without look-alikes.
  static String newPassword() {
    const c = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789!#%+-=?@';
    final r = Random.secure();
    while (true) {
      final p = [for (var i = 0; i < 18; i++) c[r.nextInt(c.length)]].join();
      if (RegExp(r'\d').hasMatch(p) && RegExp('[a-z]').hasMatch(p) && RegExp('[A-Z]').hasMatch(p) && RegExp(r'[^\w]').hasMatch(p)) return p;
    }
  }

  Future<void> _edit({String id = '', String name = '', String kind = 'login', Map<String, String> was = const {}}) async {
    final title = TextEditingController(text: name);
    var k = kind;
    var c = {for (final f in HesMoneyGlue.vaultFields[k]!) f: TextEditingController(text: was[f] ?? '')};
    final ok = await Get.dialog<bool>(
        StatefulBuilder(
          builder: (_, set) => AlertDialog(
            title: Text(id.isEmpty ? 'New in the vault' : 'Change it', style: AssimilisBrand.body(16, w: FontWeight.w700)),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (id.isEmpty)
                  Wrap(spacing: 6, children: [
                    for (final x in HesMoneyGlue.vaultFields.keys)
                      ChoiceChip(
                          label: Text(x),
                          selected: k == x,
                          onSelected: (_) => set(() {
                                k = x;
                                c = {for (final f in HesMoneyGlue.vaultFields[k]!) f: TextEditingController()};
                              })),
                  ]),
                TextField(controller: title, decoration: const InputDecoration(labelText: 'Name (the AI sees only this)', hintText: 'My Visa, Netflix')),
                for (final f in c.entries)
                  TextField(
                    controller: f.value,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    maxLines: f.key == 'note' ? 4 : 1,
                    keyboardType: const {'number', 'security code', 'account number'}.contains(f.key) && k != 'id' ? TextInputType.number : TextInputType.visiblePassword,
                    decoration: InputDecoration(labelText: f.key, suffixIcon: f.key == 'password' ? IconButton(tooltip: 'Make a strong one', onPressed: () => set(() => f.value.text = newPassword()), icon: const Icon(Icons.casino_outlined)) : null),
                  ),
              ]),
            ),
            actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), FilledButton(onPressed: () => Get.back(result: true), child: const Text('SAVE'))],
          ),
        ),
        barrierDismissible: false);
    final fields = {for (final f in c.entries) if (f.value.text.trim().isNotEmpty) f.key: f.value.text.trim()};
    if (ok != true || title.text.trim().isEmpty || fields.isEmpty) return;
    final no = await HesNative.vaultPut(id: id, name: title.text.trim(), kind: k, fields: fields);
    if (mounted) _hide(no ?? 'Saved.');
    await _load();
  }

  Future<void> _drop(String id, String name) async {
    if (!await HesController.to.askYes('Delete "$name"?', 'It is gone for good. There is no copy anywhere.', yes: 'DELETE')) return;
    final no = await HesNative.vaultRemove(id);
    if (mounted) setState(() => said = no ?? 'Deleted.');
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final x = v;
    return HesPage(
      title: 'Vault',
      subtitle: 'ONLY YOU CAN OPEN IT',
      actions: [if (x?.lock == true) IconButton(tooltip: 'Add', onPressed: _edit, icon: const Icon(Icons.add))],
      body: ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 40), children: [
        SysPanel(
          accent: Hes.gold,
          child: Text(
              'Locked with your fingerprint or PIN, inside this phone. The AI only knows the names. It is never in a backup, a sync or Drive, so keep your own copy of anything you cannot lose.\n\n'
              'When HES fills a form, it shows you which app or website gets it first. You always press Pay yourself.',
              style: AssimilisBrand.body(13)),
        ),
        if (x != null && !x.lock)
          Padding(padding: const EdgeInsets.only(top: 12), child: Text('This phone has no screen lock (or this is not a phone). Set a PIN or fingerprint in Android settings first: it is the key.', style: AssimilisBrand.body(13.5, color: Hes.gold))),
        if (said.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(said, style: AssimilisBrand.body(13.5))),
        const SizedBox(height: 12),
        if (x != null && x.lock && x.items.isEmpty) FilledButton(onPressed: _edit, child: const Text('ADD THE FIRST ONE')),
        for (final i in x?.items ?? const <({String id, String name, String kind, List<String> fields})>[])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SysPanel(
              onTap: () => _show(i.id),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(icons[i.kind] ?? Icons.key, size: 19, color: Hes.gold),
                  const SizedBox(width: 10),
                  Expanded(child: Text(i.name, style: AssimilisBrand.body(14, w: FontWeight.w600))),
                  Text(openId == i.id ? 'HIDE' : 'SHOW', style: _dim(11)),
                ]),
                if (openId == i.id) ...[
                  const SizedBox(height: 8),
                  for (final f in shown.entries)
                    Row(children: [
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(f.key, style: _dim(11)), SelectableText(f.value, style: AssimilisBrand.body(15))])),
                      IconButton(
                          tooltip: 'Copy (cleared after 40 seconds)',
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: f.value));
                            await Future<void>.delayed(const Duration(seconds: 40));
                            if ((await Clipboard.getData('text/plain'))?.text == f.value) await Clipboard.setData(const ClipboardData(text: ''));
                          },
                          icon: const Icon(Icons.copy, size: 17)),
                    ]),
                  Row(children: [
                    TextButton(onPressed: () => _edit(id: i.id, name: i.name, kind: i.kind, was: shown), child: const Text('CHANGE')),
                    TextButton(onPressed: () => _drop(i.id, i.name), child: const Text('DELETE')),
                  ]),
                ],
              ]),
            ),
          ),
        if (said.contains('RESET'))
          OutlinedButton(
              onPressed: () async {
                if (!await HesController.to.askYes('Start a new vault?', 'Everything in the old one is deleted. It could not be opened any more anyway.', yes: 'RESET')) return;
                await HesNative.vaultReset();
                if (mounted) setState(() => said = '');
                await _load();
              },
              child: const Text('RESET')),
      ]),
    );
  }
}
