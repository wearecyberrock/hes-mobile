import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:url_launcher/url_launcher.dart';

import '../hes_controller.dart';
import '../voice/hes_voice.dart';
import 'core_view.dart';
import 'cards.dart';
import 'hes_ui.dart';

/// CORE: talk to the System. Voice, text or a camera scan. It answers, then acts:
/// logs, quests, shields, alarms, calendar, opening or closing apps, phone tasks, video and web search.
class CoreTab extends StatefulWidget {
  const CoreTab({super.key});
  @override
  State<CoreTab> createState() => _CoreTabState();
}

class _CoreTabState extends State<CoreTab> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _speech = stt.SpeechToText();
  final listening = false.obs;
  bool _speechReady = false;
  late final Worker _chatWorker;

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    _chatWorker = ever(hes.chat, (_) => _toBottom());
  }

  @override
  void dispose() {
    _chatWorker.dispose();
    _speech.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      });

  Future<void> _send([String? text, String? image]) async {
    final t = (text ?? _input.text).trim();
    if (t.isEmpty && image == null) return;
    _input.clear();
    await hes.send(t, imagePath: image);
  }

  Future<void> _mic() async {
    if (listening.value) {
      await _speech.stop();
      listening.value = false;
      return;
    }
    await HesVoice.instance.stop();
    _speechReady = _speechReady || await _speech.initialize(onStatus: (s) {
      if (s == 'done' || s == 'notListening') listening.value = false;
    }, onError: (_) => listening.value = false);
    if (!_speechReady) {
      Hes.toast('Speech recognition is not available. Allow the microphone for HES.');
      return;
    }
    listening.value = true;
    await _speech.listen(
      onResult: (r) {
        _input.text = r.recognizedWords;
        if (r.finalResult) {
          listening.value = false;
          _send(r.recognizedWords);
        }
      },
      listenOptions: stt.SpeechListenOptions(partialResults: true, cancelOnError: true, pauseFor: const Duration(seconds: 3)),
    );
  }

  Future<void> _scan() async {
    final src = await Get.bottomSheet<ImageSource>(
      Theme(
        data: Hes.theme(),
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: const Icon(Icons.photo_camera), title: const Text('Scan with camera'), subtitle: const Text('Meal, outfit, receipt, page…'), onTap: () => Get.back(result: ImageSource.camera)),
            ListTile(leading: const Icon(Icons.photo_library), title: const Text('Pick a photo'), onTap: () => Get.back(result: ImageSource.gallery)),
          ]),
        ),
      ),
      backgroundColor: AssimilisBrand.panel,
    );
    if (src == null) return;
    final x = await ImagePicker().pickImage(source: src, maxWidth: 1280, imageQuality: 80);
    if (x == null) return;
    await _send(_input.text.isEmpty ? 'Scan this. If it is food, log the meal with calories and protein.' : _input.text, x.path);
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      CoreView(height: 290, listening: listening, caption: 'HES CORE'),
      Expanded(
        child: Obx(() {
          final lines = hes.chat;
          if (lines.isEmpty) return _hints();
          return ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            itemCount: lines.length + (hes.busy.value ? 1 : 0),
            itemBuilder: (_, i) => i >= lines.length ? _thinking() : _Bubble(lines[i]),
          );
        }),
      ),
      Obx(() => hes.syncStatus.value.isEmpty || !hes.busy.value
          ? const SizedBox.shrink()
          : Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Text(hes.syncStatus.value, style: AssimilisBrand.label(9), maxLines: 1, overflow: TextOverflow.ellipsis))),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: Row(children: [
            IconButton(onPressed: _scan, icon: const Icon(Icons.center_focus_strong, color: Hes.sysSoft), tooltip: 'Scan'),
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(hintText: 'Speak to the System…', isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
              ),
            ),
            Obx(() => IconButton(
                  onPressed: _mic,
                  tooltip: 'Talk',
                  icon: Icon(listening.value ? Icons.graphic_eq : Icons.mic_none, color: listening.value ? Hes.red : Hes.sysSoft),
                )),
            Obx(() => IconButton(
                  onPressed: hes.busy.value ? null : _send,
                  icon: const Icon(Icons.send, color: Hes.sys),
                )),
          ]),
        ),
      ),
    ]);
  }

  Widget _thinking() => Padding(
        padding: const EdgeInsets.all(10),
        child: Row(children: [
          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Text('PROCESSING…', style: AssimilisBrand.label(10, color: Hes.sysSoft)),
        ]),
      );

  Widget _hints() {
    const ideas = [
      'Wake me at 6:30 on weekdays',
      'Block TikTok until my dailies are done',
      'I did 50 push-ups',
      'Give me a looksmax quest',
      'Find a video on posture fixes',
      'Gym with Sam tomorrow 6pm',
      'Close Instagram',
      'Brief me',
    ];
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('[ SYSTEM ] Awaiting orders, ${hes.state.profile.name}.', style: AssimilisBrand.label(12, color: Hes.sysSoft)),
      const SizedBox(height: 12),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final s in ideas)
          ActionChip(label: Text(s, style: AssimilisBrand.body(12)), onPressed: () => s == 'Brief me' ? hes.briefing() : _send(s)),
      ]),
    ]);
  }
}

class _Bubble extends StatelessWidget {
  final ChatLine l;
  const _Bubble(this.l);
  @override
  Widget build(BuildContext context) {
    final me = l.fromPlayer;
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.86),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: me ? Hes.sys.withValues(alpha: 0.12) : AssimilisBrand.panel,
          border: Border.all(color: me ? Hes.sys.withValues(alpha: 0.5) : AssimilisBrand.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!me) Text('[ SYSTEM${l.source.isEmpty ? '' : ' · ${l.source.toUpperCase()}'} ]', style: AssimilisBrand.label(8, color: Hes.sysSoft)),
          if (!me) const SizedBox(height: 3),
          if (l.imagePath != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: Image.file(File(l.imagePath!), height: 150, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.photo_camera_outlined)),
              ),
            ),
          SelectableText(l.text, style: AssimilisBrand.body(14)),
          for (final c in l.cards) HesCard(c),
          for (final v in l.videos.take(5))
            InkWell(
              onTap: () => launchUrl(Uri.parse(v.url), mode: LaunchMode.externalApplication),
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: Image.network(v.thumb, width: 110, height: 62, fit: BoxFit.cover, errorBuilder: (_, _, _) => Container(width: 110, height: 62, color: AssimilisBrand.raised, child: const Icon(Icons.play_arrow))),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(v.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(12, w: FontWeight.w600)),
                      Text('${v.channel} · ${v.duration}', style: AssimilisBrand.label(9)),
                    ]),
                  ),
                ]),
              ),
            ),
          for (final w in l.links.take(5))
            InkWell(
              onTap: () => launchUrl(Uri.parse(w.url), mode: LaunchMode.externalApplication),
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(w.title, style: AssimilisBrand.body(13, color: Hes.sysSoft, w: FontWeight.w600)),
                  if (w.snippet.isNotEmpty) Text(w.snippet, maxLines: 2, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
