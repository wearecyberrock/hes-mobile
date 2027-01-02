part of '../hes_controller.dart';

/// Where the player is, what is around, how long their ways take, and the rooms at home. History stays on the phone.
extension HesPlacesGlue on HesController {
  Places get places => Places(state.ext);
  ({String id, String name})? _placeFor(String q) {
    final p = places.find(q);
    return p == null ? null : (id: p.id, name: p.name);
  }

  Future<({double lat, double lng, double acc})?> whereNow() async {
    final l = await HesNative.currentLocation();
    if (l == null || l['lat'] is! num || l['lng'] is! num) return null;
    if (((l['ageMin'] as num?) ?? 0) > 20) return null; // an old position is not "here"
    return (lat: (l['lat'] as num).toDouble(), lng: (l['lng'] as num).toDouble(), acc: (l['accuracyM'] as num?)?.toDouble() ?? 50);
  }

  static const _noFix = 'I cannot tell where you are right now. Turn on Location, allow it for HES, and try near a window or outside.';

  Future<String?> _runPlaces(BrainAction a) async {
    if (a.type == 'room') return _runRoom(a);
    if (a.type != 'place') return _runMoney(a);
    final p = places, name = a.str('name', a.str('to', a.str('query')));
    switch (a.str('do', a.str('query').isNotEmpty ? 'find' : 'here')) {
      case 'save':
        if (name.isEmpty) return 'What should I call it?';
        final q = a.str('query');
        if (q.isNotEmpty) {
          final here = await whereNow(), l = await _find(q, here);
          if (l.isEmpty) return 'I could not find "$q" on the map.';
          final s = l.first;
          if (!await askYes('Save this as "$name"?', s.line(here?.lat, here?.lng), yes: 'YES, THAT IS IT')) return 'Not saved. Tell me more of the address.';
          p.put(name, s.lat, s.lng, now: DateTime.now().millisecondsSinceEpoch);
          await _placesChanged();
          return 'Saved: $name, ${s.address.isEmpty ? s.name : s.address}.';
        }
        final here = await whereNow();
        if (here == null) return _noFix;
        if (here.acc > 150) return 'My signal is too rough right now (${here.acc.round()} m). Go near a window or outside and say it again.';
        p.put(name, here.lat, here.lng, now: DateTime.now().millisecondsSinceEpoch);
        await _placesChanged();
        return 'Saved: this is $name.${p.on ? '' : ' Turn on following in Places and I learn how long your ways take.'}';
      case 'name':
        final id = a.str('id').isNotEmpty ? a.str('id') : p.find(a.str('from'))?.id ?? '';
        if (!p.rename(id, name)) return 'Which place, and what is its name?';
        await _placesChanged();
        return 'It is $name now.';
      case 'here':
        return whatIsHere();
      case 'find':
        final q = a.str('query', name);
        if (q.isEmpty) return 'What are you looking for?';
        final here = await whereNow(), l = await _find(q, here);
        if (here != null && l.isNotEmpty && l.every((s) => s.from(here.lat, here.lng) > MapSearch.nearby)) {
          return 'I found no "$q" near you. The closest on the map is ${l.first.line(here.lat, here.lng)}.';
        }
        return l.isEmpty ? 'I could not find "$q" on the map.' : '${l.take(5).map((s) => '• ${s.line(here?.lat, here?.lng)}').join('\n')}\nSay "take me to ${l.first.name}" for the way.';
      case 'go':
        final known = p.find(name);
        var to = known == null ? null : (known.lat, known.lng, known.name);
        if (to == null) {
          final l = name.isEmpty ? const <Spot>[] : await _find(name, await whereNow());
          if (l.isEmpty) return 'I do not know where "$name" is.';
          to = (l.first.lat, l.first.lng, l.first.name);
        }
        final ok = await launchUrl(MapSearch.go(to.$1, to.$2, walk: a.str('by') == 'walk'), mode: LaunchMode.externalApplication).catchError((_) => false);
        return ok ? 'Opening the way to ${to.$3}.' : 'No map app opened. It is at ${to.$1}, ${to.$2}.';
      case 'time' || 'leave_by':
        final b = p.find(a.str('to', name));
        if (b == null) return 'I do not know where "${a.str('to', name)}" is yet. Say "this is ${a.str('to', name)}" when you are there.';
        final from = a.str('from');
        Place? x = from.isEmpty ? null : p.find(from);
        if (x == null && from.isEmpty) {
          final here = await whereNow();
          x = here == null ? null : p.at(here.lat, here.lng, acc: here.acc);
          if (x == null && here != null) return '${b.name} is ${Places.far(Places.metres(here.lat, here.lng, b.lat, b.lng))} away in a straight line.';
        }
        if (x == null) return from.isEmpty ? HesPlacesGlue._noFix : 'I do not know "$from" yet.';
        final at = DateTime.tryParse(a.str('at'));
        if (at != null) {
          final by = p.leaveBy(x.id, b.id, at.toLocal());
          if (by != null) return 'Leave ${x.name} by ${Plan.hm(by.hour * 60 + by.minute)} to be at ${b.name} at ${Plan.hm(at.toLocal().hour * 60 + at.toLocal().minute)}. ${p.way(x, b, hour: at.toLocal().hour)}';
        }
        return p.way(x, b, hour: DateTime.now().hour);
      case 'remove':
        final x = p.find(name);
        if (x == null) return 'No place called "$name".';
        p.remove(x.id);
        await _placesChanged();
        return 'Forgotten: ${x.name}, with its visits and trips.';
      case 'follow':
        return followPlaces(a.args['on'] != false);
      case 'map':
        final here = await whereNow();
        if (here == null) return HesPlacesGlue._noFix;
        final km = (a.args['km'] as num?)?.toInt().clamp(1, 40) ?? 15;
        try {
          final n = await MapSearch.download(here.lat, here.lng, km: km);
          return n == 0 ? 'The map has nothing with a name around here.' : 'Saved $n places within $km km. "What is here" and "find a…" now work with no internet.';
        } catch (err) {
          return HesController._plainError(err);
        }
    }
    return 'I can save, find, here, go, time, leave_by, remove, follow or map.';
  }

  Future<List<Spot>> _find(String q, ({double lat, double lng, double acc})? here) async {
    try {
      return await MapSearch.find(q, lat: here?.lat, lng: here?.lng);
    } catch (_) {
      return const [];
    }
  }

  Future<String> whatIsHere() async {
    final here = await whereNow();
    if (here == null) return HesPlacesGlue._noFix;
    final mine = places.at(here.lat, here.lng, acc: here.acc);
    List<Spot> l = const [];
    try {
      l = await MapSearch.around(here.lat, here.lng, metres: here.acc.clamp(60, 150).round());
    } catch (_) {}
    if (mine != null && mine.named) return 'You are at ${mine.name}.${l.isEmpty ? '' : ' Next to you: ${l.take(3).map((s) => s.name).join(', ')}.'}';
    if (l.isEmpty) return 'I see no shop or office on the map here (${here.lat}, ${here.lng}). Tell me what it is: "this is …" and I remember.';
    final first = l.first.from(here.lat, here.lng), next = l.length < 2 ? 999.0 : l[1].from(here.lat, here.lng);
    // The position is only as good as its error: say so when two shops are equally close.
    final clear = next - first > here.acc.clamp(15, 60);
    return '${clear ? 'This looks like ${l.first.line(null, null)}' : 'You are next to ${l.take(4).map((s) => '${s.name}${s.kind.isEmpty ? '' : ' (${s.kind})'}').join(', ')}'}.${here.acc > 40 ? ' My position can be ${here.acc.round()} m off.' : ''}';
  }

  Future<String> followPlaces(bool on) async {
    if (on && Platform.isAndroid) {
      if (!await Permission.locationWhenInUse.request().isGranted) return 'Allow Location for HES first.';
      if (!await Permission.locationAlways.request().isGranted) return 'Choose "Allow all the time" for Location, or I only know places while HES is open.';
      await Permission.activityRecognition.request();
    }
    places.on = on;
    await _placesChanged();
    return on ? 'I follow your places now. It stays on this phone: never synced, never in Drive.' : 'I stopped following. What I learned is still here; WIPE in Places removes it.';
  }

  Future<void> _placesChanged() async {
    changed();
    final p = places;
    await HesNative.placesConfig(on: p.on, places: [for (final x in p.all) {'id': x.id, 'lat': x.lat, 'lng': x.lng, 'r': x.r}]);
  }

  Future<void> wipePlaces() async {
    places.wipe();
    await HesNative.placesWipe();
    await _placesChanged();
  }

  Future<void> placesTick() async {
    final p = places;
    if (!p.on || _placesBusy) return;
    _placesBusy = true;
    try {
      final now = DateTime.now(), fresh = await HesNative.placesDrain();
      if (fresh.isNotEmpty) {
        final n = p.all.length;
        p.learn(fresh, now: now.millisecondsSinceEpoch);
        n == p.all.length ? changed() : await _placesChanged();
      }
      final ask = p.ask;
      if (ask != null && now.hour >= 9 && now.hour < 21) {
        final no = await nudge('place', 'What is this place?', 'You are often somewhere I have no name for (${ask.place.visits} times, ${Places.span(ask.place.minutes)})${ask.guess.isEmpty ? '' : '. Is it ${ask.guess}?'}', buttons: const [{'label': 'NAME IT', 'as': 'open', 'id': 'name'}, {'label': 'NOT NOW', 'as': 'ignore'}]);
        if (no == null) {
          p.asked(ask.place.id);
          changed();
        }
      }
      if (now.minute % 5 == 0) await _leaveInTime(now);
    } finally {
      _placesBusy = false;
    }
  }

  /// "Leave now" for the next event whose place HES knows, from the player's own trip times.
  Future<void> _leaveInTime(DateTime now) async {
    final p = places, tail = state.ext['placeTail'] is List ? (state.ext['placeTail'] as List).lastOrNull : null;
    if (tail is! Map || p.trips.isEmpty) return;
    final here = p.at((tail['lat'] as num).toDouble(), (tail['lng'] as num).toDouble(), acc: 50);
    if (here == null) return;
    state.ext.remove('leave'); // looked up again from where they are now
    final cal = HesCalendar(state, Plan(e), events: await HesNative.calendarRange(now, now.add(const Duration(hours: 4))));
    for (final x in cal.on(now).where((x) => !x.allDay && (x.kind == 'event' || x.kind == 'plan') && x.start.isAfter(now) && x.start.difference(now).inHours < 4)) {
      final to = p.all.where((y) => y.named && y.id != here.id && RegExp('\\b${RegExp.escape(y.name)}\\b', caseSensitive: false).hasMatch('${x.title} ${x.note}')).firstOrNull;
      final by = to == null ? null : p.leaveBy(here.id, to.id, x.start), key = '${x.id}${x.start}';
      if (by != null) state.ext['leave'] ??= {'title': x.title, 'to': to!.name, 'place': to.id, 'by': by.millisecondsSinceEpoch, 'at': x.start.millisecondsSinceEpoch};
      if (by == null || by.difference(now).inMinutes > 10 || state.ext['leftFor'] == key) continue;
      state.ext['leftFor'] = key;
      await nudge('leave', 'Leave ${by.isAfter(now) ? 'at ${Plan.hm(by.hour * 60 + by.minute)}' : 'now'} for ${to!.name}', '${x.title} is at ${Plan.hm(x.start.hour * 60 + x.start.minute)}. ${('${Weather.umbrella(state.ext['weather'] as Map?, by)} ').trimLeft()}${p.way(here, to, hour: x.start.hour)}', urgent: true);
      return;
    }
  }

  // ── Rooms ──

  Future<Rooms?> _rooms() async {
    final here = await whereNow(), p = here == null ? null : places.at(here.lat, here.lng, acc: here.acc);
    final home = p ?? places.find('home');
    return home == null ? null : Rooms(state.ext, home.id);
  }

  Future<String> _runRoom(BrainAction a) async {
    final r = await _rooms();
    if (r == null) return 'First tell me "this is home" (or where you are), then we walk through it together.';
    final name = Rooms.tidy(a.str('name', a.str('to')));
    switch (a.str('do', 'where')) {
      case 'walk':
        final from = Rooms.tidy(a.str('from'));
        if (from.isEmpty) return 'From which room to which room?';
        await Permission.activityRecognition.request();
        final no = await HesNative.walkStart();
        if (no != null) return no;
        state.ext['walkNow'] = {'a': from, 'b': name, 'place': r.place};
        r.teach(from, await HesNative.wifiPrint());
        changed();
        return 'Counting. Walk from the $from${name.isEmpty ? '' : ' to the $name'} with the phone in your hand, then say "I am here".';
      case 'stop':
        final w = state.ext['walkNow'];
        final got = await HesNative.walkStop();
        state.ext.remove('walkNow');
        if (w is! Map) return 'We were not walking.';
        final to = name.isEmpty ? '${w['b'] ?? ''}' : name, steps = (got['steps'] as num?)?.toInt() ?? 0;
        if (to.isEmpty) return 'Which room is this?';
        if (steps < 2) return 'I counted no steps. Hold the phone in your hand and walk it again.';
        final rooms = Rooms(state.ext, '${w['place']}')..walk('${w['a']}', to, steps, (got['seconds'] as num?)?.toInt() ?? 0, [for (final h in (got['headings'] is List ? got['headings'] as List : const [])) if (h is num) h.toInt()]);
        rooms.teach(to, await HesNative.wifiPrint());
        changed();
        final climb = (got['climbM'] as num?)?.toDouble() ?? 0;
        return '${rooms.way('${w['a']}', to)}${climb.abs() > 2 ? ' You went ${climb > 0 ? 'up' : 'down'} a floor.' : ''} Walk it again another day and the number gets better.';
      case 'here':
        if (name.isEmpty) return 'Which room is this?';
        final wifi = await HesNative.wifiPrint();
        r.teach(name, wifi);
        changed();
        return wifi.length < 2 ? 'Noted: $name. I hear too little Wi-Fi here to recognise it by myself.' : 'I know the $name now. Tell me again from another corner and I get surer.';
      case 'where':
        if (r.names.length < 2) return 'I know ${r.names.length} room${r.names.length == 1 ? '' : 's'} here. Go to a room and say "this is the kitchen", for each one.';
        final w = r.where(await HesNative.wifiPrint());
        return w == null ? 'I cannot tell which room this is. Tell me, and I learn it.' : (w.sure ? 'You are in the ${w.room}.' : 'I think you are in the ${w.room}, but I am not sure.');
      case 'way':
        var from = a.str('from');
        if (from.isEmpty) from = r.where(await HesNative.wifiPrint())?.room ?? '';
        if (from.isEmpty) return 'From which room?';
        return r.way(from, name);
      case 'remove':
        r.remove(name);
        changed();
        return 'Forgotten: $name.';
    }
    return 'I can walk, stop, here, where, way or remove.';
  }
}
