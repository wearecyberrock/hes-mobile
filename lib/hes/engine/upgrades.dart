import 'addon_perms.dart';

/// One line of a diff: ' ' kept, '+' added, '-' removed, '…' a run of unchanged lines left out.
class DiffLine {
  final String op;
  final String text;
  const DiffLine(this.op, this.text);
  @override
  String toString() => '$op $text';
}

/// UPGRADE PROPOSALS from shadow agents (Claude Code / Codex in Termux): a better version of a forged add-on, a brain
/// skill or a chat object. Nothing changes until the owner reads the diff and approves; approving goes through the
/// normal version history, so one tap rolls it back. Kept in `ext['upgrades']` (the last [keep]).
///
/// HES's own Dart code is not upgraded here: that goes to the laptop's Assimilis Coder as a pull request.
class Upgrades {
  final Map<String, dynamic> ext;
  Upgrades(this.ext);

  static const keep = 30;
  static const kinds = {'addon', 'skill', 'object'};
  static const maxText = 400000;

  List<Map<String, dynamic>> get all => [for (final u in (ext['upgrades'] as List? ?? const [])) if (u is Map) u.cast<String, dynamic>()];
  set all(List<Map<String, dynamic>> v) => ext['upgrades'] = v.length > keep ? v.sublist(v.length - keep) : v;

  List<Map<String, dynamic>> get pending => all.where((u) => u['status'] == 'pending').toList();
  Map<String, dynamic>? byId(String id) => all.where((u) => u['id'] == id).firstOrNull;
  Map<String, dynamic>? pendingFor(String kind, String name) =>
      pending.where((u) => u['kind'] == kind && '${u['name']}'.toLowerCase() == name.toLowerCase()).lastOrNull;

  /// Stores a proposal (an older pending one for the same thing is replaced). Returns it.
  Map<String, dynamic> propose({
    required String kind,
    required String name,
    required String by,
    required String before,
    required String after,
    String goal = '',
    String why = '',
    Object? base,
    Map<String, dynamic>? extra,
    int? now,
  }) {
    if (!kinds.contains(kind)) throw ArgumentError('unknown kind $kind');
    if (after.length > maxText) throw StateError('The proposal is too big.');
    final t = now ?? DateTime.now().millisecondsSinceEpoch;
    final list = all;
    for (final u in list) {
      if (u['status'] == 'pending' && u['kind'] == kind && '${u['name']}'.toLowerCase() == name.toLowerCase()) u['status'] = 'replaced';
    }
    final d = diff(before, after);
    final c = count(d);
    final u = <String, dynamic>{
      'id': 'u${t.toRadixString(36)}${list.length}',
      'kind': kind,
      'name': name,
      'by': by,
      'goal': goal.length > 300 ? goal.substring(0, 300) : goal,
      'why': why.length > 300 ? why.substring(0, 300) : why,
      'before': before,
      'after': after,
      if (base != null) 'base': base,
      'added': c.added,
      'removed': c.removed,
      if (kind != 'skill') 'newPerms': newPerms(before, after),
      if (extra != null) ...extra,
      'at': t,
      'status': 'pending',
    };
    all = [...list, u];
    return u;
  }

  /// Marks a proposal applied / rejected / stale / failed.
  void settle(String id, String status, {String note = '', int? now}) {
    final list = all;
    final u = list.where((x) => x['id'] == id).firstOrNull;
    if (u == null) return;
    u['status'] = status;
    u['settledAt'] = now ?? DateTime.now().millisecondsSinceEpoch;
    if (note.isNotEmpty) u['note'] = note;
    // Old, settled proposals drop their texts: the add-on/skill history keeps what matters.
    var settled = 0;
    for (final x in list.reversed) {
      if (x['status'] != 'pending' && ++settled > 8) {
        x.remove('before');
        x.remove('after');
      }
    }
    all = list;
  }

  /// Permissions the new version would use that the old one did not (the owner still approves each on first use).
  static List<String> newPerms(String before, String after) {
    final old = AddonPerms.detect(before);
    return AddonPerms.detect(after).where((p) => !old.contains(p)).toList();
  }

  static ({int added, int removed}) count(List<DiffLine> d) =>
      (added: d.where((l) => l.op == '+').length, removed: d.where((l) => l.op == '-').length);

  /// A line diff of [a] → [b] with [context] unchanged lines around each change (longer unchanged runs become '…').
  static List<DiffLine> diff(String a, String b, {int context = 3}) {
    final x = a.isEmpty ? <String>[] : a.split('\n');
    final y = b.isEmpty ? <String>[] : b.split('\n');
    var pre = 0;
    while (pre < x.length && pre < y.length && x[pre] == y[pre]) {
      pre++;
    }
    var suf = 0;
    while (suf < x.length - pre && suf < y.length - pre && x[x.length - 1 - suf] == y[y.length - 1 - suf]) {
      suf++;
    }
    final xs = x.sublist(pre, x.length - suf), ys = y.sublist(pre, y.length - suf);
    final mid = <DiffLine>[];
    if (xs.length * ys.length > 2500000) {
      // Too big to line up: the whole middle is replaced.
      mid.addAll([for (final l in xs) DiffLine('-', l), for (final l in ys) DiffLine('+', l)]);
    } else {
      // Longest common subsequence, walked from the front.
      final n = xs.length, m = ys.length;
      final w = m + 1;
      final t = List<int>.filled((n + 1) * w, 0);
      for (var i = n - 1; i >= 0; i--) {
        for (var j = m - 1; j >= 0; j--) {
          t[i * w + j] = xs[i] == ys[j] ? t[(i + 1) * w + j + 1] + 1 : (t[(i + 1) * w + j] >= t[i * w + j + 1] ? t[(i + 1) * w + j] : t[i * w + j + 1]);
        }
      }
      var i = 0, j = 0;
      while (i < n && j < m) {
        if (xs[i] == ys[j]) {
          mid.add(DiffLine(' ', xs[i]));
          i++;
          j++;
        } else if (t[(i + 1) * w + j] >= t[i * w + j + 1]) {
          mid.add(DiffLine('-', xs[i++]));
        } else {
          mid.add(DiffLine('+', ys[j++]));
        }
      }
      while (i < n) {
        mid.add(DiffLine('-', xs[i++]));
      }
      while (j < m) {
        mid.add(DiffLine('+', ys[j++]));
      }
    }
    final full = [for (final l in x.take(pre)) DiffLine(' ', l), ...mid, for (final l in x.sublist(x.length - suf)) DiffLine(' ', l)];
    // Keep [context] lines around changes.
    final near = List<bool>.filled(full.length, false);
    for (var k = 0; k < full.length; k++) {
      if (full[k].op != ' ') {
        for (var c = k - context; c <= k + context; c++) {
          if (c >= 0 && c < full.length) near[c] = true;
        }
      }
    }
    final out = <DiffLine>[];
    var skipped = 0;
    for (var k = 0; k < full.length; k++) {
      if (near[k]) {
        if (skipped > 0) out.add(DiffLine('…', '$skipped unchanged line${skipped == 1 ? '' : 's'}'));
        skipped = 0;
        out.add(full[k]);
      } else {
        skipped++;
      }
    }
    if (skipped > 0 && out.isNotEmpty) out.add(DiffLine('…', '$skipped unchanged line${skipped == 1 ? '' : 's'}'));
    return out;
  }
}
