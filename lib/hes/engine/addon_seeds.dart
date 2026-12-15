/// Forge seeds: complete, tested starting points for everyday tools, so "make me a calculator", "a unit converter",
/// "a notes pad" or "a browser HES can drive" produce a working add-on in one go, offline, with no model. They are
/// never pre-installed: the forge installs one only when the player asks, as a normal add-on (versions, EVOLVE, FIX,
/// rollback, permissions), and from then on it evolves like any forged add-on.
class AddonSeed {
  final String id;
  final String name;
  final String description;
  final String domain;
  /// "app" (an HTML add-on in the sandbox) or "browser" (a native web view HES can read and drive).
  final String kind;
  final RegExp words;
  final bool fullscreen;
  const AddonSeed(this.id, this.name, this.description, this.domain, this.words, {this.kind = 'app', this.fullscreen = false});

  String get asset => 'assets/seeds/$id.html';
}

class AddonSeeds {
  AddonSeeds._();

  static final all = [
    AddonSeed('calculator', 'Calculator', 'Scientific calculator: history, memory, degrees/radians. HES can calculate in it.', 'tools',
        RegExp(r'^(?:scientific |simple |basic )?(?:calc|calculator)$')),
    AddonSeed('unit_converter', 'Unit Converter', 'Length, mass, temperature, volume, area, speed, time, data, energy, pressure.', 'tools',
        RegExp(r'^(?:unit |units |measurement )?(?:converter|conversion|convertor)$|^convert units$|^unit converter$')),
    AddonSeed('notes', 'Notes', 'A notes pad: search, pin, colours, share. HES can add, read and search notes.', 'tools',
        RegExp(r'^(?:notes?|notes? ?pad|notes? app|note taker|notebook|scratch ?pad)$')),
    AddonSeed('browser', 'Browser', 'A web browser with a URL bar that HES can read and click in. The Website Shield applies.', 'tools',
        RegExp(r'^(?:web )?browser$|^(?:a )?web ?view$|^internet$'),
        kind: 'browser', fullscreen: true),
    AddonSeed('hologram_3d', '3D Hologram', 'Interactive 3D wireframe hologram studio (reactor, torus, DNA, car, globe) with explode mode and 30fps WebM video recording.', 'creative',
        RegExp(r'^(?:3d )?hologram(?: studio| viewer)?$|^hologram video$'),
        fullscreen: true),
    AddonSeed('cyber_racer_3d', 'Cyber Racer 3D', 'Offline 3D neon highway car racing game with nitro boost, traffic AI and high-score tracking.', 'games',
        RegExp(r'^(?:3d )?(?:car |cyber )?(?:racer|racing|car) game$|^cyber racer$'),
        fullscreen: true),
    AddonSeed('code_ide', 'Pocket Code IDE', 'Offline HTML/CSS/JS/3D Canvas code editor with live sandbox preview and error console.', 'tools',
        RegExp(r'^(?:pocket )?(?:code )?(?:ide|editor|sandbox|playground)$'),
        fullscreen: true),
  ];

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .replaceAll(RegExp(r'\b(a|an|the|my|me|hes|app|please|simple|little|small|quick|that|which|can|drive|use)\b'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// The seed for a build request, when the request is plainly that tool ("Calculator", "a notes pad"). A request
  /// with more in it ("a calculator for loan repayments") is not a seed job: the builder writes that one.
  static AddonSeed? match(String name, [String brief = '']) {
    final n = _norm(name);
    for (final s in all) {
      if (s.words.hasMatch(n)) return s;
    }
    if (brief.trim().isEmpty) return null;
    final b = _norm(brief);
    for (final s in all) {
      if (s.words.hasMatch(b)) return s;
    }
    return null;
  }

  static AddonSeed? byId(String id) => all.where((s) => s.id == id).firstOrNull;

  /// What the owner asked for beyond the plain tool, for the builder to add after the seed is in ("" when nothing):
  /// "a calculator" → "", "a calculator that also does loan repayments" → that whole wish.
  static String wish(AddonSeed s, String brief) {
    final b = brief.trim();
    if (b.isEmpty || b == s.description || b.startsWith('HES seed')) return '';
    if (match(b) == s) return '';
    final extra = _norm(b).split(' ').where((w) => w.isNotEmpty && !s.words.hasMatch(w) && !_filler.contains(w)).toList();
    return extra.length < 3 ? '' : b;
  }

  static const _filler = {'scientific', 'basic', 'unit', 'units', 'notes', 'note', 'pad', 'web', 'for', 'with', 'and', 'to', 'of', 'in', 'on', 'it', 'is', 'i', 'want', 'need', 'make', 'build', 'create', 'give', 'get', 'tool', 'one'};

  /// "make me a calculator", "I need a unit converter", "give me a notes pad", "build a browser": the seed, or null.
  /// ("open …" is left alone: it launches the phone's own apps.)
  static AddonSeed? fromRequest(String text) {
    final m = RegExp(r'^(?:hey hes,? |hes,? )?(?:can you |could you |please )?(?:make|build|create|give|get|forge|install|add)(?: me| us)? (.+?)(?: (?:app|for me|please|now))?[.!?]*$|^i (?:need|want) (.+?)[.!?]*$')
        .firstMatch(text.trim().toLowerCase());
    if (m == null) return null;
    final what = (m.group(1) ?? m.group(2) ?? '').replaceFirst(RegExp(r'^(?:a|an|the|my) '), '');
    return match(what);
  }

  /// The forge design for a seed. [html] is the seed file (empty for the browser, which is native).
  static Map<String, dynamic> design(AddonSeed s, String html) => {
        'name': s.name,
        'kind': s.kind == 'browser' ? 'browser' : 'app',
        'domain': s.domain,
        'description': s.description,
        'fields': const [],
        'views': [
          {'kind': 'html'}
        ],
        if (html.isNotEmpty) 'html': html,
        'screen': {'fullscreen': s.fullscreen},
        'brief': 'HES seed: ${s.description}',
        'why': 'seed',
        'builtBy': 'HES seed',
      };
}
