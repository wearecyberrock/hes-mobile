part of '../hes_controller.dart';

/// The home page's own needs: what happened while they were away, and what the big button does.
extension HesHomeGlue on HesController {
  HomeNow get home => HomeNow(e, DateTime.now());

  /// Called while the home page is on screen. A gap of half an hour means they were away.
  void homeSeen() {
    final last = (state.ext['homeSeenAt'] as num?)?.toInt();
    if (last != null && _ms - last > 30 * 60000 && state.ext['awayFrom'] == null) state.ext['awayFrom'] = last;
    state.ext['homeSeenAt'] = _ms;
    HomeNow.seen(state.ext, DateTime.now());
  }

  /// Things HES did by itself since they last looked, newest first. [undo] is the id of one that can be taken back.
  List<({String text, String why, String undo})> get away {
    final from = (state.ext['awayFrom'] as num?)?.toInt();
    if (from == null) return const [];
    final out = <(int, ({String text, String why, String undo}))>[
      for (final x in team.ops) if ((x['at'] as num) > from && x['kind'] != 'undone') ((x['at'] as num).toInt(), (text: '${x['what']}', why: '${x['why'] ?? ''}', undo: x['was'] is Map ? '${x['id']}' : '')),
      for (final j in Jobs(state.ext).all) if ((j.wentAt ?? 0) > from) (j.wentAt!, (text: j.title, why: j.result, undo: '')),
      for (final x in AutoMode(state.ext).log)
        if (x['auto'] == true && x['ok'] != false && ((x['at'] as num?) ?? 0) > from && !Jobs(state.ext).all.any((j) => (j.wentAt ?? 0) > from && '${j.action['to']}' == '${x['target']}'))
          ((x['at'] as num).toInt(), (text: '${AutoMode.labels[x['kind']] ?? x['kind']}: ${x['target'] ?? ''}', why: '${x['text'] ?? ''}', undo: '')),
      for (final x in agentNotes) if (((x['came'] as num?) ?? 0) > from) ((x['came'] as num).toInt(), (text: 'A note from ${x['from']}: ${x['title']}', why: 'Life → Drive', undo: '')),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final x in out.take(6)) x.$2];
  }

  void awayRead() {
    state.ext.remove('awayFrom');
    changed();
  }

  /// The big button.
  Future<void> homeDo(HomeAct a) async {
    switch (a.kind) {
      case 'quest':
        announce(e.completeQuest(a.arg));
        changed();
      case 'gym':
        await run(const BrainAction('hes_open', {'page': 'gym'}), player: 'button');
      case 'go':
        await run(BrainAction('place', {'do': 'go', 'to': a.title.replaceFirst('Go to ', '')}), player: 'button');
      case 'rescue':
        chat.add(ChatLine(false, await rescue(), source: 'system'));
        changed();
      case 'person':
        final p = life.people.where((p) => p['id'] == a.arg).firstOrNull;
        openCore(draft: 'Write to ${p?['name'] ?? ''} on WhatsApp: ');
      case 'mission':
        openCore(draft: 'About my mission "${Missions(state.ext).byId(a.arg)?.goal ?? ''}": ');
      default:
        openCore(draft: a.arg);
    }
  }

  void homeSkip(HomeAct a) {
    HomeNow.skip(state.ext, a.key, DateTime.now());
    changed();
  }
}
