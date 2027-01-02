part of '../hes_controller.dart';

/// Other screens and other people: sharing close by, the TV, the earbuds, and one HES on phone and laptop.
extension HesDevicesGlue on HesController {
  Buds get buds => Buds(state.ext);
  Tv? get tv => Tv.fromJson(state.ext['tv']);

  Future<String?> _runDevices(BrainAction a) async => switch (a.type) {
        'share' => _share(a),
        'tv' => _tv(a),
        'earbuds' => _earbuds(a),
        'handoff' => _handoff(a),
        _ => await _runInbox(a) ?? await _runExtras(a),
      };

  // ── Sharing close by ──

  /// Opens the SHARE page with the thing already picked. Sending itself always needs the person's own press.
  Future<String> _share(BrainAction a) async {
    if (a.str('do') == 'receive') {
      SelfView.open(const NearbyView(receive: true));
      return 'Open for one phone close by. Ask them to open HES, Share and pick you.';
    }
    final what = a.str('what', 'file').toLowerCase(), kind = const {'add-on': 'addon', 'quest': 'quests', 'contact': 'card', 'app': 'hes', 'apk': 'hes', 'files': 'file', 'photo': 'file'}[what] ?? what;
    if (!Nearby.kinds.containsKey(kind)) return 'I can share ${Nearby.kinds.values.map((x) => x.toLowerCase()).join(', ')}. Passwords, places and private memories never leave this way.';
    final name = a.str('name');
    final addon = kind != 'addon' || name.isEmpty ? null : Addons(e).find(name);
    if (kind == 'addon' && name.isNotEmpty && addon == null) return 'I have no add-on called "$name".';
    SelfView.open(NearbyView(kind: kind, addon: addon));
    return 'Ready. On the other phone open HES, Share, RECEIVE, then pick it here.';
  }

  /// The file to send for one of [Nearby.kinds], or null when the player picked nothing.
  Future<({String title, List<File> files})?> shareFiles(String kind, {Map<String, dynamic>? addon, List<File> picked = const []}) async {
    switch (kind) {
      case 'addon':
        return addon == null ? null : (title: '${addon['name']}', files: [await Nearby.addon(addon)]);
      case 'quests':
        final n = state.quests.where((q) => !q.completed).length;
        return n == 0 ? null : (title: '$n quest${n == 1 ? '' : 's'}', files: [await Nearby.quests(state.quests)]);
      case 'card':
        final c = (state.ext['myCard'] as Map?) ?? const {};
        return '${c['name'] ?? ''}'.isEmpty ? null : (title: '${c['name']}', files: [await Nearby.card(c)]);
      case 'hes':
        final p = await HesNative.apkPath();
        return p == null ? null : (title: 'The HES app', files: [await File(p).copy('${(await getTemporaryDirectory()).path}/HES.apk')]);
      default:
        return picked.isEmpty ? null : (title: picked.length == 1 ? picked.first.path.split('/').last : '${picked.length} files', files: picked);
    }
  }

  /// Puts away what came in. The person already said yes to exactly this.
  Future<String> shareTake(String offer, List<String> paths) async {
    final m = Nearby.read(offer);
    if (m == null || paths.isEmpty) return 'I did not understand what came in, so I kept nothing.';
    final from = m.from.isEmpty ? 'someone close by' : m.from;
    String said;
    try {
      switch (m.kind) {
        case 'addon':
          said = importAddon(await File(paths.first).readAsString());
        case 'quests':
          final have = {for (final q in state.quests) q.title.toLowerCase()}, l = Nearby.readQuests(await File(paths.first).readAsString()).where((q) => !have.contains(q.title.toLowerCase())).toList();
          for (final q in l) {
            e.addQuest(title: q.title, source: 'shared', note: q.note.isEmpty ? 'From $from' : q.note);
          }
          said = l.isEmpty ? 'You have all of those quests already.' : '${l.length} quest${l.length == 1 ? '' : 's'} added.';
        case 'card':
          final c = Nearby.readCard(await File(paths.first).readAsString());
          if ((c['name'] ?? '').isEmpty) return 'That card had no name.';
          final about = [c['phone'], c['email'], c['about']].whereType<String>().join(', ');
          await run(BrainAction('person', {'do': 'add', 'name': c['name'], if (about.isNotEmpty) 'text': about}), player: 'button');
          await HesController._files.invokeMethod<String>('saveToDownloads', {'path': paths.first, 'name': '${c['name']!.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.vcf'});
          said = '${c['name']} is in your people. The card is in Downloads: open it to add them to your contacts.';
        default:
          for (var i = 0; i < paths.length; i++) {
            await HesController._files.invokeMethod<String>('saveToDownloads', {'path': paths[i], 'name': paths[i].split('/').last.replaceFirst(RegExp(r'^\d+_'), '')});
          }
          said = m.kind == 'hes' ? 'HES is in your Downloads. Open it there to install or update.' : '${paths.length} file${paths.length == 1 ? '' : 's'} in your Downloads.';
      }
      e.event('system', 'Got ${m.title} from $from');
      changed();
    } catch (err) {
      said = 'That did not work: ${HesController._plainError(err)}';
    } finally {
      for (final p in paths) {
        try {
          await File(p).delete();
        } catch (_) {}
      }
    }
    return said;
  }

  // ── The TV ──

  /// What the big screen shows. Never messages, money, people or places: others are in the room.
  Map<String, dynamic> tvState() {
    final h = HomeNow(e, DateTime.now()), n = h.next, p = Plan(e), b = p.on ? p.now : null, open = state.quests.where((q) => !q.completed).take(6).toList();
    final private = const {'person', 'go'}.contains(n.kind);
    return {
      'face': h.face == HomeFace.leaving ? 'Time to go' : h.title,
      'next': private ? 'You have something to do' : n.title,
      'why': private ? 'It is on your phone.' : n.why,
      'block': [if (b?.now != null) 'Now: ${b!.now!.title}', if (b?.next != null) 'Then ${b!.next!.title}${b.next!.from == null ? '' : ' at ${Plan.hm(b.next!.from!)}'}'].join('   '),
      'level': 'LEVEL ${e.level.level} · ${e.rank}',
      'quests': [
        for (final q in open) {'t': q.title, 'd': false},
        for (final q in state.quests.where((q) => q.completed).toList().reversed.take(6 - open.length)) {'t': q.title, 'd': true},
      ],
      if (_tvSay != null && DateTime.now().isBefore(_tvSay!.until)) 'say': _tvSay!.text,
    };
  }

  Future<String> _tv(BrainAction a) async {
    final d = a.str('do', a.str('key', 'show')).toLowerCase();
    try {
      switch (d) {
        case 'show' || 'open':
          TvPage.state = tvState;
          final url = await TvPage.start(), t = tv;
          if (t == null || t.kind == 'roku') return 'My big screen is at $url. Open it in the browser of the TV or the laptop, on the same Wi-Fi. A laptop on the TV: press F11 for full screen.';
          await TvRemote.open(t, url);
          return 'I am on ${t.name}. If it stays black, open $url in its browser.';
        case 'say':
          final t = a.str('text').trim();
          if (t.isEmpty) return 'What should the TV say?';
          if (!TvPage.on) await _tv(const BrainAction('tv', {'do': 'show'}));
          _tvSay = (text: t.length > 160 ? '${t.substring(0, 160)}…' : t, until: DateTime.now().add(const Duration(seconds: 25)));
          return 'It is on the TV.';
        case 'hide' || 'close':
          await TvPage.stop();
          return 'I am off the TV.';
        case 'find':
          final l = await Tv.find();
          if (l.isEmpty) return 'I found no TV on this Wi-Fi. It must be on, and on the same network.';
          final want = a.str('name').toLowerCase(), t = l.where((t) => t.name.toLowerCase().contains(want)).firstOrNull ?? l.first;
          state.ext['tv'] = t.toJson();
          changed();
          return 'I found ${l.map((t) => t.name).join(', ')}. I use ${t.name}.';
        case 'mirror':
          return await HesNative.castSettings() ? 'Pick your TV there to mirror this phone.' : 'This phone has no mirroring page.';
      }
      final t = tv, key = const {'louder': 'volup', 'volume_up': 'volup', 'quieter': 'voldown', 'volume_down': 'voldown', 'stop': 'home', 'power': 'off', 'enter': 'ok', 'resume': 'play'}[d] ?? d;
      if (t == null) return 'Which TV? System → Devices → FIND MY TV.';
      if (!Tv.keys.contains(key)) return 'On the TV I can do: show, say, hide, ${Tv.keys.join(', ')}.';
      for (var i = 0; i < (key.startsWith('vol') ? a.integer('times').clamp(1, 10) : 1); i++) {
        await TvRemote.press(t, key);
      }
      return 'Done.';
    } catch (err) {
      return 'The TV did not do it: ${HesController._plainError(err)}';
    }
  }

  // ── Earbuds ──

  Future<String> _earbuds(BrainAction a) async {
    final part = a.str('part').toLowerCase(), v = a.str('on') != 'false' && a.str('do') != 'off';
    buds.set(Buds.parts.containsKey(part) ? part : 'on', v);
    if (v && Buds.parts.containsKey(part)) buds.set('on', true);
    changed();
    return !buds.on ? 'I stay quiet in your earbuds.' : 'With your earbuds in I ${[if (buds.has('brief')) 'say what is next', if (buds.has('popups')) 'say your reminders', if (buds.has('messages')) 'read who wrote'].join(', ')}.';
  }

  /// Android says headphones went on or off.
  Future<void> earsChanged(bool on) async {
    earsOn = on;
    if (!on) return HesVoice.instance.stop();
    if (!buds.asked) {
      if (_ms - ((state.ext['budsAt'] as num?) ?? 0) < 7 * 86400000) return;
      if (await nudge('buds', 'Shall I talk in your earbuds?', 'What is next when you put them in, your reminders, and who wrote.', buttons: const [{'label': 'YES', 'as': 'open', 'id': 'yes'}, {'label': 'NO', 'as': 'done', 'id': 'no'}]) == null) {
        state.ext['budsAt'] = _ms;
      }
      return;
    }
    if (buds.has('brief') && !Nudges(state.ext).quiet(DateTime.now()) && _ms - ((state.ext['budsAt'] as num?) ?? 0) > 20 * 60000) {
      state.ext['budsAt'] = _ms;
      final n = HomeNow(e, DateTime.now()).next;
      sayInEars('${n.title}. ${n.why}');
    }
  }

  /// Only into headphones: never out of the speaker for everyone.
  void sayInEars(String text) {
    if (earsOn && buds.on) unawaited(HesVoice.instance.say(text).catchError((_) {}));
  }

  /// The button on the earbuds: HES listens.
  Future<void> earbudTalk() async => wakeWordPulse.value++;

  // ── Phone and laptop, one HES ──

  /// Hands what they are in the middle of to the laptop, with the last of this chat so nobody starts over.
  Future<String> _handoff(BrainAction a) async {
    final task = a.str('task', a.str('text')).trim(), l = chat.where((c) => c.text.trim().isNotEmpty).toList();
    final tail = l.sublist(max(0, l.length - 8)).map((c) => '${c.fromPlayer ? 'THEM' : 'HES'}: ${c.text.length > 500 ? '${c.text.substring(0, 500)}…' : c.text}').join('\n');
    if (task.isEmpty && tail.isEmpty) return 'What should I carry over to the laptop?';
    final r = await LaptopJobs(state.ext).start('Carry on from the phone: ${task.isEmpty ? 'see the talk below' : task}\n\nTHE LAST OF THE TALK ON THE PHONE\n$tail', agent: a.str('agent', 'auto'));
    changed();
    return r;
  }
}
