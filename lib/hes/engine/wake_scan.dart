import 'dart:math';

/// "Scan to stop": the wake alarm stops when the player scans a code that lives away from the bed (any barcode in the
/// bathroom, or HES's own QR). There is always a way out: typing [line].
class WakeScan {
  final Map<String, dynamic> ext;
  WakeScan(this.ext);

  static const line = 'I am out of bed and I am starting my day now';

  Map<String, dynamic> get _c {
    final c = ext['wakeScan'];
    if (c is Map<String, dynamic>) return c;
    return ext['wakeScan'] = c is Map ? c.cast<String, dynamic>() : <String, dynamic>{};
  }

  bool get on => _c['on'] == true && code.isNotEmpty;
  set on(bool v) => _c['on'] = v;
  String get code => '${_c['code'] ?? ''}';
  String get place => '${_c['place'] ?? 'bathroom'}';
  void use(String code) => _c['code'] = code.trim();

  /// HES's own code, made once.
  String get own {
    if (_c['own'] is! String) {
      final r = Random.secure();
      _c['own'] = 'HES-WAKE-${List.generate(10, (_) => 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'[r.nextInt(31)]).join()}';
    }
    return '${_c['own']}';
  }

  bool matches(String scanned) => code.isNotEmpty && scanned.trim() == code;

  static String _plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z ]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  static bool typed(String s) => _plain(s) == _plain(line);
}
