import 'dart:async';
import 'dart:convert';

/// One thing that happened inside an add-on: a user action ("move", "tap", "answer") or a state change.
class AddonEvent {
  final String addonId;
  final String addonName;
  final String type;
  final Map<String, dynamic> data;
  final int at;
  AddonEvent(this.addonId, this.addonName, this.type, this.data, {int? at}) : at = at ?? DateTime.now().millisecondsSinceEpoch;

  /// Taps and plain saves are background noise; everything else is worth a comment.
  bool get meaningful => type != 'tap' && type != 'save' && type != 'open';

  String get line {
    final d = data.isEmpty ? '' : ' ${_short(jsonEncode(data), 240)}';
    return '$type$d';
  }
}

String _short(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';

/// The live state bridge between running add-ons and the agent. It is part of every add-on's contract: the bridge
/// prelude in the add-on's web view reports `hesState(...)` snapshots, `hesEvent(type, data)` actions, every
/// `hesSave(...)` and taps, so even add-ons forged before this existed (chess included) stream their state with no
/// manual work. The agent reads it, watches it, and, where the add-on registered `hesOnAction`, acts back through it.
class AddonLive {
  AddonLive._();
  static final AddonLive instance = AddonLive._();

  static const keepEvents = 60;

  final Map<String, Map<String, dynamic>> _state = {};
  final Map<String, List<AddonEvent>> _events = {};
  final Map<String, String> _names = {};
  final Map<String, Future<String> Function(Map<String, dynamic> action)> _actors = {};
  final Map<String, bool> _acceptsActions = {};
  final Set<String> _explicit = {};
  final _stream = StreamController<AddonEvent>.broadcast();

  /// The add-on on screen right now (the last one opened), or null.
  String? current;

  Stream<AddonEvent> get events => _stream.stream;

  bool isOpen(String id) => _actors.containsKey(id);
  bool acceptsActions(String id) => _acceptsActions[id] == true;
  Map<String, dynamic>? stateOf(String id) => _state[id];
  List<AddonEvent> recent(String id, {int n = 12}) {
    final l = _events[id] ?? const [];
    return l.length <= n ? List.of(l) : l.sublist(l.length - n);
  }

  /// An add-on screen opened; [actor] runs an action inside it and returns its answer.
  void opened(String id, String name, Future<String> Function(Map<String, dynamic> action) actor) {
    _names[id] = name;
    _actors[id] = actor;
    current = id;
    _add(AddonEvent(id, name, 'open', const {}));
  }

  /// The screen closed: watchers stop, actions can no longer be sent.
  void closed(String id) {
    _actors.remove(id);
    _acceptsActions.remove(id);
    if (current == id) current = null;
    _add(AddonEvent(id, _names[id] ?? id, 'close', const {}));
  }

  /// A message from the add-on's bridge (`live` messages from the prelude). Returns true when it was one.
  bool handle(String id, String name, Map<String, dynamic> m) {
    _names[id] = name;
    if (m['state'] is Map) {
      final s = (m['state'] as Map).cast<String, dynamic>();
      _state[id] = s;
      _explicit.add(id);
      _add(AddonEvent(id, name, 'state', s));
      return true;
    }
    if (m['event'] != null) {
      final d = m['data'] is Map ? (m['data'] as Map).cast<String, dynamic>() : <String, dynamic>{if (m['data'] != null) 'value': m['data']};
      _add(AddonEvent(id, name, '${m['event']}', d));
      return true;
    }
    if (m['acceptsActions'] != null) {
      _acceptsActions[id] = m['acceptsActions'] == true;
      return true;
    }
    if (m['tap'] != null) {
      _add(AddonEvent(id, name, 'tap', {'on': _short('${m['tap']}', 60)}));
      return true;
    }
    return false;
  }

  /// Every hesSave is also a state snapshot (add-ons save their game, deck or lesson as they go).
  /// Add-ons that call hesState keep that as their state; for the rest, the saved data is the state.
  void saved(String id, String name, Object? data) {
    _names[id] = name;
    if (data is Map && !_explicit.contains(id)) _state[id] = data.cast<String, dynamic>();
    _add(AddonEvent(id, name, 'save', const {}));
  }

  void _add(AddonEvent e) {
    final l = _events.putIfAbsent(e.addonId, () => []);
    if (e.type == 'tap' && l.isNotEmpty && l.last.type == 'tap' && e.at - l.last.at < 400) return; // double fires
    l.add(e);
    if (l.length > keepEvents) l.removeRange(0, l.length - keepEvents);
    _stream.add(e);
  }

  /// Send an action into a running add-on (e.g. {"type":"move","move":"e7e5"}).
  Future<String> act(String id, Map<String, dynamic> action) async {
    final a = _actors[id];
    if (a == null) return 'That add-on is not open. Open it first, then I can act in it.';
    if (!acceptsActions(id)) return 'This add-on does not take actions yet (it has no hesOnAction). Ask me to improve it so it does.';
    try {
      return await a(action).timeout(const Duration(seconds: 10));
    } on TimeoutException {
      return 'The add-on did not answer.';
    }
  }

  /// What the agent sees: the latest state and the recent events, as text.
  String describe(String id, {int events = 12}) {
    final name = _names[id] ?? id;
    final s = _state[id];
    final ev = recent(id, n: events);
    return 'LIVE "$name" (${isOpen(id) ? 'open now' : 'closed'}${acceptsActions(id) ? ', takes actions' : ''}):\n'
        'STATE: ${s == null ? 'not reported yet' : _short(jsonEncode(s), 2500)}\n'
        'RECENT EVENTS (oldest first):\n${ev.isEmpty ? '- none' : ev.map((e) => '- ${e.line}').join('\n')}';
  }

  /// For tests.
  void reset() {
    _state.clear();
    _events.clear();
    _names.clear();
    _actors.clear();
    _acceptsActions.clear();
    _explicit.clear();
    current = null;
  }
}

/// Watches one add-on and decides when to comment: on meaningful events only, after a short quiet spell (so a burst
/// of moves gets one comment), and never more often than [minGap]. [comment] does the talking.
class AddonWatcher {
  final String addonId;
  final Future<void> Function(List<AddonEvent> batch) comment;
  final Duration quiet;
  final Duration minGap;
  final void Function()? onStop;
  StreamSubscription<AddonEvent>? _sub;
  Timer? _timer;
  final List<AddonEvent> _batch = [];
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  bool _busy = false;

  AddonWatcher(this.addonId, this.comment, {this.quiet = const Duration(milliseconds: 1500), this.minGap = const Duration(seconds: 5), this.onStop});

  bool get running => _sub != null;

  void start() {
    _sub ??= AddonLive.instance.events.where((e) => e.addonId == addonId).listen(_on);
  }

  void _on(AddonEvent e) {
    if (e.type == 'close') {
      stop();
      return;
    }
    if (!e.meaningful) return;
    _batch.add(e);
    _timer?.cancel();
    final wait = _last.add(minGap).difference(DateTime.now());
    _timer = Timer(wait > quiet ? wait : quiet, _fire);
  }

  Future<void> _fire() async {
    if (_batch.isEmpty || _sub == null) return;
    if (_busy) {
      _timer = Timer(quiet, _fire);
      return;
    }
    final batch = List.of(_batch);
    _batch.clear();
    _busy = true;
    _last = DateTime.now();
    try {
      await comment(batch);
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  void stop() {
    _timer?.cancel();
    _sub?.cancel();
    _sub = null;
    _batch.clear();
    onStop?.call();
  }
}

/// What HES says while it watches an add-on, and (when it plays) the action it takes.
class AddonCommentary {
  const AddonCommentary._();

  static String system({required bool play}) => '''
You are HES watching the player use one of their add-ons live, like a sharp coach and commentator sitting next to them.
Comment on what JUST happened, using the real STATE (for chess, read the FEN: material, threats, checks, the plan).
One or two short spoken sentences, under 35 words, no lists, no emoji. Be specific and useful, never generic praise.
Answer with ONLY a JSON object: {"say":"what you say"${play ? ',"action":{...} or null' : ''}}
${play ? 'You are also playing in it. When it is your turn (or the player asked you to act), put your action in "action" in the form the add-on takes, e.g. chess {"type":"move","move":"e7e5"} (a legal move in the current position). Otherwise "action": null.' : 'Do not act in the add-on.'}''';

  static String prompt(String name, String about, String live, List<AddonEvent> batch) => '''
ADD-ON: $name${about.isEmpty ? '' : ' ($about)'}
$live
JUST HAPPENED: ${batch.map((e) => e.line).join('; ')}''';

  /// The reply as text to say and an optional action. Plain text (no JSON) is taken as what to say.
  static ({String say, Map<String, dynamic>? action}) parse(String reply) {
    final t = reply.replaceAll(RegExp(r'<think>.*?</think>', dotAll: true), '').trim();
    final m = RegExp(r'\{.*\}', dotAll: true).firstMatch(t);
    if (m != null) {
      try {
        final o = jsonDecode(m.group(0)!);
        if (o is Map) {
          final a = o['action'];
          return (say: '${o['say'] ?? o['reply'] ?? ''}'.trim(), action: a is Map && a.isNotEmpty ? a.cast<String, dynamic>() : null);
        }
      } catch (_) {}
    }
    return (say: t.length > 300 ? t.substring(0, 300) : t, action: null);
  }
}
