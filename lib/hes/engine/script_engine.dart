import 'dart:convert';

import 'screen_memory.dart';

/// One atomic step in a HES Automation Script.
/// Supports semantic UI targeting (text / resourceId), coordinate fallback, app launch, settings, messaging, overlays, and delays.
class ScriptStep {
  String kind; // open_app | tap_text | tap_xy | type | scroll | wait | press_key | set_setting | send_message | show_overlay | hes_action | assert_text
  String target;
  String value;
  String app;
  String resourceId;
  int x;
  int y;
  int delayMs;
  Map<String, dynamic> extra;

  ScriptStep({
    required this.kind,
    this.target = '',
    this.value = '',
    this.app = '',
    this.resourceId = '',
    this.x = 0,
    this.y = 0,
    this.delayMs = 500,
    this.extra = const {},
  });

  /// Substitutes `{{var}}` placeholders in target/value/app using [vars].
  ScriptStep resolve(Map<String, String> vars) {
    String sub(String s) {
      var out = s;
      for (final e in vars.entries) {
        out = out.replaceAll('{{${e.key}}}', e.value);
      }
      return out;
    }

    return ScriptStep(
      kind: kind,
      target: sub(target),
      value: sub(value),
      app: sub(app),
      resourceId: resourceId,
      x: x,
      y: y,
      delayMs: delayMs,
      extra: extra,
    );
  }

  Map<String, dynamic> toJson() => {
        'kind': kind,
        if (target.isNotEmpty) 'target': target,
        if (value.isNotEmpty) 'value': value,
        if (app.isNotEmpty) 'app': app,
        if (resourceId.isNotEmpty) 'resourceId': resourceId,
        if (x != 0 || y != 0) 'x': x,
        if (x != 0 || y != 0) 'y': y,
        'delayMs': delayMs,
        if (extra.isNotEmpty) 'extra': extra,
      };

  factory ScriptStep.fromJson(Map<String, dynamic> j) => ScriptStep(
        kind: '${j['kind'] ?? 'wait'}',
        target: '${j['target'] ?? ''}',
        value: '${j['value'] ?? ''}',
        app: '${j['app'] ?? ''}',
        resourceId: '${j['resourceId'] ?? ''}',
        x: (j['x'] as num?)?.round() ?? 0,
        y: (j['y'] as num?)?.round() ?? 0,
        delayMs: (j['delayMs'] as num?)?.toInt() ?? 500,
        extra: j['extra'] is Map ? (j['extra'] as Map).cast<String, dynamic>() : const {},
      );

  String summary() => switch (kind) {
        'open_app' => 'Open app "$app"',
        'tap_text' => 'Tap "$target"${x != 0 || y != 0 ? ' (fallback $x,$y)' : ''}',
        'tap_xy' => 'Tap ($x, $y)',
        'type' => 'Type "$value"${target.isEmpty ? '' : ' into "$target"'}',
        'scroll' => 'Scroll ${value.isEmpty ? 'down' : value}',
        'wait' => 'Wait ${delayMs}ms',
        'press_key' => 'Press ${value.isEmpty ? 'back' : value}',
        'set_setting' => 'Set $target = $value',
        'send_message' => 'Send on ${app.isEmpty ? 'whatsapp' : app} to "$target": "$value"',
        'show_overlay' => 'Show overlay "$target"',
        'assert_text' => 'Verify "$target" is visible',
        'hes_action' => 'Run HES action ${extra['type'] ?? target}',
        _ => '$kind $target $value'.trim(),
      };
}

/// One saved, editable, versioned HES Automation Script stored in `state.ext['scripts']`.
class HesScript {
  String id;
  String name;
  String description;
  List<String> variables;
  Map<String, dynamic>? schedule; // {hour, minute, days:[1..7], enabled:true}
  List<ScriptStep> steps;
  int runCount;
  int lastRunAt;
  String lastStatus;
  List<Map<String, dynamic>> history;

  HesScript({
    required this.id,
    required this.name,
    this.description = '',
    this.variables = const [],
    this.schedule,
    required this.steps,
    this.runCount = 0,
    this.lastRunAt = 0,
    this.lastStatus = '',
    this.history = const [],
  });

  /// Extracts all `{{varName}}` placeholders referenced by steps.
  List<String> detectedVariables() {
    final re = RegExp(r'\{\{([a-zA-Z0-9_]+)\}\}');
    final found = <String>{...variables};
    for (final s in steps) {
      for (final txt in [s.target, s.value, s.app]) {
        for (final m in re.allMatches(txt)) {
          found.add(m.group(1)!);
        }
      }
    }
    return found.toList();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'variables': detectedVariables(),
        if (schedule != null) 'schedule': schedule,
        'steps': [for (final s in steps) s.toJson()],
        'runCount': runCount,
        'lastRunAt': lastRunAt,
        'lastStatus': lastStatus,
        if (history.isNotEmpty) 'history': history,
      };

  factory HesScript.fromJson(Map<String, dynamic> j) => HesScript(
        id: '${j['id'] ?? 'sc_${DateTime.now().microsecondsSinceEpoch}'}',
        name: '${j['name'] ?? 'Untitled Script'}'.trim(),
        description: '${j['description'] ?? ''}',
        variables: [for (final v in (j['variables'] as List? ?? const [])) '$v'],
        schedule: j['schedule'] is Map ? (j['schedule'] as Map).cast<String, dynamic>() : null,
        steps: [for (final s in (j['steps'] as List? ?? const [])) if (s is Map) ScriptStep.fromJson(s.cast<String, dynamic>())],
        runCount: (j['runCount'] as num?)?.toInt() ?? 0,
        lastRunAt: (j['lastRunAt'] as num?)?.toInt() ?? 0,
        lastStatus: '${j['lastStatus'] ?? ''}',
        history: [for (final h in (j['history'] as List? ?? const [])) if (h is Map) h.cast<String, dynamic>()],
      );
}

/// Manages HES Automation Scripts and compiles recorded human actions ("Follow Me" mode) into clean, self-healing scripts.
class ScriptEngine {
  final Map<String, dynamic> ext;
  ScriptEngine(this.ext);

  List<HesScript> get all => [
        for (final s in (ext['scripts'] as List? ?? const []))
          if (s is Map) HesScript.fromJson(s.cast<String, dynamic>()),
      ];

  void _save(List<HesScript> list) {
    ext['scripts'] = [for (final s in list) s.toJson()];
  }

  HesScript? byId(String id) => all.where((s) => s.id == id).firstOrNull;
  HesScript? byName(String name) => all.where((s) => s.name.toLowerCase() == name.trim().toLowerCase()).firstOrNull;

  /// Saves or updates a script, keeping up to 6 older versions in `history` for instant undo/rollback.
  HesScript upsert(HesScript script) {
    final list = all;
    final idx = list.indexWhere((s) => s.id == script.id || s.name.toLowerCase() == script.name.toLowerCase());
    if (idx >= 0) {
      final prev = list[idx];
      final snap = prev.toJson()..remove('history');
      script.id = prev.id;
      script.history = [snap, ...prev.history].take(6).toList();
      list[idx] = script;
    } else {
      list.add(script);
    }
    _save(list);
    return script;
  }

  bool delete(String id) {
    final list = all;
    final before = list.length;
    list.removeWhere((s) => s.id == id);
    if (list.length == before) return false;
    _save(list);
    return true;
  }

  bool rollback(String id, [int index = 0]) {
    final list = all;
    final idx = list.indexWhere((s) => s.id == id);
    if (idx < 0) return false;
    final cur = list[idx];
    if (index < 0 || index >= cur.history.length) return false;
    final restored = HesScript.fromJson(cur.history[index]);
    restored.id = cur.id;
    restored.history = [...cur.history]..removeAt(index);
    list[idx] = restored;
    _save(list);
    return true;
  }

  void recordRun(String id, String status) {
    final list = all;
    final idx = list.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    list[idx].runCount++;
    list[idx].lastRunAt = DateTime.now().millisecondsSinceEpoch;
    list[idx].lastStatus = status;
    _save(list);
  }

  /// Compiles a raw trace of Android Accessibility events captured during "Follow Me" recording
  /// into a clean, deduplicated, privacy-filtered [HesScript].
  /// Automatically strips any event from banking/payment/password apps (`ScreenMemory.blockedApps`) or password fields!
  static HesScript compileFromTrace(String name, List<Map<String, dynamic>> rawEvents, {String description = ''}) {
    final steps = <ScriptStep>[];
    String lastPkg = '';

    for (final ev in rawEvents) {
      final pkg = '${ev['package'] ?? ''}'.trim();
      final type = '${ev['type'] ?? ''}'.trim().toLowerCase();
      final text = '${ev['text'] ?? ''}'.trim();
      final resId = '${ev['viewId'] ?? ''}'.trim();
      final isPassword = ev['isPassword'] == true;
      final x = (ev['x'] as num?)?.round() ?? 0;
      final y = (ev['y'] as num?)?.round() ?? 0;

      // Privacy invariant: never record banking, payment, wallet, or password screens/inputs.
      if (isPassword) continue;
      if (pkg.isNotEmpty && ScreenMemory.blockedApps.any((b) => pkg.toLowerCase().contains(b))) continue;
      if (pkg == 'com.assimilis.hes') continue;

      if (pkg.isNotEmpty && pkg != lastPkg && !pkg.contains('systemui') && !pkg.contains('inputmethod')) {
        lastPkg = pkg;
        steps.add(ScriptStep(kind: 'open_app', app: pkg, delayMs: 900));
      }

      switch (type) {
        case 'click':
          if (text.isNotEmpty) {
            steps.add(ScriptStep(kind: 'tap_text', target: text, resourceId: resId, x: x, y: y, delayMs: 600));
          } else if (x != 0 || y != 0) {
            steps.add(ScriptStep(kind: 'tap_xy', resourceId: resId, x: x, y: y, delayMs: 600));
          }
          break;
        case 'text':
          if (text.isEmpty) break;
          // Collapse consecutive typing events in the same field into one clean `type` step.
          if (steps.isNotEmpty && steps.last.kind == 'type' && steps.last.resourceId == resId) {
            steps.last.value = text;
          } else {
            steps.add(ScriptStep(kind: 'type', value: text, resourceId: resId, delayMs: 450));
          }
          break;
        case 'scroll':
          if (steps.isEmpty || steps.last.kind != 'scroll') {
            steps.add(ScriptStep(kind: 'scroll', value: 'down', delayMs: 500));
          }
          break;
      }
    }

    return HesScript(
      id: 'sc_${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? 'Recorded Routine' : name.trim(),
      description: description.isEmpty ? 'Recorded via Follow-Me mode (${steps.length} steps).' : description,
      steps: steps,
    );
  }

  /// Exports a script as pretty JSON for copying, sharing, or editing with an external AI model.
  static String toPrettyJson(HesScript s) => const JsonEncoder.withIndent('  ').convert(s.toJson()..remove('history'));
}
