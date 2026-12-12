import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Visible token usage: every call HES makes to a brain adds to today's total, the current chat's total and a
/// per-brain split. Cloud brains are counted from the text sent and received (about 4 characters a token), which is
/// close enough to show where usage goes; it is an estimate, and the Core says so.
class TokenMeter {
  TokenMeter._();
  static final TokenMeter instance = TokenMeter._();

  static const _kDay = 'hes_tokens_day';
  static const _kToday = 'hes_tokens_today';
  static const _kBy = 'hes_tokens_by_';
  static const _kAll = 'hes_tokens_all';

  final today = 0.obs;
  final session = 0.obs; // the open chat
  final total = 0.obs; // since install
  final lastCall = 0.obs;
  final bySource = <String, int>{}.obs;
  bool _loaded = false;

  static int estimate(String text) => (text.length / 4).ceil();

  static String dayKey(DateTime t) => '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      total.value = p.getInt(_kAll) ?? 0;
      if (p.getString(_kDay) == dayKey(DateTime.now())) {
        today.value = p.getInt(_kToday) ?? 0;
        for (final k in p.getKeys().where((k) => k.startsWith(_kBy))) {
          bySource[k.substring(_kBy.length)] = p.getInt(k) ?? 0;
        }
      }
    } catch (_) {}
  }

  /// Adds one call. [sent] is everything sent (system prompt, history, message), [received] the answer.
  Future<void> add(String source, String sent, String received) async {
    final n = estimate(sent) + estimate(received);
    await addTokens(source, n);
  }

  Future<void> addTokens(String source, int n) async {
    if (n <= 0) return;
    await load();
    final day = dayKey(DateTime.now());
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getString(_kDay) != day) {
        for (final k in p.getKeys().where((k) => k.startsWith(_kBy)).toList()) {
          await p.remove(k);
        }
        bySource.clear();
        today.value = 0;
        await p.setString(_kDay, day);
      }
      today.value += n;
      total.value += n;
      bySource[source] = (bySource[source] ?? 0) + n;
      await p.setInt(_kToday, today.value);
      await p.setInt(_kAll, total.value);
      await p.setInt('$_kBy$source', bySource[source]!);
    } catch (_) {
      today.value += n;
      total.value += n;
    }
    session.value += n;
    lastCall.value = n;
  }

  /// "12.4k" style.
  static String short(int n) => n < 1000 ? '$n' : n < 1000000 ? '${(n / 1000).toStringAsFixed(n < 10000 ? 1 : 0)}k' : '${(n / 1000000).toStringAsFixed(1)}M';
}
