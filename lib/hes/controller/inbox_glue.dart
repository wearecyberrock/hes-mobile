part of '../hes_controller.dart';

/// Messages: reading what came in (out loud or on the screen), reading back in a chat, calling somebody, links.
extension HesInboxGlue on HesController {
  Future<String?> _runInbox(BrainAction a) async {
    try {
      return switch (a.type) {
        'messages' => await _messages(a),
        'call' => await _call(a),
        'open_link' => await _openLink(a.str('url', a.str('link'))),
        _ => null,
      };
    } catch (err) {
      return HesController._plainError(err);
    }
  }

  Map<String, dynamic> get _aloud => state.ext['aloud'] is Map ? (state.ext['aloud'] as Map).cast<String, dynamic>() : const {};

  /// When new messages are read out by themselves: always (the speaker too), earbuds, or off.
  String get readAloudWhen => '${_aloud['when'] ?? (buds.has('messages') ? 'earbuds' : 'off')}';

  Future<String> _messages(BrainAction a) async {
    final app = Inbox.appOf(a.str('app')), who = a.str('from', a.str('who', a.str('to'))).trim(), d = a.str('do', 'read').toLowerCase();
    if (d == 'aloud' || d == 'auto') {
      var when = a.str('when', a.args['on'] == false ? 'off' : 'always').toLowerCase();
      if (!const {'always', 'earbuds', 'off'}.contains(when)) when = 'always';
      state.ext['aloud'] = {'when': when, if (who.isNotEmpty) 'from': who, if (app.isNotEmpty) 'app': app};
      if (when == 'earbuds') {
        buds
          ..set('on', true)
          ..set('messages', true);
      } else if (when == 'off') {
        buds.set('messages', false);
      }
      changed();
      if (when != 'off' && !await HesNative.notificationAccessOn()) return 'I will, once you allow Notification Access for HES: System → Permissions.';
      final what = 'new messages${who.isEmpty ? '' : ' from $who'}${app.isEmpty ? '' : ' on ${Inbox.names[app] ?? app}'}';
      return when == 'off'
          ? 'I no longer read new messages out by myself. Ask me any time and I read them to you.'
          : 'I read $what out loud as they come in${when == 'earbuds' ? ', when your earbuds are in' : ', also through the speaker'}. Not in quiet hours, and never codes.';
    }
    if (d == 'chat' || d == 'history') return _chatOut(await readChat(who, app: app, count: a.integer('count', 12)));
    final r = await readInbox(app: app, who: who, fresh: a.args['new'] == true, limit: a.integer('count').clamp(0, 30), days: a.integer('days'));
    // Nothing of theirs came by as a notification: look in the chat itself.
    if (r.list.isEmpty && who.isNotEmpty && !r.note.startsWith('Which') && const {'', 'whatsapp', 'sms'}.contains(app) && await HesNative.accessibilityOn()) return _chatOut(await readChat(who, app: app, count: a.integer('count', 5)));
    return _inboxOut(r);
  }

  /// The words to say for an answer, when they differ from what is written.
  String _toSay(String shown, String said) {
    _sayFor[shown] = said;
    return shown;
  }

  String _inboxOut(({String note, List<InboxMessage> list}) r) {
    if (r.list.isEmpty) return r.note;
    final shown = [if (r.note.isNotEmpty) r.note, Inbox.shown(r.list, DateTime.now())].join('\n');
    return _toSay(shown, [if (r.note.isNotEmpty) r.note, Inbox.aloud(r.list)].join('\n'));
  }

  String _chatOut(({String note, String who, List<({String who, String text, String when})> lines}) r) {
    if (r.lines.isEmpty) return r.note;
    var last = '';
    final said = [
      for (final l in r.lines)
        if (l.who.isNotEmpty)
          () {
            final same = l.who == last;
            last = l.who;
            return '${same ? 'Then' : l.who == 'You' ? 'You said' : '${l.who} said'}: ${Inbox.say(l.text)}';
          }(),
    ].join('\n');
    return _toSay(_chatText(r.lines), said);
  }

  static String _chatText(List<({String who, String text, String when})> l) => l.map((x) => x.who.isEmpty ? '— ${x.text} —' : '${x.when.isEmpty ? '' : '${x.when} '}${x.who}: ${x.text}').join('\n');

  /// What came in: the phone's notifications, and Gmail when it is connected. [fresh]: only since the last reading.
  Future<({String note, List<InboxMessage> list})> readInbox({String app = '', String who = '', bool fresh = false, int limit = 0, int days = 0}) async {
    final now = DateTime.now(), notes = await HesNative.notificationAccessOn();
    final mail = app.isEmpty || app == 'gmail' ? await _mail(who: who, days: days) : null;
    if (!notes && (mail == null || mail.isEmpty)) return (note: 'I cannot see your messages yet. Allow Notification Access for HES: System → Permissions.', list: const <InboxMessage>[]);
    var all = notes ? Inbox.fromNotes(await HesNative.notifications(limit: 400)) : <InboxMessage>[];
    if (mail != null && mail.isNotEmpty) all = [...all.where((m) => m.app != 'gmail'), ...mail]..sort((a, b) => a.at.compareTo(b.at));
    final names = Inbox.people(Inbox.pick(all, app: app, limit: 400), who);
    if (names.length > 1 && !names.any((n) => n.toLowerCase() == who.toLowerCase())) return (note: 'Which $who: ${names.take(4).join(', ')}?', list: const <InboxMessage>[]);
    final most = limit > 0 ? limit : who.isEmpty ? 6 : 8, seen = (state.ext['inboxRead'] as num?)?.toInt() ?? 0;
    final where = '${who.isEmpty ? '' : ' from $who'}${app.isEmpty ? '' : ' on ${Inbox.names[app] ?? app}'}';
    var l = Inbox.pick(all, app: app, who: who, since: fresh && seen > 0 ? seen + 1 : now.subtract(Duration(days: days > 0 ? days : 1)).millisecondsSinceEpoch, limit: most), note = '';
    if (l.isEmpty) {
      l = Inbox.pick(all, app: app, who: who, limit: fresh ? 1 : 3);
      note = l.isEmpty ? '' : fresh ? 'Nothing new$where. The last one was:' : 'Nothing$where in the last ${days > 1 ? '$days days' : 'day'}. Before that:';
    }
    if (l.isEmpty) {
      return (note: who.isEmpty ? 'No messages$where that I can see.' : 'I have no message$where in your notifications.', list: const <InboxMessage>[]);
    }
    if (who.isEmpty && app.isEmpty) state.ext['inboxRead'] = all.last.at;
    changed();
    return (note: note, list: l);
  }

  /// Gmail through Connected apps; null when it is not connected or does not answer in time.
  Future<List<InboxMessage>?> _mail({String who = '', int days = 0}) async {
    try {
      if (!await Composio.instance.ready) return null;
      if (HesSelf.composioToolkits.isNotEmpty && !HesSelf.composioToolkits.contains('gmail')) return null;
      final r = await Composio.instance.execute('GMAIL_FETCH_EMAILS', {
        'query': 'in:inbox -category:promotions -category:social newer_than:${days > 0 ? days : who.isEmpty ? 2 : 14}d${who.isEmpty ? '' : ' from:(${who.replaceAll(RegExp(r'[(){}:"]'), ' ')})'}',
        'max_results': 10,
      }).timeout(const Duration(seconds: 6));
      return r['successful'] == false ? null : Inbox.fromGmail(r['data']);
    } catch (_) {
      return null;
    }
  }

  /// Opens the chat with [who] and reads back in it, scrolling up until there are [count] messages.
  Future<({String note, String who, List<({String who, String text, String when})> lines})> readChat(String who, {String app = '', int count = 12}) async {
    ({String note, String who, List<({String who, String text, String when})> lines}) no(String why) => (note: why, who: who, lines: const []);
    if (who.trim().isEmpty) return no('Whose chat should I read?');
    final want = count.clamp(1, 60), on = app.isEmpty ? 'whatsapp' : app;
    if (!await HesNative.accessibilityOn()) {
      final l = await readInbox(app: app, who: who, limit: want, days: 14);
      return no(l.list.isEmpty ? 'To read back in a chat I open the app, and for that HES Phone Control must be on: System → Permissions.' : '${Inbox.shown(l.list, DateTime.now())}\nThat is what came in as notifications. To read further back, turn on HES Phone Control (System → Permissions).');
    }
    if (handsBusy) return no('I am still working on your phone. Say stop, or ask me again in a moment.');
    final screen = ScreenAutomationService();
    _handsStop = false;
    _handsBusy = true;
    unawaited(HesNative.liveTask('Working on your phone', text: 'Reading the chat with $who', hands: true));
    try {
      var name = who;
      if (const {'whatsapp', 'sms'}.contains(on)) {
        ({String name, String number})? c;
        try {
          c = await HesMessenger.instance.resolve(who);
        } catch (err) {
          final why = HesController._plainError(err);
          if (why.startsWith('Which') || why.startsWith('Allow')) return no(why);
        }
        final number = c == null ? null : HesMessenger.normalize(c.number);
        if (c != null && number != null) {
          name = c.name;
          final pkg = on == 'whatsapp' ? HesMessenger.whatsapp : '';
          await (on == 'whatsapp'
                  ? AndroidIntent(action: 'action_view', data: Uri.https('api.whatsapp.com', '/send', {'phone': number}).toString(), package: pkg)
                  : AndroidIntent(action: 'action_sendto', data: 'smsto:${c.number}'))
              .launch();
          final lines = await _chatPages(screen, name, want, pkg);
          if (lines.isNotEmpty) return (note: '', who: name, lines: lines);
          if (_handsStop) return no('Stopped.');
          return no('I opened ${Inbox.names[on]} on $name but saw no messages there.');
        }
      }
    } finally {
      _handsBusy = false;
      unawaited(HesNative.liveTask(null));
      unawaited(_backToHes());
    }
    // A group, a name that is not in the contacts, or another app: the navigator finds the chat.
    final r = await _phoneTask('Open ${Inbox.names[on] ?? on}, search for the chat with "$who", open it and read the last $want messages in it. Scroll up if fewer are on the screen. Do not write or send anything. In "answer" list who said what, oldest first.', hints: AppPlaybooks.forGoal('$on read'));
    unawaited(_backToHes());
    return no(r);
  }

  Future<List<({String who, String text, String when})>> _chatPages(ScreenAutomationService screen, String name, int want, String pkg) async {
    var all = const <({String who, String text, String when})>[];
    for (var i = 0; i < 24 && all.isEmpty && !_handsStop; i++) {
      await Future<void>.delayed(Duration(milliseconds: 400 * TaskExecutor.pace.ceil()));
      final front = await screen.getCurrentPackage();
      if (front == 'com.assimilis.hes' || pkg.isNotEmpty && front != pkg) continue;
      final nodes = await screen.dumpScreen();
      if (!nodes.any((n) => n['isEditable'] == true)) continue; // the chat is not open yet
      all = Inbox.chatLines(nodes, other: name, package: pkg);
    }
    int real() => all.where((l) => l.who.isNotEmpty).length;
    for (var i = 0; i < 14 && real() < want && all.isNotEmpty && !_handsStop; i++) {
      if (!await screen.scroll('up')) break;
      await Future<void>.delayed(Duration(milliseconds: 700 * TaskExecutor.pace.ceil()));
      final more = Inbox.join(Inbox.chatLines(await screen.dumpScreen(), other: name, package: pkg), all);
      if (more.length <= all.length) break;
      all = more;
    }
    var left = want, from = all.length;
    while (from > 0 && left > 0) {
      if (all[--from].who.isNotEmpty) left--;
    }
    return all.sublist(from);
  }

  /// Back to the talk after a look in another app.
  Future<void> _backToHes() async {
    if (!Platform.isAndroid || await ScreenAutomationService().getCurrentPackage() == 'com.assimilis.hes') return;
    try {
      await InstalledApps.startApp('com.assimilis.hes');
    } catch (_) {}
  }

  /// A message that just came in, read out by itself when the player asked for that.
  void _sayNew(Map<String, dynamic> n) {
    final m = Inbox.fromNotes([n]).firstOrNull, rule = _aloud, when = readAloudWhen;
    if (m == null || when == 'off' || inTalk || m.group && '${rule['from'] ?? ''}'.isEmpty) return;
    if (when == 'earbuds' && !(earsOn && buds.on)) return;
    if ('${rule['app'] ?? ''}'.isNotEmpty && rule['app'] != m.app || !Inbox.isFrom(m, '${rule['from'] ?? ''}')) return;
    if (when == 'always' && !earsOn && Nudges(state.ext).quiet(DateTime.now())) return;
    final line = Buds.line({'title': m.from, 'text': m.text});
    if (line != null) unawaited(HesVoice.instance.say(line).catchError((_) {}));
  }

  // ── Calls and links ──

  /// Calls somebody. The phone's dialer opens with the number; HES presses call itself only after a yes.
  Future<String> _call(BrainAction a) async {
    final to = a.str('to', a.str('name', a.str('number'))).trim(), app = Inbox.appOf(a.str('app'));
    if (to.isEmpty) return 'Who should I call?';
    if (app.isNotEmpty && app != 'sms') {
      return guarded('tools', app: 'phone', target: 'call $to on ${Inbox.names[app] ?? app}', run: (_) => _phoneTask('Open ${Inbox.names[app] ?? app}, open the chat with "$to" and press the ${a.args['video'] == true ? 'video' : 'voice'} call button. Stop when it is calling.', hints: AppPlaybooks.forGoal('$app call')));
    }
    final c = await HesMessenger.instance.resolve(to);
    final tel = c.number.replaceAll(RegExp(r'[^0-9+*#]'), '');
    if (tel.contains('*') || tel.contains('#')) return 'That is a service code, not a number. Dial it yourself: $tel.';
    LifeBook(state.ext).touch(c.name, _ms);
    if (await Permission.phone.isGranted && await askYes('Call ${c.name}?', c.number, yes: 'CALL')) {
      await AndroidIntent(action: 'android.intent.action.CALL', data: 'tel:$tel').launch();
      return 'Calling ${c.name}.';
    }
    await launchUrl(Uri.parse('tel:$tel'));
    return 'The dialer is open on ${c.name}. Press call.';
  }

  Future<String> _openLink(String raw) async {
    final url = Links.find(raw).firstOrNull;
    if (url == null) return 'Which link?';
    final site = HesEngine.siteOf(Uri.parse(url).host);
    if (site != null && state.settings.blockedSites.any((b) => site == b || site.endsWith('.$b'))) return '$site is on your blocked sites.';
    return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) ? 'Opened ${Uri.parse(url).host}.' : 'No app on this phone opens that link.';
  }
}
