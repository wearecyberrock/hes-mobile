import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';
import 'screen_memory.dart';

/// One structured memory fact in HES's Hermes/ICM 3-tier memory system.
class MemoryFact {
  String id;
  String text;
  String category; // identity | body | goal | habit | person | preference | finance | rule | lesson | general
  bool pinned;
  double confidence;
  String source; // user | ai | gm | ocr | screen | profile
  int createdAt;
  int updatedAt;
  int hits;

  MemoryFact({
    required this.id,
    required this.text,
    this.category = 'general',
    this.pinned = false,
    this.confidence = 0.9,
    this.source = 'user',
    required this.createdAt,
    required this.updatedAt,
    this.hits = 0,
  });

  static const categories = [
    'identity',
    'body',
    'goal',
    'habit',
    'person',
    'preference',
    'finance',
    'rule',
    'lesson',
    'general',
  ];

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'category': category,
        'pinned': pinned,
        'confidence': confidence,
        'source': source,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'hits': hits,
      };

  factory MemoryFact.fromJson(Map<String, dynamic> j) => MemoryFact(
        id: '${j['id'] ?? 'f_${DateTime.now().microsecondsSinceEpoch}'}',
        text: '${j['text'] ?? ''}'.trim(),
        category: categories.contains(j['category']) ? '${j['category']}' : 'general',
        pinned: j['pinned'] == true,
        confidence: (j['confidence'] as num?)?.toDouble() ?? 0.9,
        source: '${j['source'] ?? 'user'}',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        updatedAt: (j['updatedAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        hits: (j['hits'] as num?)?.toInt() ?? 0,
      );
}

/// One episodic memory entry (summarized moment, conversation takeaway, or reflection).
class MemoryEpisode {
  String id;
  String dayKey;
  String title;
  String summary;
  List<String> tags;
  int at;

  MemoryEpisode({
    required this.id,
    required this.dayKey,
    required this.title,
    required this.summary,
    this.tags = const [],
    required this.at,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'dayKey': dayKey,
        'title': title,
        'summary': summary,
        'tags': tags,
        'at': at,
      };

  factory MemoryEpisode.fromJson(Map<String, dynamic> j) => MemoryEpisode(
        id: '${j['id'] ?? 'ep_${DateTime.now().microsecondsSinceEpoch}'}',
        dayKey: '${j['dayKey'] ?? ''}',
        title: '${j['title'] ?? ''}',
        summary: '${j['summary'] ?? ''}',
        tags: [for (final t in (j['tags'] as List? ?? const [])) '$t'],
        at: (j['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      );
}

/// Deep "Soul & Body" dossier kept locally in HES's Privacy Vault (`state.ext['soulBody']`).
/// [cloudBrief] produces a compact, anonymized coaching dossier safe for any AI brain.
class SoulBodyProfile {
  final Map<String, dynamic> _data;
  SoulBodyProfile(Map<String, dynamic> ext)
      : _data = (ext['soulBody'] is Map ? (ext['soulBody'] as Map).cast<String, dynamic>() : <String, dynamic>{}) {
    ext['soulBody'] = _data;
  }

  String get(String key, [String fallback = '']) => '${_data[key] ?? fallback}'.trim();
  void set(String key, Object? value) {
    if (value == null || ('$value'.trim().isEmpty)) {
      _data.remove(key);
    } else {
      _data[key] = value is String ? value.trim() : value;
    }
    _data['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
  }

  Map<String, dynamic> get raw => Map<String, dynamic>.from(_data);

  static const sections = <String, List<({String key, String label, String hint})>>{
    'BODY & HEALTH': [
      (key: 'height', label: 'Height', hint: 'e.g. 5\'11" / 180 cm'),
      (key: 'weight', label: 'Current weight', hint: 'e.g. 172 lb / 78 kg'),
      (key: 'target_weight', label: 'Target weight / physique', hint: 'e.g. 180 lb lean, 12% BF'),
      (key: 'chronotype', label: 'Sleep & chronotype', hint: 'e.g. 11pm–6:30am, early riser'),
      (key: 'diet_allergies', label: 'Diet & allergies', hint: 'e.g. high protein, no dairy'),
      (key: 'training_style', label: 'Training & injuries', hint: 'e.g. 4x PPL + calisthenics, watch left knee'),
      (key: 'looksmax_focus', label: 'Grooming / looksmax focus', hint: 'e.g. skincare AM/PM, posture, jawline'),
    ],
    'MIND & SOUL': [
      (key: 'core_values', label: 'Core values & non-negotiables', hint: 'e.g. discipline, loyalty, mastery, faith'),
      (key: 'strengths', label: 'Greatest strengths', hint: 'e.g. fast learner, builder, relentless'),
      (key: 'kryptonite', label: 'Kryptonite / focus traps', hint: 'e.g. late-night TikTok, perfectionism'),
      (key: 'peak_hours', label: 'Peak focus window', hint: 'e.g. 7am–12pm deep work'),
      (key: 'stress_signals', label: 'Stress / burnout signs', hint: 'e.g. skipping gym, staying up past 1am'),
      (key: 'comm_style', label: 'How HES should talk to you', hint: 'e.g. direct, zero fluff, slight Jamaican patois'),
    ],
    'MISSION & MONEY': [
      (key: 'boss_90d', label: '90-day Boss Goal', hint: 'e.g. ship Assimilis + hit \$5k/mo MRR'),
      (key: 'income_target', label: 'Income / savings target', hint: 'e.g. \$10k/mo, invest 30%'),
      (key: 'skills_building', label: 'Skills being forged', hint: 'e.g. AI systems, sales, boxing'),
      (key: 'vip_people', label: 'Key people & tone', hint: 'e.g. Mom (warm), Dev team (crisp), Clients (pro)'),
      (key: 'daily_routine', label: 'Ideal daily rhythm', hint: 'e.g. 6:30 wake, 7 gym, 9-1 build, 10pm wind-down'),
    ],
  };

  int get filledCount {
    var n = 0;
    for (final list in sections.values) {
      for (final f in list) {
        if (get(f.key).isNotEmpty) n++;
      }
    }
    return n;
  }

  int get totalFields => sections.values.fold(0, (a, b) => a + b.length);

  /// Compact summary safe to inject into every Core brain prompt (never includes raw vault photos/secrets).
  String cloudBrief() {
    final parts = <String>[];
    for (final entry in sections.entries) {
      final filled = <String>[];
      for (final f in entry.value) {
        final v = get(f.key);
        if (v.isNotEmpty) filled.add('${f.label}: $v');
      }
      if (filled.isNotEmpty) parts.add('${entry.key}: ${filled.join(' | ')}');
    }
    if (parts.isEmpty) return '';
    return 'SOUL & BODY DOSSIER:\n${parts.join('\n')}';
  }

  String toMarkdown() {
    final b = StringBuffer('# HES Soul & Body Profile\n\n');
    for (final entry in sections.entries) {
      b.writeln('## ${entry.key}');
      for (final f in entry.value) {
        final v = get(f.key);
        b.writeln('- **${f.label}:** ${v.isEmpty ? '_(not set)_' : v}');
      }
      b.writeln();
    }
    return b.toString();
  }
}

/// Hermes-grade 3-tier Memory + ICM Workspace manager stored in `state.ext['memoryV2']` and mirrored to Markdown.
/// Tier 1: Hot working dossier (Soul & Body + pinned facts).
/// Tier 2: Structured categorized facts with automatic similarity deduplication/consolidation.
/// Tier 3: Episodic timeline + BM25-ranked recall across facts, episodes, events and ScreenMemory.
class IcmMemory {
  final HesState state;
  IcmMemory(this.state) {
    _migrateLegacyFacts();
  }

  Map<String, dynamic> get _root {
    final m = state.ext['memoryV2'];
    if (m is Map) return m.cast<String, dynamic>();
    final fresh = <String, dynamic>{'facts': <Map<String, dynamic>>[], 'episodes': <Map<String, dynamic>>[]};
    state.ext['memoryV2'] = fresh;
    return fresh;
  }

  List<MemoryFact> get facts => [
        for (final f in (_root['facts'] as List? ?? const []))
          if (f is Map) MemoryFact.fromJson(f.cast<String, dynamic>()),
      ];

  List<MemoryEpisode> get episodes => [
        for (final e in (_root['episodes'] as List? ?? const []))
          if (e is Map) MemoryEpisode.fromJson(e.cast<String, dynamic>()),
      ];

  void _saveFacts(List<MemoryFact> list) {
    _root['facts'] = [for (final f in list) f.toJson()];
    // Keep legacy `state.facts` in sync so older tests & Assimilis snapshots stay 100% compatible.
    state.facts
      ..clear()
      ..addAll(list.map((f) => f.text).take(60));
  }

  void _saveEpisodes(List<MemoryEpisode> list) {
    final capped = list.length > 200 ? list.sublist(list.length - 200) : list;
    _root['episodes'] = [for (final e in capped) e.toJson()];
  }

  void _migrateLegacyFacts() {
    final existing = facts;
    if (state.facts.isEmpty) return;
    var changed = false;
    final normSet = existing.map((f) => _norm(f.text)).toSet();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final raw in state.facts) {
      final t = raw.trim();
      if (t.isEmpty || normSet.contains(_norm(t))) continue;
      existing.add(MemoryFact(
        id: 'f_${now}_${existing.length}',
        text: t,
        category: inferCategory(t),
        source: 'legacy',
        createdAt: now,
        updatedAt: now,
      ));
      normSet.add(_norm(t));
      changed = true;
    }
    if (changed) _saveFacts(existing);
  }

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  static Set<String> _tokens(String s) => _norm(s).split(' ').where((w) => w.length >= 2 && !_stop.contains(w)).toSet();

  static const _stop = {
    'the', 'and', 'for', 'that', 'this', 'with', 'from', 'have', 'your', 'about', 'into', 'are', 'was', 'were',
    'will', 'would', 'should', 'could', 'they', 'them', 'their', 'what', 'when', 'where', 'which', 'who', 'how',
  };

  static String inferCategory(String text) {
    final l = text.toLowerCase();
    if (RegExp(r'weight|height|sleep|gym|protein|calorie|macros|skin|hair|allerg|injur|body|workout|train|calisthenics|\bppl\b|lift|cardio|muscle|push.?up').hasMatch(l)) return 'body';
    if (RegExp(r'goal|target|launch|ship|exam|dream|want to|aiming|90.?day').hasMatch(l)) return 'goal';
    if (RegExp(r'money|dollar|\$|income|budget|rent|bill|client|sales|invest|save').hasMatch(l)) return 'finance';
    if (RegExp(r'mom|dad|sister|brother|friend|boss|girlfriend|wife|team|contact|lives in').hasMatch(l)) return 'person';
    if (RegExp(r'prefer|like|hate|love|favorite|style|tone|always|never').hasMatch(l)) return 'preference';
    if (RegExp(r'rule|must|block|limit|lock|no tiktok|no instagram|discipline').hasMatch(l)) return 'rule';
    if (RegExp(r'habit|daily|morning|night|routine|streak').hasMatch(l)) return 'habit';
    if (RegExp(r'learned|lesson|mistake|realized|works best').hasMatch(l)) return 'lesson';
    if (RegExp(r'name is|i am |born|jamaica|student|founder|developer|engineer').hasMatch(l)) return 'identity';
    return 'general';
  }

  static bool _isNearDuplicate(Set<String> a, Set<String> b, {double jaccard = 0.72}) {
    if (_jaccard(a, b) >= jaccard) return true;
    final smaller = min(a.length, b.length);
    if (smaller < 4) return false;
    return a.intersection(b).length / smaller >= 0.85;
  }

  /// Adds or merges a memory fact (Hermes-style consolidation: avoids near-duplicates).
  MemoryFact remember(
    String text, {
    String? category,
    bool pinned = false,
    String source = 'user',
    double confidence = 0.9,
  }) {
    final clean = text.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = facts;
    final norm = _norm(clean);
    final toks = _tokens(clean);
    // Check for exact or high-overlap existing fact to update in place.
    for (final f in list) {
      if (_norm(f.text) == norm || _isNearDuplicate(toks, _tokens(f.text), jaccard: 0.78)) {
        if (clean.length >= f.text.length) f.text = clean;
        if (category != null && MemoryFact.categories.contains(category)) f.category = category;
        if (pinned) f.pinned = true;
        f.updatedAt = now;
        f.hits++;
        _saveFacts(list);
        return f;
      }
    }
    final fact = MemoryFact(
      id: 'f_${now}_${Random().nextInt(9999)}',
      text: clean,
      category: (category != null && MemoryFact.categories.contains(category)) ? category : inferCategory(clean),
      pinned: pinned,
      confidence: confidence,
      source: source,
      createdAt: now,
      updatedAt: now,
    );
    list.add(fact);
    while (list.length > 250) {
      final dropIdx = list.indexWhere((f) => !f.pinned);
      if (dropIdx < 0) break;
      list.removeAt(dropIdx);
    }
    _saveFacts(list);
    return fact;
  }

  bool updateFact(String id, {String? text, String? category, bool? pinned}) {
    final list = facts;
    final idx = list.indexWhere((f) => f.id == id);
    if (idx < 0) return false;
    final f = list[idx];
    if (text != null && text.trim().isNotEmpty) f.text = text.trim();
    if (category != null && MemoryFact.categories.contains(category)) f.category = category;
    if (pinned != null) f.pinned = pinned;
    f.updatedAt = DateTime.now().millisecondsSinceEpoch;
    _saveFacts(list);
    return true;
  }

  bool deleteFact(String id) {
    final list = facts;
    final before = list.length;
    list.removeWhere((f) => f.id == id);
    if (list.length == before) return false;
    _saveFacts(list);
    return true;
  }

  /// Consolidates near-duplicate facts and returns how many duplicates were merged.
  int consolidate() {
    final list = facts;
    final kept = <MemoryFact>[];
    var merged = 0;
    for (final f in list) {
      final toks = _tokens(f.text);
      final dup = kept.where((k) => _norm(k.text) == _norm(f.text) || _isNearDuplicate(toks, _tokens(k.text))).firstOrNull;
      if (dup != null) {
        if (f.text.length > dup.text.length) dup.text = f.text;
        dup.pinned = dup.pinned || f.pinned;
        dup.hits += f.hits + 1;
        dup.updatedAt = max(dup.updatedAt, f.updatedAt);
        merged++;
      } else {
        kept.add(f);
      }
    }
    if (merged > 0) _saveFacts(kept);
    return merged;
  }

  void addEpisode({required String dayKey, required String title, required String summary, List<String> tags = const []}) {
    final list = episodes;
    final now = DateTime.now().millisecondsSinceEpoch;
    list.add(MemoryEpisode(
      id: 'ep_${now}_${Random().nextInt(999)}',
      dayKey: dayKey,
      title: title.trim(),
      summary: summary.trim(),
      tags: tags,
      at: now,
    ));
    _saveEpisodes(list);
  }

  /// BM25-inspired ranked recall across facts, episodes, events, and ScreenMemory.
  List<({String kind, String text, double score, int at})> recall(String query, {int limit = 10, bool includeScreen = true}) {
    final qTokens = _tokens(query);
    final now = DateTime.now().millisecondsSinceEpoch;
    final scored = <({String kind, String text, double score, int at})>[];

    double rankText(String text, int at, {double boost = 1.0}) {
      if (qTokens.isEmpty) {
        // Recency-only ranking when query is empty.
        final ageDays = ((now - at) / 86400000.0).clamp(0, 365);
        return boost * (1.0 / (1.0 + ageDays * 0.1));
      }
      final docToks = _tokens(text);
      if (docToks.isEmpty) return 0;
      var overlap = 0.0;
      for (final qt in qTokens) {
        if (docToks.contains(qt)) {
          overlap += 1.0;
        } else if (docToks.any((dt) => dt.startsWith(qt) || qt.startsWith(dt))) {
          overlap += 0.6;
        }
      }
      if (overlap == 0) return 0;
      final normLen = overlap / (qTokens.length + 0.25 * sqrt(docToks.length));
      final ageDays = ((now - at) / 86400000.0).clamp(0, 365);
      final recency = 1.0 / (1.0 + ageDays * 0.03);
      return normLen * recency * boost;
    }

    for (final f in facts) {
      final s = rankText('${f.category} ${f.text}', f.updatedAt, boost: f.pinned ? 1.8 : 1.2);
      if (s > 0) scored.add((kind: 'fact:${f.category}', text: f.text, score: s, at: f.updatedAt));
    }
    for (final ep in episodes) {
      final s = rankText('${ep.title} ${ep.summary} ${ep.tags.join(' ')}', ep.at, boost: 1.0);
      if (s > 0) scored.add((kind: 'episode:${ep.dayKey}', text: '${ep.title}: ${ep.summary}', score: s, at: ep.at));
    }
    for (final ev in state.events.reversed.take(120)) {
      final s = rankText('${ev.kind} ${ev.summary}', ev.at, boost: 0.75);
      if (s > 0) scored.add((kind: 'event:${ev.kind}', text: ev.summary, score: s, at: ev.at));
    }
    if (includeScreen) {
      for (final line in ScreenMemory.instance.search(query, limit: 6)) {
        final s = rankText(line, now, boost: 0.9);
        if (s > 0) scored.add((kind: 'screen', text: line, score: s, at: now));
      }
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit).toList();
  }

  /// Compact memory block injected into every Core turn: pinned facts + top query-relevant memories + Soul & Body brief.
  String promptContext(String currentInput, {int maxPinned = 8, int maxRecall = 6}) {
    final b = StringBuffer();
    final sb = SoulBodyProfile(state.ext).cloudBrief();
    if (sb.isNotEmpty) b.writeln(sb);
    final pinned = facts.where((f) => f.pinned).take(maxPinned).toList();
    if (pinned.isNotEmpty) {
      b.writeln('PINNED MEMORY:');
      for (final f in pinned) {
        b.writeln('- [${f.category}] ${f.text}');
      }
    }
    final hits = recall(currentInput, limit: maxRecall);
    final pinnedTexts = pinned.map((p) => p.text).toSet();
    final freshHits = hits.where((h) => !pinnedTexts.contains(h.text)).toList();
    if (freshHits.isNotEmpty) {
      b.writeln('RELEVANT MEMORY:');
      for (final h in freshHits) {
        b.writeln('- (${h.kind}) ${h.text}');
      }
    }
    return b.toString().trim();
  }

  /// Renders the full ICM workspace as a map of relative paths -> file content (folders as agent architecture).
  Map<String, String> buildIcmFiles() {
    final sb = SoulBodyProfile(state.ext);
    final files = <String, String>{};
    files['AGENTS.md'] = '''# HES ICM Workspace

This workspace follows ICM (Interpretable Context Methodology): folders carry context scoping, plain Markdown carries state.
Any agent (HES Core, Claude Code, Antigravity, Hermes on Assimilis) can orient from these files alone.

## Layout
- `00_profile/SOUL_BODY.md` — Owner identity, body, values, focus traps, 90-day Boss Goal.
- `01_memory/FACTS.md` — Categorized long-term facts (pinned first).
- `01_memory/EPISODES.md` — Episodic timeline and daily takeaways.
- `02_skills/` — Custom playbooks learned or written by the player.
- `03_scripts/` — Saved phone automation scripts & recorded macros.
- `04_overlays/` — Programmable overlays, popups, interactive popup-games & trigger rules.
''';
    files['00_profile/SOUL_BODY.md'] = sb.toMarkdown();

    final fb = StringBuffer('# HES Memory Facts (${facts.length})\n\n');
    final sorted = [...facts]..sort((a, b) => (b.pinned ? 1 : 0).compareTo(a.pinned ? 1 : 0));
    for (final f in sorted) {
      fb.writeln('- ${f.pinned ? '📌 ' : ''}`[${f.category}]` ${f.text} _(src: ${f.source})_');
    }
    files['01_memory/FACTS.md'] = fb.toString();

    final eb = StringBuffer('# HES Episodic Timeline (${episodes.length})\n\n');
    for (final ep in episodes.reversed) {
      eb.writeln('## ${ep.dayKey} — ${ep.title}\n${ep.summary}\n');
    }
    files['01_memory/EPISODES.md'] = eb.toString();

    for (final k in (state.ext['skills'] as List? ?? const []).whereType<Map>()) {
      final name = '${k['name'] ?? 'skill'}';
      files['02_skills/$name.md'] = '---\nname: $name\nwhen: ${k['when'] ?? ''}\ntriggers: ${(k['triggers'] as List? ?? const []).join(', ')}\n---\n${k['body'] ?? ''}\n';
    }
    for (final sc in (state.ext['scripts'] as List? ?? const []).whereType<Map>()) {
      final id = '${sc['id'] ?? sc['name'] ?? 'script'}'.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      files['03_scripts/$id.json'] = const JsonEncoder.withIndent('  ').convert(sc);
    }
    for (final ov in (state.ext['overlays'] as List? ?? const []).whereType<Map>()) {
      final id = '${ov['id'] ?? ov['name'] ?? 'overlay'}'.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      files['04_overlays/$id.json'] = const JsonEncoder.withIndent('  ').convert(ov);
    }
    return files;
  }

  /// Writes the ICM folder tree to disk under `<appDocs>/hes_icm/` so Built-in Linux CLIs & sync can read it directly.
  Future<Directory> syncToDisk() async {
    final base = Directory('${(await getApplicationDocumentsDirectory()).path}/hes_icm');
    final files = buildIcmFiles();
    for (final entry in files.entries) {
      final f = File('${base.path}/${entry.key}');
      await f.parent.create(recursive: true);
      await f.writeAsString(entry.value, flush: true);
    }
    return base;
  }

  /// Exports the entire ICM workspace as a portable `.hes.zip` archive.
  Future<File> exportZip() async {
    final archive = Archive();
    final files = buildIcmFiles();
    for (final entry in files.entries) {
      final bytes = utf8.encode(entry.value);
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    final zipBytes = ZipEncoder().encode(archive);
    final dir = await getTemporaryDirectory();
    final out = File('${dir.path}/hes-icm-${DateTime.now().millisecondsSinceEpoch}.zip');
    await out.writeAsBytes(zipBytes, flush: true);
    return out;
  }

  static double _jaccard(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return 0;
    final inter = a.intersection(b).length;
    final union = a.union(b).length;
    return union == 0 ? 0 : inter / union;
  }
}
