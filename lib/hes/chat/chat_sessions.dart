import 'dart:convert';
import 'dart:io';

/// One conversation with the Core. Lines are stored as JSON maps (see `ChatLine.toJson`) so this file stays free of
/// Flutter and can be tested on its own.
class ChatSession {
  final String id;
  String title;
  final int createdAt;
  int updatedAt;
  bool pinned;
  String project; // '' = none
  int tokens; // estimated tokens this chat has used
  List<Map<String, dynamic>> lines;

  ChatSession({required this.id, this.title = 'New chat', required this.createdAt, int? updatedAt, this.pinned = false, this.project = '', this.tokens = 0, List<Map<String, dynamic>>? lines})
      : updatedAt = updatedAt ?? createdAt,
        lines = lines ?? [];

  bool get empty => lines.isEmpty;

  /// The last thing said, for the list.
  String get preview {
    if (lines.isEmpty) return '';
    final t = '${lines.last['text'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > 80 ? '${t.substring(0, 80)}…' : t;
  }

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'createdAt': createdAt, 'updatedAt': updatedAt, 'pinned': pinned, if (project.isNotEmpty) 'project': project, 'tokens': tokens, 'lines': lines};

  factory ChatSession.fromJson(Map<String, dynamic> j) => ChatSession(
        id: '${j['id']}',
        title: '${j['title'] ?? 'Chat'}',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        updatedAt: (j['updatedAt'] as num?)?.toInt(),
        pinned: j['pinned'] == true,
        project: '${j['project'] ?? ''}',
        tokens: (j['tokens'] as num?)?.toInt() ?? 0,
        lines: [for (final l in (j['lines'] as List? ?? const [])) if (l is Map) l.cast<String, dynamic>()],
      );

  /// A short title from the first thing the player said: "Make me a chess game with an AI…" → "Make me a chess game".
  static String titleFor(String text) {
    var t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    t = t.replaceFirst(RegExp(r'^/\S+\s*'), ''); // a slash command is not a title
    if (t.isEmpty) return 'New chat';
    final words = t.split(' ');
    var out = words.take(6).join(' ');
    if (out.length > 36) out = out.substring(0, 36).trimRight();
    out = out.replaceAll(RegExp(r'[,.;:!?]+$'), '');
    return out[0].toUpperCase() + out.substring(1) + (words.length > 6 || out.length < t.length ? '…' : '');
  }
}

/// Every chat with the Core, newest first, in one file next to the state (`hes_chats.json`). Chats are not part of
/// the backup or the Assimilis snapshot: they can be long, and they are the player's own words.
class ChatSessions {
  static const maxSessions = 200;
  static const maxLines = 600; // per chat; the oldest lines go first

  final List<ChatSession> all;
  String currentId;
  ChatSessions(this.all, this.currentId);

  ChatSession get current => all.firstWhere((s) => s.id == currentId, orElse: () => all.isEmpty ? _add() : all.first);

  ChatSession _add() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final s = ChatSession(id: 'chat-$now', createdAt: now);
    all.insert(0, s);
    currentId = s.id;
    return s;
  }

  /// Opens a fresh chat (an empty one is reused rather than piling up empties).
  ChatSession start() {
    final empty = all.where((s) => s.empty).firstOrNull;
    if (empty != null) {
      currentId = empty.id;
      return empty;
    }
    final s = _add();
    _trim();
    return s;
  }

  void open(String id) {
    if (all.any((s) => s.id == id)) currentId = id;
  }

  void remove(String id) {
    all.removeWhere((s) => s.id == id);
    if (currentId == id) {
      if (all.isEmpty) {
        _add();
      } else {
        currentId = all.first.id;
      }
    }
  }

  /// Saves the open chat's lines; names it from the first line, moves it to the top.
  void update(List<Map<String, dynamic>> lines, {int tokens = 0}) {
    final s = current;
    s.lines = lines.length > maxLines ? lines.sublist(lines.length - maxLines) : lines;
    if (s.title == 'New chat') {
      final first = lines.where((l) => l['me'] == true && '${l['text'] ?? ''}'.trim().isNotEmpty).firstOrNull;
      if (first != null) s.title = ChatSession.titleFor('${first['text']}');
    }
    if (tokens > 0) s.tokens += tokens;
    s.updatedAt = DateTime.now().millisecondsSinceEpoch;
    sort();
  }

  void sort() => all.sort((a, b) => a.pinned != b.pinned ? (a.pinned ? -1 : 1) : b.updatedAt.compareTo(a.updatedAt));

  void _trim() {
    while (all.length > maxSessions) {
      final victim = all.lastWhere((s) => !s.pinned, orElse: () => all.last);
      all.remove(victim);
    }
  }

  /// The chats of each project, by name.
  Map<String, List<ChatSession>> get projects {
    final names = {for (final s in all) if (s.project.isNotEmpty) s.project}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {for (final n in names) n: all.where((s) => s.project == n).toList()};
  }

  /// Chats whose title or words contain [q].
  List<ChatSession> search(String q) {
    final t = q.toLowerCase().trim();
    if (t.isEmpty) return List.of(all);
    return all.where((s) => s.title.toLowerCase().contains(t) || s.project.toLowerCase().contains(t) || s.lines.any((l) => '${l['text'] ?? ''}'.toLowerCase().contains(t))).toList();
  }

  Map<String, dynamic> toJson() => {'current': currentId, 'sessions': all.map((s) => s.toJson()).toList()};

  factory ChatSessions.fromJson(Map<String, dynamic> j) {
    final list = [for (final s in (j['sessions'] as List? ?? const [])) if (s is Map) ChatSession.fromJson(s.cast<String, dynamic>())];
    final c = ChatSessions(list, '${j['current'] ?? ''}');
    if (list.isEmpty) c._add();
    if (!list.any((s) => s.id == c.currentId)) c.currentId = c.all.first.id;
    c.sort();
    return c;
  }

  static Future<ChatSessions> load(File f) async {
    try {
      if (await f.exists()) return ChatSessions.fromJson((jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>());
    } catch (_) {
      try {
        await f.copy('${f.path}.broken');
      } catch (_) {}
    }
    return ChatSessions.fromJson(const {});
  }

  Future<void> save(File f) async {
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(toJson()));
    await tmp.rename(f.path);
  }
}
