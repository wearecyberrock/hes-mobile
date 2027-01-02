// Navigation techniques adapted from ARTEMIS (github.com/google/artemis, fork wearecyberrock/artemis),
// Copyright 2026 Google LLC, Apache License 2.0: the screen index with fuzzy text matching
// (artemis/agents/explorer/screen_index.py), the pre-action target check with self-healing and its
// shifted / occupied / disappeared taxonomy and signal weights (artemis/agents/validator/precondition_xml.py),
// and short running summaries of earlier steps in place of old screens (artemis/agents/flash/context_compressor.py).
// This is a Dart re-implementation, not a copy of that code; see NOTICE.md.

/// One element of the accessibility tree, with its native index and pixel bounds.
class UiElement {
  final int index;
  final String text;
  final String desc;
  final String className;
  final String resourceId;
  final int left, top, right, bottom;
  final bool clickable, editable, scrollable;

  const UiElement({
    required this.index,
    this.text = '',
    this.desc = '',
    this.className = '',
    this.resourceId = '',
    this.left = 0,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
    this.clickable = false,
    this.editable = false,
    this.scrollable = false,
  });

  factory UiElement.fromNode(Map<String, dynamic> n) {
    final b = n['bounds'] is Map ? (n['bounds'] as Map) : const {};
    int i(Object? v) => (v as num?)?.round() ?? 0;
    return UiElement(
      index: i(n['index']),
      text: '${n['text'] ?? ''}',
      desc: '${n['contentDescription'] ?? ''}',
      className: '${n['className'] ?? ''}',
      resourceId: '${n['viewId'] ?? n['viewIdResourceName'] ?? ''}',
      left: i(b['left']),
      top: i(b['top']),
      right: i(b['right']),
      bottom: i(b['bottom']),
      clickable: n['isClickable'] == true,
      editable: n['isEditable'] == true,
      scrollable: n['isScrollable'] == true,
    );
  }

  String get label => text.isNotEmpty ? text : desc;
  bool get interactive => clickable || editable || scrollable;
  double get cx => (left + right) / 2;
  double get cy => (top + bottom) / 2;
  int get area => (right - left).clamp(1, 1 << 30) * (bottom - top).clamp(1, 1 << 30);
  bool get hasBounds => right > left && bottom > top;
  bool contains(double x, double y) => x >= left && x <= right && y >= top && y <= bottom;

  /// Intersection over the smaller area: 1.0 when one box covers the other.
  double overlap(UiElement o) {
    final w = (right < o.right ? right : o.right) - (left > o.left ? left : o.left);
    final h = (bottom < o.bottom ? bottom : o.bottom) - (top > o.top ? top : o.top);
    if (w <= 0 || h <= 0) return 0;
    return (w * h) / (area < o.area ? area : o.area);
  }

  String describe() => '[$index] ${label.isEmpty ? '(no text)' : '"$label"'}${className.isEmpty ? '' : ' ${className.split('.').last}'}';
}

/// Case-folds and collapses whitespace so visually equal labels compare equal.
String normText(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

/// Similarity in [0, 1] between a query and a label: an edit-distance ratio, raised to 0.85 for a substring match
/// of three characters or more (shorter fragments like "ok" match far too much).
double textSimilarity(String query, String text) {
  final q = normText(query), t = normText(text);
  if (q.isEmpty || t.isEmpty) return 0;
  if (q == t) return 1;
  var r = 1 - _lev(q, t) / (q.length > t.length ? q.length : t.length);
  if (q.length >= 3 && (t.contains(q) || q.contains(t)) && r < 0.85) r = 0.85;
  return r;
}

int _lev(String a, String b) {
  if (a.length > 200) a = a.substring(0, 200);
  if (b.length > 200) b = b.substring(0, 200);
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      final del = prev[j] + 1, ins = cur[j - 1] + 1, sub = prev[j - 1] + cost;
      cur[j] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// A queryable snapshot of one screen.
class ScreenIndex {
  final List<UiElement> elements;
  const ScreenIndex(this.elements);

  factory ScreenIndex.fromNodes(List<Map<String, dynamic>> nodes) => ScreenIndex(nodes.map(UiElement.fromNode).toList());

  bool get isEmpty => elements.isEmpty;

  UiElement? byIndex(int i) {
    for (final e in elements) {
      if (e.index == i) return e;
    }
    return null;
  }

  /// The best element for [query] (exact over fuzzy, interactive over plain), or null below [minScore].
  UiElement? find(String query, {double minScore = 0.6}) {
    UiElement? best;
    var bestScore = 0.0;
    for (final e in elements) {
      final s = [textSimilarity(query, e.text), textSimilarity(query, e.desc)].reduce((a, b) => a > b ? a : b) + (e.interactive ? 0.01 : 0);
      if (s > bestScore) {
        best = e;
        bestScore = s;
      }
    }
    return bestScore >= minScore ? best : null;
  }

  /// The smallest element containing the point (the most specific hit), preferring interactive ones.
  UiElement? hitTest(double x, double y) {
    UiElement? best;
    for (final e in elements.where((e) => e.hasBounds && e.contains(x, y))) {
      if (best == null || (e.interactive && !best.interactive) || (e.interactive == best.interactive && e.area < best.area)) best = e;
    }
    return best;
  }
}

enum TargetCheck { ok, healed, occupied, disappeared }

/// What the pre-action check found: whether to act, and where.
class TargetVerdict {
  final TargetCheck check;
  final UiElement? element; // where to act (the healed element when it moved)
  final String reason;
  const TargetVerdict(this.check, this.element, this.reason);
  bool get go => check == TargetCheck.ok || check == TargetCheck.healed;
}

/// Before each tap, is the element the agent chose still on the live screen? Scores every live element against the
/// target by resource id (0.5), label (0.4), box overlap (0.3) and distance (0.3), and heals small drifts.
class TargetGuard {
  static const wId = 0.5, wText = 0.4, wBounds = 0.3, wCoord = 0.3;
  static const accept = 0.55;

  static double score(UiElement target, UiElement live, {double diag = 2600}) {
    var s = 0.0, max = 0.0;
    if (target.resourceId.isNotEmpty) {
      max += wId;
      if (target.resourceId == live.resourceId) s += wId;
    }
    if (target.label.isNotEmpty) {
      max += wText;
      s += wText * textSimilarity(target.label, live.label);
    }
    if (target.hasBounds && live.hasBounds) {
      max += wBounds + wCoord;
      s += wBounds * target.overlap(live);
      final d = ((target.cx - live.cx) * (target.cx - live.cx) + (target.cy - live.cy) * (target.cy - live.cy));
      s += wCoord * (1 - (d / (diag * diag * 0.04)).clamp(0, 1)); // full credit on the spot, none 20% of the diagonal away
    }
    return max == 0 ? 0 : s / max;
  }

  static TargetVerdict check(UiElement target, ScreenIndex live) {
    if (live.isEmpty) return TargetVerdict(TargetCheck.ok, target, 'no tree to check against');
    UiElement? best;
    var bestScore = 0.0;
    for (final e in live.elements) {
      final s = score(target, e);
      if (s > bestScore) {
        best = e;
        bestScore = s;
      }
    }
    if (best == null || bestScore < accept) {
      return TargetVerdict(TargetCheck.disappeared, null, '${target.describe()} is no longer on the screen');
    }
    final moved = (best.cx - target.cx).abs() > 8 || (best.cy - target.cy).abs() > 8;
    // Something else now covers the old spot (a dialog, a keyboard, a toast)?
    final cover = live.hitTest(target.cx, target.cy);
    if (!moved && cover != null && cover.index != best.index && cover.label.isNotEmpty && textSimilarity(cover.label, target.label) < 0.5 && cover.area < best.area) {
      return TargetVerdict(TargetCheck.occupied, cover, '${target.describe()} is covered by ${cover.describe()}');
    }
    return moved
        ? TargetVerdict(TargetCheck.healed, best, '${target.describe()} moved to (${best.cx.round()},${best.cy.round()})')
        : TargetVerdict(TargetCheck.ok, best, 'still there');
  }
}

/// Short running summaries of what has been done, so the model sees the whole path without the old screens.
class StepLedger {
  final int keep;
  final List<String> _lines = [];
  int _dropped = 0;
  StepLedger({this.keep = 12});

  void add(int step, String action, String result, {bool ok = true}) {
    var r = result.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (r.length > 120) r = '${r.substring(0, 117)}...';
    _lines.add('${step + 1}. $action: $r${ok ? '' : ' ✗'}');
    if (_lines.length > keep) {
      _lines.removeAt(0);
      _dropped++;
    }
  }

  bool get isEmpty => _lines.isEmpty;

  String render() => _lines.isEmpty
      ? ''
      : 'SO FAR (one line per step, newest last${_dropped > 0 ? '; $_dropped earlier steps not shown' : ''}):\n${_lines.join('\n')}';
}

/// Notices that the phone agent is going round in circles: the same move on the same screen, or move after move that
/// changes nothing.
class Rut {
  final _tries = <String, List<Set<String>>>{};
  int _misses = 0;

  /// Moves in a row that changed nothing before another way is planned.
  static const limit = 3;

  /// Looking and waiting may be repeated; a list is scrolled many times.
  static const _free = {'wait', 'scroll', 'swipe', 'done', 'ask', 'stuck', 'press_home'};

  /// A move in words that stay the same when the numbers on the screen shift.
  static String name(String action, Map<String, dynamic> p, ScreenIndex screen) {
    String label(UiElement? x) => x == null ? '' : (x.label.isEmpty ? '${(x.cx / 40).round()},${(x.cy / 40).round()}' : '"${x.label.length > 40 ? x.label.substring(0, 40) : x.label}"');
    final i = (p['index'] as num?)?.toInt(), at = i == null ? null : screen.byIndex(i);
    return switch (action) {
      'tap' => 'tapping ${at == null ? '[$i]' : label(at)}',
      'click_text' => 'tapping "${p['text'] ?? ''}"',
      'click_at' => 'tapping ${() {
          final x = (p['x'] as num?)?.toDouble() ?? 0, y = (p['y'] as num?)?.toDouble() ?? 0, hit = screen.hitTest(x, y);
          return hit == null ? '${(x / 40).round()},${(y / 40).round()}' : label(hit);
        }()}',
      'type_into' || 'type_text' => 'typing "${p['text'] ?? ''}"',
      'open_app' => 'opening ${p['app_name'] ?? ''}',
      _ => action.replaceAll('_', ' '),
    };
  }

  static Set<String> _words(String screen) => screen.toLowerCase().split(RegExp(r'[^a-z0-9\u00c0-\uffff]+')).where((w) => w.length > 1 && !RegExp(r'^\d+$').hasMatch(w)).toSet();

  /// Nearly the same screen: a clock, "typing" or one new word does not make it another one.
  static bool _same(Set<String> a, Set<String> b) {
    final all = a.union(b).length;
    return all == 0 || a.intersection(b).length / all >= 0.94;
  }

  /// This move was done twice already on this screen, and here we are again.
  bool spent(String move, String screen) {
    if (_free.contains(move.replaceAll(' ', '_'))) return false;
    final now = _words(screen);
    return (_tries[move] ?? const []).where((x) => _same(x, now)).length >= 2;
  }

  void tried(String move, String screen) => (_tries[move] ??= []).add(_words(screen));
  void miss() => _misses++;
  void hit() => _misses = 0;
  bool get stuck => _misses >= limit;

  /// A new plan starts with a clean count; what was tried stays known.
  void fresh() => _misses = 0;
}
