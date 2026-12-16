import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Connected apps through Composio (composio.dev): Gmail, Google Calendar, Docs, Drive, Sheets, YouTube and the
/// hundreds of other toolkits Composio has, as tools the Core can find and call.
///
/// The owner connects their own accounts in the Composio dashboard (HES never sees a Google password) and saves
/// their Composio project API key here; it lives in the phone's secure storage, never in git or the backup.
///
/// The brain does not need slugs by heart: `{"type":"read","what":"tools","query":"send email"}` searches the
/// catalogue, `{"type":"read","what":"tool","slug":"GMAIL_FETCH_EMAILS","args":{...}}` runs a read-only tool and
/// sends the answer back for a second look, and `{"type":"tool","slug":...,"args":{...}}` runs one that changes
/// something, under AUTO MODE (send / post / comment / like / tools). Deleting and money always ask.
class Composio {
  Composio._();
  static final Composio instance = Composio._();
  static const _secure = FlutterSecureStorage();
  static const _kKey = 'hes_composio_key';
  static const _kUser = 'hes_composio_user';

  @visibleForTesting
  static http.Client client = http.Client();
  @visibleForTesting
  static String api = 'https://backend.composio.dev/api/v3.1';

  Future<({String key, String user})> config() async => (
        key: (await _secure.read(key: _kKey) ?? '').trim(),
        user: (await _secure.read(key: _kUser) ?? '').trim().isEmpty ? 'default' : (await _secure.read(key: _kUser))!.trim(),
      );

  Future<void> save({required String key, String? user}) async {
    await _secure.write(key: _kKey, value: key.trim());
    if (user != null) await _secure.write(key: _kUser, value: user.trim());
  }

  Future<bool> get ready async => (await config()).key.isNotEmpty;

  /// A key HES cannot use, in words that say which key to paste instead (null when it looks like a project key).
  static String? keyHint(String key) {
    final k = key.trim();
    const get = 'HES needs the Composio PROJECT API key: dashboard.composio.dev → Settings → Project Settings → API Keys (it starts with ak_).';
    if (k.startsWith('ck_')) return 'That is a Composio consumer key (ck_…): it only works inside Composio\'s own CLI and OpenClaw plugin. $get';
    if (k.startsWith('uak_')) return 'That is a Composio user key (uak_…), which the tools API refuses. $get';
    if (k.startsWith('cllk_')) return 'That is a ClawLink key, not a Composio key. $get';
    return null;
  }

  /// A user id that looks like something else (a project or org id).
  static String? userHint(String user) =>
      RegExp(r'^(pr_|proj_|org_|ak_|ck_)').hasMatch(user.trim())
          ? '"${user.trim()}" looks like a project or org id, not a user id. The user id is the one your Google account was connected under (Composio → Connected accounts → User ID). Leave it empty and press CHECK: HES finds it for you.'
          : null;

  /// What one tool does to the world, for AUTO MODE and the always-ask rule.
  /// read = looks only; send / post / comment / like / tools = an auto-mode kind; delete / money = always asks.
  static String kindOf(String slug) {
    final s = slug.toUpperCase();
    final words = s.split('_').toSet();
    final verbs = s.split('_').skip(1).take(2).toSet(); // TOOLKIT_VERB_OBJECT
    bool any(Set<String> w, Set<String> from) => w.intersection(from).isNotEmpty;
    if (any(words, const {'DELETE', 'TRASH', 'REMOVE', 'ERASE', 'PURGE', 'DESTROY', 'REVOKE', 'UNSUBSCRIBE'})) return 'delete';
    if (any(words, const {'PAY', 'PAYMENT', 'CHARGE', 'PURCHASE', 'BUY', 'TRANSFER', 'REFUND', 'PAYOUT', 'WITHDRAW'})) return 'money';
    if (any(verbs, const {'GET', 'LIST', 'FETCH', 'SEARCH', 'FIND', 'READ', 'QUERY', 'DOWNLOAD', 'EXPORT', 'LOOKUP', 'DESCRIBE', 'COUNT', 'CHECK'})) return 'read';
    if (any(words, const {'SEND', 'REPLY', 'FORWARD', 'MESSAGE', 'SMS', 'INVITE'})) return 'send';
    if (any(words, const {'COMMENT', 'COMMENTS'})) return 'comment';
    if (any(words, const {'LIKE', 'REACT', 'FOLLOW', 'SUBSCRIBE', 'RATE'})) return 'like';
    final social = RegExp(r'^(YOUTUBE|INSTAGRAM|TIKTOK|FACEBOOK|TWITTER|X|LINKEDIN|THREADS|PINTEREST|REDDIT)_').hasMatch(s);
    if (any(words, const {'PUBLISH', 'POST', 'TWEET', 'SHARE'}) || (social && any(words, const {'UPLOAD', 'CREATE'}))) return 'post';
    return 'tools';
  }

  Map<String, String> _headers(String key) => {'x-api-key': key, 'Content-Type': 'application/json', 'Accept': 'application/json'};

  Future<Map<String, dynamic>> _get(String path, Map<String, dynamic> query) async {
    final c = await config();
    if (c.key.isEmpty) throw Exception('Connect your apps first: save a Composio API key in System → Connected apps');
    final hint = keyHint(c.key);
    if (hint != null) throw Exception(hint);
    final r = await client.get(Uri.parse('$api$path').replace(queryParameters: query), headers: _headers(c.key)).timeout(const Duration(seconds: 25));
    return _decode(r);
  }

  static Map<String, dynamic> _decode(http.Response r) {
    Map<String, dynamic> j;
    try {
      j = (jsonDecode(utf8.decode(r.bodyBytes)) as Map).cast<String, dynamic>();
    } catch (_) {
      throw Exception('Composio answered HTTP ${r.statusCode} with no JSON');
    }
    if (r.statusCode >= 400) {
      final e = j['error'];
      final msg = e is Map ? '${e['message'] ?? ''}${e['suggested_fix'] == null ? '' : ' (${e['suggested_fix']})'}' : '$e';
      if (r.statusCode == 401 || r.statusCode == 403) throw Exception('Composio refused the API key (HTTP ${r.statusCode}): $msg');
      throw Exception('Composio HTTP ${r.statusCode}: $msg');
    }
    return j;
  }

  /// Normalizes common app names/aliases to Composio toolkit slugs.
  static String normToolkit(String raw) {
    final s = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    const aliases = {
      'google_calendar': 'googlecalendar',
      'calendar': 'googlecalendar',
      'gcal': 'googlecalendar',
      'google_drive': 'googledrive',
      'drive': 'googledrive',
      'gdrive': 'googledrive',
      'google_docs': 'googledocs',
      'docs': 'googledocs',
      'gdocs': 'googledocs',
      'google_sheets': 'googlesheets',
      'sheets': 'googlesheets',
      'gsheets': 'googlesheets',
      'mail': 'gmail',
      'email': 'gmail',
      'x': 'twitter',
      'ig': 'instagram',
      'insta': 'instagram',
      'yt': 'youtube',
    };
    return aliases[s] ?? s.replaceAll('_', '');
  }

  /// Tools that fit [query] (and [toolkit], e.g. "gmail"), as maps with slug, name, description, input_parameters.
  /// Falls back to Composio's `search` param or unfiltered toolkit listing so connected apps never hit a dead end.
  Future<List<Map<String, dynamic>>> search(String query, {String toolkit = '', int limit = 8}) async {
    final q = query.trim();
    final tk = toolkit.trim().isEmpty ? '' : normToolkit(toolkit);
    final lim = '${limit.clamp(1, 20)}';
    List<Map<String, dynamic>> parse(Map<String, dynamic> j) =>
        ((j['items'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    var items = parse(await _get('/tools', {
      if (q.isNotEmpty) 'query': q,
      if (tk.isNotEmpty) 'toolkit_slug': tk,
      'limit': lim,
    }));
    if (items.isEmpty && q.isNotEmpty) {
      try {
        items = parse(await _get('/tools', {
          'search': q,
          if (tk.isNotEmpty) 'toolkit_slug': tk,
          'limit': lim,
        }));
      } catch (_) {}
    }
    if (items.isEmpty && tk.isNotEmpty && q.isNotEmpty) {
      try {
        items = parse(await _get('/tools', {'toolkit_slug': tk, 'limit': '${limit.clamp(12, 20)}'}));
      } catch (_) {}
    }
    return items;
  }

  /// Active connected toolkit slugs (e.g. ["gmail", "github"]), best-effort.
  Future<List<String>> activeToolkits() async {
    if (!await ready) return const [];
    try {
      final list = await accounts(allowEmpty: true);
      return list
          .where((a) => a.status.toUpperCase() == 'ACTIVE')
          .map((a) => a.toolkit.toLowerCase())
          .where((s) => s.isNotEmpty && s != '?')
          .toSet()
          .toList()
        ..sort();
    } catch (_) {
      return const [];
    }
  }

  /// The tools as the brain reads them: slug, what it does, kind, and its arguments (required ones marked *).
  static String describe(List<Map<String, dynamic>> tools) {
    if (tools.isEmpty) return 'No tools found. Try other words, or connect that app in Composio.';
    final b = StringBuffer();
    for (final t in tools) {
      final slug = '${t['slug']}';
      final params = (t['input_parameters'] is Map ? t['input_parameters'] as Map : const {});
      final props = (params['properties'] is Map ? params['properties'] as Map : const {});
      final req = ((params['required'] as List?) ?? const []).map((x) => '$x').toSet();
      final args = props.entries.take(12).map((p) {
        final v = p.value is Map ? p.value as Map : const {};
        return '${p.key}${req.contains(p.key) ? '*' : ''}:${v['type'] ?? 'any'}';
      }).join(', ');
      var desc = '${t['description'] ?? t['name'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (desc.length > 160) desc = '${desc.substring(0, 159)}…';
      b.writeln('- $slug [${kindOf(slug)}] $desc ARGS: ${args.isEmpty ? 'none' : args}');
    }
    return b.toString();
  }

  /// Runs [slug] with [args] for the owner's user id. Returns {successful, data, error}.
  Future<Map<String, dynamic>> execute(String slug, Map<String, dynamic> args) async {
    final c = await config();
    if (c.key.isEmpty) throw Exception('Connect your apps first: save a Composio API key in System → Connected apps');
    final hint = keyHint(c.key);
    if (hint != null) throw Exception(hint);
    final r = await client
        .post(Uri.parse('$api/tools/execute/${Uri.encodeComponent(slug.trim().toUpperCase())}'),
            headers: _headers(c.key), body: jsonEncode({'user_id': c.user, 'arguments': args}))
        .timeout(const Duration(seconds: 90));
    return _decode(r);
  }

  /// An execute answer as text, cut to [budget] characters (for the chat or the brain's second look).
  static String resultText(Map<String, dynamic> r, {int budget = 6000}) {
    if (r['successful'] == false) return 'FAILED: ${r['error'] ?? 'unknown error'}';
    var t = const JsonEncoder.withIndent(' ').convert(r['data'] ?? const {});
    if (t.length > budget) t = '${t.substring(0, budget)}\n… (cut)';
    return t;
  }

  /// Popular toolkits surfaced for 1-tap embedded OAuth inside HES.
  static const popularToolkits = [
    ('gmail', 'Gmail'),
    ('googlecalendar', 'Google Calendar'),
    ('googledrive', 'Google Drive'),
    ('googledocs', 'Google Docs'),
    ('googlesheets', 'Google Sheets'),
    ('youtube', 'YouTube'),
    ('github', 'GitHub'),
    ('notion', 'Notion'),
    ('slack', 'Slack'),
    ('discord', 'Discord'),
    ('instagram', 'Instagram'),
    ('twitter', 'X / Twitter'),
    ('spotify', 'Spotify'),
    ('linear', 'Linear'),
  ];

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final c = await config();
    if (c.key.isEmpty) throw Exception('Connect your apps first: save a Composio API key in System → Connected apps');
    final hint = keyHint(c.key);
    if (hint != null) throw Exception(hint);
    final r = await client
        .post(Uri.parse('$api$path'), headers: _headers(c.key), body: jsonEncode(body))
        .timeout(const Duration(seconds: 30));
    return _decode(r);
  }

  /// Searches Composio's catalog of 250+ app toolkits (e.g. "gmail", "github", "notion").
  Future<List<({String slug, String name, String desc})>> listToolkits({String query = '', int limit = 25}) async {
    final j = await _get('/toolkits', {
      if (query.trim().isNotEmpty) 'search': query.trim(),
      'limit': '${limit.clamp(1, 50)}',
    });
    return [
      for (final m in ((j['items'] as List?) ?? const []).whereType<Map>())
        (
          slug: '${m['slug'] ?? ''}'.toLowerCase(),
          name: '${m['name'] ?? m['slug'] ?? ''}',
          desc: '${(m['meta'] is Map ? m['meta']['description'] : null) ?? m['description'] ?? ''}'.trim(),
        ),
    ].where((t) => t.slug.isNotEmpty).toList();
  }

  /// Embedded in-app OAuth: creates a Composio Connect Link for [toolkitSlug] right inside HES (no dashboard hunting).
  /// Reuses an existing auth config for that toolkit or auto-creates a Composio-managed auth config, then requests
  /// `/connected_accounts/link` returning the live `redirectUrl` for the owner to sign in.
  Future<({String redirectUrl, String id, String toolkit})> createConnectLink(String toolkitSlug, {String? callbackUrl}) async {
    final slug = toolkitSlug.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '');
    if (slug.isEmpty) throw Exception('Give an app toolkit slug (e.g. gmail, github, notion).');
    final c = await config();
    final userId = c.user.isEmpty ? 'default' : c.user;

    // 1. Find or create a Composio-managed auth config for this toolkit.
    String authConfigId = '';
    try {
      final cfgs = await _get('/auth_configs', {'toolkit_slug': slug, 'limit': '5'});
      final items = ((cfgs['items'] as List?) ?? const []).whereType<Map>().toList();
      if (items.isNotEmpty) {
        authConfigId = '${items.first['id'] ?? ''}'.trim();
      }
    } catch (_) {}

    if (authConfigId.isEmpty) {
      final created = await _post('/auth_configs', {
        'toolkit': {'slug': slug},
        'auth_config': {'type': 'use_composio_managed_auth', 'name': 'HES $slug'},
      });
      authConfigId = '${created['auth_config']?['id'] ?? created['id'] ?? ''}'.trim();
    }
    if (authConfigId.isEmpty) {
      throw Exception('Could not prepare auth config for "$slug". Check that $slug is enabled in your Composio project.');
    }

    // 2. Request a Connect Link (v3.1 `/connected_accounts/link`, fallback to `/connected_accounts`).
    Map<String, dynamic> res;
    try {
      res = await _post('/connected_accounts/link', {
        'auth_config_id': authConfigId,
        'user_id': userId,
        if (callbackUrl != null && callbackUrl.isNotEmpty) 'callback_url': callbackUrl,
      });
    } catch (_) {
      res = await _post('/connected_accounts', {
        'auth_config': {'id': authConfigId},
        'connection': {'user_id': userId},
      });
    }
    final url = '${res['redirect_url'] ?? res['redirectUrl'] ?? res['connectionData']?['redirectUrl'] ?? ''}'.trim();
    final id = '${res['connected_account_id'] ?? res['id'] ?? ''}'.trim();
    if (url.isEmpty) {
      throw Exception('Composio did not return a sign-in link for "$slug" (it may need an API key instead of OAuth).');
    }
    return (redirectUrl: url, id: id, toolkit: slug);
  }

  /// Disconnects a connected Composio account by [connectedAccountId].
  Future<void> disconnectAccount(String connectedAccountId) async {
    final c = await config();
    if (c.key.isEmpty) throw Exception('No Composio key saved.');
    final r = await client
        .delete(Uri.parse('$api/connected_accounts/${Uri.encodeComponent(connectedAccountId)}'), headers: _headers(c.key))
        .timeout(const Duration(seconds: 25));
    if (r.statusCode >= 400) _decode(r);
  }

  /// The owner's connected accounts: toolkit slug and status. When none sit under the saved user id, HES looks at every
  /// connected account in the project: one user id there is adopted (saved); several are named so the owner can pick.
  Future<List<({String toolkit, String status, String id})>> accounts({bool allowEmpty = false}) async {
    final c = await config();
    List<({String toolkit, String status, String id})> read(Map<String, dynamic> j) => [
          for (final m in ((j['items'] as List?) ?? const []).whereType<Map>())
            (toolkit: '${(m['toolkit'] is Map ? m['toolkit']['slug'] : null) ?? '?'}', status: '${m['status'] ?? '?'}', id: '${m['id'] ?? ''}'),
        ];
    final mine = read(await _get('/connected_accounts', {'user_ids': c.user, 'limit': '50'}));
    if (mine.isNotEmpty) return mine;
    final all = await _get('/connected_accounts', {'limit': '50'});
    final users = {
      for (final m in ((all['items'] as List?) ?? const []).whereType<Map>()) '${m['user_id'] ?? m['entity_id'] ?? m['userId'] ?? ''}'.trim(),
    }..remove('');
    if (users.length == 1) {
      await _secure.write(key: _kUser, value: users.single);
      return read(all);
    }
    if (users.length > 1) throw Exception('No apps are connected under user id "${c.user}". This project has accounts under: ${users.join(', ')}. Put the right one in the user id field.');
    final badUser = userHint(c.user);
    if (badUser != null) throw Exception('$badUser. Also no Connected accounts exist in this Composio project yet — tap an app below to connect it.');
    if (allowEmpty) return const [];
    throw Exception('Key works, but no apps are connected in this Composio project yet (Connected accounts is empty). Tap an app below to connect right inside HES.');
  }
}
