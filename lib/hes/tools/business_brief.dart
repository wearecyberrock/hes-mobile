import 'dart:convert';

/// Daily follower and view totals per platform, kept as snapshots so "yesterday" is a difference of two days.
/// Sources: the "Stats" tab of the Post queue Sheet (Assimilis or the owner fill it: date, platform, followers,
/// views), or a phone read ("update my stats": HES opens each app's profile and reads the numbers).
class SocialStats {
  final Map<String, dynamic> ext;
  SocialStats(this.ext);

  static const platforms = ['youtube', 'tiktok', 'instagram'];

  static String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Map<String, dynamic> get _all {
    final v = ext['stats'];
    if (v is Map<String, dynamic>) return v;
    final m = <String, dynamic>{};
    if (v is Map) m.addAll(v.cast<String, dynamic>());
    ext['stats'] = m;
    return m;
  }

  /// Records one platform's totals for [on] (today by default). Keeps 60 days.
  void record(String platform, {int? followers, int? views, DateTime? on}) {
    final p = platform.toLowerCase();
    final d = day(on ?? DateTime.now());
    final rows = ((_all[p] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    final i = rows.indexWhere((r) => r['d'] == d);
    final row = i >= 0 ? rows[i] : <String, dynamic>{'d': d};
    if (followers != null) row['followers'] = followers;
    if (views != null) row['views'] = views;
    if (i < 0) rows.add(row);
    rows.sort((a, b) => '${a['d']}'.compareTo('${b['d']}'));
    _all[p] = rows.length > 60 ? rows.sublist(rows.length - 60) : rows;
  }

  /// Yesterday's gains for [platform]: (followers total, new followers, new views). Null when there is no data.
  ({int? followers, int? newFollowers, int? newViews})? yesterday(String platform, {DateTime? now}) {
    final rows = ((_all[platform] as List?) ?? const []).whereType<Map>().toList();
    if (rows.isEmpty) return null;
    final n = now ?? DateTime.now();
    final y = day(n.subtract(const Duration(days: 1)));
    final before = day(n.subtract(const Duration(days: 2)));
    Map? at(String d) => rows.where((r) => r['d'] == d).firstOrNull;
    final ry = at(y) ?? at(day(n));
    final rb = at(before) ?? (ry == null ? null : rows.where((r) => '${r['d']}'.compareTo('${ry['d']}') < 0).lastOrNull);
    if (ry == null) return null;
    int? diff(String k) => ry[k] is num && rb?[k] is num ? (ry[k] as num).toInt() - (rb![k] as num).toInt() : null;
    return (followers: (ry['followers'] as num?)?.toInt(), newFollowers: diff('followers'), newViews: diff('views'));
  }

  /// Rows of the Sheet's "Stats" tab (header: date, platform, followers, views) into snapshots.
  int importRows(List<List<Object?>> values) {
    if (values.isEmpty) return 0;
    final head = values.first.map((c) => '$c'.toLowerCase().trim()).toList();
    int col(String n) => head.indexOf(n);
    final di = col('date'), pi = col('platform'), fi = col('followers'), vi = col('views');
    if (di < 0 || pi < 0) return 0;
    var n = 0;
    for (final r in values.skip(1)) {
      String cell(int i) => i >= 0 && i < r.length ? '${r[i] ?? ''}'.trim() : '';
      final d = DateTime.tryParse(cell(di));
      final p = cell(pi).toLowerCase();
      if (d == null || p.isEmpty) continue;
      record(p, followers: num.tryParse(cell(fi).replaceAll(',', ''))?.toInt(), views: num.tryParse(cell(vi).replaceAll(',', ''))?.toInt(), on: d);
      n++;
    }
    return n;
  }

  /// Numbers from a phone read: "followers=1234 views=56789", "1,234 followers", "12.5K followers", "1.2M views".
  static ({int? followers, int? views}) parseReport(String text) {
    int? grab(String word) {
      final t = text.replaceAll(',', '');
      final m = RegExp('$word\\s*[=:]\\s*([\\d.]+)\\s*([kKmM]?)').firstMatch(t) ??
          RegExp('([\\d.]+)\\s*([kKmM]?)\\s+(?:total\\s+)?$word').firstMatch(t);
      if (m == null) return null;
      final v = double.tryParse(m.group(1)!);
      if (v == null) return null;
      final mult = switch (m.group(2)!.toLowerCase()) { 'k' => 1000, 'm' => 1000000, _ => 1 };
      return (v * mult).round();
    }

    return (followers: grab('followers') ?? grab('subscribers'), views: grab('views') ?? grab('likes'));
  }
}

/// Money that came in, read from the owner's own notifications (bank, Lynk, PayPal, WhatsApp Business payments).
class MoneyIn {
  static final _in = RegExp(r'received|credited|deposit|payment from|sent you|paid you|you got|incoming', caseSensitive: false);
  static final _out = RegExp(r'debited|you sent|you paid|withdraw|purchase|charged|payment to|declined|failed', caseSensitive: false);
  static final _amount = RegExp(r'(JMD|J\$|USD|US\$|\$|£|€|GBP|EUR)\s?([\d,]+(?:\.\d{1,2})?)', caseSensitive: false);

  static String currency(String c) => switch (c.toUpperCase()) {
        'J\$' || 'JMD' => 'JMD',
        'US\$' || 'USD' || '\$' => 'USD',
        '£' || 'GBP' => 'GBP',
        '€' || 'EUR' => 'EUR',
        _ => c.toUpperCase(),
      };

  /// Total per currency from notifications since [since] (ms), with the lines it counted.
  static ({Map<String, double> totals, List<String> lines}) fromNotifications(List<Map<String, dynamic>> list, int since) {
    final totals = <String, double>{};
    final lines = <String>[];
    for (final n in list) {
      if (((n['at'] as num?)?.toInt() ?? 0) < since) continue;
      final text = '${n['title'] ?? ''} ${n['text'] ?? ''}';
      if (!_in.hasMatch(text) || _out.hasMatch(text)) continue;
      final m = _amount.firstMatch(text);
      if (m == null) continue;
      final cur = currency(m.group(1)!);
      final v = double.tryParse(m.group(2)!.replaceAll(',', ''));
      if (v == null || v <= 0) continue;
      totals[cur] = (totals[cur] ?? 0) + v;
      lines.add('${n['app'] ?? ''}: $cur ${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2)}');
    }
    return (totals: totals, lines: lines);
  }
}

/// The MORNING BRIEF chat object: yesterday's numbers per platform against the goal, new messages, money in, and
/// today's three tasks.
class MorningBrief {
  static String _esc(Object? s) => const HtmlEscape().convert('${s ?? ''}');
  static String _n(int? v) => v == null ? '—' : v >= 10000 ? '${(v / 1000).toStringAsFixed(1)}K' : '$v';

  static Map<String, dynamic> card({
    required Map<String, ({int? followers, int? newFollowers, int? newViews})?> stats,
    required Map<String, int> messages,
    required Map<String, double> money,
    required List<String> tasks,
    int goal = 300,
  }) {
    final rows = StringBuffer();
    for (final p in SocialStats.platforms) {
      final s = stats[p];
      final hit = s?.newViews != null && s!.newViews! > goal;
      rows.write('<tr><td>${_esc(p[0].toUpperCase() + p.substring(1))}</td><td>${_n(s?.newViews)}</td>'
          '<td>${s?.newFollowers == null ? '—' : '${s!.newFollowers! >= 0 ? '+' : ''}${s.newFollowers}'}</td><td>${_n(s?.followers)}</td>'
          '<td class="${s?.newViews == null ? 'na' : hit ? 'ok' : 'no'}">${s?.newViews == null ? 'no data' : hit ? '✓' : '✗'}</td></tr>');
    }
    final msgs = messages.isEmpty
        ? '<p class="na">No new messages.</p>'
        : '<p>${messages.entries.map((e) => '${_esc(e.key)} <b>${e.value}</b>').join(' · ')}</p>';
    final cash = money.isEmpty
        ? '<p class="na">Nothing seen in notifications.</p>'
        : '<p>${money.entries.map((e) => '<b>${_esc(e.key)} ${e.value.toStringAsFixed(e.value == e.value.roundToDouble() ? 0 : 2)}</b>').join(' · ')}</p>';
    final todo = tasks.isEmpty
        ? '<p class="na">Nothing set for today.</p>'
        : '<ol>${tasks.take(3).map((t) => '<li><label><input type="checkbox"> ${_esc(t)}</label></li>').join()}</ol>';
    final html = '''<style>
body{font:13px/1.4 system-ui,sans-serif;color:#e6edf3;background:transparent;margin:0;padding:8px}
h3{font-size:11px;letter-spacing:.12em;color:#c48cff;margin:10px 0 4px}table{width:100%;border-collapse:collapse}
td,th{padding:4px 6px;border-bottom:1px solid #2a3140;text-align:left}th{font-size:10px;color:#8b949e;font-weight:600}
.ok{color:#3fb950}.no{color:#f85149}.na{color:#8b949e}ol{margin:4px 0;padding-left:18px}
</style>
<h3>YESTERDAY · GOAL OVER $goal VIEWS PER PLATFORM</h3>
<table><tr><th>Platform</th><th>Views</th><th>New followers</th><th>Followers</th><th>Goal</th></tr>$rows</table>
<h3>NEW MESSAGES</h3>$msgs
<h3>MONEY IN (24 H)</h3>$cash
<h3>TODAY'S 3 TASKS</h3>$todo''';
    return {'template': 'object', 'title': 'Morning brief', 'html': html};
  }
}

/// CONTENT AUTOPILOT report: the week's queue rows (posted, waiting, failed, with links) and yesterday's numbers.
class ContentReport {
  static String _esc(Object? s) => const HtmlEscape().convert('${s ?? ''}');

  /// [rows]: (file, platforms, status, links, when) for the last 7 days and the next 7.
  static Map<String, dynamic> card(List<({String file, String platforms, String status, String links, DateTime? when})> rows,
      Map<String, ({int? followers, int? newFollowers, int? newViews})?> stats) {
    final posted = rows.where((r) => r.status.startsWith('posted')).length;
    final failed = rows.where((r) => r.status.startsWith('failed')).length;
    final waiting = rows.length - posted - failed;
    String linkCell(String links) => links
        .split(RegExp(r'[\s,]+'))
        .where((u) => u.startsWith('http'))
        .map((u) => '<a href="${_esc(u)}">${_esc(Uri.tryParse(u)?.host.replaceFirst('www.', '') ?? 'link')}</a>')
        .join(' ');
    final body = rows
        .map((r) => '<tr><td>${_esc(r.file)}</td><td>${_esc(r.platforms)}</td>'
            '<td class="${r.status.startsWith('posted') ? 'ok' : r.status.startsWith('failed') ? 'no' : 'na'}">${_esc(r.status.isEmpty ? 'draft' : r.status)}</td>'
            '<td>${linkCell(r.links)}</td></tr>')
        .join();
    final numbers = SocialStats.platforms
        .map((p) => '${p[0].toUpperCase()}${p.substring(1)} ${stats[p]?.newViews == null ? '—' : '${stats[p]!.newViews} views'}')
        .join(' · ');
    return {
      'template': 'object',
      'title': 'Content this week',
      'html': '<style>body{font:12px system-ui;color:#e6edf3;margin:0;padding:8px}table{width:100%;border-collapse:collapse}'
          'td,th{padding:4px 5px;border-bottom:1px solid #2a3140;text-align:left}th{font-size:10px;color:#8b949e}'
          '.ok{color:#3fb950}.no{color:#f85149}.na{color:#8b949e}a{color:#58a6ff}</style>'
          '<p>Posted <b>$posted</b> · waiting <b>$waiting</b> · failed <b>$failed</b></p><p>Yesterday: ${_esc(numbers)}</p>'
          '<table><tr><th>File</th><th>Where</th><th>Status</th><th>Links</th></tr>${body.isEmpty ? '<tr><td colspan=4>Nothing this week.</td></tr>' : body}</table>',
    };
  }
}
