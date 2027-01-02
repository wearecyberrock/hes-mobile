import 'dart:math';

import '../tools/cost_watch.dart';

/// One movement of money.
class Txn {
  final Map<String, dynamic> m;
  const Txn(this.m);
  String get id => '${m['id']}';
  int get at => (m['at'] as num).toInt();
  double get amt => (m['amt'] as num).toDouble();
  String get cur => '${m['cur']}';
  bool get income => m['in'] == true;
  String get who => '${m['who'] ?? ''}';
  String get cat => '${m['cat'] ?? 'other'}';
  String get src => '${m['src'] ?? 'you'}';
  DateTime get when => DateTime.fromMillisecondsSinceEpoch(at);
}

/// MONEY: what came in and went out, read from bank alerts, receipts in Gmail and add-ons, or told by the player.
/// It counts, warns and answers. It never moves money. All of it stays on the phone (HesSnapshot.phoneOnly); the AI
/// only gets the totals in [brief].
class Money {
  final Map<String, dynamic> ext;
  final DateTime now;
  Money(this.ext, this.now);

  static const maxKept = 2000;
  static const cats = ['food', 'groceries', 'transport', 'phone & internet', 'bills', 'tools', 'shopping', 'fun', 'health', 'school', 'people', 'cash', 'saving', 'other'];

  static final _catWords = {
    'groceries': RegExp(r"supermarket|grocer|hi-?lo|megamart|shopper'?s fair|pricesmart|wholesale|\bmarket\b|progressive", caseSensitive: false),
    'food': RegExp(r"\bkfc\b|burger|juici|tastee|patty|patties|pizza|restaurant|cafe|coffee|starbucks|subway|wendy|popeyes|island grill|mothers|jerk|bakery|lunch|dinner|breakfast|snack|food|7krave|quickplate|eats", caseSensitive: false),
    'transport': RegExp(r'taxi|uber|indrive|\bjutc\b|\bbus\b|\bfuel\b|\bgas\b|petrol|texaco|rubis|\btotal(?:energies)?\b station|\bfesco\b|toll|parking|airline|flight|knutsford', caseSensitive: false),
    'phone & internet': RegExp(r'digicel|\bflow\b|top-?up|phone credit|data plan|internet|starlink', caseSensitive: false),
    'bills': RegExp(r'\bjps\b|\bnwc\b|\brent\b|electric|water commission|insurance|\bloan\b|mortgage|\btax\b|\bfee\b|charges', caseSensitive: false),
    'tools': RegExp(r'openai|chatgpt|anthropic|claude|google (?:one|workspace|cloud|play)|hostinger|github|vercel|netlify|cloudflare|namecheap|godaddy|canva|capcut|adobe|notion|zoom|microsoft|elevenlabs|fish audio|composio|higgsfield|runway|kling|midjourney|serpapi|tailscale|\bmeta\b|facebook ads', caseSensitive: false),
    'fun': RegExp(r'netflix|spotify|youtube|cinema|movie|steam|playstation|xbox|game|party|apple\.com|disney|twitch', caseSensitive: false),
    'health': RegExp(r'pharmacy|fontana|doctor|hospital|clinic|dentist|\bgym\b|medic|optic', caseSensitive: false),
    'school': RegExp(r'school|tuition|university|\buwi\b|utech|college|textbook|stationery|course|udemy|exam', caseSensitive: false),
    'shopping': RegExp(r'amazon|ebay|shein|temu|aliexpress|store|mall|shoes|clothes|electronics|courts|mailpac|shipme', caseSensitive: false),
    'cash': RegExp(r'\batm\b|withdraw|cash ?out', caseSensitive: false),
    'saving': RegExp(r'saving|invest|\bunit trust\b|partner draw|\bpartner\b', caseSensitive: false),
    'people': RegExp(r'\bsent to\b|transfer to|remit|western union|gift|\bmom\b|\bmum\b|\bdad\b', caseSensitive: false),
  };

  /// Who may tell HES about money: banks, wallets and payment companies. A friend's message never counts.
  static final sender = RegExp(
      r'\bncb\b|national commercial|scotia|\bjn\b|jamaica national|sagicor|\bcibc\b|first ?caribbean|jmmb|\blynk\b|victoria mutual|\bvm(?:bs| money| building| wealth)?\b|credit union|\bbank|banco|paypal|\bwise\b|cash ?app|payoneer|stripe|revolut|chase|zelle|venmo|visa|mastercard|google (?:pay|wallet)|samsung (?:pay|wallet)|western union|moneygram',
      caseSensitive: false);
  static final _jamaican = RegExp(r'\bncb\b|national commercial|scotia|\bjn\b|jamaica|sagicor|jmmb|\blynk\b|victoria mutual|\bvm(?:bs)?\b|\bjmd\b|j\$|digicel|\bjps\b|\bnwc\b|\bflow\b', caseSensitive: false);

  static final _secret = RegExp(r'\b(?:otp|one[- ]?time|verification code|security code|pass ?code|do not share|log ?in|sign(?:ed)?[- ]in)\b', caseSensitive: false);
  static final _notDone = RegExp(r"declined|failed|unsuccessful|insufficient|could ?n[o']t|unable to|cancell?ed|reversed|pending|request(?:ed|s) (?:money|payment|\$)|will be (?:charged|renewed|debited|billed)|is due|due (?:on|date|by)|upcoming|scheduled for|statement is ready|minimum payment|past due|overdue", caseSensitive: false);
  static final _promo = RegExp(r"\b(?:win|won|prize|pre-?approved|apply now|borrow|% off|sale ends|you could|earn up to|limited time|congratulations)\b", caseSensitive: false);
  static final _paidOut = RegExp(r"received your payment|payment (?:was |has been )?received|thank(?:s| you) for your (?:payment|purchase|order)|you(?:'ve| have)? (?:just )?(?:paid|spent|sent|bought)|purchase|was (?:used|charged|debited)|\bdebit(?:ed)?\b|withdraw(?:al|n)|payment (?:of|to)|\breceipt\b|\bpos\b|transferred to|transfer to|order (?:total|confirmation|confirmed)|\bcharged\b", caseSensitive: false);
  static final _cameIn = RegExp(r"\bcredited\b|\bdeposit(?:ed)?\b|you(?:'ve| have)? (?:just )?received|refund|paid you|sent you|transfer from|\bpayout\b|has been added to your", caseSensitive: false);
  static final _amount = RegExp(r'(JMD|J\$|USD|US\$|GBP|£|EUR|€|CAD|\$)\s?(\d[\d,]*(?:\.\d{1,2})?)|(\d[\d,]*\.\d{2})\s?(JMD|USD|GBP|EUR|CAD)\b', caseSensitive: false);

  static String _cur(String s, String plain) => switch (s.toUpperCase()) { 'JMD' || r'J$' => 'JMD', 'USD' || r'US$' => 'USD', 'GBP' || '£' => 'GBP', 'EUR' || '€' => 'EUR', 'CAD' => 'CAD', _ => plain };

  /// Reads one alert or receipt. Null when no money moved: codes, failed and future payments, offers, plain balances.
  static Map<String, dynamic>? read({required String from, required String subject, required String body, required String src, required int at, String home = 'JMD'}) {
    final text = '$subject. $body'.replaceAll(RegExp(r'\s+'), ' ').trim();
    final head = text.length > 700 ? text.substring(0, 700) : text;
    if (_secret.hasMatch(head) || _notDone.hasMatch(head) || _promo.hasMatch(head)) return null;
    final out = _paidOut.firstMatch(head), inn = _cameIn.firstMatch(head);
    if (out == null && inn == null) return null;
    // "We received your payment" is money out, "you received" is money in; otherwise what is said first counts.
    final income = inn != null && (out == null || inn.start < out.start) && !RegExp(r'received your payment', caseSensitive: false).hasMatch(head);
    final plain = src == 'gmail' && !_jamaican.hasMatch('$from $head') ? 'USD' : home;
    RegExpMatch? hit;
    for (final m in _amount.allMatches(text.length > 2500 ? text.substring(0, 2500) : text)) {
      final before = text.substring(max(0, m.start - 28), m.start).toLowerCase().split(RegExp(r'\d')).last; // only the words of this amount
      if (RegExp(r'balance|available|limit|points|\bfee\b|sub-?total|\btax\b|saved?\b|discount').hasMatch(before)) continue;
      if (RegExp(r'\btotal|amount (?:paid|charged)').hasMatch(before)) {
        hit = m;
        break;
      }
      hit ??= m;
    }
    if (hit == null) return null;
    final amt = double.tryParse((hit.group(2) ?? hit.group(3))!.replaceAll(',', ''));
    if (amt == null || amt <= 0 || amt > 1e9) return null;
    final who = _who(from, head, income);
    return {'at': at, 'amt': amt, 'cur': _cur(hit.group(1) ?? hit.group(4)!, plain), if (income) 'in': true, 'who': who, 'src': src, 'cat': guess(who) == 'other' ? guess(head.replaceAll(RegExp(r'\b(?:tax|fee|charges)\b', caseSensitive: false), '')) : guess(who)};
  }

  static String _who(String from, String text, bool income) {
    const end = r"(?=\s+(?:on|for|with|using|via|was|has|ending|card|ref|at|is|successful)\b|[.,;:!()\n]|\s+\d|\s*$)";
    for (final w in income ? const ['from'] : const ['at', 'to', 'paid', 'from']) {
      for (final m in RegExp('\\b$w\\s+([A-Z0-9][\\w&\'*./ -]{1,34}?)$end').allMatches(text)) {
        final n = m.group(1)!.trim();
        if (RegExp(r'^\d|^(?:your|you|the|our|a|an|my|account|savings|chequing|us|USD|JMD)\b', caseSensitive: false).hasMatch(n)) continue;
        return n;
      }
    }
    return CostWatch.serviceOf('$from $text', from);
  }

  static String guess(String words) => _catWords.entries.where((x) => x.value.hasMatch(words)).map((x) => x.key).firstOrNull ?? 'other';

  // ── Storage ──

  List<Txn> get all => [for (final x in (ext['money'] as List? ?? const [])) if (x is Map && x['at'] is num && x['amt'] is num) Txn(x.cast<String, dynamic>())];
  String get home => '${ext['moneyCur'] ?? 'JMD'}';
  set home(String c) => ext['moneyCur'] = c;
  Map<String, double> _numbers(String k) => {for (final x in ((ext[k] as Map?) ?? const {}).entries) if (x.value is num) '${x.key}': (x.value as num).toDouble()};
  Map<String, double> get budgets => _numbers('moneyBudgets');

  /// What one unit of another currency is worth, set by the player ("a US dollar is 158"). HES never makes a rate up.
  Map<String, double> get rates => _numbers('moneyRates');
  void rate(String cur, double v) => ext['moneyRates'] = {...rates, cur.toUpperCase(): v};
  void budget(String cat, double v) {
    final b = budgets;
    v <= 0 ? b.remove(cat) : b[cat] = v;
    ext['moneyBudgets'] = b;
  }

  static String catFor(String s) {
    final t = s.trim().toLowerCase();
    if (cats.contains(t)) return t;
    return cats.where((c) => t.length > 2 && (c.startsWith(t) || t.startsWith(c))).firstOrNull ?? guess(t);
  }

  /// Adds a movement. Null when it is one HES already has: the same alert, or the same payment seen in a second place
  /// (the bank's text and the shop's email) within a day and a half.
  Txn? add(Map<String, dynamic> x, {String? key}) {
    final list = (ext['money'] as List?) ?? (ext['money'] = <dynamic>[]);
    final t = Txn(x);
    for (final o in all) {
      if (key != null && o.m['key'] == key) return null;
      if (o.src != t.src && o.amt == t.amt && o.cur == t.cur && o.income == t.income && (o.at - t.at).abs() < 36 * 3600000 && o.m['twin'] != t.src) {
        // One of the two is enough. The one that names the shop wins; the pair is used up.
        final row = list.firstWhere((r) => r is Map && r['id'] == o.id) as Map;
        row['twin'] = t.src;
        if (sender.hasMatch(o.who) && !sender.hasMatch(t.who) && t.who.isNotEmpty) {
          row['who'] = t.who;
          row['cat'] = learned(t.who) ?? t.cat;
        }
        return null;
      }
    }
    var n = list.length;
    while (list.any((r) => r is Map && r['id'] == 'm$n')) {
      n++;
    }
    final m = {...x, 'id': 'm$n', 'key': ?key, 'cat': learned(t.who) ?? t.cat};
    list.add(m);
    list.sort((a, b) => ((a as Map)['at'] as num).compareTo((b as Map)['at'] as num));
    if (list.length > maxKept) list.removeRange(0, list.length - maxKept);
    return Txn(m);
  }

  void remove(String id) => (ext['money'] as List?)?.removeWhere((x) => x is Map && x['id'] == id);

  String? learned(String who) => who.isEmpty ? null : ((ext['moneyLearn'] as Map?)?[who.toLowerCase()] as String?);

  /// The player says what a payment was. The same shop goes there from now on, also in the past.
  void teach(String id, String cat) {
    final t = all.where((x) => x.id == id).firstOrNull;
    if (t == null) return;
    if (t.who.isNotEmpty) ext['moneyLearn'] = {...((ext['moneyLearn'] as Map?) ?? const {}), t.who.toLowerCase(): cat};
    for (final x in all) {
      if (x.id == id || (t.who.isNotEmpty && x.who.toLowerCase() == t.who.toLowerCase())) x.m['cat'] = cat;
    }
    _writeBack();
  }

  void _writeBack() => ext['money'] = [for (final x in all) x.m];

  // ── Numbers ──

  /// Worth in the home currency, or null when no rate was given.
  double? value(Txn t) => t.cur == home ? t.amt : (rates[t.cur] == null ? null : t.amt * rates[t.cur]!);

  List<Txn> month([DateTime? d]) {
    final m = d ?? now, a = DateTime(m.year, m.month).millisecondsSinceEpoch, b = DateTime(m.year, m.month + 1).millisecondsSinceEpoch;
    return [for (final x in all) if (x.at >= a && x.at < b) x];
  }

  /// Totals of a list: in and out in the home currency, by category, and what could not be converted.
  ({double out, double income, Map<String, double> cats, Map<String, double> other}) totals(Iterable<Txn> l) {
    var o = 0.0, i = 0.0;
    final c = <String, double>{}, other = <String, double>{};
    for (final x in l) {
      final v = value(x);
      if (v == null) {
        if (!x.income) other[x.cur] = (other[x.cur] ?? 0) + x.amt;
      } else if (x.income) {
        i += v;
      } else {
        o += v;
        c[x.cat] = (c[x.cat] ?? 0) + v;
      }
    }
    return (out: o, income: i, cats: Map.fromEntries(c.entries.toList()..sort((a, b) => b.value.compareTo(a.value))), other: other);
  }

  static String show(double v, String cur) {
    final whole = v == v.roundToDouble() || v >= 1000, s = v.toStringAsFixed(whole ? 0 : 2), p = s.split('.');
    final n = p[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
    return '${const {'JMD': r'J$', 'USD': r'US$', 'GBP': '£', 'EUR': '€'}[cur] ?? '$cur '}$n${p.length > 1 ? '.${p[1]}' : ''}';
  }

  String _h(double v) => show(v, home);

  int get _days => DateTime(now.year, now.month + 1, 0).day;

  /// A budget at this speed: the day it runs out, or null when it holds.
  int? runsOut(String cat) {
    final b = budgets[cat], t = totals(month()), s = cat == 'all' ? t.out : t.cats[cat] ?? 0;
    if (b == null || now.day < 5 || s <= 0) return s >= (b ?? double.infinity) ? now.day : null;
    if (s >= b) return now.day;
    final d = (b / (s / now.day)).ceil();
    return d < _days - 1 ? d : null;
  }

  /// The same shop, about the same amount, about a month (or a year) apart.
  List<({String who, double amt, String cur, DateTime next, bool yearly})> get subs {
    final by = <String, List<Txn>>{};
    for (final x in all.where((x) => !x.income && x.who.isNotEmpty)) {
      (by['${x.who.toLowerCase()}|${x.cur}'] ??= []).add(x);
    }
    final out = <({String who, double amt, String cur, DateTime next, bool yearly})>[];
    for (final l in by.values) {
      if (l.length < 2) continue;
      final a = l[l.length - 2], b = l.last, gap = b.when.difference(a.when).inHours / 24;
      final monthly = gap >= 26 && gap <= 35, yearly = gap >= 355 && gap <= 375;
      if (!monthly && !yearly || (a.amt - b.amt).abs() > b.amt * .2) continue;
      if (const {'food', 'groceries', 'transport', 'cash', 'people'}.contains(b.cat)) continue;
      final next = yearly ? DateTime(b.when.year + 1, b.when.month, b.when.day) : DateTime(b.when.year, b.when.month + 1, b.when.day);
      if (now.difference(next).inDays > 10) continue; // it stopped
      out.add((who: b.who, amt: b.amt, cur: b.cur, next: next, yearly: yearly));
    }
    return out..sort((x, y) => x.next.compareTo(y.next));
  }

  /// What is odd about a new payment, or ''. Only bank alerts: those cannot be double-entered.
  String odd(Txn t) {
    if (t.income || t.src != 'bank') return '';
    final twin = all.where((x) => x.id != t.id && x.src == t.src && !x.income && x.who == t.who && x.amt == t.amt && x.cur == t.cur && (x.at - t.at).abs() < 15 * 60000).firstOrNull;
    if (twin != null) return '${show(t.amt, t.cur)} at ${t.who} went out twice within minutes.';
    final v = value(t), before = [for (final x in all) if (x.id != t.id && !x.income && x.at < t.at) ?value(x)]..sort();
    if (v == null || before.length < 12) return '';
    final usual = before[before.length * 9 ~/ 10];
    return v > usual * 2.5 ? '${show(t.amt, t.cur)} at ${t.who} is much more than you usually pay.' : '';
  }

  /// "Can I afford it?" from their own numbers.
  String afford(double amt, String cur) {
    final v = cur == home ? amt : (rates[cur] == null ? null : amt * rates[cur]!);
    if (v == null) return 'Tell me what one $cur is worth in $home first ("a US dollar is 158").';
    final t = totals(month()), b = budgets, left = _days - now.day + 1;
    final due = [for (final s in subs) if (s.next.isAfter(now) && s.next.month == now.month && s.next.year == now.year) ?value(Txn({'at': 0, 'amt': s.amt, 'cur': s.cur}))].fold<double>(0, (a, x) => a + x);
    final total = b['all'] ?? (b.isEmpty ? null : b.values.fold<double>(0, (a, x) => a + x));
    final base = total ?? (t.income > 0 ? t.income : null);
    if (base == null) return 'I have no budget and no income for this month yet, so I cannot say. Set one: "my budget is 40,000 a month".';
    final free = base - t.out - due, what = total != null ? 'your budget' : 'what came in this month';
    final parts = '${_h(base)} ($what) minus ${_h(t.out)} spent${due > 0 ? ' minus ${_h(due)} of subscriptions still to come' : ''} leaves ${_h(max(0, free))} for $left day${left == 1 ? '' : 's'}.';
    if (v > free) return 'Not from this month. $parts You are ${_h(v - free)} short.';
    return '${v > free * .5 ? 'You can, but it is tight.' : 'Yes.'} $parts After it: ${_h(free - v)}, about ${_h((free - v) / left)} a day.';
  }

  /// The last [days] days in words, today included.
  String lately(int days) {
    final from = DateTime(now.year, now.month, now.day - days + 1), l = all.where((x) => !x.when.isBefore(from) && !x.when.isAfter(now)).toList();
    final when = days == 1 ? 'today' : 'in the last $days days';
    if (l.isEmpty) return 'I have no money movements $when.';
    final t = totals(l);
    return [
      'Out ${_h(t.out)} $when${t.income > 0 ? ', in ${_h(t.income)}' : ''}.',
      for (final c in t.cats.entries.take(6)) '• ${c.key}: ${_h(c.value)}',
      for (final o in t.other.entries) 'Also ${show(o.value, o.key)}. Tell me the rate and I add it in.',
    ].join('\n');
  }

  /// The month in words.
  String report([DateTime? d]) {
    final m = d ?? now, l = month(m);
    if (l.isEmpty) return 'I have no money movements for that month yet. I read bank alerts and receipts, or tell me: "I spent 1,200 on lunch".';
    final t = totals(l), was = totals(month(DateTime(m.year, m.month - 1)).where((x) => d != null || x.when.day <= now.day));
    return [
      'Out ${_h(t.out)}${t.income > 0 ? ', in ${_h(t.income)}' : ''}.${was.out > 0 ? ' ${d == null ? 'By this day last month' : 'The month before'}: ${_h(was.out)} out.' : ''}',
      for (final c in t.cats.entries.take(6)) '• ${c.key}: ${_h(c.value)}${budgets[c.key] == null ? '' : ' of ${_h(budgets[c.key]!)}${runsOut(c.key) == null || d != null ? '' : c.value >= budgets[c.key]! ? ', over' : ', gone by the ${runsOut(c.key)}. at this speed'}'}',
      if (budgets['all'] != null) 'Budget: ${_h(t.out)} of ${_h(budgets['all']!)}.',
      for (final o in t.other.entries) 'Also ${show(o.value, o.key)}. Tell me the rate and I add it in.',
      if (d == null && subs.isNotEmpty) 'Coming back: ${subs.take(6).map((s) => '${s.who} ${show(s.amt, s.cur)} on ${s.next.day}/${s.next.month}').join(', ')}.',
    ].join('\n');
  }

  /// For the file in Drive: whole months by category, never a shop, an account or one payment.
  String cloudPage() {
    final out = <String>[];
    for (var i = 0; i < 6; i++) {
      final m = DateTime(now.year, now.month - i), l = month(m);
      if (l.isEmpty) continue;
      final t = totals(l);
      out.add('- ${m.year}-${'${m.month}'.padLeft(2, '0')}: out ${_h(t.out)}, in ${_h(t.income)}${t.cats.isEmpty ? '' : ' (${t.cats.entries.take(8).map((c) => '${c.key} ${_h(c.value)}').join(', ')})'}');
    }
    return out.isEmpty ? '' : '# Money by month\n\n${out.join('\n')}\n';
  }

  /// For the AI: totals only, never single payments.
  String brief() {
    final l = month();
    if (l.isEmpty && budgets.isEmpty) return '';
    final t = totals(l);
    return 'MONEY this month (counted, do not guess): out ${_h(t.out)}, in ${_h(t.income)}${t.cats.isEmpty ? '' : '; most on ${t.cats.entries.take(3).map((c) => '${c.key} ${_h(c.value)}').join(', ')}'}${budgets.isEmpty ? '' : '; budgets: ${budgets.entries.map((b) => '${b.key} ${_h(b.value)}').join(', ')}'}.';
  }

  /// What an add-on already kept ("Budget tracker": Amount, What for). Every entry comes over once.
  int fromAddon(Map addon) {
    final fs = ((addon['fields'] as List?) ?? const []).whereType<Map>().toList();
    bool said(Map f, String re) => RegExp(re, caseSensitive: false).hasMatch('${f['key']} ${f['label']} ${f['unit'] ?? ''}');
    final a = fs.where((f) => f['type'] == 'number' && said(f, r'spent|cost|price|paid|expense|income|earn|\$|jmd|usd|amount|money')).firstOrNull;
    if (a == null || !RegExp(r'money|budget|spend|expense|income|cash|cost|\$|jmd|usd|spent|paid', caseSensitive: false).hasMatch('${addon['name']} ${a['key']} ${a['label']} ${a['unit'] ?? ''}')) return 0;
    final words = fs.where((f) => f['type'] == 'text' || f['type'] == 'choice').map((f) => f['key']).toList();
    final income = said(a, r'income|earn'), cur = said(a, r'usd|us\$') ? 'USD' : home;
    var n = 0;
    for (final en in ((addon['entries'] as List?) ?? const []).whereType<Map>()) {
      final v = (en['v'] as Map?) ?? const {}, amt = v[a['key']];
      if (amt is! num || amt <= 0 || en['at'] is! num) continue;
      final what = [for (final w in words) if (v[w] != null) '${v[w]}', if (en['note'] != null) '${en['note']}'].join(' ');
      if (add({'at': (en['at'] as num).toInt(), 'amt': amt.toDouble(), 'cur': cur, if (income) 'in': true, 'who': what.length > 40 ? what.substring(0, 40) : what, 'cat': guess(what), 'src': 'addon'}, key: 'a:${addon['id']}:${en['at']}') != null) n++;
    }
    return n;
  }
}
