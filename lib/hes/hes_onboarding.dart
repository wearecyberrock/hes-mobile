import 'package:flutter/material.dart';

import '../hub/brand.dart';
import '../hub/hud.dart';
import 'hes_store.dart';

/// Multi-step HES Calibration / Onboarding wizard backed by `GET/POST hes/onboarding`
/// (with local `assets/hes/questionnaire.json` fallback when offline).
class HesOnboardingScreen extends StatefulWidget {
  final bool reassess;
  const HesOnboardingScreen({super.key, this.reassess = false});

  @override
  State<HesOnboardingScreen> createState() => _HesOnboardingScreenState();
}

class _HesOnboardingScreenState extends State<HesOnboardingScreen> {
  Map<String, dynamic>? _q;
  final _answers = <String, dynamic>{};
  final _controllers = <String, TextEditingController>{};
  int _step = 0;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final q = await HesStore.instance.fetchOnboarding();
    final groups = (q['groups'] as List? ?? const []).cast<Map>();
    for (final g in groups) {
      for (final item in (g['questions'] as List? ?? const []).cast<Map>()) {
        final id = '${item['id']}';
        if (item.containsKey('default')) {
          _answers[id] = item['default'];
        } else if (item['type'] == 'multi') {
          _answers[id] = <String>[];
        } else if (item['type'] == 'bool') {
          _answers[id] = false;
        }
      }
    }
    if (mounted) setState(() => _q = q);
  }

  TextEditingController _ctrl(String id, {String initial = ''}) =>
      _controllers.putIfAbsent(id, () => TextEditingController(text: '${_answers[id] ?? initial}'));

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final msg = await HesStore.instance.submitOnboarding(_answers, reassess: widget.reassess);
      if (mounted) Navigator.of(context).pop(msg);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final groups = (_q?['groups'] as List? ?? const []).cast<Map>();
    return HudScaffold(
      title: widget.reassess ? 'RECALIBRATE' : 'SYSTEM CALIBRATION',
      subtitle: 'HES BASELINE ASSESSMENT',
      body: _q == null
          ? const Center(child: CircularProgressIndicator())
          : groups.isEmpty
              ? const HudNote('No calibration questions found.')
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            Text('STEP ${_step + 1} / ${groups.length}',
                                style: AssimilisBrand.label(11, color: AssimilisBrand.violetSoft)),
                            const Spacer(),
                            Text('${groups[_step]['title']}'.toUpperCase(), style: AssimilisBrand.label(11)),
                          ]),
                          const SizedBox(height: 6),
                          HudBar((_step + 1) / groups.length, height: 4),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
                        children: [
                          for (final raw in (groups[_step]['questions'] as List? ?? const []))
                            _buildQuestion(Map<String, dynamic>.from(raw as Map)),
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(_error!, style: AssimilisBrand.label(11, color: AssimilisBrand.red)),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          if (_step > 0)
                            OutlinedButton(
                              onPressed: _submitting ? null : () => setState(() => _step--),
                              child: const Text('Back'),
                            ),
                          const Spacer(),
                          FilledButton(
                            onPressed: _submitting
                                ? null
                                : () {
                                    if (_step < groups.length - 1) {
                                      setState(() => _step++);
                                    } else {
                                      _submit();
                                    }
                                  },
                            child: Text(_submitting
                                ? 'Saving...'
                                : _step < groups.length - 1
                                    ? 'Next'
                                    : 'Complete'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _buildQuestion(Map<String, dynamic> q) {
    final showIf = q['show_if']?.toString();
    if (showIf != null && _answers[showIf] != true) return const SizedBox.shrink();

    final id = '${q['id']}';
    final type = '${q['type']}';
    final label = '${q['label']}';

    Widget field;
    if (type == 'bool') {
      field = SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: AssimilisBrand.body(14)),
        value: _answers[id] == true,
        onChanged: (v) => setState(() => _answers[id] = v),
      );
    } else if (type == 'select') {
      final opts = (q['options'] as List? ?? const []).map((e) => '$e').toList();
      final cur = '${_answers[id] ?? (opts.isNotEmpty ? opts.first : '')}';
      field = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AssimilisBrand.body(13, w: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final o in opts)
                HudChip(o, selected: cur == o, onTap: () => setState(() => _answers[id] = o)),
            ],
          ),
        ],
      );
    } else if (type == 'scale') {
      final labels = (q['labels'] as List? ?? const ['1', '2', '3', '4', '5']).map((e) => '$e').toList();
      final cur = ((_answers[id] ?? q['default'] ?? 3) as num).toInt().clamp(1, labels.length);
      field = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label (${labels[cur - 1]})', style: AssimilisBrand.body(13, w: FontWeight.w600)),
          Slider(
            value: cur.toDouble(),
            min: 1,
            max: labels.length.toDouble(),
            divisions: labels.length - 1,
            label: labels[cur - 1],
            onChanged: (v) => setState(() => _answers[id] = v.round()),
          ),
        ],
      );
    } else if (type == 'multi') {
      final opts = (q['options'] as List? ?? const []).map((e) => '$e').toList();
      final chosen = Set<String>.from((_answers[id] as List? ?? const []).map((e) => '$e'));
      field = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AssimilisBrand.body(13, w: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final o in opts)
                HudChip(
                  o,
                  selected: chosen.contains(o),
                  onTap: () {
                    setState(() {
                      if (chosen.contains(o)) {
                        chosen.remove(o);
                      } else {
                        chosen.add(o);
                      }
                      _answers[id] = chosen.toList();
                    });
                  },
                ),
            ],
          ),
        ],
      );
    } else if (type == 'number') {
      final c = _ctrl(id, initial: q['default']?.toString() ?? '');
      final unit = q['unit'] != null ? ' (${q['unit']})' : '';
      field = TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: AssimilisBrand.body(14),
        decoration: InputDecoration(labelText: '$label$unit'),
        onChanged: (v) {
          final parsed = double.tryParse(v.trim());
          if (parsed != null) {
            _answers[id] = parsed;
          } else {
            _answers.remove(id);
          }
        },
      );
    } else if (type == 'schedule') {
      field = Text(
        '$label — you can configure timetable blocks in Calendar or on the web app.',
        style: AssimilisBrand.body(12, color: AssimilisBrand.muted),
      );
    } else {
      final c = _ctrl(id, initial: q['default']?.toString() ?? '');
      field = TextField(
        controller: c,
        style: AssimilisBrand.body(14),
        decoration: InputDecoration(
          labelText: label,
          hintText: type == 'time' ? 'HH:MM (24h)' : null,
        ),
        onChanged: (v) => _answers[id] = v.trim(),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: HudPanel(padding: const EdgeInsets.all(12), child: field),
    );
  }
}
