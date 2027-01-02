import 'dart:convert';

import 'package:http/http.dart' as http;

/// The weather from Open-Meteo: free, no key, no name. The spot is rounded to about ten kilometres before it is sent.
class Weather {
  Weather._();
  static http.Client client = http.Client();
  static const fresh = 60 * 60000;

  static double _round(double v) => (v * 10).round() / 10;

  static Future<Map<String, dynamic>> _get(String host, String path, Map<String, String> q) async {
    final http.Response r;
    try {
      r = await client.get(Uri.https(host, path, q)).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw Exception('I could not reach the weather. Is there internet?');
    }
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode != 200 || j is! Map) throw Exception('The weather service said no. Try again later.');
    return j.cast<String, dynamic>();
  }

  static Future<({String name, double lat, double lng})?> place(String name) async {
    final l = (await _get('geocoding-api.open-meteo.com', '/v1/search', {'name': name, 'count': '1'}))['results'];
    if (l is! List || l.isEmpty) return null;
    final x = l.first as Map;
    return (name: '${x['name']}${x['country'] == null ? '' : ', ${x['country']}'}', lat: (x['latitude'] as num).toDouble(), lng: (x['longitude'] as num).toDouble());
  }

  /// {at, now: °C, code, days: [{day, code, max, min, rain}], hours: [{t, rain, code}]}
  static Future<Map<String, dynamic>> look(double lat, double lng, {required int now}) async {
    final j = await _get('api.open-meteo.com', '/v1/forecast', {
      'latitude': '${_round(lat)}', 'longitude': '${_round(lng)}', 'timezone': 'auto', 'forecast_days': '7', //
      'current': 'temperature_2m,weather_code', 'daily': 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max', 'hourly': 'precipitation_probability,weather_code',
    });
    final c = j['current'] as Map, d = j['daily'] as Map, h = j['hourly'] as Map;
    List<T> col<T>(Map m, String k) => (m[k] as List).cast<T>();
    final days = col<String>(d, 'time'), hours = col<String>(h, 'time');
    return {
      'at': now, 'now': (c['temperature_2m'] as num).round(), 'code': c['weather_code'], //
      'days': [
        for (var i = 0; i < days.length; i++)
          {'day': days[i], 'code': col<num?>(d, 'weather_code')[i], 'max': col<num?>(d, 'temperature_2m_max')[i]?.round(), 'min': col<num?>(d, 'temperature_2m_min')[i]?.round(), 'rain': col<num?>(d, 'precipitation_probability_max')[i]},
      ],
      'hours': [for (var i = 0; i < hours.length && i < 48; i++) {'t': hours[i], 'rain': col<num?>(h, 'precipitation_probability')[i], 'code': col<num?>(h, 'weather_code')[i]}],
    };
  }

  static String word(Object? code) => switch (code is num ? code.toInt() : -1) {
        0 => 'clear',
        1 || 2 => 'some clouds',
        3 => 'cloudy',
        45 || 48 => 'fog',
        >= 51 && <= 57 => 'drizzle',
        >= 61 && <= 67 => 'rain',
        >= 71 && <= 77 || 85 || 86 => 'snow',
        >= 80 && <= 82 => 'showers',
        >= 95 => 'thunderstorms',
        _ => 'unknown',
      };

  static bool isFresh(Map? w, int now) => w != null && now - ((w['at'] as num?) ?? 0) < fresh;

  /// "Tomorrow", else "Tue 5 Jan": said aloud, 2027-01-05 is no day.
  static String _day(String day, String today) {
    final d = DateTime.tryParse(day), t = DateTime.tryParse(today);
    if (d == null) return day;
    if (t != null && DateTime(t.year, t.month, t.day + 1) == DateTime(d.year, d.month, d.day)) return 'Tomorrow';
    return '${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][d.weekday - 1]} ${d.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]}';
  }

  static String line(Map w, {int days = 1}) {
    final l = [for (final d in (w['days'] as List).take(days)) d as Map], t = l.first;
    final today = 'Now ${w['now']}°, ${word(w['code'])}. Today ${t['min']} to ${t['max']}°, ${t['rain'] ?? 0}% chance of rain.';
    return days == 1 ? today : '$today\n${l.skip(1).map((d) => '${_day('${d['day']}', '${t['day']}')}: ${word(d['code'])}, ${d['min']} to ${d['max']}°, ${d['rain'] ?? 0}% rain').join('\n')}';
  }

  /// "Take an umbrella" when rain is likely within the hours around [when]; '' otherwise or when nothing is known.
  static String umbrella(Map? w, DateTime when, {int hours = 3}) {
    if (w == null || when.millisecondsSinceEpoch - ((w['at'] as num?) ?? 0) > 24 * 3600000) return '';
    var top = 0, storm = false;
    for (final h in (w['hours'] as List).whereType<Map>()) {
      final t = DateTime.tryParse('${h['t']}');
      if (t == null || t.isBefore(when.subtract(const Duration(hours: 1))) || t.isAfter(when.add(Duration(hours: hours)))) continue;
      top = ((h['rain'] as num?) ?? 0) > top ? (h['rain'] as num).toInt() : top;
      storm |= ((h['code'] as num?) ?? 0) >= 95;
    }
    return storm ? 'Thunderstorms are likely.' : top >= 50 ? 'Take an umbrella: $top% chance of rain.' : '';
  }
}
