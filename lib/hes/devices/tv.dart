import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nsd/nsd.dart' as nsd;

/// One television in the house.
class Tv {
  final String kind, name, ip; // cast | roku | samsung | lg
  final int port;
  const Tv(this.kind, this.name, this.ip, [this.port = 0]);
  static const kinds = {'cast': 'Chromecast / Google TV', 'roku': 'Roku', 'samsung': 'Samsung', 'lg': 'LG'};
  Map<String, dynamic> toJson() => {'kind': kind, 'name': name, 'ip': ip, 'port': port};
  static Tv? fromJson(Object? j) => j is Map && kinds.containsKey(j['kind']) && InternetAddress.tryParse('${j['ip']}') != null ? Tv('${j['kind']}', '${j['name']}', '${j['ip']}', (j['port'] as num?)?.toInt() ?? 0) : null;

  static const keys = ['up', 'down', 'left', 'right', 'ok', 'back', 'home', 'play', 'pause', 'volup', 'voldown', 'mute', 'off'];

  /// Looks on this Wi-Fi for about five seconds.
  static Future<List<Tv>> find({Duration wait = const Duration(seconds: 5)}) async {
    final out = <String, Tv>{};
    nsd.Discovery? d;
    RawDatagramSocket? s;
    try {
      try {
        d = await nsd.startDiscovery('_googlecast._tcp', ipLookupType: nsd.IpLookupType.v4);
        d.addServiceListener((x, status) {
          final ip = x.addresses?.firstOrNull?.address, fn = x.txt?['fn'];
          if (status == nsd.ServiceStatus.found && ip != null) out['$ip:${x.port}'] = Tv('cast', fn == null ? '${x.name}' : utf8.decode(fn, allowMalformed: true), ip, x.port ?? 8009);
        });
      } catch (_) {} // no mDNS here: the others may still answer
      try {
        s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        s.listen((ev) {
          final g = ev == RawSocketEvent.read ? s?.receive() : null;
          final t = g == null ? null : fromSsdp(utf8.decode(g.data, allowMalformed: true), g.address.address);
          if (t != null) out[t.ip] ??= t;
        });
        for (final st in const ['roku:ecp', 'urn:samsung.com:device:RemoteControlReceiver:1', 'urn:lge-com:service:webos-second-screen:1']) {
          s.send(utf8.encode('M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: "ssdp:discover"\r\nMX: 2\r\nST: $st\r\n\r\n'), InternetAddress('239.255.255.250'), 1900);
        }
      } catch (_) {}
      await Future<void>.delayed(wait);
    } finally {
      if (d != null) unawaited(nsd.stopDiscovery(d).catchError((_) {}));
      s?.close();
    }
    return out.values.toList();
  }

  @visibleForTesting
  static Tv? fromSsdp(String text, String ip) {
    final t = text.toLowerCase();
    if (t.contains('roku:ecp')) return Tv('roku', 'Roku', ip, 8060);
    if (t.contains('samsung.com:device:remotecontrol')) return Tv('samsung', 'Samsung TV', ip, 8002);
    if (t.contains('webos-second-screen')) return Tv('lg', 'LG TV', ip, 3001);
    return null;
  }
}

/// The remote and the screen of one television. Only addresses on the player's own network.
class TvRemote {
  TvRemote._();
  static const _secure = FlutterSecureStorage();
  static const _wait = Duration(seconds: 8);
  static const _roku = {'up': 'Up', 'down': 'Down', 'left': 'Left', 'right': 'Right', 'ok': 'Select', 'back': 'Back', 'home': 'Home', 'play': 'Play', 'pause': 'Play', 'volup': 'VolumeUp', 'voldown': 'VolumeDown', 'mute': 'VolumeMute', 'off': 'PowerOff'};
  static const _samsung = {'up': 'KEY_UP', 'down': 'KEY_DOWN', 'left': 'KEY_LEFT', 'right': 'KEY_RIGHT', 'ok': 'KEY_ENTER', 'back': 'KEY_RETURN', 'home': 'KEY_HOME', 'play': 'KEY_PLAY', 'pause': 'KEY_PAUSE', 'volup': 'KEY_VOLUP', 'voldown': 'KEY_VOLDOWN', 'mute': 'KEY_MUTE', 'off': 'KEY_POWER'};
  static const _lg = {'up': 'UP', 'down': 'DOWN', 'left': 'LEFT', 'right': 'RIGHT', 'ok': 'ENTER', 'back': 'BACK', 'home': 'HOME', 'play': 'PLAY', 'pause': 'PAUSE', 'volup': 'VOLUMEUP', 'voldown': 'VOLUMEDOWN', 'mute': 'MUTE'};

  /// True for addresses that only exist inside a home network.
  static bool local(String ip) {
    final p = ip.split('.').map(int.tryParse).toList();
    if (p.length != 4 || p.any((x) => x == null)) return false;
    return p[0] == 10 || p[0] == 127 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && p[1]! >= 16 && p[1]! < 32);
  }

  static Future<void> press(Tv tv, String key) async {
    if (!Tv.keys.contains(key)) throw Exception('That remote has no "$key" key.');
    if (!local(tv.ip)) throw Exception('That TV is not on your own network.');
    switch (tv.kind) {
      case 'cast':
        await CastLink.use(tv, (c) => c.key(key));
      case 'roku':
        final c = HttpClient()..connectionTimeout = _wait;
        try {
          final r = await (await c.post(tv.ip, tv.port, '/keypress/${_roku[key]}')).close().timeout(_wait);
          await r.drain<void>();
          if (r.statusCode >= 400) throw Exception('The Roku said no. On it: Settings, System, Advanced system settings, Control by mobile apps, set to Default.');
        } finally {
          c.close(force: true);
        }
      case 'samsung':
        await _samsungDo(tv, {'method': 'ms.remote.control', 'params': {'Cmd': 'Click', 'DataOfCmd': _samsung[key], 'Option': 'false', 'TypeOfRemote': 'SendRemoteKey'}});
      case 'lg':
        if (key == 'off') return _lgDo(tv, 'ssap://system/turnOff', const {});
        await _lgKey(tv, _lg[key]!);
    }
  }

  /// Puts a page on the television.
  static Future<void> open(Tv tv, String url) async {
    if (!local(tv.ip)) throw Exception('That TV is not on your own network.');
    switch (tv.kind) {
      case 'cast':
        await CastLink.use(tv, (c) => c.page(url));
      case 'lg':
        await _lgDo(tv, 'ssap://system.launcher/open', {'target': url});
      case 'samsung':
        await _samsungDo(tv, {'method': 'ms.channel.emit', 'params': {'event': 'ed.apps.launch', 'to': 'host', 'data': {'action_type': 'NATIVE_LAUNCH', 'appId': 'org.tizen.browser', 'metaTag': url}}});
      default:
        throw Exception('A ${Tv.kinds[tv.kind]} cannot open a page. Use its screen mirroring, or a laptop on HDMI.');
    }
  }

  // A TV signs its own certificate, so there is none to check. It only ever gets key presses and the page's address.
  static Future<WebSocket> _ws(String url) => WebSocket.connect(url, customClient: HttpClient()..connectionTimeout = _wait..badCertificateCallback = (_, _, _) => true).timeout(_wait);

  static Future<Map<String, dynamic>> _tokens() async {
    try {
      return (jsonDecode(await _secure.read(key: 'hes_tv') ?? '{}') as Map).cast<String, dynamic>();
    } catch (_) {
      return {};
    }
  }

  static Future<void> _keep(String ip, String token) async => _secure.write(key: 'hes_tv', value: jsonEncode({...await _tokens(), ip: token}));

  static Future<void> _samsungDo(Tv tv, Map<String, dynamic> say) async {
    final token = (await _tokens())[tv.ip], tls = tv.port != 8001;
    final ws = await _ws('${tls ? 'wss' : 'ws'}://${tv.ip}:${tv.port}/api/v2/channels/samsung.remote.control?name=${base64Url.encode(utf8.encode('HES'))}${token == null ? '' : '&token=$token'}');
    try {
      await for (final m in ws.timeout(const Duration(seconds: 30))) {
        final j = jsonDecode('$m') as Map;
        if (j['event'] == 'ms.channel.unauthorized') throw Exception('The TV said no. Press Allow on it when it asks.');
        if (j['event'] != 'ms.channel.connect') continue;
        final t = (j['data'] as Map?)?['token'];
        if (t != null) await _keep(tv.ip, '$t');
        ws.add(jsonEncode(say));
        await Future<void>.delayed(const Duration(milliseconds: 250));
        return;
      }
      throw Exception('The TV did not answer.');
    } on TimeoutException {
      throw Exception('The TV waits for you: press Allow on it, then try again.');
    } finally {
      unawaited(ws.close());
    }
  }

  static Future<T> _lgLine<T>(Tv tv, Future<T> Function(Future<Map> Function(String uri, Map<String, dynamic> payload) ask) f) async {
    final key = (await _tokens())[tv.ip], ws = await _ws('${tv.port == 3000 ? 'ws' : 'wss'}://${tv.ip}:${tv.port}');
    final wait = <String, Completer<Map>>{};
    var n = 0;
    ws.listen((m) {
      final j = jsonDecode('$m') as Map, id = '${j['id']}';
      if (j['type'] == 'error') {
        wait.remove(id)?.completeError(Exception('The TV said: ${j['error']}'));
      } else if (id != 'reg' || j['type'] == 'registered') {
        wait.remove(id)?.complete((j['payload'] as Map?) ?? const {});
      }
    }, onDone: () => [for (final w in wait.values) if (!w.isCompleted) w.completeError(Exception('The TV closed the line.'))], onError: (_) {});
    try {
      wait['reg'] = Completer<Map>();
      ws.add(jsonEncode({
        'id': 'reg', 'type': 'register', //
        'payload': {
          'forcePairing': false, 'pairingType': 'PROMPT', 'client-key': ?key, //
          'manifest': {'manifestVersion': 1, 'permissions': ['LAUNCH', 'CONTROL_AUDIO', 'CONTROL_POWER', 'CONTROL_INPUT_MEDIA_PLAYBACK', 'CONTROL_MOUSE_AND_KEYBOARD', 'CONTROL_INPUT_TEXT']},
        },
      }));
      final r = await wait['reg']!.future.timeout(const Duration(seconds: 40), onTimeout: () => throw Exception('The TV waits for you: press Yes on it, then try again.'));
      if (r['client-key'] != null) await _keep(tv.ip, '${r['client-key']}');
      return await f((uri, payload) {
        final id = 'q${n++}';
        wait[id] = Completer<Map>();
        ws.add(jsonEncode({'id': id, 'type': 'request', 'uri': uri, 'payload': payload}));
        return wait[id]!.future.timeout(_wait);
      });
    } finally {
      unawaited(ws.close());
    }
  }

  static Future<void> _lgDo(Tv tv, String uri, Map<String, dynamic> p) => _lgLine(tv, (ask) => ask(uri, p));
  static Future<void> _lgKey(Tv tv, String key) => _lgLine(tv, (ask) async {
        final path = '${(await ask('ssap://com.webos.service.networkinput/getPointerInputSocket', const {}))['socketPath'] ?? ''}';
        if (Uri.tryParse(path)?.host != tv.ip) throw Exception('The TV gave no remote.');
        final p = await _ws(path);
        p.add('type:button\nname:$key\n\n');
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await p.close();
      });
}

/// The Cast line to a Chromecast or Google TV: small protobuf frames over TLS.
class CastLink {
  static const _conn = 'urn:x-cast:com.google.cast.tp.connection', _beat = 'urn:x-cast:com.google.cast.tp.heartbeat', _recv = 'urn:x-cast:com.google.cast.receiver', _media = 'urn:x-cast:com.google.cast.media', _page = 'urn:x-cast:com.madmod.dashcast';

  /// DashCast: the public receiver that shows a web page (the one catt and Home Assistant use).
  static const pageApp = '84912283';

  final Socket _s;
  final _in = StreamController<({String from, String ns, Map data})>.broadcast();
  final _buf = BytesBuilder(copy: false);
  var _id = 1;
  CastLink(this._s) {
    _s.listen(_took, onError: (_) => _in.close(), onDone: _in.close, cancelOnError: true);
  }

  static Future<T> use<T>(Tv tv, Future<T> Function(CastLink c) f) async {
    // A Chromecast signs its own certificate, so there is none to check.
    final c = CastLink(await SecureSocket.connect(tv.ip, tv.port, timeout: TvRemote._wait, onBadCertificate: (_) => true));
    try {
      c.send('receiver-0', _conn, {'type': 'CONNECT'});
      return await f(c);
    } finally {
      await c._s.flush().catchError((_) {});
      c._s.destroy();
    }
  }

  static Uint8List frame(String to, String ns, Map data, {String from = 'sender-0'}) {
    final b = BytesBuilder();
    void num(int n) {
      while (n > 127) {
        b.addByte(n & 127 | 128);
        n >>= 7;
      }
      b.addByte(n);
    }

    void text(int field, String v) {
      final u = utf8.encode(v);
      b.addByte(field << 3 | 2);
      num(u.length);
      b.add(u);
    }

    b.add([8, 0]); // CASTV2_1_0
    text(2, from);
    text(3, to);
    text(4, ns);
    b.add([40, 0]); // a text payload
    text(6, jsonEncode(data));
    final body = b.takeBytes();
    return Uint8List.fromList([...(ByteData(4)..setUint32(0, body.length)).buffer.asUint8List(), ...body]);
  }

  static ({String from, String ns, Map data})? open(Uint8List b) {
    var i = 0;
    int num() {
      var n = 0, s = 0;
      while (true) {
        final x = b[i++];
        n |= (x & 127) << s;
        if (x < 128) return n;
        s += 7;
      }
    }

    final f = <int, String>{};
    try {
      while (i < b.length) {
        final t = num();
        if (t & 7 == 0) {
          num();
        } else if (t & 7 == 2) {
          final n = num();
          f[t >> 3] = utf8.decode(Uint8List.sublistView(b, i, i + n), allowMalformed: true);
          i += n;
        } else {
          return null;
        }
      }
      final d = jsonDecode(f[6] ?? '{}');
      return d is Map ? (from: f[2] ?? '', ns: f[4] ?? '', data: d) : null;
    } catch (_) {
      return null;
    }
  }

  void send(String to, String ns, Map data) => _s.add(frame(to, ns, data));

  void _took(Uint8List d) {
    _buf.add(d);
    var b = _buf.takeBytes();
    while (b.length >= 4) {
      final n = ByteData.sublistView(b).getUint32(0);
      if (n > 1 << 20) return _s.destroy();
      if (b.length < 4 + n) break;
      final m = open(Uint8List.sublistView(b, 4, 4 + n));
      b = Uint8List.sublistView(b, 4 + n);
      if (m == null) continue;
      if (m.data['type'] == 'PING') {
        send(m.from, _beat, {'type': 'PONG'});
      } else if (!_in.isClosed) {
        _in.add(m);
      }
    }
    _buf.add(b);
  }

  Future<Map> ask(String to, String ns, Map<String, dynamic> data, bool Function(Map) good) {
    final r = _in.stream.where((m) => m.ns == ns).map((m) => m.data).firstWhere((d) => good(d) || '${d['type']}'.contains('ERROR') || '${d['type']}'.contains('INVALID'), orElse: () => throw Exception('The TV closed the line.'));
    send(to, ns, {...data, 'requestId': _id++});
    return r.timeout(const Duration(seconds: 20), onTimeout: () => throw Exception('The TV did not answer.')).then((d) => good(d) ? d : throw Exception('The TV said no.'));
  }

  static Map? app(Map status, [String? id]) => (((status['status'] as Map?)?['applications'] as List?) ?? const []).whereType<Map>().where((a) => id == null || a['appId'] == id).firstOrNull;
  Future<Map> _status() => ask('receiver-0', _recv, {'type': 'GET_STATUS'}, (d) => d['type'] == 'RECEIVER_STATUS');

  Future<void> page(String url) async {
    final s = await ask('receiver-0', _recv, {'type': 'LAUNCH', 'appId': pageApp}, (d) => d['type'] == 'RECEIVER_STATUS' && app(d, pageApp)?['transportId'] != null);
    final to = '${app(s, pageApp)!['transportId']}';
    send(to, _conn, {'type': 'CONNECT'});
    send(to, _page, {'url': url, 'force': true, 'reload': false, 'reload_time': 0});
    await Future<void>.delayed(const Duration(seconds: 1));
  }

  Future<void> key(String k) async {
    if (const {'up', 'down', 'left', 'right', 'ok', 'back'}.contains(k)) throw Exception('A Chromecast has no arrows. I can do play, pause, volume, mute, home and off.');
    final s = await _status(), v = ((s['status'] as Map?)?['volume'] as Map?) ?? const {}, a = app(s);
    if (const {'volup', 'voldown', 'mute'}.contains(k)) {
      final level = (v['level'] as num?)?.toDouble() ?? .5;
      await ask('receiver-0', _recv, {'type': 'SET_VOLUME', 'volume': k == 'mute' ? {'muted': v['muted'] != true} : {'level': (level + (k == 'volup' ? .06 : -.06)).clamp(0.0, 1.0)}}, (d) => d['type'] == 'RECEIVER_STATUS');
      return;
    }
    if (a == null) throw Exception('Nothing plays on the TV.');
    if (k == 'home' || k == 'off') return send('receiver-0', _recv, {'type': 'STOP', 'sessionId': a['sessionId'], 'requestId': _id++});
    final to = '${a['transportId']}';
    send(to, _conn, {'type': 'CONNECT'});
    final m = await ask(to, _media, {'type': 'GET_STATUS'}, (d) => d['type'] == 'MEDIA_STATUS'), one = (m['status'] as List?)?.whereType<Map>().firstOrNull;
    if (one == null) throw Exception('Nothing plays on the TV.');
    send(to, _media, {'type': k == 'play' ? 'PLAY' : 'PAUSE', 'mediaSessionId': one['mediaSessionId'], 'requestId': _id++});
  }
}

/// HES's own page for a big screen, served by the phone on the home network. The address holds a code that is new each
/// time; wrong codes are counted and shut the door. It shows only what [state] gives: never messages, money or places.
class TvPage {
  TvPage._();
  static HttpServer? _server;
  static String _code = '';
  static int _bad = 0;
  static DateTime? seen;
  static Map<String, dynamic> Function() state = () => const {};
  static bool get on => _server != null;

  static Future<String?> _ip() async {
    final all = [for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) for (final a in i.addresses) if (TvRemote.local(a.address) && !a.isLoopback) (n: i.name, a: a.address)];
    return (all.where((x) => x.n.startsWith('wlan') || x.n.startsWith('ap') || x.n.startsWith('eth')).firstOrNull ?? all.firstOrNull)?.a;
  }

  static Future<String> start({String? ip}) async {
    final host = ip ?? await _ip();
    if (host == null) throw Exception('Join the Wi-Fi the TV is on first.');
    if (_server == null) {
      final r = Random.secure();
      _code = List.generate(7, (_) => 'abcdefghjkmnpqrstuvwxyz23456789'[r.nextInt(31)]).join();
      _bad = 0;
      final s = _server = await HttpServer.bind(host, 0);
      s.listen(_answer, onError: (_) {});
    }
    return 'http://$host:${_server!.port}/$_code';
  }

  static Future<void> stop() async {
    final s = _server;
    _server = null;
    seen = null;
    await s?.close(force: true);
  }

  static Future<void> _answer(HttpRequest q) async {
    final p = q.uri.pathSegments.where((x) => x.isNotEmpty).toList(), r = q.response;
    try {
      r.headers
        ..set('Cache-Control', 'no-store')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Referrer-Policy', 'no-referrer');
      if (q.method != 'GET' || p.isEmpty || p.first != _code) {
        if (p.firstOrNull != 'favicon.ico' && ++_bad > 60) unawaited(stop());
        r.statusCode = 404;
      } else if (p.length == 2 && p[1] == 's') {
        seen = DateTime.now();
        r.headers.contentType = ContentType.json;
        r.write(jsonEncode(state()));
      } else {
        r.headers.contentType = ContentType.html;
        r.headers.set('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'");
        r.write(html);
      }
    } catch (_) {
      r.statusCode = 500;
    } finally {
      await r.close().catchError((_) {});
    }
  }

  static const html = r'''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>HES</title><style>
*{box-sizing:border-box;margin:0}html,body{height:100%;background:#07060d;color:#ece8ff;font-family:system-ui,sans-serif;overflow:hidden}
body{background:radial-gradient(60vw 60vh at 50% 0,#2a165e88,#0000),#07060d;padding:5vh 5vw;display:grid;grid-template-rows:auto 1fr auto;gap:4vh}
header,footer{display:flex;justify-content:space-between;align-items:baseline}#t{font-size:13vh;font-weight:200;letter-spacing:-.02em;font-variant-numeric:tabular-nums}
.d{color:#a99fd6;font-size:3.2vh}main{display:grid;grid-template-columns:1.5fr 1fr;gap:5vw;align-items:center}#o{color:#a78bfa;font-size:3vh;margin-bottom:2vh}
h1{font-size:8.5vh;font-weight:600;line-height:1.08}#w{font-size:3.4vh;color:#c9c2ea;margin-top:2.5vh}li{list-style:none;font-size:3.3vh;padding:1.7vh 0;border-bottom:1px solid #ffffff18;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
li.k{color:#7d76a0;text-decoration:line-through}#s{position:fixed;inset:0;display:none;place-items:center;text-align:center;padding:8vw;background:#07060df2;font-size:9vh;font-weight:600}
#x{color:#e2b84d}.off{opacity:.45}</style><header><div id="t"></div><div class="d" id="d"></div></header><main><div><div id="o"></div><h1 id="n"></h1><div id="w"></div></div><ul id="q"></ul></main><footer class="d"><div id="b"></div><div id="x"></div></footer><div id="s"></div><script>
const $=i=>document.getElementById(i),p=n=>(n+'').padStart(2,'0');let miss=0;
function clock(){const d=new Date();$('t').textContent=p(d.getHours())+':'+p(d.getMinutes());$('d').textContent=d.toLocaleDateString(undefined,{weekday:'long',day:'numeric',month:'long'})}
async function look(){try{const r=await fetch(location.pathname.replace(/\/$/,'')+'/s');if(!r.ok)throw 0;const j=await r.json();miss=0;$('o').textContent=j.face||'';$('n').textContent=j.next||'';$('w').textContent=j.why||'';$('b').textContent=j.block||'';$('x').textContent=j.level||'';
const q=$('q');q.replaceChildren(...(j.quests||[]).map(x=>{const l=document.createElement('li');l.textContent=x.t;if(x.d)l.className='k';return l}));$('s').textContent=j.say||'';$('s').style.display=j.say?'grid':'none'}catch(e){miss++}
document.body.className=miss>3?'off':'';if(miss>3)$('b').textContent='The phone is away'}
clock();setInterval(clock,1000);look();setInterval(look,3000)</script></html>''';
}
