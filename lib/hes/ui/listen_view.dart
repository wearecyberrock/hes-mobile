import 'dart:async';

import 'package:flutter/material.dart';

import '../../assimilis/voice/jarvis_voice.dart';
import '../brain/actions.dart';
import '../hes_controller.dart';
import '../voice/talk_loop.dart';
import 'hes_ui.dart';

/// CLASS NOTES: writes down what is said and makes notes, homework and quiz cards out of it. No sound is kept.
class ListenView extends StatefulWidget {
  final Ear? ear;
  const ListenView({super.key, this.ear});
  @override
  State<ListenView> createState() => _ListenViewState();
}

class _ListenViewState extends State<ListenView> {
  HesController get hes => HesController.to;
  late final Ear ear = widget.ear ?? PhoneEar();
  bool on = false, busy = false;
  String kept = '', now = '', said = '', openId = '';
  int _round = 0, _bad = 0;

  String get _text => [kept, now].where((x) => x.isNotEmpty).join(' ');

  @override
  void dispose() {
    _round++;
    unawaited(ear.stop());
    // Leaving in the middle keeps the words.
    if (on && _text.length > 40) hes.desk.note('Notes ${DateTime.now().toString().substring(0, 16)}', _text, now: DateTime.now().millisecondsSinceEpoch);
    super.dispose();
  }

  Future<void> _start() async {
    if (!await ear.ready().catchError((_) => false)) {
      return setState(() => said = 'I cannot hear. Allow the microphone for HES in Android settings.');
    }
    setState(() {
      on = true;
      kept = now = said = '';
      _bad = 0;
    });
    await _listen();
  }

  /// The phone listens for less than a minute at a time, so it is started again until STOP.
  Future<void> _listen() async {
    final me = ++_round;
    void next(String error) {
      if (me != _round || !mounted) return;
      _round++;
      setState(() {
        kept = _text;
        now = '';
      });
      // "Nothing heard" is normal in a quiet room; anything else a hundred times over is a broken microphone.
      _bad = error.isEmpty || error.contains('no_match') || error.contains('timeout') ? 0 : _bad + 1;
      if (!on) return;
      if (_bad > 100) {
        setState(() => said = 'The microphone keeps stopping ($error). Your words are kept.');
        unawaited(_stop());
        return;
      }
      Timer(const Duration(milliseconds: 250), () {
        if (mounted && on) unawaited(_listen());
      });
    }

    try {
      await ear.listen(VoiceUse.dictate, words: (t, _) {
        if (me == _round && mounted) setState(() => now = t);
      }, ended: next);
    } catch (err) {
      next('$err');
    }
  }

  Future<void> _stop() async {
    _round++;
    final t = _text;
    setState(() {
      on = false;
      busy = t.length > 40;
      kept = t;
      now = '';
    });
    await ear.stop();
    if (t.length <= 40) return setState(() => said = 'I heard too little to make notes.');
    await _make(t);
  }

  Future<void> _make(String t, {String? id}) async {
    setState(() => busy = true);
    try {
      final n = await hes.makeNotes(t, id: id);
      openId = '${n['id']}';
      kept = '';
    } catch (err) {
      said = '$err'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => busy = false);
  }

  Widget _note(Map<String, dynamic> n) {
    final open = openId == n['id'], todo = [...((n['todo'] as List?) ?? const [])], cards = ((n['cards'] as List?) ?? const []).whereType<Map>().toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SysPanel(
        onTap: () => setState(() => openId = open ? '' : '${n['id']}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${n['title']}', style: AssimilisBrand.body(14, w: FontWeight.w600)),
          Text('${DateTime.fromMillisecondsSinceEpoch((n['at'] as num).toInt()).toString().substring(0, 16)}${cards.isEmpty ? '' : ' · ${cards.length} quiz card${cards.length == 1 ? '' : 's'}'}', style: AssimilisBrand.body(11.5, color: AssimilisBrand.muted)),
          if (open) ...[
            const SizedBox(height: 8),
            SelectableText('${n['sum'] ?? n['said']}', style: AssimilisBrand.body(13.5)),
            for (final t in todo)
              Row(children: [
                Expanded(child: Text('$t', style: AssimilisBrand.body(13))),
                TextButton(
                  onPressed: () async {
                    Hes.toast(await hes.run(BrainAction('quest', {'title': '$t'}), player: 'button') ?? 'Added.');
                  },
                  child: const Text('MAKE A QUEST'),
                ),
              ]),
            Wrap(spacing: 8, children: [
              if (n['sum'] == null) FilledButton(onPressed: busy ? null : () => _make('${n['said']}', id: '${n['id']}'), child: const Text('MAKE THE NOTES')),
              if (cards.isNotEmpty) FilledButton(onPressed: () => hes.openCore(draft: 'Quiz me one question at a time on my notes "${n['title']}"'), child: const Text('QUIZ ME')),
              TextButton(
                onPressed: () async {
                  if (!await hes.askYes('Delete these notes?', '${n['title']}', yes: 'DELETE')) return;
                  hes.desk.drop('notes', '${n['id']}');
                  hes.changed();
                  if (mounted) setState(() {});
                },
                child: const Text('DELETE'),
              ),
            ]),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => HesPage(
        title: 'Class notes',
        subtitle: 'I write down what I hear',
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
          if (busy) const LinearProgressIndicator(),
          FilledButton.icon(onPressed: busy ? null : (on ? _stop : _start), icon: Icon(on ? Icons.stop : Icons.mic, size: 18), label: Text(on ? 'STOP AND MAKE NOTES' : 'START')),
          const SizedBox(height: 8),
          Text(on ? 'Keep this page open and the phone near the speaker.' : 'No sound is kept, only words. Ask first when others are in the room.', style: AssimilisBrand.body(12.5, color: AssimilisBrand.muted)),
          if (said.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(said, style: AssimilisBrand.body(13.5, color: Hes.gold))),
          if (on || kept.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: SysPanel(child: Text(_text.isEmpty ? 'Listening…' : _text.length > 700 ? '…${_text.substring(_text.length - 700)}' : _text, style: AssimilisBrand.body(13.5))),
            ),
          if (hes.desk.notes.isNotEmpty) const SysHeader('Kept'),
          for (final n in hes.desk.notes.reversed) _note(n),
        ]),
      );
}

/// TRANSLATE: two people, one phone. Each taps their own side and talks; HES says it in the other language.
class TranslateView extends StatefulWidget {
  final String to;
  final Ear? ear;
  const TranslateView({super.key, this.to = '', this.ear});
  static const languages = {
    'English': 'en-US', 'Spanish': 'es-ES', 'French': 'fr-FR', 'Portuguese': 'pt-BR', 'German': 'de-DE', 'Italian': 'it-IT', 'Dutch': 'nl-NL', //
    'Chinese': 'zh-CN', 'Japanese': 'ja-JP', 'Korean': 'ko-KR', 'Arabic': 'ar-SA', 'Hindi': 'hi-IN', 'Russian': 'ru-RU', 'Turkish': 'tr-TR',
  };
  @override
  State<TranslateView> createState() => _TranslateViewState();
}

class _TranslateViewState extends State<TranslateView> {
  late final Ear ear = widget.ear ?? PhoneEar();
  String mine = 'English', theirs = 'Spanish', heard = '', said = '';
  int side = 0; // 1 = me, 2 = them, 0 = nobody talks
  bool busy = false;
  final lines = <({bool me, String from, String to})>[];

  @override
  void initState() {
    super.initState();
    theirs = TranslateView.languages.keys.where((l) => l.toLowerCase() == widget.to.trim().toLowerCase() && l != mine).firstOrNull ?? theirs;
  }

  @override
  void dispose() {
    unawaited(ear.stop());
    unawaited(JarvisVoice.instance.stop());
    super.dispose();
  }

  Future<void> _tap(int who) async {
    if (busy) return;
    if (side != 0) return _finish();
    if (!await ear.ready().catchError((_) => false)) return setState(() => said = 'I cannot hear. Allow the microphone for HES.');
    final e = ear;
    if (e is PhoneEar) e.locale = TranslateView.languages[who == 1 ? mine : theirs]!.replaceAll('-', '_');
    setState(() {
      side = who;
      heard = said = '';
    });
    await e.listen(VoiceUse.ask, words: (t, _) => mounted ? setState(() => heard = t) : null, ended: (_) => unawaited(_finish()));
  }

  Future<void> _finish() async {
    if (side == 0 || busy || !mounted) return;
    final me = side == 1, t = heard.trim(), from = me ? mine : theirs, to = me ? theirs : mine;
    setState(() {
      side = 0;
      busy = t.isNotEmpty;
    });
    await ear.stop();
    if (t.isEmpty) return setState(() => said = 'I heard nothing. Tap and talk again.');
    try {
      final r = await HesController.to.translate(t, from, to);
      if (!mounted) return;
      setState(() => lines.insert(0, (me: me, from: t, to: r)));
      final spoke = await JarvisVoice.instance.speakIn(r, TranslateView.languages[to]!).catchError((_) => false);
      if (!spoke) said = 'This phone has no $to voice. Show them the words, or add it in Android settings, Text-to-speech.';
    } catch (err) {
      said = '$err'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => busy = false);
  }

  Widget _side(int who, String lang, void Function(String) set) => Expanded(
        child: Column(children: [
          DropdownButton<String>(isExpanded: true, value: lang, items: [for (final l in TranslateView.languages.keys) DropdownMenuItem(value: l, child: Text(l))], onChanged: side != 0 || busy ? null : (v) => v == mine || v == theirs ? null : setState(() => set(v!))),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            height: 72,
            child: side == who
                ? FilledButton(onPressed: () => _tap(who), child: const Text('DONE'))
                : OutlinedButton(onPressed: busy || side != 0 ? null : () => _tap(who), child: Text(who == 1 ? 'I TALK' : 'THEY TALK')),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => HesPage(
        title: 'Translate',
        subtitle: 'Two people, one phone',
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
          Row(children: [_side(1, mine, (v) => mine = v), const SizedBox(width: 12), _side(2, theirs, (v) => theirs = v)]),
          const SizedBox(height: 12),
          if (busy) const LinearProgressIndicator(),
          if (side != 0) Text(heard.isEmpty ? 'Listening…' : heard, style: AssimilisBrand.body(15)),
          if (said.isNotEmpty) Text(said, style: AssimilisBrand.body(13, color: Hes.gold)),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SysPanel(
                accent: l.me ? Hes.sys : Hes.green,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(l.from, style: AssimilisBrand.body(12.5, color: AssimilisBrand.muted)), Text(l.to, style: AssimilisBrand.body(18))]),
              ),
            ),
        ]),
      );
}
