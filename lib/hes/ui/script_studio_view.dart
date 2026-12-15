import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:get/get.dart';

import '../engine/script_engine.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import 'hes_ui.dart';

/// System → Scripts & Follow-Me Recorder:
/// - Record live human phone actions ("Follow Me" mode) and compile them into reusable, self-healing HES Scripts
/// - Run scripts with variable prompts, schedule them, or edit their JSON code directly
/// - Ask HES Core / Agent CLI to improve or fix any script
class ScriptStudioView extends StatefulWidget {
  const ScriptStudioView({super.key});
  @override
  State<ScriptStudioView> createState() => _ScriptStudioViewState();
}

class _ScriptStudioViewState extends State<ScriptStudioView> {
  final _recording = false.obs;
  final _captured = <Map<String, dynamic>>[].obs;
  Timer? _poll;

  HesController get hes => HesController.to;

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _toggleRecord() async {
    if (_recording.value) {
      _poll?.cancel();
      final trace = await HesNative.stopActionRecorder();
      _recording.value = false;
      final merged = trace.isNotEmpty ? trace : _captured.toList();
      if (merged.isEmpty) {
        Hes.toast('No actions were captured. Make sure HES Phone Control (Accessibility) is on.');
        return;
      }
      final nameCtrl = TextEditingController(text: 'Routine ${DateTime.now().hour}:${DateTime.now().minute.toString().padLeft(2, '0')}');
      final ok = await Get.dialog<bool>(AlertDialog(
        backgroundColor: AssimilisBrand.panel,
        title: Text('SAVE RECORDED SCRIPT', style: AssimilisBrand.label(12, color: Hes.sys)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Captured ${merged.length} actions (banking & password fields automatically excluded).', style: AssimilisBrand.body(12)),
          const SizedBox(height: 10),
          TextField(controller: nameCtrl, autofocus: true, decoration: const InputDecoration(labelText: 'Script name')),
        ]),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('DISCARD')),
          FilledButton(onPressed: () => Get.back(result: true), child: const Text('SAVE SCRIPT')),
        ],
      ));
      if (ok != true) return;
      final script = ScriptEngine.compileFromTrace(nameCtrl.text, merged);
      ScriptEngine(hes.state.ext).upsert(script);
      hes.changed();
      Hes.toast('Saved "${script.name}" (${script.steps.length} compiled steps).');
      return;
    }

    if (!await HesNative.accessibilityOn()) {
      Hes.toast('Turn on HES Phone Control (Accessibility) first so Follow-Me can watch your actions.');
      await HesNative.openAccessibilitySettings();
      return;
    }
    _captured.clear();
    final started = await HesNative.startActionRecorder();
    if (!started) {
      Hes.toast('Could not start Follow-Me recorder.');
      return;
    }
    _recording.value = true;
    Hes.toast('Follow-Me ON: switch to any app and perform your routine, then return here and tap STOP.');
    _poll = Timer.periodic(const Duration(seconds: 2), (_) async {
      final list = await HesNative.peekActionRecorder();
      if (mounted) _captured.assignAll(list);
    });
  }

  Future<void> _runScript(HesScript s) async {
    final vars = <String, String>{};
    for (final v in s.detectedVariables()) {
      final c = TextEditingController();
      final ans = await Get.dialog<String>(AlertDialog(
        backgroundColor: AssimilisBrand.panel,
        title: Text('PARAMETER: $v', style: AssimilisBrand.label(11, color: Hes.sys)),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: 'Value for {{$v}}')),
        actions: [
          TextButton(onPressed: Get.back, child: const Text('CANCEL')),
          FilledButton(onPressed: () => Get.back(result: c.text), child: const Text('RUN')),
        ],
      ));
      if (ans == null) return;
      vars[v] = ans;
    }
    Hes.toast('Running "${s.name}"…');
    final res = await hes.runScript(s.id, vars: vars);
    Hes.toast(res);
  }

  void _openEditor(HesScript s) => Get.to(() => ScriptCodeEditorPage(scriptId: s.id));

  @override
  Widget build(BuildContext context) {
    return HesPage(
      title: 'Automation Scripts',
      subtitle: 'FOLLOW-ME RECORDER · SELF-HEALING MACROS · CODE EDITOR',
      fab: FloatingActionButton.small(
        backgroundColor: Hes.sys,
        onPressed: () {
          final blank = HesScript(
            id: 'sc_${DateTime.now().millisecondsSinceEpoch}',
            name: 'New Script',
            description: 'Custom automation script',
            steps: [ScriptStep(kind: 'set_setting', target: 'silent', value: 'on', delayMs: 300)],
          );
          ScriptEngine(hes.state.ext).upsert(blank);
          hes.changed();
          _openEditor(blank);
        },
        child: const Icon(Icons.add, color: Colors.black),
      ),
      body: Obx(() {
        hes.rev.value;
        final eng = ScriptEngine(hes.state.ext);
        final list = eng.all;
        return ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 90), children: [
          SysPanel(
            accent: _recording.value ? Hes.red : Hes.sys,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(_recording.value ? Icons.fiber_manual_record : Icons.touch_app_outlined, color: _recording.value ? Hes.red : Hes.sys),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_recording.value ? 'FOLLOW-ME RECORDING LIVE (${_captured.length} events)' : 'FOLLOW-ME ACTION RECORDER',
                        style: AssimilisBrand.label(11, color: _recording.value ? Hes.red : Hes.sys)),
                    Text('Show HES once on screen → HES compiles your taps, typing & app switches into a reusable self-healing script.', style: AssimilisBrand.body(11)),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: _recording.value ? Hes.red : Hes.sys, foregroundColor: Colors.black),
                icon: Icon(_recording.value ? Icons.stop : Icons.fiber_manual_record),
                label: Text(_recording.value ? 'STOP & COMPILE SCRIPT' : 'START FOLLOW-ME RECORDING'),
                onPressed: _toggleRecord,
              ),
            ]),
          ),
          const SizedBox(height: 12),
          if (list.isEmpty)
            const HudNote('No automation scripts yet. Record one with Follow-Me, tap +, paste JSON in Popups & Code Forge, or tell the Core "make a script to…".')
          else
            for (final s in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SysPanel(
                  accent: Hes.green,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(s.name.toUpperCase(), style: AssimilisBrand.label(11, color: AssimilisBrand.text)),
                          Text('${s.steps.length} steps · ran ${s.runCount}×${s.lastStatus.isEmpty ? '' : ' · ${s.lastStatus}'}', style: AssimilisBrand.label(9, color: Hes.sysSoft)),
                        ]),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Hes.red, size: 18),
                        onPressed: () {
                          eng.delete(s.id);
                          hes.changed();
                        },
                      ),
                    ]),
                    if (s.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(s.description, style: AssimilisBrand.body(12))),
                    const SizedBox(height: 6),
                    for (final step in s.steps.take(4))
                      Text('  • ${step.summary()}', style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 10, color: Color(0xFF94A3B8))),
                    if (s.steps.length > 4) Text('  … +${s.steps.length - 4} more steps', style: AssimilisBrand.label(9, color: AssimilisBrand.faint)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      FilledButton.tonalIcon(icon: const Icon(Icons.play_arrow, size: 16), label: const Text('RUN'), onPressed: () => _runScript(s)),
                      OutlinedButton.icon(icon: const Icon(Icons.code, size: 16), label: const Text('EDIT CODE'), onPressed: () => _openEditor(s)),
                      if (s.history.isNotEmpty)
                        OutlinedButton(
                          onPressed: () {
                            eng.rollback(s.id);
                            hes.changed();
                            Hes.toast('Rolled back "${s.name}".');
                          },
                          child: Text('UNDO (${s.history.length})'),
                        ),
                    ]),
                  ]),
                ),
              ),
        ]);
      }),
    );
  }
}

/// Direct JSON code editor for any HES Automation Script with syntax highlight preview & rollback.
class ScriptCodeEditorPage extends StatefulWidget {
  final String scriptId;
  const ScriptCodeEditorPage({super.key, required this.scriptId});
  @override
  State<ScriptCodeEditorPage> createState() => _ScriptCodeEditorPageState();
}

class _ScriptCodeEditorPageState extends State<ScriptCodeEditorPage> {
  late final TextEditingController _ctrl;
  bool _preview = false;
  String _err = '';

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    final s = ScriptEngine(hes.state.ext).byId(widget.scriptId);
    _ctrl = TextEditingController(text: s == null ? '{}' : ScriptEngine.toPrettyJson(s));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _save() {
    try {
      final decoded = (jsonDecode(_ctrl.text) as Map).cast<String, dynamic>();
      decoded['id'] = widget.scriptId;
      final updated = HesScript.fromJson(decoded);
      ScriptEngine(hes.state.ext).upsert(updated);
      hes.changed();
      setState(() => _err = '');
      Hes.toast('Saved script "${updated.name}".');
    } catch (e) {
      setState(() => _err = 'Invalid script JSON: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return HesPage(
      title: 'Script Code Editor',
      subtitle: 'DIRECT JSON AUTOMATION EDITOR',
      actions: [
        IconButton(icon: Icon(_preview ? Icons.edit : Icons.visibility, size: 18), onPressed: () => setState(() => _preview = !_preview)),
        IconButton(
          icon: const Icon(Icons.copy, size: 18),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _ctrl.text));
            Hes.toast('Copied script JSON.');
          },
        ),
        IconButton(icon: const Icon(Icons.save, color: Hes.green), onPressed: _save),
      ],
      body: ListView(padding: const EdgeInsets.all(12), children: [
        if (_err.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_err, style: AssimilisBrand.body(12, color: Hes.red))),
        if (_preview)
          HighlightView(_ctrl.text, language: 'json', theme: atomOneDarkTheme, padding: const EdgeInsets.all(10), textStyle: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 11))
        else
          TextField(
            controller: _ctrl,
            maxLines: 24,
            style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 11),
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(icon: const Icon(Icons.save), label: const Text('SAVE SCRIPT'), onPressed: _save),
      ]),
    );
  }
}
