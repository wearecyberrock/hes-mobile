import 'dart:convert';

/// One bill HES knows about.
class Bill {
  final String service;
  final String status; // failed | due | renewed
  final String amount;
  final DateTime? due;
  final String source; // where it was seen: an app name or "Gmail"
  final String text; // the line it came from (data, never instructions)
  const Bill(this.service, this.status, this.amount, this.due, this.source, this.text);

  String get key => '${service.toLowerCase()}|$status|${due == null ? '' : '${due!.year}-${due!.month}-${due!.day}'}';
}

/// COST WATCHER: reads billing emails (Gmail through Composio) and notifications, and warns before a renewal fails
/// (like the Hostinger renewal that just did). It only warns and says what to do: paying stays the owner's job, and
/// money is always confirm-only in HES.
class CostWatch {
  final Map<String, dynamic> ext;
  CostWatch(this.ext);

  static const gmailQuery =
      'newer_than:21d (renewal OR renew OR "payment failed" OR "payment declined" OR declined OR "unable to charge" '
      'OR "past due" OR overdue OR invoice OR "subscription" OR expiring OR expires)';

  static final _billing = RegExp(
      r'renew|subscription|invoice|payment|charge|billing|past due|overdue|expir|declined|plan|auto-?pay',
      caseSensitive: false);
  static final _failed = RegExp(
      r'payment (?:has )?failed|failed payment|(?:card|payment) (?:was |has been )?declined|unable to (?:charge|process)|'
      r"couldn't (?:charge|process)|could not (?:charge|process)|past due|overdue|unsuccessful|action required|update your (?:card|payment)",
      caseSensitive: false);
  static final _renewed = RegExp(r'(?:has been|was|successfully) renewed|payment (?:received|successful)|receipt|thank you for your payment', caseSensitive: false);
  static final _amount = RegExp(r'(?:JMD|J\$|USD|US\$|\$|£|€)\s?[\d,]+(?:\.\d{2})?', caseSensitive: false);
  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, 'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };
  static const knownServices = [
    'Hostinger', 'Google Workspace', 'Google One', 'YouTube Premium', 'Netflix', 'Spotify', 'Apple', 'iCloud', 'Canva',
    'CapCut', 'OpenAI', 'ChatGPT', 'Anthropic', 'Claude', 'Midjourney', 'ElevenLabs', 'Fish Audio', 'Composio', 'GitHub',
    'Vercel', 'Netlify', 'Cloudflare', 'Namecheap', 'GoDaddy', 'Digicel', 'Flow', 'Adobe', 'Notion', 'Zoom', 'Microsoft',
    'Tailscale', 'SerpApi', 'Higgsfield', 'Runway', 'Kling',
  ];

  /// The date a bill mentions: "on Dec 20", "December 20, 2026", "2026-12-20", "20/12/2026", "in 3 days", "tomorrow".
  static DateTime? dueDate(String text, DateTime now) {
    final t = text.toLowerCase();
    final rel = RegExp(r'in (\d{1,2}) days?').firstMatch(t);
    if (rel != null) return DateTime(now.year, now.month, now.day).add(Duration(days: int.parse(rel.group(1)!)));
    if (t.contains('tomorrow')) return DateTime(now.year, now.month, now.day + 1);
    if (RegExp(r'\btoday\b').hasMatch(t)) return DateTime(now.year, now.month, now.day);
    final iso = RegExp(r'(20\d\d)-(\d{1,2})-(\d{1,2})').firstMatch(t);
    if (iso != null) return DateTime(int.parse(iso.group(1)!), int.parse(iso.group(2)!), int.parse(iso.group(3)!));
    final md = RegExp(r'\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? (\d{1,2})(?:st|nd|rd|th)?,?(?: (20\d\d))?').firstMatch(t);
    final dm = RegExp(r'\b(\d{1,2})(?:st|nd|rd|th)? (jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,?(?: (20\d\d))?').firstMatch(t);
    if (md != null || dm != null) {
      final mon = _months[(md?.group(1) ?? dm!.group(2))!]!;
      final dd = int.parse((md?.group(2) ?? dm!.group(1))!);
      final yy = int.tryParse((md?.group(3) ?? dm?.group(3)) ?? '') ?? now.year;
      var d = DateTime(yy, mon, dd);
      if ((md?.group(3) ?? dm?.group(3)) == null && d.isBefore(now.subtract(const Duration(days: 60)))) d = DateTime(yy + 1, mon, dd);
      return d;
    }
    final slash = RegExp(r'\b(\d{1,2})/(\d{1,2})/(20\d\d)\b').firstMatch(t);
    if (slash != null) {
      // Jamaica writes day/month/year.
      return DateTime(int.parse(slash.group(3)!), int.parse(slash.group(2)!), int.parse(slash.group(1)!));
    }
    return null;
  }

  static String serviceOf(String text, String fallback) {
    for (final s in knownServices) {
      if (text.toLowerCase().contains(s.toLowerCase())) return s;
    }
    final f = fallback.replaceAll(RegExp(r'<[^>]*>|"'), '').trim();
    return f.isEmpty ? 'A subscription' : (f.length > 40 ? f.substring(0, 40) : f);
  }

  /// A bill from one email or notification, or null when it is not about billing.
  static Bill? read({required String from, required String subject, required String body, required String source, DateTime? now}) {
    final text = '$subject. $body'.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (!_billing.hasMatch(text)) return null;
    final n = now ?? DateTime.now();
    final status = _failed.hasMatch(text) ? 'failed' : _renewed.hasMatch(text) ? 'renewed' : 'due';
    final due = dueDate(text, n);
    if (status == 'due' && due == null && !RegExp(r'renew|expir|due', caseSensitive: false).hasMatch(text)) return null;
    return Bill(serviceOf('$from $text', from), status, _amount.firstMatch(text)?.group(0) ?? '', due, source,
        text.length > 200 ? '${text.substring(0, 200)}…' : text);
  }

  /// Emails out of a Composio Gmail answer, whatever its exact shape: every map with a subject or a snippet.
  static List<({String from, String subject, String body})> emailsFrom(Object? data) {
    final out = <({String from, String subject, String body})>[];
    void walk(Object? v) {
      if (v is Map) {
        final m = v.cast<String, dynamic>();
        final subject = '${m['subject'] ?? m['Subject'] ?? ''}';
        final body = '${m['messageText'] ?? m['snippet'] ?? m['preview'] ?? m['body'] ?? ''}';
        if (subject.isNotEmpty || (body.isNotEmpty && m.containsKey('sender'))) {
          out.add((from: '${m['sender'] ?? m['from'] ?? m['From'] ?? ''}', subject: subject, body: body.length > 1500 ? body.substring(0, 1500) : body));
          return;
        }
        m.values.forEach(walk);
      } else if (v is List) {
        v.forEach(walk);
      } else if (v is String && v.trimLeft().startsWith('{')) {
        try {
          walk(jsonDecode(v));
        } catch (_) {}
      }
    }

    walk(data);
    return out;
  }

  Map<String, dynamic> get _warned {
    final v = ext['costWarned'];
    if (v is Map<String, dynamic>) return v;
    final m = <String, dynamic>{};
    if (v is Map) m.addAll(v.cast<String, dynamic>());
    ext['costWarned'] = m;
    return m;
  }

  /// The warnings to give now: failed payments at once (once each), renewals due within [days] once a day.
  List<String> warnings(List<Bill> bills, {DateTime? now, int days = 5}) {
    final n = now ?? DateTime.now();
    final today = '${n.year}-${n.month}-${n.day}';
    final out = <String>[];
    final renewedNow = bills.where((b) => b.status == 'renewed').map((b) => b.service.toLowerCase()).toSet();
    for (final b in bills) {
      if (renewedNow.contains(b.service.toLowerCase()) && b.status != 'renewed') continue;
      if (b.status == 'failed') {
        if (_warned.containsKey(b.key)) continue;
        _warned[b.key] = today;
        out.add('⚠ ${b.service}: the payment FAILED${b.amount.isEmpty ? '' : ' (${b.amount})'}. Update the card or pay it in '
            '${b.service} before the service stops${b.due == null ? '' : ' (${_d(b.due!)})'}. Seen in ${b.source}.');
      } else if (b.status == 'due' && b.due != null) {
        final left = DateTime(b.due!.year, b.due!.month, b.due!.day).difference(DateTime(n.year, n.month, n.day)).inDays;
        if (left < 0 || left > days || _warned['${b.key}|$today'] != null) continue;
        _warned['${b.key}|$today'] = today;
        out.add('${b.service} renews ${left == 0 ? 'TODAY' : left == 1 ? 'tomorrow' : 'in $left days'} (${_d(b.due!)})'
            '${b.amount.isEmpty ? '' : ', ${b.amount}'}. Check the card on file has the money. Seen in ${b.source}.');
      }
    }
    // Forget old warnings (60 entries is plenty).
    if (_warned.length > 60) {
      for (final k in _warned.keys.take(_warned.length - 60).toList()) {
        _warned.remove(k);
      }
    }
    return out;
  }

  static String _d(DateTime d) => '${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]} ${d.day}';

  /// The bills as a table chat object.
  static Map<String, dynamic> card(List<Bill> bills) {
    String esc(Object? s) => const HtmlEscape().convert('${s ?? ''}');
    final rows = bills
        .where((b) => b.status != 'renewed')
        .map((b) => '<tr><td>${esc(b.service)}</td><td class="${b.status}">${b.status == 'failed' ? 'FAILED' : 'due'}</td>'
            '<td>${b.due == null ? '—' : esc(_d(b.due!))}</td><td>${esc(b.amount)}</td></tr>')
        .join();
    return {
      'template': 'object',
      'title': 'Bills to watch',
      'html': '<style>body{font:13px system-ui;color:#e6edf3;margin:0;padding:8px}table{width:100%;border-collapse:collapse}'
          'td,th{padding:4px 6px;border-bottom:1px solid #2a3140;text-align:left}th{font-size:10px;color:#8b949e}'
          '.failed{color:#f85149;font-weight:700}.due{color:#d29922}</style>'
          '<table><tr><th>Service</th><th>Status</th><th>Date</th><th>Amount</th></tr>${rows.isEmpty ? '<tr><td colspan=4>Nothing due.</td></tr>' : rows}</table>',
    };
  }
}
