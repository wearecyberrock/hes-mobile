part of '../hes_controller.dart';

/// What an add-on can have HES do: read the plan, act, keep a Drive note, sit on the home page, run while it is closed,
/// and talk to other add-ons. The permission, the limits and the log are in tools/addon_fetch.dart.
extension HesAddonGlue on HesController {
  /// Stays on the phone and can be taken back: these run without a card once "HES actions" is allowed.
  static const _addonFree = {'quest', 'open_app', 'brief', 'stats', 'costs', 'research', 'report', 'watch_haptic'};

  Future<Map<String, dynamic>> addonPower(Map<String, dynamic> addon, String cap, Map<String, dynamic> m) async {
    final id = '${addon['id']}', name = '${addon['name']}', silent = m['silent'] == true;
    switch (cap) {
      case 'calendar':
        final days = ((m['days'] as num?)?.toInt() ?? 1).clamp(1, 14), now = DateTime.now();
        await refreshPopups();
        final cal = HesCalendar(state, Plan(e), popups: popups, events: await HesNative.calendarRange(HesCalendar.day(now), now.add(Duration(days: days + 1))));
        final on = [for (var i = 0; i < days; i++) DateTime(now.year, now.month, now.day + i)];
        return {
          'events': [
            for (final d in on)
              for (final x in cal.on(d))
                if (x.kind != 'done') {'title': x.title, 'kind': x.kind, 'start': x.start.millisecondsSinceEpoch, 'end': x.until.millisecondsSinceEpoch, 'allDay': x.allDay},
          ],
          'free': [for (final d in on) for (final f in cal.free(d)) {'start': f.$1.millisecondsSinceEpoch, 'end': f.$2.millisecondsSinceEpoch}],
        };
      case 'do' || 'later':
        final act = m['action'] is Map ? Map<String, dynamic>.from(m['action'] as Map) : <String, dynamic>{}, type = '${act['type'] ?? ''}';
        if (!Jobs.kinds.contains(type)) throw Exception('an add-on cannot do "$type". It can do: ${Jobs.kinds.join(', ')}');
        if (type == 'alert') throw Exception('use hesAlert for popups');
        final ask = !_addonFree.contains(type);
        if (silent && ask) {
          unawaited(nudge('addon', '$name needs your yes', '${Jobs.describe(act)}. Open it to decide.', buttons: [{'label': 'OPEN', 'as': 'done', 'id': id}, const {'label': 'NOT NOW', 'as': 'ignore'}]));
          throw Exception('this needs the owner\'s yes: they were asked to open the add-on');
        }
        if (cap == 'later') {
          final w = m['wait'] is Map ? (m['wait'] as Map).cast<String, dynamic>() : <String, dynamic>{};
          final mins = (w['in'] as num?)?.toInt(), said = await scheduleJob(BrainAction('schedule', {
            'do': act,
            'title': '$name: ${Jobs.describe(act)}',
            'at': ?(mins != null ? DateTime.now().add(Duration(minutes: mins.clamp(1, 60 * 24 * 60))).toIso8601String() : w['at']),
            for (final k in const ['when', 'always', 'days']) k: ?w[k],
          }));
          return {'ok': said.startsWith('Set for'), 'said': said};
        }
        if (ask && !await askYes('$name wants to do this now', Jobs.describe(act), yes: 'DO IT')) return {'ok': false, 'said': 'The owner said no.'};
        e.event('addon', '$name: ${Jobs.describe(act)}', meta: {'addon': id, 'do': type});
        // The card above was the yes. Quests and the like come in as the add-on's own.
        final said = await _doJob(BrainAction.fromJson({...act, if (type == 'quest') 'source': 'addon'})) ?? 'Done.';
        changed();
        return {'ok': !HesController._failed.hasMatch(said), 'said': said};
      case 'read':
        return switch ('${m['what'] ?? ''}'.trim().toLowerCase()) {
          'quests' => {'items': [for (final q in state.quests.where((q) => !q.completed)) {'title': q.title, 'kind': q.kind.name}]},
          'people' => {'items': [for (final p in life.people) {'name': '${p['name']}', 'line': life.about(p, DateTime.now())}]},
          'decisions' => {'items': [for (final d in life.decisions) if (d['private'] != true) {'what': d['what'], 'why': d['why'], 'at': d['at'], 'result': d['result']}]},
          'money' => {'text': money.cloudPage()},
          _ => throw Exception('I can read quests, people, decisions or money'),
        };
      case 'drive_save':
        final text = '${m['text'] ?? ''}';
        if (text.length > 100000) throw Exception('that is over 100 KB');
        await DriveMemory.instance.put(_addonNote(addon), text);
        return {'ok': true};
      case 'drive_read':
        return {'text': await DriveMemory.instance.pageOf(_addonNote(addon))};
      case 'home':
        final all = Map<String, dynamic>.from((state.ext['homeTiles'] as Map?) ?? const {}), old = all[id], text = '${m['text'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (text.isEmpty) {
          all.remove(id);
        } else {
          all[id] = {'text': text.length > 60 ? '${text.substring(0, 59)}…' : text, 'accent': '${m['accent'] ?? ''}', if (old is Map && old['off'] == true) 'off': true};
        }
        state.ext['homeTiles'] = all;
        return {'ok': true};
      default: // background
        final every = (m['every'] as num?)?.toInt() ?? 0;
        every <= 0 ? addon.remove('every') : addon['every'] = every.clamp(15, 1440);
        return {'ok': true, 'every': addon['every'] ?? 0};
    }
  }

  static String _addonNote(Map addon) => 'HES-addon-${Addons.slug('${addon['name']}')}';

  /// One add-on tells another something. It waits in the other's inbox; one that may work while closed starts for it.
  Map<String, dynamic> addonTell(Map<String, dynamic> from, String name, Object? value) {
    final to = Addons(e).find(name);
    if (to == null || to['id'] == from['id']) return {'error': 'no other add-on called "$name"'};
    if (jsonEncode(value).length > 4000) return {'error': 'that is over 4 KB'};
    if (!Addons(e).spend(from, 'tell')) return {'error': '${from['name']} already sent ${Addons.screenLimits['tell']} messages today'};
    final msg = {'from': '${from['name']}', 'at': DateTime.now().millisecondsSinceEpoch, 'value': value}, box = [...((to['inbox'] as List?) ?? const []), msg];
    to['inbox'] = box.length > 50 ? box.sublist(box.length - 50) : box;
    changed();
    if (AddonLive.instance.isOpen('${to['id']}')) {
      addonMail.add('${to['id']}');
    } else {
      unawaited(runAddon(to, why: 'message').catchError((_) => ''));
    }
    return {'ok': true};
  }

  void addonInboxRead(Map<String, dynamic> addon) {
    addon.remove('inbox');
    changed();
  }

  /// Runs one closed add-on for a few seconds. Empty when it ran; else why not.
  Future<String> runAddon(Map<String, dynamic> addon, {String why = 'time'}) async {
    final id = '${addon['id']}', now = DateTime.now().millisecondsSinceEpoch;
    if (AddonPerms.status(addon, 'background') != 'granted') return 'not allowed to work while closed';
    if (AddonLive.instance.isOpen(id)) return 'it is open';
    if (_addonBusy) return 'another one is running';
    if (Addons.brokenWith(addon) != null) return 'it is broken: HES repairs it first';
    if (now - ((addon['ranAt'] as num?)?.toInt() ?? 0) < 60000) return 'it just ran';
    final no = addonCaps.gate.take(addon, 'background');
    if (no != null) return no;
    _addonBusy = true;
    try {
      addon['ranAt'] = now;
      await addonRunner(this, addon);
      addonCaps.gate.log(addon, 'background', why, ok: true);
      return '';
    } catch (err) {
      addonCaps.gate.log(addon, 'background', why, ok: false, result: '$err');
      return '$err';
    } finally {
      _addonBusy = false;
      changed();
    }
  }

  /// Every minute: one closed add-on whose time has come, the longest waiting first.
  Future<void> addonTick() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    int late(Map a) => now - ((a['ranAt'] as num?)?.toInt() ?? 0) - ((a['every'] as num?)?.toInt() ?? 0) * 60000;
    final due = state.addons.where((a) => ((a['every'] as num?)?.toInt() ?? 0) > 0 && AddonPerms.status(a, 'background') == 'granted' && !AddonLive.instance.isOpen('${a['id']}') && late(a) >= 0).toList()
      ..sort((a, b) => late(b).compareTo(late(a)));
    if (due.isNotEmpty) await runAddon(due.first);
  }
}
