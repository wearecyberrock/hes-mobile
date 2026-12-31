/// Add-on permissions: what a forged add-on may reach beyond its sealed web view.
///
/// An add-on's web view stays sealed (`connect-src 'none'`): it never touches the network itself. When it needs more
/// (the GPS fix, map tiles, a picture from the web, YouTube results, the camera, a file), it asks HES through the
/// bridge, and HES does the work and hands back data (data: URLs, plain objects). Each capability must be declared in
/// the add-on's design (`perms`), or found in its code, and the owner approves it once per add-on. Approvals live on the
/// add-on (`grants`), show in its settings and can be revoked. Every use is rate-limited and logged.
///
/// Pure Dart: the checks, the limits and the log are tested without a phone. The fetching itself is in
/// `tools/addon_fetch.dart`.
class AddonPerms {
  AddonPerms._();

  /// Every capability an add-on can ask for, and what the owner is told it means.
  static const all = <String, String>{
    'location': 'your current GPS position',
    'map_tiles': 'OpenStreetMap map tiles (HES downloads them and caches them)',
    'web_images': 'pictures from web addresses it names (HES downloads them, 2 MB at most each)',
    'youtube': 'YouTube search results, and opening a video in YouTube',
    'camera': 'a photo from the camera (you press the shutter each time)',
    'files': 'a file you pick (you choose it each time)',
    'multiplayer': 'local Bluetooth & Wi-Fi peer-to-peer multiplayer rooms (offline, no internet)',
    'alerts': 'popups on top of any app at times it sets, even with HES closed (you can remove them in System → Popups)',
    'calendar': 'your calendar and plan: what is on and when you are free',
    'actions': 'things HES can do: quests, reminders, plans, messages, phone jobs. Anything that reaches other people or changes something outside HES shows you exactly what, and waits for your yes, every time',
    'my_data': 'what HES knows: your quests, people, decisions and money totals. Never the vault or where you have been. It cannot use web pictures, YouTube or multiplayer at the same time, so nothing leaks out',
    'drive': 'its own note in your Google Drive memory folder (it reads and writes only that one)',
    'home': 'a small tile on your home page',
    'background': 'running for a few seconds now and then while it is closed (HES has to be running)',
  };

  /// Short names for the settings screen.
  static const labels = <String, String>{
    'location': 'Location',
    'map_tiles': 'Map tiles',
    'web_images': 'Web images',
    'youtube': 'YouTube',
    'camera': 'Camera',
    'files': 'Files',
    'multiplayer': 'Local Multiplayer',
    'alerts': 'Popups',
    'calendar': 'Calendar',
    'actions': 'HES actions',
    'my_data': 'Your HES data',
    'drive': 'Drive note',
    'home': 'Home tile',
    'background': 'Works while closed',
  };

  /// An add-on that reads private things may not also use anything that sends words out by itself.
  static const private = {'my_data', 'calendar'}, leaky = {'web_images', 'youtube', 'multiplayer'};

  /// Why [perm] cannot be used by this add-on, because of what else it may do. Null when it is fine.
  static String? clash(Map addon, String perm) {
    final has = ((addon['perms'] as List?) ?? const []).map((x) => '$x').where((p) => status(addon, p) == 'granted').toSet();
    if (leaky.contains(perm) && has.any(private.contains)) return '${labels[perm]} is off while this add-on can read ${has.where(private.contains).map((p) => labels[p]).join(' and ')}';
    if (private.contains(perm) && has.any(leaky.contains)) return '${labels[perm]} is off while this add-on can use ${has.where(leaky.contains).map((p) => labels[p]).join(' and ')}';
    return null;
  }

  /// Per add-on: at most this many uses a minute and a day.
  static const limits = <String, ({int perMinute, int perDay})>{
    'location': (perMinute: 6, perDay: 300),
    'map_tiles': (perMinute: 150, perDay: 3000),
    'web_images': (perMinute: 20, perDay: 300),
    'youtube': (perMinute: 4, perDay: 40),
    'camera': (perMinute: 4, perDay: 40),
    'files': (perMinute: 4, perDay: 40),
    'multiplayer': (perMinute: 1800, perDay: 200000),
    'alerts': (perMinute: 10, perDay: 100),
    'calendar': (perMinute: 10, perDay: 200),
    'actions': (perMinute: 4, perDay: 40),
    'my_data': (perMinute: 10, perDay: 200),
    'drive': (perMinute: 4, perDay: 60),
    'home': (perMinute: 10, perDay: 500),
    'background': (perMinute: 2, perDay: 100),
  };

  /// The bridge functions that need each capability (an add-on that calls one needs it, declared or not).
  static const bridgeCalls = <String, List<String>>{
    'location': ['hesLocation('],
    'map_tiles': ['hesTile('],
    'web_images': ['hesImage('],
    'youtube': ['hesYoutube(', 'hesOpenYoutube('],
    'camera': ['hesCamera('],
    'files': ['hesPickFile('],
    'multiplayer': ['hesPeer.'],
    'alerts': ['hesAlert(', 'hesAlertCancel(', 'hesAlertBump(', 'hesAlerts('],
    'calendar': ['hesCalendar('],
    'actions': ['hesDo(', 'hesLater('],
    'my_data': ['hesRead('],
    'drive': ['hesDriveSave(', 'hesDriveRead('],
    'home': ['hesHome('],
    'background': ['hesOnTick(', 'hesBackground('],
  };

  static String? norm(Object? p) {
    final t = '${p ?? ''}'.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    const alias = {
      'gps': 'location',
      'maps': 'map_tiles',
      'map': 'map_tiles',
      'tiles': 'map_tiles',
      'osm': 'map_tiles',
      'images': 'web_images',
      'image': 'web_images',
      'photos_web': 'web_images',
      'videos': 'youtube',
      'video': 'youtube',
      'photo': 'camera',
      'file': 'files',
      'p2p': 'multiplayer',
      'lan': 'multiplayer',
      'bluetooth': 'multiplayer',
      'wifi_direct': 'multiplayer',
      'peer': 'multiplayer',
      'coop': 'multiplayer',
      'alert': 'alerts',
      'popup': 'alerts',
      'popups': 'alerts',
      'reminders': 'alerts',
      'plan': 'calendar',
      'action': 'actions',
      'do': 'actions',
      'data': 'my_data',
      'memory': 'my_data',
      'google_drive': 'drive',
      'cloud': 'drive',
      'tile': 'home',
      'home_tile': 'home',
      'widget': 'home',
      'closed': 'background',
    };
    final k = alias[t] ?? t;
    return all.containsKey(k) ? k : null;
  }

  /// The capabilities its code uses.
  static Set<String> detect(String html) => {
        for (final e in bridgeCalls.entries)
          if (e.value.any(html.contains)) e.key,
      };

  /// What a design asks for: its `perms` list (unknown names dropped) plus what its code uses. Sorted, stable.
  static List<String> declared(Object? perms, {String html = ''}) {
    final out = <String>{
      for (final p in (perms is List ? perms : const [])) ?norm(p),
      ...detect(html),
    };
    return all.keys.where(out.contains).toList();
  }

  /// granted · denied · ask (declared, not decided yet) · undeclared.
  static String status(Map addon, String perm) {
    final perms = (addon['perms'] as List?) ?? const [];
    if (!perms.contains(perm)) return 'undeclared';
    final g = addon['grants'];
    if (g is! Map || g[perm] is! Map) return 'ask';
    return (g[perm] as Map)['allow'] == true ? 'granted' : 'denied';
  }

  /// The owner's decision for one capability of one add-on. Revoking is `allow: false`.
  static void decide(Map addon, String perm, {required bool allow, required int at}) {
    final g = addon['grants'] is Map ? Map<String, dynamic>.from(addon['grants'] as Map) : <String, dynamic>{};
    g[perm] = {'allow': allow, 'at': at};
    addon['grants'] = g;
  }

  /// Forget a decision, so the add-on asks again next time.
  static void reset(Map addon, String perm) {
    final g = addon['grants'];
    if (g is Map) g.remove(perm);
  }

  /// What the add-on itself may see: each declared capability and its state.
  static Map<String, String> view(Map addon) => {for (final p in ((addon['perms'] as List?) ?? const []).map((x) => '$x')) p: status(addon, p)};

  // ── Addresses ──

  static final _ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');

  /// Hosts an add-on must never make HES fetch from: the phone itself and the home network.
  static bool privateHost(String host) {
    final h = host.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    if (h.isEmpty || h == 'localhost' || h.endsWith('.localhost') || h.endsWith('.local') || h.endsWith('.internal') || h.endsWith('.lan') || h.endsWith('.home.arpa')) return true;
    if (!h.contains('.') && !h.contains(':')) return true; // a bare name: something on the local network
    final m = _ipv4.firstMatch(h);
    if (m != null) {
      final o = [for (var i = 1; i <= 4; i++) int.parse(m.group(i)!)];
      if (o.any((x) => x > 255)) return true;
      return o[0] == 0 || o[0] == 10 || o[0] == 127 || (o[0] == 169 && o[1] == 254) || (o[0] == 172 && o[1] >= 16 && o[1] <= 31) || (o[0] == 192 && o[1] == 168) || (o[0] == 100 && o[1] >= 64 && o[1] <= 127) || o[0] >= 224;
    }
    if (h.contains(':')) return true; // IPv6 literals: refused outright (loopback, link-local, ULA are all easy to hide)
    return false;
  }

  /// Why HES will not fetch [url] as a picture, or null when it may.
  static String? imageUrlProblem(String url) {
    if (url.length > 2000) return 'that address is too long';
    final u = Uri.tryParse(url.trim());
    if (u == null || !u.hasScheme) return 'that is not a web address';
    if (u.scheme != 'https') return 'only https pictures can be fetched';
    if (u.userInfo.isNotEmpty) return 'addresses with a login in them are refused';
    if (privateHost(u.host)) return 'addresses on the phone or the home network are refused';
    if (u.hasPort && u.port != 443) return 'only the normal https port is allowed';
    return null;
  }

  static const youtubeHosts = {'youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com', 'youtu.be'};
  static const youtubeImageHosts = {'i.ytimg.com', 'i9.ytimg.com', 'img.youtube.com'};

  /// The YouTube address to open, or null when [url] is not a YouTube video, channel, playlist or search.
  static Uri? youtubeLink(String url) {
    final u = Uri.tryParse(url.trim());
    if (u == null || u.scheme != 'https' || !youtubeHosts.contains(u.host.toLowerCase())) return null;
    return u;
  }

  /// Tile coordinates the OSM server serves (zoom 0–19). Null when fine.
  static String? tileProblem(Object? z, Object? x, Object? y) {
    if (z is! num || x is! num || y is! num) return 'a tile needs numbers z, x, y';
    if (z != z.roundToDouble() || x != x.roundToDouble() || y != y.roundToDouble()) return 'tile numbers must be whole';
    final zi = z.toInt();
    if (zi < 0 || zi > 19) return 'zoom goes from 0 to 19';
    final n = 1 << zi;
    if (x < 0 || y < 0 || x >= n || y >= n) return 'that tile is off the map';
    return null;
  }

  static const osmAttribution = '© OpenStreetMap contributors';
}

/// Counts, limits and logs every capability use. Per minute in memory, per day on the add-on (`permUse`), and a log
/// of the last [keepLog] uses in `state.ext['addonFetchLog']`.
class AddonGate {
  static const keepLog = 400;

  final int Function() now;
  final Map<String, dynamic> Function() _ext;
  final Map<String, List<int>> _window = {};

  /// [ext] is read on every use (the state can be replaced by a restore).
  AddonGate(this._ext, {int Function()? now}) : now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  Map<String, dynamic> get ext => _ext();

  static String day(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }

  static String _id(Map addon) => '${addon['id'] ?? addon['name']}';

  /// Lets one use through, or says why not (not approved, or over a limit). Counts it when it goes through.
  String? take(Map addon, String perm) {
    final st = AddonPerms.status(addon, perm);
    if (st == 'undeclared') return '${AddonPerms.labels[perm] ?? perm} is not one of this add-on\'s permissions';
    if (st == 'denied') return '${AddonPerms.labels[perm] ?? perm} is turned off for this add-on (its settings can turn it on)';
    if (st == 'ask') return '${AddonPerms.labels[perm] ?? perm} is waiting for the owner\'s approval';
    final clash = AddonPerms.clash(addon, perm);
    if (clash != null) return clash;
    final lim = AddonPerms.limits[perm]!;
    final t = now();
    final key = '${_id(addon)}|$perm';
    final w = _window.putIfAbsent(key, () => [])..removeWhere((x) => t - x >= 60000);
    if (w.length >= lim.perMinute) return 'too fast: ${lim.perMinute} a minute at most';
    final d = day(t);
    final use = addon['permUse'] is Map && (addon['permUse'] as Map)['day'] == d ? Map<String, dynamic>.from(addon['permUse'] as Map) : <String, dynamic>{'day': d};
    final n = (use[perm] as num?)?.toInt() ?? 0;
    if (n >= lim.perDay) return '${lim.perDay} a day at most: try again tomorrow';
    use[perm] = n + 1;
    addon['permUse'] = use;
    w.add(t);
    return null;
  }

  /// One line in the log. [what] is the address, query or tile; [result] says how it went.
  void log(Map addon, String perm, String what, {required bool ok, String result = '', int bytes = 0}) {
    final l = ext['addonFetchLog'] is List ? ext['addonFetchLog'] as List : (ext['addonFetchLog'] = <dynamic>[]);
    l.add({
      'at': now(),
      'addon': _id(addon),
      'name': '${addon['name'] ?? ''}',
      'perm': perm,
      'what': what.length > 160 ? '${what.substring(0, 160)}…' : what,
      'ok': ok,
      if (result.isNotEmpty) 'result': result.length > 120 ? '${result.substring(0, 120)}…' : result,
      if (bytes > 0) 'bytes': bytes,
    });
    if (l.length > keepLog) l.removeRange(0, l.length - keepLog);
  }

  /// The log for one add-on (or all), newest first.
  List<Map<String, dynamic>> entries({Map? addon, int limit = 200}) {
    final l = ext['addonFetchLog'] is List ? (ext['addonFetchLog'] as List).whereType<Map>() : const <Map>[];
    final id = addon == null ? null : _id(addon);
    return [for (final x in l.toList().reversed) if (id == null || x['addon'] == id) x.cast<String, dynamic>()].take(limit).toList();
  }
}
