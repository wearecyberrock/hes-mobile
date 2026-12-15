import 'dart:math';

import 'package:flutter/services.dart';

/// Pace and caps for one kind of auto action.
class AutoLimit {
  final int perHour;
  final int perDay;
  /// Shortest gap between two auto actions of this kind, so it moves like a person, not a bot.
  final int gapSec;
  const AutoLimit(this.perHour, this.perDay, this.gapSec);
  Map<String, int> toJson() => {'perHour': perHour, 'perDay': perDay, 'gapSec': gapSec};
}

/// What [AutoMode.check] decided.
class AutoCheck {
  /// true = HES does it on its own; false = the owner is asked (the Allow card, or "tap send").
  final bool auto;
  final String why;
  /// Wait this long first (human pacing). Only set when [auto] is true.
  final int waitMs;
  const AutoCheck(this.auto, this.why, [this.waitMs = 0]);
}

/// AUTO MODE: per action type, the owner lets HES act on its own (send, comment, like, post, call tools).
///
/// * Every kind is OFF by default. Off = HES asks first (the on-device Allow card, or the chat opened with the
///   text typed). On = HES does it and writes it to the action log.
/// * The kill switch beats every toggle (and the old "full allow"): everything asks again, at once.
/// * Rate limits and a minimum gap per kind keep the pace human (Instagram and TikTok ban bot-speed likes and
///   comments). Over a limit, HES falls back to asking.
/// * Money and deleting are never automatic: the native [SafetyGate] always shows the card for them.
///
/// Config lives in `state.ext['auto']`, the log in `state.ext['autoLog']` (newest last, 300 kept).
class AutoMode {
  final Map<String, dynamic> ext;
  final Random _rnd;
  AutoMode(this.ext, {Random? random}) : _rnd = random ?? Random();

  static const kinds = ['send', 'comment', 'like', 'post', 'tools'];
  static const labels = {
    'send': 'Send messages',
    'comment': 'Comment',
    'like': 'Like, follow, subscribe',
    'post': 'Post and share',
    'tools': 'Call tools',
  };
  static const help = {
    'send': 'WhatsApp, SMS, Telegram, DMs and voice notes go out without the Allow card.',
    'comment': 'Comments on YouTube, TikTok and Instagram are posted without asking.',
    'like': 'Likes, follows and subscribes happen without asking.',
    'post': 'Uploads and shares (API or on screen) go out without asking.',
    'tools': 'Phone tasks and connected tools (Google, Agent Reach) press Submit / Confirm / Enter themselves.',
  };
  static const defaults = {
    'send': AutoLimit(20, 80, 20),
    'comment': AutoLimit(6, 25, 90),
    'like': AutoLimit(30, 150, 8),
    'post': AutoLimit(2, 6, 600),
    'tools': AutoLimit(40, 300, 0),
  };
  /// The longest HES will wait to keep the pace; beyond it, it asks instead.
  static const maxWaitMs = 3 * 60 * 1000;
  static const maxLog = 300;

  Map<String, dynamic> get config {
    final c = ext['auto'];
    if (c is Map<String, dynamic>) return c;
    final fresh = <String, dynamic>{'kill': false, 'on': <String, dynamic>{}, 'limits': <String, dynamic>{}};
    if (c is Map) fresh.addAll(c.cast<String, dynamic>());
    ext['auto'] = fresh;
    return fresh;
  }

  Map<String, dynamic> _sub(String k) {
    final v = config[k];
    if (v is Map<String, dynamic>) return v;
    final m = v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};
    config[k] = m;
    return m;
  }

  /// Seconds an automatic send, comment or post waits behind its UNDO notification (0 = no undo window).
  int get undoSeconds => (config['undoSec'] as num?)?.toInt() ?? 10;
  set undoSeconds(int v) => config['undoSec'] = v.clamp(0, 60);

  bool get killed => config['kill'] == true;
  set killed(bool v) => config['kill'] = v;

  bool isOn(String kind) => _sub('on')[kind] == true;
  void setOn(String kind, bool v) {
    if (!kinds.contains(kind)) return;
    _sub('on')[kind] = v;
  }

  /// On and not killed.
  bool enabled(String kind) => !killed && isOn(kind);

  AutoLimit limit(String kind) {
    final d = defaults[kind] ?? const AutoLimit(10, 50, 30);
    final m = _sub('limits')[kind];
    if (m is! Map) return d;
    int v(String k, int dv, int lo, int hi) => ((m[k] as num?)?.toInt() ?? dv).clamp(lo, hi);
    return AutoLimit(v('perHour', d.perHour, 1, 200), v('perDay', d.perDay, 1, 1000), v('gapSec', d.gapSec, 0, 3600));
  }

  void setLimit(String kind, AutoLimit l) => _sub('limits')[kind] = l.toJson();

  List<Map<String, dynamic>> get log {
    final l = ext['autoLog'];
    if (l is List<Map<String, dynamic>>) return l;
    final fresh = <Map<String, dynamic>>[if (l is List) ...l.whereType<Map>().map((m) => m.cast<String, dynamic>())];
    ext['autoLog'] = fresh;
    return fresh;
  }

  /// Only succeeded auto actions count toward rate limits and pacing gaps — a pre-flight error never burns cooldown.
  Iterable<Map<String, dynamic>> _autoDone(String kind) =>
      log.where((r) => r['kind'] == kind && r['auto'] == true && r['ok'] != false);

  int countSince(String kind, int sinceMs) => _autoDone(kind).where((r) => ((r['at'] as num?) ?? 0) >= sinceMs).length;

  /// Decides whether [kind] runs on its own now, and how long to wait first.
  AutoCheck check(String kind, {required int now}) {
    final name = labels[kind] ?? kind;
    if (killed) return const AutoCheck(false, 'the kill switch is on');
    if (!isOn(kind)) return AutoCheck(false, 'auto "$name" is off');
    final l = limit(kind);
    final hour = countSince(kind, now - const Duration(hours: 1).inMilliseconds);
    if (hour >= l.perHour) return AutoCheck(false, 'auto "$name" hit its limit of ${l.perHour} an hour');
    final day = countSince(kind, now - const Duration(days: 1).inMilliseconds);
    if (day >= l.perDay) return AutoCheck(false, 'auto "$name" hit its limit of ${l.perDay} a day');
    final last = _autoDone(kind).map((r) => (r['at'] as num?)?.toInt() ?? 0).fold(0, max);
    if (l.gapSec == 0 || last == 0) return const AutoCheck(true, 'auto');
    final gap = l.gapSec * 1000;
    final elapsed = now - last;
    if (elapsed >= gap) return const AutoCheck(true, 'auto');
    // A person does not act on the exact second: wait out the gap plus up to 30% more.
    final wait = gap - elapsed + _rnd.nextInt(max(1, (gap * 0.3).round()));
    if (wait > maxWaitMs) return AutoCheck(false, 'auto "$name" is pacing itself (next in ${(wait / 60000).ceil()} min)');
    return AutoCheck(true, 'pacing', wait);
  }

  /// Writes one action to the log (auto or asked).
  Map<String, dynamic> record(String kind, {required int now, required bool auto, String app = '', String target = '', String text = '', String result = '', bool ok = true}) {
    String cut(String v, int n) => v.length <= n ? v : '${v.substring(0, n - 1)}…';
    final row = <String, dynamic>{
      'at': now,
      'kind': kind,
      'auto': auto,
      if (app.isNotEmpty) 'app': cut(app, 40),
      if (target.isNotEmpty) 'target': cut(target, 80),
      if (text.isNotEmpty) 'text': cut(text, 200),
      if (result.isNotEmpty) 'result': cut(result, 200),
      'ok': ok,
    };
    log.add(row);
    if (log.length > maxLog) log.removeRange(0, log.length - maxLog);
    return row;
  }

  /// One line for the brain, so it says honestly whether it will act or ask.
  String brief() {
    if (killed) return 'AUTO MODE: kill switch ON (every send, comment, like, post and tool asks the player first).\n';
    final on = kinds.where(isOn).map((k) => labels[k]).toList();
    return 'AUTO MODE: ${on.isEmpty ? 'all off (HES asks before sending, commenting, liking, posting)' : 'on for ${on.join(', ')}; the rest ask first'}. Money and deleting always ask. (The player turns these on in System → Auto mode; you cannot.)\n';
  }

  // ── The native side: scoped grants for the SafetyGate ──

  static const _ch = MethodChannel('com.privateagent/accessibility');

  /// Lets the native SafetyGate pass taps of [kind] (and only it) without the card, for [seconds] and at most
  /// [taps] taps, inside [packages] when given. Money and delete taps are never covered.
  static Future<void> grant(String kind, {int seconds = 180, int taps = 3, List<String> packages = const []}) async {
    try {
      await _ch.invokeMethod('autoGrant', {'kinds': [kind], 'seconds': seconds, 'taps': taps, 'packages': packages});
    } catch (_) {}
  }

  static Future<void> revoke() async {
    try {
      await _ch.invokeMethod('autoRevoke');
    } catch (_) {}
  }

  /// The kill switch, natively: drops every grant and makes "full allow" ask again.
  static Future<void> pushKill(bool on) async {
    try {
      await _ch.invokeMethod('setKilled', {'on': on});
    } catch (_) {}
  }

  /// Taps per kind a single granted action may need (e.g. comment: open the box, type, press Post).
  static const taps = {'send': 2, 'comment': 3, 'like': 3, 'post': 8, 'tools': 20};
}
