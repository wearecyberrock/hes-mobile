part of '../hes_controller.dart';

/// Money (counted, never moved) and the vault (names only on this side; values stay in the phone's security chip).
extension HesMoneyGlue on HesController {
  Money get money => Money(state.ext, DateTime.now());

  Future<String?> _runMoney(BrainAction a) async {
    if (a.type == 'vault') return _vaultAction(a);
    if (a.type != 'money') return _runTeam(a);
    final m = money, amt = double.tryParse(a.str('amount').replaceAll(RegExp(r'[^\d.]'), ''));
    final cur = a.str('currency', m.home).toUpperCase();
    switch (a.str('do', amt == null ? 'report' : 'add')) {
      case 'add':
        if (amt == null || amt <= 0) return 'How much was it?';
        final who = a.str('who', a.str('on')), income = a.args['in'] == true || a.str('in') == 'true';
        final at = DateTime.tryParse(a.str('at'))?.toLocal() ?? DateTime.now();
        final t = m.add({'at': at.millisecondsSinceEpoch, 'amt': amt, 'cur': cur, if (income) 'in': true, 'who': who, 'cat': a.str('cat').isEmpty ? Money.guess(who) : Money.catFor(a.str('cat')), 'src': 'you'});
        changed();
        if (t == null) return 'I already had that one from your bank or email.';
        final over = m.runsOut(t.cat);
        return '${income ? 'In' : 'Out'}: ${Money.show(amt, cur)}${who.isEmpty ? '' : ', $who'} (${t.cat}).${income || over == null ? '' : ' Your ${t.cat} budget ${over <= DateTime.now().day ? 'is used up' : 'is gone by the $over. at this speed'}.'}';
      case 'budget':
        if (amt == null) return m.budgets.isEmpty ? 'No budgets yet.' : m.budgets.entries.map((b) => '${b.key}: ${Money.show(b.value, m.home)}').join('\n');
        final cat = a.str('cat').isEmpty || a.str('cat') == 'all' ? 'all' : Money.catFor(a.str('cat'));
        m.budget(cat, amt);
        changed();
        return amt == 0 ? 'No budget for $cat any more.' : '${cat == 'all' ? 'Your month' : cat}: ${Money.show(amt, m.home)}. I warn you before it runs out.';
      case 'rate':
        if (amt == null || amt <= 0) return 'What is one of them worth?';
        m.rate(cur, amt);
        changed();
        return 'One $cur is ${Money.show(amt, m.home)} from now on.';
      case 'afford':
        return amt == null ? 'How much does it cost?' : m.afford(amt, cur);
      case 'subs':
        return m.subs.isEmpty ? 'I see nothing that comes back every month yet. I need two payments to tell.' : m.subs.map((s) => '• ${s.who}: ${Money.show(s.amt, s.cur)}${s.yearly ? ' a year' : ''}, next ${s.next.day}/${s.next.month}').join('\n');
      case 'kind':
        final q = a.str('who').toLowerCase(), t = m.all.reversed.where((x) => q.isNotEmpty && x.who.toLowerCase().contains(q)).firstOrNull;
        if (t == null || a.str('cat').isEmpty) return 'Which payment, and what was it for? Kinds: ${Money.cats.join(', ')}.';
        final cat = Money.catFor(a.str('cat'));
        m.teach(t.id, cat);
        changed();
        return '${t.who} is $cat from now on.';
      case 'remove':
        final q = a.str('who').toLowerCase(), t = m.all.reversed.where((x) => (amt == null || x.amt == amt) && (q.isEmpty || x.who.toLowerCase().contains(q))).firstOrNull;
        if (t == null || (amt == null && q.isEmpty)) return 'Which payment?';
        m.remove(t.id);
        changed();
        return 'Removed: ${Money.show(t.amt, t.cur)} ${t.who}.';
      case 'scan':
        return moneyScan();
    }
    final back = a.integer('months', 0);
    return m.report(back <= 0 ? null : DateTime(DateTime.now().year, DateTime.now().month - back));
  }

  /// Reads receipts from Gmail (once a day by itself) and money add-ons.
  Future<String> moneyScan({bool quiet = false}) async {
    final m = money, first = m.all.every((x) => x.src != 'gmail');
    var n = await _notesTick(), why = '';
    for (final x in state.addons) {
      n += m.fromAddon(x);
    }
    try {
      if (await Composio.instance.ready) {
        final r = await Composio.instance.execute('GMAIL_FETCH_EMAILS', {
          'query': 'newer_than:${first ? 60 : 4}d (receipt OR "your order" OR "payment of" OR "transaction alert" OR purchase OR debited OR credited OR "you sent" OR "you received" OR "you paid")',
          'max_results': first ? 100 : 40,
        });
        if (r['successful'] == false) {
          why = ' Gmail did not answer: ${r['error'] ?? 'connect it in Connected apps'}.';
        } else {
          n += _receipts(r['data']);
        }
      } else {
        why = ' Gmail is not connected, so I only read bank alerts and add-ons.';
      }
    } catch (err) {
      why = ' Gmail: ${HesController._plainError(err)}.';
    }
    changed();
    return quiet ? '' : '${n == 0 ? 'Nothing new.' : '$n new payment${n == 1 ? '' : 's'}.'}$why';
  }

  /// Emails with their own date and id, whatever the exact shape of the answer.
  int _receipts(Object? data) {
    var n = 0;
    void walk(Object? v) {
      if (v is List) return v.forEach(walk);
      if (v is! Map) return;
      final id = v['messageId'] ?? v['message_id'] ?? v['id'], subject = v['subject'] ?? v['Subject'];
      if (id == null || subject == null) return v.values.forEach(walk);
      final raw = v['messageTimestamp'] ?? v['date'] ?? v['internalDate'], ms = int.tryParse('$raw');
      final at = ms ?? DateTime.tryParse('$raw')?.millisecondsSinceEpoch;
      if (at == null) return;
      final body = '${v['messageText'] ?? v['snippet'] ?? v['preview'] ?? ''}'.replaceAll(RegExp(r'<[^>]+>'), ' ');
      final x = Money.read(from: '${v['sender'] ?? v['from'] ?? ''}', subject: '$subject', body: body, src: 'gmail', at: at, home: money.home);
      if (x != null && money.add(x, key: 'g:$id') != null) n++;
    }

    walk(data);
    return n;
  }

  static final _chatApps = RegExp(r'whatsapp|instagram|telegram|messenger|facebook|tiktok|signal|snapchat|discord|gmail', caseSensitive: false);

  /// New notifications: bank alerts go to Money, and watchers see the apps they wait for. Returns new payments.
  Future<int> _notesTick() async {
    if (_notesBusy || !await HesNative.notificationAccessOn()) return 0;
    _notesBusy = true;
    try {
      final first = state.ext['notesAt'] == null, since = (state.ext['notesAt'] as num?)?.toInt() ?? 0;
      final l = [for (final n in await HesNative.notifications(limit: 300)) if (((n['at'] as num?)?.toInt() ?? 0) > since) n];
      if (l.isEmpty) return 0;
      var fresh = 0;
      for (final n in l) {
        final at = (n['at'] as num).toInt(), app = '${n['app'] ?? ''}', title = '${n['title'] ?? ''}', text = '${n['text'] ?? ''}';
        state.ext['notesAt'] = max((state.ext['notesAt'] as num?)?.toInt() ?? 0, at);
        // Banks write by text message or their own app. A person in a chat app can write anything.
        final bank = !HesMoneyGlue._chatApps.hasMatch('${n['pkg']} $app') && n['group'] != true && Money.sender.hasMatch('${n['sender'] ?? title} $app');
        final x = bank ? Money.read(from: title.isEmpty ? app : title, subject: '', body: text, src: 'bank', at: at, home: money.home) : null;
        final t = x == null ? null : money.add(x, key: 'n:$at:${text.hashCode}');
        if (t != null) {
          fresh++;
          await _onPayment(t);
        }
        if (HesMoneyGlue._chatApps.hasMatch('${n['pkg']} $app') && n['group'] != true || '${n['pkg']}'.contains('messaging')) LifeBook(state.ext).touch(title, at);
        if (!first && buds.has('messages') && _ms - at < 120000 && (HesMoneyGlue._chatApps.hasMatch('${n['pkg']} $app') || '${n['pkg']}'.contains('messaging'))) sayInEars(Buds.line(n) ?? '');
        if (!first) await watchNotification(app, title, text);
      }
      changed();
      return fresh;
    } finally {
      _notesBusy = false;
    }
  }

  Future<void> _onPayment(Txn t) async {
    if (DateTime.now().millisecondsSinceEpoch - t.at > 3600000) return; // old news from the first reading
    final odd = money.odd(t);
    if (odd.isNotEmpty) {
      await nudge('payment', 'Was this you?', odd, urgent: true, buttons: const [{'label': 'YES', 'as': 'done'}, {'label': 'NO', 'as': 'open', 'id': 'no'}]);
      return;
    }
    final asked = (state.ext['moneyAsked'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{}, month = '${DateTime.now().year}-${DateTime.now().month}';
    for (final cat in [t.cat, 'all']) {
      final d = t.income ? null : money.runsOut(cat);
      if (d == null || asked[cat] == month) continue;
      final b = money.budgets[cat]!, tot = money.totals(money.month()), used = cat == 'all' ? tot.out : tot.cats[cat] ?? 0;
      final no = await nudge('budget', used >= b ? 'Your ${cat == 'all' ? 'month' : cat} budget is used up' : 'Your ${cat == 'all' ? 'month' : cat} budget is going fast',
          '${Money.show(used, money.home)} of ${Money.show(b, money.home)}.${used >= b ? '' : ' At this speed it is gone by the $d.'}', buttons: const [{'label': 'SEE IT', 'as': 'open', 'id': 'open'}, {'label': 'OK', 'as': 'done'}]);
      if (no == null) state.ext['moneyAsked'] = {...asked, cat: month};
      return;
    }
  }

  Future<void> moneyTick() async {
    await _notesTick();
    final now = DateTime.now(), day = HesClock.dayKey(now);
    if (now.hour < 8 || state.ext['moneyDay'] == day) return;
    state.ext['moneyDay'] = day;
    await moneyScan(quiet: true);
  }

  // ── The vault ──

  static const vaultFields = {
    'login': ['username', 'password'],
    'card': ['name on card', 'number', 'expiry', 'security code'],
    'bank': ['bank', 'account name', 'account number', 'branch'],
    'code': ['code'],
    'id': ['name', 'number', 'expiry'],
    'me': ['full name', 'birthday', 'phone', 'email', 'address', 'town', 'school or work'],
    'note': ['note'],
  };

  Future<String> _vaultAction(BrainAction a) async {
    if (a.str('do') == 'list') {
      final v = await HesNative.vaultState();
      return v.items.isEmpty ? 'The vault is empty.' : v.items.map((x) => '• ${x.name} (${x.fields.join(', ')})').join('\n');
    }
    SelfView.open(const VaultView());
    return 'I opened the vault. Only you can see what is in it: I never do.';
  }

  /// For the phone agent: what it may ask to fill. Names only.
  Future<String> _vaultHints() async {
    final v = await HesNative.vaultState();
    if (v.items.isEmpty) return '';
    return 'VAULT (you can never see these values, only ask HES to fill one): ${v.items.map((x) => '"${x.name}": ${x.fields.join(', ')}').join('; ')}. '
        'Use {"action":"fill_from_vault","params":{"index":7,"item":"...","field":"..."}} on the matching input field, one field at a time. After a card is filled, the last button is theirs: use "stuck" and say it is ready to check and pay.';
  }

  Future<String?> _vaultFill(String item, String field, int x, int y) async {
    final v = await HesNative.vaultState(), q = item.trim().toLowerCase();
    final it = v.items.where((i) => i.name.toLowerCase() == q).firstOrNull ?? v.items.where((i) => q.isNotEmpty && i.name.toLowerCase().contains(q)).firstOrNull;
    if (it == null) return 'There is no "$item" in the vault.';
    final f = field.trim().toLowerCase(), k = it.fields.where((y) => y == f).firstOrNull ?? it.fields.where((y) => f.length > 2 && (y.contains(f) || f.contains(y))).firstOrNull;
    if (k == null) return '"${it.name}" only has: ${it.fields.join(', ')}.';
    final no = await HesNative.vaultFill(it.id, k, x, y);
    if (no == null) e.event('security', 'Filled ${it.name}: $k');
    return no;
  }
}
