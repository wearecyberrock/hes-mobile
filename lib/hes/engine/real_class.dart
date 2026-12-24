import 'models.dart';

/// The class a player gets from what they aim to be in real life: "I want to be a doctor" gives the class Doctor.
/// Any aim works; the table only tidies common wordings ("medicine", "coding") and says which stats the work leans on.
/// The class names the aim, not a licence: the subclass says how far along the player is.
class RealClass {
  final String name;
  final StatId stat; // what this work leans on most
  const RealClass(this.name, this.stat);

  /// Looked up in order, so the narrow ones come first.
  static final _known = <(RegExp, RealClass)>[
    for (final (words, name, stat) in const [
      (r'nurs(?:e|ing)', 'Nurse', StatId.WIS),
      (r'vet(?:erinar(?:y|ian))?', 'Veterinarian', StatId.INT),
      (r'dentist(?:ry)?', 'Dentist', StatId.INT),
      (r'pharmac(?:y|ist)', 'Pharmacist', StatId.INT),
      (r'surgeon|surgery', 'Surgeon', StatId.INT),
      (r'doctor|medicine|physician|medical', 'Doctor', StatId.INT),
      (r'psycholog(?:y|ist)|therap(?:y|ist)|counsell?or', 'Therapist', StatId.WIS),
      (r'cyber ?security(?: (?:engineer|analyst|expert|specialist))?|(?:ethical )?hack(?:er|ing)|pen(?:etration)? ?test(?:er|ing)', 'Cybersecurity Engineer', StatId.INT),
      (r'(?:ai|machine learning|ml)(?: (?:engineer|researcher|scientist))?', 'AI Engineer', StatId.INT),
      (r'data (?:science|scientist|analyst|analysis)', 'Data Scientist', StatId.INT),
      (r'game (?:dev(?:eloper|elopment)?|design(?:er)?|maker)', 'Game Developer', StatId.INT),
      (r'(?:software|web|app|mobile) ?(?:engineer(?:ing)?|dev(?:eloper|elopment)?|architect)|programm(?:er|ing)|cod(?:er|ing)|computer sci(?:ence|entist)', 'Software Engineer', StatId.INT),
      (r'electrician|electrical installation', 'Electrician', StatId.INT),
      (r'mechanic', 'Mechanic', StatId.STR),
      (r'plumb(?:er|ing)', 'Plumber', StatId.STR),
      (r'carpent(?:er|ry)|joiner', 'Carpenter', StatId.STR),
      (r'builder|construction', 'Builder', StatId.STR),
      (r'architect(?:ure)?', 'Architect', StatId.INT),
      (r'(?:electrical|mechanical|civil|chemical|robotics?) engineer(?:ing)?|engineer(?:ing)?', 'Engineer', StatId.INT),
      (r'pilot|flying planes', 'Pilot', StatId.DSC),
      (r'law(?:yer)?|attorney|barrister', 'Lawyer', StatId.WIS),
      (r'account(?:ant|ing)', 'Accountant', StatId.WIS),
      (r'quant|trad(?:er|ing)|invest(?:or|ing)|finance|banker', 'Investor', StatId.WIS),
      (r'teach(?:er|ing)|professor|lecturer', 'Teacher', StatId.CHA),
      (r'entrepreneur|founder|business(?: ?(?:wo)?man| owner)?|ceo', 'Founder', StatId.WIS),
      (r'sales(?:person|man|woman)?', 'Dealmaker', StatId.CHA),
      (r'police(?: ?officer)?|soldier|army|military|firefight(?:er|ing)', 'Guardian', StatId.STR),
      (r'athlete|footballer|football|runner|sprinter|basketball(?: player)?|boxer|cricketer', 'Athlete', StatId.STR),
      (r'(?:personal )?trainer|fitness coach|bodybuild(?:er|ing)', 'Trainer', StatId.STR),
      (r'chef|cook(?:ing)?|baker', 'Chef', StatId.VIT),
      (r'farm(?:er|ing)|agricultur(?:e|ist)', 'Farmer', StatId.VIT),
      (r'music(?:ian)?|singer|rapper|producer|dj', 'Musician', StatId.CHA),
      (r'actor|actress|acting|model(?:ling)?', 'Performer', StatId.CHA),
      (r'youtuber?|content creat(?:or|ion)|influencer|film ?maker|video editor', 'Creator', StatId.CHA),
      (r'writ(?:er|ing)|author|poet|journalist', 'Writer', StatId.WIS),
      (r'animat(?:or|ion)', 'Animator', StatId.CHA),
      (r'artist|art|paint(?:er|ing)|draw(?:er|ing)|illustrat(?:or|ion)|sculpt(?:or|ure)', 'Artist', StatId.CHA),
      (r'design(?:er)?', 'Designer', StatId.CHA),
      (r'barber|hairdresser|cosmetolog(?:y|ist)|make ?up artist', 'Stylist', StatId.CHA),
      (r'scien(?:ce|tist)|physic(?:s|ist)|chemist(?:ry)?|biolog(?:y|ist)|astronaut|mathematician|maths?', 'Scientist', StatId.INT),
      (r'priest|pastor|minister', 'Minister', StatId.WIS),
    ])
      (RegExp('^(?:$words)\$', caseSensitive: false), RealClass(name, stat)),
  ];

  static final _lead = RegExp(
      r"^(?:my (?:aim|goal|dream)(?: in life)? is |i(?:'m| am) (?:aiming|trying|going|studying|training) |i (?:want|aim|plan|hope|would like) |i'?d like )?"
      r'(?:to )?(?:(?:be(?:come)?|do|study|work as|as|for)\s+)?(?:an? |the )?(?:(?:great|top|professional|good|successful|really good|best|1%) )?',
      caseSensitive: false);

  /// True when every part of [aim] is work this table knows ("a doctor", not "happy").
  static bool known(String aim) {
    final parts = _split(aim).map((x) => x.replaceFirst(_lead, '').replaceAll(RegExp(r'[.!?]+$'), '').trim()).toList();
    return parts.isNotEmpty && parts.every((t) => _known.any((k) => k.$1.hasMatch(t)));
  }

  static List<String> _split(String aim) =>
      aim.split(RegExp(r'\s*(?:,|/|;|&|\band\b|\bplus\b)\s*', caseSensitive: false)).map((x) => x.trim()).where((x) => x.isNotEmpty).toList();

  static RealClass? _one(String raw) {
    final t = raw.trim().replaceFirst(_lead, '').replaceAll(RegExp(r'[.!?]+$'), '').trim();
    if (t.length < 2) return null;
    for (final (re, c) in _known) {
      if (re.hasMatch(t)) return c;
    }
    final words = t.split(RegExp(r'\s+')).take(4).map((w) => w == w.toLowerCase() ? '${w[0].toUpperCase()}${w.substring(1)}' : w).join(' ');
    return RealClass(words.length > 32 ? words.substring(0, 32).trim() : words, StatId.INT);
  }

  /// One class, or two when the player aims at two things ("cybersecurity and art").
  static (RealClass, RealClass?)? of(String aim) {
    final parts = _split(aim).map(_one).whereType<RealClass>().toList();
    if (parts.isEmpty) return null;
    final second = parts.skip(1).where((c) => c.name != parts.first.name).firstOrNull;
    return (parts.first, second);
  }

  /// How far along: shown as the subclass when the player has one aim.
  static String stage(int level) => level >= 60
      ? 'Master'
      : level >= 40
          ? 'Expert'
          : level >= 20
              ? 'Practitioner'
              : level >= 8
                  ? 'Apprentice'
                  : 'Novice';
}
