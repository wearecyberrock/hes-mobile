import 'dart:convert';

/// THE ACTION LOG: every action HES takes, what was asked, what HES said about it, and what really changed. The last
/// part is not HES's word: the saved data is compared before and after. Kept in `ext['acts']`, only on this phone.
class ActLog {
  final Map<String, dynamic> ext;
  ActLog(this.ext);

  static const max = 300;

  /// These only look. They should change nothing.
  static const looks = {'read', 'messages', 'research', 'web_search', 'scam_check', 'brief', 'stats', 'costs', 'weather', 'translate', 'ocr_screen', 'diagnose_self', 'hes_open', 'class_notes'};

  /// These must leave something in HES's own data. When nothing changed, the log says so.
  static const keeps = {'log', 'meal', 'quest', 'complete_quest', 'daily', 'guard', 'unguard', 'alarm', 'alert', 'alert_cancel', 'alert_bump', 'schedule', 'unschedule', 'money', 'person', 'decision', 'letter', 'remember', 'addon', 'track', 'block_site', 'unblock_site', 'build', 'edit', 'plan', 'achievement', 'quiet_hours', 'hes_setting', 'client', 'idea'};

  /// Changes by itself and says nothing about the action.
  static const _quiet = {'acts', 'ops', 'inboxRead', 'days', 'lastPhone', 'weather', 'weatherTry', 'homeUse', 'misses'};
  static const _names = {'guardRules': 'Focus Shield', 'addons': 'Add-ons', 'icm': 'Memory', 'facts': 'Memory', 'plan': 'Plan', 'money': 'Money', 'manner': 'How HES talks'};

  static String _name(String k) {
    final w = k.replaceAllMapped(RegExp('[A-Z]'), (m) => ' ${m[0]!.toLowerCase()}').replaceAll('_', ' ').trim();
    return _names[k] ?? (w.isEmpty ? k : '${w[0].toUpperCase()}${w.substring(1)}');
  }

  static String _cut(Object? v, int n) {
    final s = '${v ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s.length > n ? '${s.substring(0, n)}…' : s;
  }

  static String _label(Object? v) {
    if (v is! Map) return _cut(v, 40);
    for (final k in const ['title', 'name', 'who', 'label', 'summary', 'fact', 'text', 'package']) {
      if ('${v[k] ?? ''}'.trim().isNotEmpty) return _cut('${v[k]}${v['amt'] is num ? ' ${v['amt']}' : ''}', 40);
    }
    return 'an entry';
  }

  static Object _id(Object? v) => v is Map && v['id'] != null ? '${v['id']}' : jsonEncode(v);

  /// A copy of the saved data, one part at a time, to compare with later.
  static Map<String, String> snap(Map<String, dynamic> state) => {
        for (final x in state.entries)
          if (x.key != 'ext' && !_quiet.contains(x.key)) x.key: jsonEncode(x.value),
        for (final x in ((state['ext'] as Map?) ?? const {}).entries)
          if (!_quiet.contains(x.key)) 'ext.${x.key}': jsonEncode(x.value),
      };

  /// What is different, in words: "Money: removed Lunch 1200".
  static List<String> diff(Map<String, String> was, Map<String, String> now) {
    final out = <String>[];
    for (final k in {...was.keys, ...now.keys}) {
      if (was[k] == now[k]) continue;
      final a = was[k] == null ? null : jsonDecode(was[k]!), b = now[k] == null ? null : jsonDecode(now[k]!), name = _name(k.replaceFirst('ext.', ''));
      if ((a ?? const []) is List && (b ?? const []) is List) {
        final old = {for (final x in (a as List? ?? const [])) _id(x): x}, fresh = {for (final x in (b as List? ?? const [])) _id(x): x};
        final parts = [
          for (final x in fresh.entries.where((x) => !old.containsKey(x.key)).take(3)) 'added ${_label(x.value)}',
          for (final x in old.entries.where((x) => !fresh.containsKey(x.key)).take(3)) 'removed ${_label(x.value)}',
          for (final x in fresh.entries.where((x) => old.containsKey(x.key) && jsonEncode(old[x.key]) != jsonEncode(x.value)).take(3)) 'changed ${_label(x.value)}',
        ];
        out.add('$name: ${parts.isEmpty ? 'order changed' : parts.join(', ')}');
      } else if ((a ?? const {}) is Map && (b ?? const {}) is Map) {
        final old = (a as Map? ?? const {}), fresh = (b as Map? ?? const {});
        final keys = {...old.keys, ...fresh.keys}.where((x) => jsonEncode(old[x]) != jsonEncode(fresh[x])).map((x) => _cut(x, 30)).toList();
        out.add('$name: ${keys.take(3).join(', ')}${keys.length > 3 ? ' and ${keys.length - 3} more' : ''} changed');
      } else {
        out.add('$name: ${_cut(a, 30)} → ${_cut(b, 30)}');
      }
    }
    return out;
  }

  List<Map<String, dynamic>> get all => [for (final x in (ext['acts'] as List? ?? const [])) if (x is Map) x.cast<String, dynamic>()];

  void add({String by = 'HES', required String type, required Map<String, dynamic> args, required String asked, required String? said, required List<String> changed, required int now, bool failed = false}) {
    final what = [for (final x in args.entries) if (x.value is! Map && x.value is! List && '${x.value}'.isNotEmpty) '${x.key}: ${_secret(x.key) ? '(hidden)' : _cut(x.value, 60)}'].take(6).join(', ');
    final l = [...all, {'at': now, 'by': by, 'type': type, 'what': what, 'asked': _cut(asked, 160), 'said': _cut(said, 240), 'changed': changed.take(6).toList(), if (failed) 'failed': true}];
    ext['acts'] = l.length > max ? l.sublist(l.length - max) : l;
  }

  static bool _secret(String k) => RegExp(r'pass|pin|key|token|secret|code', caseSensitive: false).hasMatch(k);

  /// What the log can prove: `changed`, `nothing` (it should have changed something), `looked`, `phone` (done outside
  /// HES's own data, so only the phone itself shows it) or `failed`.
  static String proof(Map x) => x['failed'] == true
      ? 'failed'
      : (x['changed'] as List? ?? const []).isNotEmpty
          ? 'changed'
          : looks.contains(x['type'])
              ? 'looked'
              : keeps.contains(x['type'])
                  ? 'nothing'
                  : 'phone';

  static String proofLine(Map x) => switch (proof(x)) {
        'changed' => 'Really changed: ${(x['changed'] as List).join(' · ')}',
        'nothing' => 'Nothing changed in my data, whatever I said.',
        'looked' => 'Only looked. Nothing changed.',
        'failed' => 'It broke before it was done.',
        _ => 'Done on the phone, not in my data. Look there to be sure.',
      };

  static String line(Map x) => '${x['by'] ?? 'HES'}: ${x['type']}${'${x['what']}'.isEmpty ? '' : ' (${x['what']})'}. I said: ${'${x['said']}'.isEmpty ? 'nothing' : x['said']}. ${proofLine(x)}';
}
