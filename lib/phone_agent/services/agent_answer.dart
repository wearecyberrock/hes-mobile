import 'dart:convert';

/// The next action of the phone agent, out of whatever the model wrote: clean JSON, JSON inside talk or fences, two
/// objects after each other, a list, a cut-off object, or just words. Pure.
class AgentAnswer {
  static const actions = {
    'tap', 'type_into', 'click_text', 'click_at', 'type_text', 'press_enter', 'scroll', 'swipe', 'press_back', 'press_home', //
    'open_app', 'wait', 'done', 'stuck', 'ask', 'fill_from_vault',
  };

  static const _other = {
    'click': 'click_text', 'press': 'click_text', 'tap_text': 'click_text', 'click_index': 'tap', 'tap_index': 'tap', 'tap_at': 'click_at', //
    'type': 'type_text', 'input': 'type_text', 'input_text': 'type_text', 'enter': 'press_enter', 'submit': 'press_enter', 'search': 'press_enter', //
    'back': 'press_back', 'go_back': 'press_back', 'home': 'press_home', 'go_home': 'press_home', 'launch': 'open_app', 'launch_app': 'open_app', 'open': 'open_app', //
    'scroll_down': 'scroll', 'scroll_up': 'scroll', 'sleep': 'wait', 'finish': 'done', 'finished': 'done', 'complete': 'done', 'completed': 'done', 'answer': 'done', 'answer_user': 'done', 'none': 'wait', //
    'question': 'ask', 'ask_user': 'ask', 'fail': 'stuck', 'failed': 'stuck',
  };

  /// A job whose result is words (read, tell me, what did they say), not something changed on the phone.
  static bool wantsWords(String goal) => RegExp(
          r"\b(?:read|tell me|what(?:'s| is| are| did| does| do| was| were)?|who|when|which|how (?:many|much)|check|see if|look (?:up|at|for)|find out|summari[sz]e|list|any new|latest|last|previous)\b",
          caseSensitive: false)
      .hasMatch(goal);

  /// Null when there is nothing to work with at all.
  static Map<String, dynamic>? parse(String raw, {String goal = ''}) {
    final text = raw.replaceAll(RegExp(r'<think>.*?(?:</think>|$)', dotAll: true), '').trim();
    for (final o in _objects(text)) {
      final m = _read(o);
      if (m != null) return m;
    }
    // Words only. For a question about the screen that is the answer itself; for anything else it is not an action.
    final words = text.replaceAll(RegExp(r'```\w*'), '').trim();
    if (words.length > 1 && !words.contains('{') && wantsWords(goal)) {
      return {'action': words.endsWith('?') ? 'ask' : 'done', 'params': <String, dynamic>{}, 'answer': words, 'question': words, 'reasoning': words, 'is_complete': true};
    }
    return null;
  }

  static Map<String, dynamic>? _read(String s) {
    Object? j;
    try {
      j = jsonDecode(s);
    } catch (_) {
      try {
        // The slips models make most: a comma before a closing bracket, real line breaks inside a text.
        j = jsonDecode(s.replaceAll(RegExp(r',(?=\s*[}\]])'), '').replaceAll(RegExp(r'[\r\n]+'), ' '));
      } catch (_) {
        return null;
      }
    }
    if (j is! Map) return null;
    final m = j.cast<String, dynamic>();
    var a = m['action'] ?? m['type'] ?? m['tool'] ?? m['name'];
    var p = m['params'] ?? m['args'] ?? m['arguments'] ?? m['parameters'];
    if (a is Map) {
      p ??= a['params'] ?? a['args'] ?? a;
      a = a['action'] ?? a['type'] ?? a['name'];
    }
    var name = '${a ?? ''}'.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    final params = p is Map ? p.cast<String, dynamic>() : <String, dynamic>{};
    for (final k in const ['index', 'text', 'x', 'y', 'direction', 'app_name', 'item', 'field', 'field_hint']) {
      if (!params.containsKey(k) && m[k] != null) params[k] = m[k];
    }
    for (final k in const ['index', 'x', 'y', 'startX', 'startY', 'endX', 'endY']) {
      if (params[k] is String) params[k] = num.tryParse('${params[k]}'.replaceAll(RegExp(r'[^\d.\-]'), ''));
    }
    if (name == 'scroll_up') params['direction'] = 'up';
    params['app_name'] ??= params['app'] ?? params['name'];
    if (params['app_name'] == null) params.remove('app_name');
    if (!actions.contains(name)) name = _other[name] ?? name;
    if (name == 'click_text' && params['text'] == null && params['index'] != null) name = 'tap';
    if (name.isEmpty) {
      if ('${m['answer'] ?? ''}'.isEmpty && m['is_complete'] != true) return null;
      name = 'done';
    }
    return {...m, 'action': name, 'params': params, 'reasoning': '${m['reasoning'] ?? m['thought'] ?? m['reason'] ?? ''}'};
  }

  /// Every whole {...} in [t], in order; a last one that was cut off gets its missing brackets back.
  static Iterable<String> _objects(String t) sync* {
    var i = t.indexOf('{');
    while (i >= 0) {
      var depth = 0, inText = false, end = -1;
      final open = <String>[];
      for (var k = i; k < t.length; k++) {
        final c = t[k];
        if (inText) {
          if (c == r'\') {
            k++;
          } else if (c == '"') {
            inText = false;
          }
          continue;
        }
        if (c == '"') inText = true;
        if (c == '{' || c == '[') {
          depth++;
          open.add(c == '{' ? '}' : ']');
        }
        if (c == '}' || c == ']') {
          depth--;
          if (open.isNotEmpty) open.removeLast();
          if (depth == 0) {
            end = k;
            break;
          }
        }
      }
      if (end < 0) {
        yield '${t.substring(i)}${inText ? '"' : ''}${open.reversed.join()}';
        return;
      }
      yield t.substring(i, end + 1);
      i = t.indexOf('{', end + 1);
    }
  }
}
