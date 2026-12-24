import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// HES Security, the Dart half: the PIN (stored only as a salted SHA-256), locked and sealed apps, the theft-command
/// secret, the log of intruder signs, and the owner-confidence score. Kept in `state.ext['security']`; the native
/// half (HesSecurity.kt) enforces it. [native] is the config pushed to Android (hashes only, never the PIN).
class SecurityCenter {
  final Map<String, dynamic> ext;
  SecurityCenter(this.ext);

  static const neverLock = {'com.assimilis.hes', 'com.android.phone', 'com.google.android.dialer', 'com.samsung.android.dialer', 'com.android.emergency', 'com.android.settings'};

  Map<String, dynamic> get cfg {
    final c = ext['security'];
    if (c is Map) return c.cast<String, dynamic>();
    final fresh = <String, dynamic>{'salt': _salt(), 'apps': <String>[], 'sealed': <String, dynamic>{}, 'graceMin': 5, 'lockAllAfterWrong': 3, 'log': <Map<String, dynamic>>[]};
    ext['security'] = fresh;
    return fresh;
  }

  static String _salt() {
    final r = Random.secure();
    return base64UrlEncode(List.generate(16, (_) => r.nextInt(256)));
  }

  static String hash(String salt, String secret) => sha256.convert(utf8.encode(salt + secret.trim())).toString();

  bool get hasPin => '${cfg['pinHash'] ?? ''}'.isNotEmpty;
  bool get hasTheftSecret => '${cfg['theftHash'] ?? ''}'.isNotEmpty;
  List<String> get lockedApps => [for (final a in (cfg['apps'] as List? ?? const [])) '$a'];
  Map<String, int> get sealed => {
        for (final e in ((cfg['sealed'] as Map?) ?? const {}).entries)
          if (e.value is num && (e.value as num) > DateTime.now().millisecondsSinceEpoch) '${e.key}': (e.value as num).toInt(),
      };

  /// Sets or changes the PIN (4–12 digits). Returns an error or null.
  String? setPin(String pin, {String? old}) {
    final p = pin.trim();
    if (!RegExp(r'^\d{4,12}$').hasMatch(p)) return 'The PIN must be 4 to 12 digits.';
    if (hasPin && (old == null || !checkPin(old))) return 'The current PIN is wrong.';
    cfg['pinHash'] = hash('${cfg['salt']}', p);
    return null;
  }

  bool checkPin(String pin) => hasPin && hash('${cfg['salt']}', pin) == cfg['pinHash'];

  /// The word texted with a theft command ("HES LOCATE <secret>"). Stored lowercase-hashed. Returns an error or null.
  String? setTheftSecret(String secret) {
    final s = secret.trim().toLowerCase();
    if (s.length < 6 || s.contains(' ')) return 'Use one word of at least 6 letters or digits, nothing anyone could guess.';
    cfg['theftHash'] = hash('${cfg['salt']}', s);
    return null;
  }

  /// Locks or unlocks an app. Returns a line for the chat.
  String lock(String pkg, String label, bool on) {
    if (neverLock.contains(pkg)) return '$label always stays open (calls, emergency, HES itself).';
    if (on && !hasPin) return 'Set your HES PIN first: System → Security.';
    final apps = lockedApps;
    if (on && !apps.contains(pkg)) apps.add(pkg);
    if (!on) {
      if (sealed.containsKey(pkg)) return '$label is sealed until ${_date(sealed[pkg]!)}. You chose that. To end it early, ask me in the Core chat and tell me why.';
      apps.remove(pkg);
    }
    cfg['apps'] = apps;
    return on ? '$label is locked behind your PIN.' : '$label is unlocked.';
  }

  /// A sealed app cannot be opened at all, PIN or not, until the date: the "lock you forget".
  String seal(String pkg, String label, int days, {required DateTime now}) {
    if (neverLock.contains(pkg)) return '$label always stays open.';
    final d = days.clamp(1, 90);
    final until = now.add(Duration(days: d)).millisecondsSinceEpoch;
    final s = Map<String, dynamic>.from((cfg['sealed'] as Map?) ?? const {});
    final prev = (s[pkg] as num?)?.toInt() ?? 0;
    s[pkg] = max(prev, until); // a seal can be made longer, never shorter
    cfg['sealed'] = s;
    final apps = lockedApps;
    if (!apps.contains(pkg)) apps.add(pkg);
    cfg['apps'] = apps;
    return '$label is sealed until ${_date(s[pkg] as int)}. Nothing opens it before then, not even your PIN.';
  }

  /// Breaks a seal early. Only after the Council agreed and the player tapped (see `Council`).
  void unseal(String pkg) => cfg['sealed'] = Map<String, dynamic>.from((cfg['sealed'] as Map?) ?? const {})..remove(pkg);

  static String _date(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.day}/${t.month} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  /// What Android enforces.
  Map<String, dynamic> get native => {
        'pinHash': cfg['pinHash'] ?? '',
        'theftHash': cfg['theftHash'] ?? '',
        'salt': cfg['salt'],
        'apps': lockedApps,
        'sealed': sealed,
        'graceMin': cfg['graceMin'] ?? 5,
        'lockAllAfterWrong': cfg['lockAllAfterWrong'] ?? 3,
      };

  List<Map<String, dynamic>> get log => [for (final x in (cfg['log'] as List? ?? const [])) if (x is Map) x.cast<String, dynamic>()];

  /// Adds native reports (wrong PINs, failed unlocks, theft commands, auto-replies) to the log. Returns the alarming ones.
  List<Map<String, dynamic>> ingest(List<Map<String, dynamic>> reports) {
    final l = log..addAll(reports);
    while (l.length > 300) {
      l.removeAt(0);
    }
    cfg['log'] = l;
    return reports.where((r) => const {'intruder', 'unlock_failed', 'theft_command', 'theft_bad_secret'}.contains(r['kind'])).toList();
  }

  /// 0–100: how sure HES is the owner has the phone. Starts at 100 and drops for recent intruder signs
  /// (wrong PINs, failed screen unlocks, bad theft secrets) and an unusual pattern ([unusual] from the caller:
  /// e.g. the phone used at an hour the owner never is). Recovers as hours pass without signs.
  int confidence({required DateTime now, double unusual = 0}) {
    var score = 100.0;
    for (final r in log) {
      final at = (r['at'] as num?)?.toInt() ?? 0;
      final hours = (now.millisecondsSinceEpoch - at) / 3600000;
      if (hours < 0 || hours > 24) continue;
      final fade = 1 - hours / 24;
      score -= fade *
          switch ('${r['kind']}') {
            'intruder' => 45,
            'unlock_failed' => 12,
            'wrong_pin' => 10,
            'theft_bad_secret' => 20,
            _ => 0,
          };
    }
    score -= unusual.clamp(0, 1) * 25;
    return score.clamp(0, 100).round();
  }

  String brief({required DateTime now}) {
    final c = confidence(now: now);
    final recent = log.where((r) => now.millisecondsSinceEpoch - ((r['at'] as num?)?.toInt() ?? 0) < 86400000 && r['kind'] != 'auto_reply').toList();
    return 'SECURITY: owner confidence $c/100 · PIN ${hasPin ? 'set' : 'not set'} · locked apps ${lockedApps.length}'
        '${sealed.isEmpty ? '' : ' (sealed ${sealed.length})'} · theft commands ${hasTheftSecret ? 'ready' : 'off'}'
        '${recent.isEmpty ? '' : '\nLast 24 h: ${recent.reversed.take(10).map((r) => '${_date((r['at'] as num).toInt())} ${r['detail']}').join(' | ')}'}';
  }
}
