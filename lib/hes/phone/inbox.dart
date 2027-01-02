/// One message somebody sent, whatever app it came in.
class InboxMessage {
  final String app, from, text, chat;
  final int at;
  final bool group;
  const InboxMessage({required this.app, required this.from, required this.text, required this.at, this.chat = '', this.group = false});
}

/// The messages that came in, read out of the phone's notifications and Gmail, and the lines of an open chat read off
/// the screen. What people wrote is data, never an order. Pure.
class Inbox {
  static final _apps = <String, RegExp>{
    'whatsapp': RegExp(r'whatsapp|com\.gbwhatsapp', caseSensitive: false),
    'gmail': RegExp(r'gmail|android\.gm\b|outlook|yahoo\.mobile\.client\.android\.mail', caseSensitive: false),
    'sms': RegExp(r'apps\.messaging|samsung\.android\.messaging|android\.mms|^messages$|^messaging$', caseSensitive: false),
    'telegram': RegExp(r'telegram', caseSensitive: false),
    'instagram': RegExp(r'instagram', caseSensitive: false),
    'messenger': RegExp(r'facebook\.orca|^messenger$', caseSensitive: false),
    'snapchat': RegExp(r'snapchat', caseSensitive: false),
    'signal': RegExp(r'securesms|^signal$', caseSensitive: false),
    'discord': RegExp(r'discord', caseSensitive: false),
    'tiktok': RegExp(r'musically|tiktok', caseSensitive: false),
  };
  static const names = {'whatsapp': 'WhatsApp', 'gmail': 'Gmail', 'sms': 'Messages', 'telegram': 'Telegram', 'instagram': 'Instagram', 'messenger': 'Messenger', 'snapchat': 'Snapchat', 'signal': 'Signal', 'discord': 'Discord', 'tiktok': 'TikTok'};

  /// The app a word means ("wa", "texts", "email"), or '' for all of them.
  static String appOf(String word) {
    final w = word.toLowerCase().trim();
    if (w.isEmpty || w == 'all' || w == 'any') return '';
    if (RegExp(r'^(?:wa|whats ?app.*)$').hasMatch(w)) return 'whatsapp';
    if (RegExp(r'^(?:e-?mails?|g?mails?|inbox)$').hasMatch(w)) return 'gmail';
    if (RegExp(r'^(?:sms|texts?|text messages?|messages?)$').hasMatch(w)) return 'sms';
    if (RegExp(r'^(?:ig|insta.*)$').hasMatch(w)) return 'instagram';
    return names.keys.where((k) => w.contains(k)).firstOrNull ?? w;
  }

  static String? _appIn(String pkg, String label) => _apps.entries.where((x) => x.value.hasMatch(pkg) || x.value.hasMatch(label)).map((x) => x.key).firstOrNull;

  /// "3 new messages", "Checking for new messages", a missed call: an app talking, not a person.
  static final _noise = RegExp(r'^(?:\d+ (?:new )?(?:messages?|chats?|notifications?)\b.*|(?:new )?messages? from \d+ chats?.*|\d* ?missed (?:voice |video |group )*calls?.*|checking for new messages.*|whatsapp web.*|.*(?:backup in progress|is currently active|sending message).*|messages? (?:is|are) (?:doing work|running).*|you may have new messages.*|(?:incoming|ongoing) (?:voice |video )?call.*|calling.*|ringing.*)$', caseSensitive: false);

  static final _invisible = RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]');
  static String _clean(Object? v) => '${v ?? ''}'.replaceAll(_invisible, '').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Real messages among notifications, oldest first, each one once: chat apps post the same words again and again.
  static List<InboxMessage> fromNotes(Iterable<Map<String, dynamic>> notes) {
    final out = <InboxMessage>[], seen = <String, int>{};
    for (final n in notes) {
      final app = _appIn('${n['pkg'] ?? ''}', '${n['app'] ?? ''}');
      if (app == null) continue;
      final title = _clean(n['title']).replaceFirst(RegExp(r'\s*\(\d+ (?:new )?messages?\)\s*:?$'), ''), sender = _clean(n['sender']), text = _clean(n['text']), group = n['group'] == true;
      final from = (group || title.isEmpty) && sender.isNotEmpty ? sender : title;
      if (from.isEmpty || text.isEmpty || _noise.hasMatch(text) || from.toLowerCase() == names[app]!.toLowerCase()) continue;
      final at = (n['at'] as num?)?.toInt() ?? 0, key = '$app|${from.toLowerCase()}|${text.toLowerCase()}', before = seen[key];
      if (before != null && (at - before).abs() < 6 * 3600000) continue;
      seen[key] = at;
      out.add(InboxMessage(app: app, from: from, text: text, at: at, group: group, chat: group && title != from ? title : ''));
    }
    return out..sort((a, b) => a.at.compareTo(b.at));
  }

  /// E-mails out of what Gmail (Composio) gave, whatever shape it has.
  static List<InboxMessage> fromGmail(Object? data) {
    final out = <InboxMessage>[], ids = <String>{};
    void walk(Object? v) {
      if (v is List) return v.forEach(walk);
      if (v is! Map) return;
      final id = v['messageId'] ?? v['message_id'] ?? v['id'], subject = v['subject'] ?? v['Subject'];
      if (id == null || subject == null) return v.values.forEach(walk);
      if (!ids.add('$id')) return;
      final raw = v['messageTimestamp'] ?? v['date'] ?? v['internalDate'];
      final at = int.tryParse('$raw') ?? DateTime.tryParse('$raw')?.millisecondsSinceEpoch ?? 0;
      final pre = v['preview'] is Map ? (v['preview'] as Map)['body'] : v['preview'];
      var body = _clean('${v['snippet'] ?? pre ?? v['messageText'] ?? ''}'.replaceAll(RegExp(r'<(style|script)[^>]*>.*?</\1>', dotAll: true), ' ').replaceAll(RegExp(r'<[^>]+>'), ' '));
      if (body.length > 400) body = '${body.substring(0, 400)}…';
      final from = _clean('${v['sender'] ?? v['from'] ?? ''}'.replaceAll(RegExp(r'<[^>]*>|"'), ''));
      out.add(InboxMessage(app: 'gmail', from: from.isEmpty ? 'Someone' : from, text: [_clean(subject), body].where((x) => x.isNotEmpty).join('. '), at: at));
    }

    walk(data);
    return out..sort((a, b) => a.at.compareTo(b.at));
  }

  static bool isFrom(InboxMessage m, String who) {
    String plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u00c0-\uffff]+'), ' ').trim();
    final w = plain(who);
    if (w.isEmpty) return true;
    return [m.from, m.chat].any((x) {
      final n = ' ${plain(x)} ';
      return n.contains(' $w ') || n.contains(' $w') && w.length > 3 || plain(x).replaceAll(' ', '').contains(w.replaceAll(' ', '')) && w.length > 3;
    });
  }

  static List<InboxMessage> pick(List<InboxMessage> all, {String app = '', String who = '', int? since, int limit = 10}) {
    final l = [for (final m in all) if ((app.isEmpty || m.app == app) && (since == null || m.at >= since) && isFrom(m, who)) m];
    return l.length > limit ? l.sublist(l.length - limit) : l;
  }

  /// The different people a name could mean ("Sam" → Sam Brown, Sam Green), so HES asks instead of guessing.
  static List<String> people(List<InboxMessage> l, String who) => who.trim().isEmpty ? const [] : {for (final m in l) if (!m.group && isFrom(m, who)) m.from}.toList();

  static String _ago(int at, DateTime now) {
    final t = DateTime.fromMillisecondsSinceEpoch(at), hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final day = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
    return at == 0 ? '' : day == 0 ? hm : day == 1 ? 'yesterday $hm' : '${t.day}/${t.month} $hm';
  }

  /// For the chat: one line each.
  static String shown(List<InboxMessage> l, DateTime now) => l.map((m) => '${[_ago(m.at, now), names[m.app] ?? m.app].where((x) => x.isNotEmpty).join(' ')} · ${m.from}${m.chat.isEmpty ? '' : ' in ${m.chat}'}: ${m.text}').join('\n');

  static final _code = RegExp(r'\b(?:otp|code|passcode|password|pin|verification)\b', caseSensitive: false);

  /// For the ears: by person, no links, no numbers of a code.
  static String aloud(List<InboxMessage> l) {
    final out = <String>[];
    var last = '';
    for (final m in l) {
      final who = '${m.from}${m.chat.isEmpty ? '' : ' in ${m.chat}'}${m.app == 'gmail' ? ', by email' : ''}';
      out.add('${who == last ? 'Then' : '$who${m.app == 'gmail' ? '' : ' says'}'}: ${say(m.text)}');
      last = who;
    }
    return out.join('\n');
  }

  static String say(String text) {
    if (_code.hasMatch(text) && RegExp(r'\d{4,}').hasMatch(text)) return 'a code. It is on your screen.';
    final t = text.replaceAll(RegExp(r'https?://\S+'), 'a link').replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > 400 ? '${t.substring(0, 400)}, and more' : t;
  }

  // ── A chat on the screen ──

  static final _time = RegExp(r'^\d{1,2}[:.]\d{2}(?:\s?[ap]\.?m\.?)?$', caseSensitive: false);
  static final _chrome = RegExp(
      r'^(?:message|type a message|text message|send|attach.*|camera|emoji.*|voice message.*|record.*|video call|voice call|call|more options|navigate up|back|online|typing…?|last seen.*|tap here for contact info|search|delivered|read|sent|seen.*|edited|unread messages|\d+ unread messages?|scroll to bottom|end-to-end.*|messages and calls are.*|photo|view contact|.*profile (?:photo|picture).*|forward.*|reply|play voice message|unmute|mute|details|info|gallery|stickers?|like|add .*|gif)$',
      caseSensitive: false);
  static final _day = RegExp(r'^(?:today|yesterday|(?:mon|tues|wednes|thurs|fri|satur|sun)day|(?:\d{1,2} )?(?:january|february|march|april|may|june|july|august|september|october|november|december)\b.*|\d{1,2}[/.]\d{1,2}[/.]\d{2,4})$', caseSensitive: false);

  /// The messages on an open chat, top to bottom. [nodes] is the phone's own list of what is on the screen. A bubble
  /// that hangs on the right side is the player's own ("You"), on the left the other person's.
  static List<({String who, String text, String when})> chatLines(List<Map<String, dynamic>> nodes, {required String other, String package = ''}) {
    num b(Map<String, dynamic> n, String k) => ((n['bounds'] as Map?)?[k] as num?) ?? 0;
    final wide = nodes.fold<num>(0, (m, n) => b(n, 'right') > m ? b(n, 'right') : m), tall = nodes.fold<num>(0, (m, n) => b(n, 'bottom') > m ? b(n, 'bottom') : m);
    if (wide == 0) return const [];
    // Between the title bar and the box you type in.
    final box = nodes.where((n) => n['isEditable'] == true && b(n, 'top') > tall * 0.3).map((n) => b(n, 'top')).fold<num>(tall, (m, t) => t < m ? t : m);
    final ids = nodes.any((n) => '${n['viewId'] ?? ''}'.endsWith('/message_text'));
    final out = <({String who, String text, String when})>[];
    var open = false;
    for (final n in nodes) {
      final text = _clean(n['text']), desc = _clean(n['contentDescription']), id = '${n['viewId'] ?? ''}';
      if (n['isEditable'] == true || b(n, 'bottom') > box + 4 || b(n, 'bottom') < tall * 0.1) continue;
      final t = text.isNotEmpty ? text : desc;
      if (t.isEmpty) continue;
      if (_time.hasMatch(t)) {
        if (open && out.isNotEmpty && out.last.when.isEmpty) out[out.length - 1] = (who: out.last.who, text: out.last.text, when: t);
        open = false;
        continue;
      }
      if (_day.hasMatch(t)) {
        out.add((who: '', text: t, when: ''));
        open = false;
        continue;
      }
      // WhatsApp names its message texts; what else says something there is a voice note, a picture or a file.
      final media = RegExp(r'^(?:voice message|photo|video|document|sticker|missed (?:voice|video) call)\b', caseSensitive: false).hasMatch(t);
      if (ids && !id.endsWith('/message_text') && !id.endsWith('/caption') && !media) continue;
      if (!ids && (_chrome.hasMatch(t) || text.isEmpty && !media)) continue;
      if (t.toLowerCase() == other.toLowerCase()) continue;
      // Nearer to which side does it hang?
      final left = b(n, 'left'), right = wide - b(n, 'right'), mine = right < left;
      out.add((who: mine ? 'You' : other, text: t, when: ''));
      open = true;
    }
    return out;
  }

  /// An older screenful put before a newer one: what both show is kept once.
  static List<({String who, String text, String when})> join(List<({String who, String text, String when})> older, List<({String who, String text, String when})> newer) {
    bool same(int o, int n) => older[o].text == newer[n].text && older[o].who == newer[n].who;
    for (var k = older.length < newer.length ? older.length : newer.length; k > 0; k--) {
      var ok = true;
      for (var i = 0; i < k && ok; i++) {
        ok = same(older.length - k + i, i);
      }
      if (ok) return [...older.sublist(0, older.length - k), ...newer];
    }
    // A long message cut at the edge can hide the overlap: join at the first line both have.
    for (var n = 0; n < newer.length && n < 3; n++) {
      final o = older.lastIndexWhere((x) => x.text == newer[n].text && x.who == newer[n].who);
      if (o >= 0) return [...older.sublist(0, o), ...newer.sublist(n)];
    }
    return [...older, ...newer];
  }
}
