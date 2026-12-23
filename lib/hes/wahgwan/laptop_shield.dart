import '../engine/engine.dart';
import '../engine/models.dart';
import 'laptop_link.dart';

/// One Focus Shield on two screens. The phone sends its quests, limits and blocked sites to HES on the laptop, which
/// enforces them there (server/api/guard.py, desktop/lib/guard.js); what happened on the laptop comes back and counts
/// here, so watching a blocked thing on the bigger screen costs the same.
class LaptopShield {
  final HesEngine e;
  LaptopShield(this.e);

  Map<String, dynamic> get _kept => ((e.s.ext['laptop_shield'] ??= <String, dynamic>{}) as Map).cast<String, dynamic>();
  void _keep(Map<String, dynamic> v) => e.s.ext['laptop_shield'] = {..._kept, ...v};

  /// Laptop places whose minutes come out of a phone app's limit.
  static const places = {
    'com.google.android.youtube': 'youtube',
    'com.zhiliaoapp.musically': 'tiktok',
    'com.ss.android.ugc.trill': 'tiktok',
    'com.instagram.android': 'instagram',
    'com.facebook.katana': 'facebook',
    'com.twitter.android': 'x',
    'com.reddit.frontpage': 'reddit',
    'com.snapchat.android': 'snapchat',
    'com.netflix.mediaclient': 'netflix',
    'com.amazon.avod.thirdpartyclient': 'primevideo',
    'com.disney.disneyplus': 'disney',
    'tv.twitch.android.app': 'twitch',
    'com.crunchyroll.crunchyroid': 'anime',
    'com.ninegag.android.app': '9gag',
  };

  /// Minutes spent today in [package]'s place on the laptop.
  int laptopMinutes(String package) {
    if (_kept['day'] != e.today) return 0;
    final used = _kept['used'];
    final v = used is Map ? used[places[package]] : null;
    return v is num ? v.round() : 0;
  }

  Map<String, dynamic> toSend(Map<String, int> used) => {
        'op': 'phone',
        'day': e.today,
        'quests': [
          for (final q in e.s.quests)
            if (q.kind == QuestKind.recovery || q.kind == QuestKind.urgent || (q.kind == QuestKind.daily && q.dayKey == e.today))
              {'id': q.id, 'title': q.title, 'kind': q.kind.name, 'done': q.completed, if (q.deadlineAt != null) 'by': q.deadlineAt},
        ],
        'rules': [
          for (final r in e.s.guardRules)
            if (r.enabled) {'package': r.packageName, 'mode': r.mode.name, 'limit': r.dailyLimitMin},
        ],
        'sites': e.s.settings.blockedSites,
        'adult': e.s.settings.blockAdultSites,
        'penalty': e.inPenaltyZone,
        'used': {for (final p in places.keys) if ((used[p] ?? 0) > 0) p: used[p]},
        'since': _kept['since'] ?? 0,
        'got': _kept['got'] ?? const [],
      };

  /// What the laptop says back: quests ticked there, and places it had to close.
  List<SystemNotice> take(Map<String, dynamic> j) {
    final out = <SystemNotice>[];
    final done = [for (final id in j['done'] is List ? j['done'] as List : const []) '$id'];
    for (final id in done) {
      out.addAll(e.completeQuest(id));
    }
    for (final x in j['events'] is List ? j['events'] as List : const []) {
      if (x is! Map) continue;
      final kind = '${x['kind']}';
      if (kind == 'pass') {
        e.event('guard', 'Laptop: ${x['what']}', stat: StatId.DSC);
      } else {
        out.addAll(e.ingestGuardReport({
          'step': kind == 'ignored' ? 'laptop_ignored' : 'laptop_closed',
          'label': '${x['place'] ?? ''}'.isEmpty ? 'the laptop' : '${x['place']}',
          'minutes': x['minutes'],
          'at': x['at'],
        }));
      }
    }
    _keep({'since': j['at'] ?? _kept['since'] ?? 0, 'got': done, 'used': j['used'] ?? const {}, 'day': e.today});
    return out;
  }

  Future<List<SystemNotice>> sync(Map<String, int> used) async {
    if (!await LaptopLink.instance.paired) return const [];
    return take(await LaptopLink.instance.ask('POST', '/api/guard', toSend(used), const Duration(seconds: 15)));
  }
}
