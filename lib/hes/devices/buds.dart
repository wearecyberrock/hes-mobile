/// HES in the earbuds: what it may say by itself while headphones are on. Off until the player says yes.
class Buds {
  final Map<String, dynamic> ext;
  Buds(this.ext);

  static const parts = {
    'brief': 'Say what is next when I put them in',
    'popups': 'Say my reminders and popups',
    'messages': 'Say who wrote and what',
  };

  Map get _m => ext['buds'] is Map ? ext['buds'] as Map : const {};
  bool get asked => ext['buds'] is Map;
  bool get on => _m['on'] == true;
  bool has(String part) => on && _m[part] != false;
  void set(String part, bool v) => ext['buds'] = {..._m, part: v};

  static final _codes = RegExp(r'\b(?:otp|code|passcode|password|pin|verification)\b', caseSensitive: false);

  /// A message as it is said aloud, or null when it stays silent: codes, groups and empty ones.
  static String? line(Map<String, dynamic> n) {
    final from = '${n['title'] ?? ''}'.trim(), text = '${n['text'] ?? ''}'.trim();
    if (from.isEmpty || text.isEmpty || n['group'] == true || _codes.hasMatch(text)) return null;
    final t = text.replaceAll(RegExp(r'https?://\S+'), 'a link').replaceAll(RegExp(r'\s+'), ' ');
    return '$from says: ${t.length > 220 ? '${t.substring(0, 220)}, and more' : t}';
  }
}
