/// SCAM CHECK: the tricks a message uses, found by rules, so it works offline and an answer never depends on the
/// message talking the AI round.
class ScamCheck {
  final int score; // 0 to 100
  final List<String> signs;
  const ScamCheck(this.score, this.signs);
  String get verdict => score >= 60 ? 'SCAM, almost surely' : (score >= 30 ? 'Careful: this could be a scam' : 'I see no usual scam signs');

  static final _rules = <(int, RegExp, String)>[
    (35, RegExp(r'\b(otp|one[- ]time (?:code|password)|verification code|security code|pin (?:number|code)|\d-digit code)\b.{0,60}\b(send|share|give|forward|tell|reply|provide)\b|\b(send|share|give|forward|tell|reply with|provide)\b.{0,60}\b(otp|one[- ]time|verification code|security code|\d-digit code|pin\b|password)', caseSensitive: false, dotAll: true), 'It asks for a code or password. Nobody real ever needs that.'),
    (30, RegExp(r'\b(gift ?cards?|itunes card|google play card|steam card|western union|moneygram|crypto|bitcoin|usdt|cash ?app|zelle)\b', caseSensitive: false), 'It wants money in a way that cannot be taken back.'),
    (25, RegExp(r'\b(you(?:.ve| have)? won|winner|lottery|prize|inheritance|unclaimed|lucky)\b', caseSensitive: false), 'It says you won or are owed money.'),
    (20, RegExp(r'\b(urgent|immediately|within \d+ ?(?:hours?|minutes?|hrs?)|act now|final (?:notice|warning)|last chance|expires? today|suspended|will be (?:closed|blocked|locked|disconnected))\b', caseSensitive: false), 'It rushes or scares you.'),
    (25, RegExp(r'\b(processing|clearance|customs|release|delivery|registration|activation|refundable) fee\b|\bpay\b.{0,30}\b(first|upfront|before)\b|\bdeposit\b.{0,40}\b(first|before|secure|hold)\b', caseSensitive: false, dotAll: true), 'You must pay first to get something.'),
    (20, RegExp(r'\b(new number|changed my number|lost my phone|phone (?:broke|is broken|fell))\b', caseSensitive: false), 'It says a known person has a new number. Call the old number first.'),
    (20, RegExp(r"\b(keep (?:this|it) (?:a )?secret|don'?t tell|do not tell|confidential)\b", caseSensitive: false), 'It asks you to keep it secret.'),
    (25, RegExp(r'\b(guaranteed|double your|100% profit|risk[- ]free|\d+% (?:daily|weekly)|passive income)\b', caseSensitive: false), 'It promises easy or sure money.'),
    (20, RegExp(r'\b(no experience|work from home|part[- ]time job)\b.{0,120}\b(\$|usd|jmd|per day|daily|whatsapp|telegram)', caseSensitive: false, dotAll: true), 'It is a job offer that sounds too easy.'),
    (30, RegExp(r'\b(anydesk|teamviewer|quick ?support|remote (?:access|control)|install this app|\.apk\b)', caseSensitive: false), 'It wants an app on your phone, or control of it.'),
    (20, RegExp(r'https?://(?:[^\s/]*@|\d+\.\d+\.\d+\.\d+|(?:bit\.ly|tinyurl\.com|t\.co|cutt\.ly|is\.gd|rb\.gy|shorturl\.at)/)', caseSensitive: false), 'The link hides where it really goes.'),
    (25, RegExp(r'https?://[^\s/]*\b(ncb|scotia|jmmb|sagicor|jncb|paypal|amazon|dhl|fedex|ups|whatsapp|netflix|digicel|flow|taj|nht)[^\s/]*-[^\s/]*\.|https?://[^\s/]*\.(?:xyz|top|click|loan|icu|cfd|sbs|rest)\b', caseSensitive: false), 'The web address only looks like a real company.'),
  ];

  static ScamCheck of(String text) {
    var n = 0;
    final signs = <String>[];
    for (final (w, r, why) in _rules) {
      if (r.hasMatch(text)) {
        n += w;
        signs.add(why);
      }
    }
    return ScamCheck(n > 100 ? 100 : n, signs);
  }

  @override
  String toString() => '$verdict${signs.isEmpty ? '. That is not proof it is safe: check who sent it.' : ':\n${signs.map((s) => '• $s').join('\n')}\n${score >= 30 ? 'Do not click, pay or send a code. Check with the person or company on a number you already have.' : ''}'}'.trim();
}
