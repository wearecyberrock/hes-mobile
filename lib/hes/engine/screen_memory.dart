import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// One short note of what HES saw while it worked the phone: the app, who it was about, when, and the gist.
class ScreenNote {
  final DateTime at;
  final String app;
  final String who;
  final String gist;
  const ScreenNote(this.at, this.app, this.who, this.gist);

  Map<String, Object?> toJson() => {'at': at.millisecondsSinceEpoch, 'app': app, 'who': who, 'gist': gist};
  static ScreenNote? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = (j['at'] as num?)?.toInt();
    if (at == null) return null;
    return ScreenNote(DateTime.fromMillisecondsSinceEpoch(at), '${j['app'] ?? ''}', '${j['who'] ?? ''}', '${j['gist'] ?? ''}');
  }

  String line() {
    final d = at.toLocal();
    final when = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return 'Screen memory $when · ${ScreenMemory.appName(app)}${who.isEmpty ? '' : ' · $who'}: $gist';
  }
}

/// SCREEN MEMORY: short text notes (never screenshots) of what HES saw while navigating, searchable by the brain.
/// * Never banking, payment, wallet, password-manager or authenticator apps, and never a screen showing passwords,
///   PINs, one-time codes or card / account numbers: those are skipped whole, not redacted.
/// * Notes expire after [days] (30 by default). A Settings toggle turns it off; FORGET deletes everything.
class ScreenMemory {
  ScreenMemory._();
  static final ScreenMemory instance = ScreenMemory._();

  static const _kNotes = 'hes_screen_memory';
  static const _kOn = 'hes_screen_memory_on';
  static const _kDays = 'hes_screen_memory_days';
  static const maxNotes = 600;

  final List<ScreenNote> _notes = [];
  bool on = true;
  int days = 30;
  bool _loaded = false;

  /// Apps never remembered (package fragments, lower case).
  static const blockedApps = [
    'bank', 'ncb', 'scotia', 'jncb', 'jnbank', 'sagicor', 'cibc', 'firstglobal', 'jmmb', 'vmbs', 'lynk', 'paypal',
    'payoneer', 'wise', 'revolut', 'venmo', 'cashapp', 'zelle', 'westernunion', 'moneygram', 'remit', 'wallet',
    'pay', 'finance', 'credit', 'coinbase', 'binance', 'crypto', 'stripe', 'invest', 'trading', 'broker',
    'password', '1password', 'bitwarden', 'lastpass', 'keepass', 'dashlane', 'nordpass', 'keychain', 'vault',
    'authenticator', 'authy', '2fa', 'otp', 'com.android.settings.security', 'com.google.android.gms.auth',
  ];

  /// Words that make a screen off limits.
  static final sensitive = RegExp(
      r'password|passcode|\bpin\b|one[- ]time|\botp\b|verification code|security code|\bcvv\b|\bcvc\b|card number|'
      r'account number|routing|iban|swift|seed phrase|recovery phrase|private key|balance|statement|\b\d{4}[ -]?\d{4}[ -]?\d{4}[ -]?\d{4}\b',
      caseSensitive: false);

  static bool blocked(String app) {
    final a = app.toLowerCase();
    return blockedApps.any(a.contains);
  }

  static String appName(String pkg) {
    const known = {
      'com.whatsapp': 'WhatsApp', 'com.whatsapp.w4b': 'WhatsApp Business', 'com.instagram.android': 'Instagram',
      'com.zhiliaoapp.musically': 'TikTok', 'com.google.android.youtube': 'YouTube', 'org.telegram.messenger': 'Telegram',
      'com.google.android.gm': 'Gmail', 'com.android.chrome': 'Chrome', 'com.facebook.katana': 'Facebook',
    };
    if (known.containsKey(pkg)) return known[pkg]!;
    final last = pkg.split('.').where((s) => s.isNotEmpty && s != 'android' && s != 'app').lastOrNull ?? pkg;
    return last.isEmpty ? pkg : '${last[0].toUpperCase()}${last.substring(1)}';
  }

  Future<void> load() async {
    if (_loaded) return;
    final p = await SharedPreferences.getInstance();
    on = p.getBool(_kOn) ?? true;
    days = p.getInt(_kDays) ?? 30;
    _notes
      ..clear()
      ..addAll(_decode(p.getString(_kNotes)));
    _loaded = true;
    await _prune();
  }

  static List<ScreenNote> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List).map(ScreenNote.fromJson).whereType<ScreenNote>().toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _save() async =>
      (await SharedPreferences.getInstance()).setString(_kNotes, jsonEncode(_notes.map((n) => n.toJson()).toList()));

  Future<void> _prune({DateTime? now}) async {
    final cut = (now ?? DateTime.now()).subtract(Duration(days: days));
    final before = _notes.length;
    _notes.removeWhere((n) => n.at.isBefore(cut));
    if (_notes.length > maxNotes) _notes.removeRange(0, _notes.length - maxNotes);
    if (_notes.length != before) await _save();
  }

  Future<void> setOn(bool v) async {
    on = v;
    await (await SharedPreferences.getInstance()).setBool(_kOn, v);
  }

  Future<void> setDays(int d) async {
    days = d.clamp(1, 365);
    await (await SharedPreferences.getInstance()).setInt(_kDays, days);
    await _prune();
  }

  List<ScreenNote> get notes => List.unmodifiable(_notes);

  /// Remember what HES saw on [app]. [seen] is the visible text of the screen (labels), [gist] what happened.
  /// Returns false (and keeps nothing) when memory is off, the app is a money or password app, or the screen shows
  /// anything sensitive.
  Future<bool> note({required String app, String who = '', required String gist, List<String> seen = const [], DateTime? now}) async {
    await load();
    if (!on || app.isEmpty || blocked(app)) return false;
    if (sensitive.hasMatch(gist) || seen.any(sensitive.hasMatch) || sensitive.hasMatch(who)) return false;
    // Keep a few short, human labels (titles, names), never long blocks or number-heavy strings.
    final labels = seen
        .map((s) => s.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((s) => s.length >= 3 && s.length <= 60 && RegExp(r'\d').allMatches(s).length <= 4)
        .toSet()
        .take(8)
        .toList();
    var g = gist.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (g.length > 220) g = '${g.substring(0, 217)}...';
    if (labels.isNotEmpty) g = '$g (saw: ${labels.join(', ')})';
    _notes.add(ScreenNote(now ?? DateTime.now(), app, who.trim(), g));
    await _prune(now: now);
    await _save();
    return true;
  }

  /// Notes matching [query] (every word), newest first, as lines for the brain.
  List<String> search(String query, {int limit = 8}) {
    final words = query.toLowerCase().split(RegExp(r'\W+')).where((w) => w.length > 2).toList();
    final hits = _notes.reversed.where((n) {
      final hay = '${appName(n.app)} ${n.app} ${n.who} ${n.gist}'.toLowerCase();
      return words.isEmpty || words.every(hay.contains) || words.where(hay.contains).length >= (words.length / 2).ceil().clamp(1, 99);
    });
    return hits.take(limit).map((n) => n.line()).toList();
  }

  /// FORGET: everything, or only what is newer than [since].
  Future<int> forget({DateTime? since}) async {
    await load();
    final before = _notes.length;
    if (since == null) {
      _notes.clear();
    } else {
      _notes.removeWhere((n) => !n.at.isBefore(since));
    }
    await _save();
    return before - _notes.length;
  }

  /// For tests.
  void reset() {
    _notes.clear();
    _loaded = false;
    on = true;
    days = 30;
  }
}
