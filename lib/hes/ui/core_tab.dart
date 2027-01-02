import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../controllers/server_controller.dart';
import '../../services/download_service.dart';
import '../../services/inference_service.dart';
import '../brain/brain_router.dart';
import '../brain/token_meter.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../phone/undo_window.dart';
import '../sync/hes_api.dart';
import '../tools/document_reader.dart';
import '../voice/hes_voice.dart';
import '../voice/talk_loop.dart';
import 'addon_view.dart';
import 'brain_view.dart';
import 'core_view.dart';
import 'cards.dart';
import 'diagram_view.dart';
import 'hes_ui.dart';
import 'quiz_card.dart';
import 'self_pages.dart';

/// CORE: talk to the System. Voice, text, clipboard image paste, camera scan, PDFs, or live screen OCR.
class CoreTab extends StatefulWidget {
  final bool active;
  const CoreTab({super.key, this.active = true});
  @override
  State<CoreTab> createState() => _CoreTabState();
}

class _CoreTabState extends State<CoreTab> with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  late final TalkLoop _voice = TalkLoop(
    ear: PhoneEar(),
    onSend: (t) => _send(t, null, true), // spoken: answer from the faster sources
    onHeard: (t) {
      _input.text = t;
      _input.selection = TextSelection.collapsed(offset: t.length);
    },
    quiet: _spokenAll,
    hush: HesVoice.instance.stop,
    onOff: (why) => unawaited(_voiceOff(why)),
  );
  RxBool get listening => _voice.listening;
  final _typed = false.obs;
  final _attachedPath = ''.obs;
  final _attachedLabel = ''.obs;
  late final Worker _chatWorker;
  late final Worker _wakeWorker;
  late final Worker _askWorker;
  final _awayFromBottom = false.obs; // shows the jump-to-latest button
  final _unread = 0.obs; // replies that arrived while scrolled up
  final _slash = ''.obs; // what follows "/" in the box, for command suggestions
  List<({String cmd, String what})> _skillCmds = const [];
  int _seen = 0;

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _seen = hes.chat.length;
    _chatWorker = ever(hes.chat, (_) => _onChat());
    _wakeWorker = ever(hes.wakeWordPulse, (_) {
      if (mounted && _voice.use.value == VoiceUse.off) _listen(VoiceUse.ask);
    });
    _askWorker = ever(hes.coreAsk, (a) {
      final d = a?.draft ?? '';
      if (!mounted || d.isEmpty) return;
      _input.text = d;
      _input.selection = TextSelection.collapsed(offset: d.length);
    });
    _scroll.addListener(_onScroll);
    _input.addListener(() {
      final t = _input.text;
      _typed.value = t.trim().isNotEmpty;
      _slash.value = t.startsWith('/') && !t.contains(' ') ? t.substring(1).toLowerCase() : '';
    });
    _loadSkills();
    _checkShared();
    WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom(jump: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkShared();
  }

  Future<void> _checkShared() async {
    final shared = await HesNative.takeSharedInput();
    if (shared == null || !mounted) return;
    final path = '${shared['path'] ?? ''}'.trim();
    final text = '${shared['text'] ?? ''}'.trim();
    if (path.isNotEmpty) {
      _stageFile(path, label: path.split(Platform.pathSeparator).last);
    }
    if (text.isNotEmpty) {
      _input.text = _input.text.isEmpty ? text : '${_input.text}\n$text';
    }
    Hes.toast('Attached shared content to Core chat.');
  }

  void _stageFile(String path, {String? label}) {
    _attachedPath.value = path;
    _attachedLabel.value = label ?? path.split(Platform.pathSeparator).last;
  }

  void _clearAttachment() {
    _attachedPath.value = '';
    _attachedLabel.value = '';
  }

  Future<void> _onContentInserted(KeyboardInsertedContent content) async {
    final bytes = content.data;
    if (bytes == null || bytes.isEmpty) return;
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/hes_clip')..createSync(recursive: true);
      final ext = content.mimeType.contains('png')
          ? 'png'
          : content.mimeType.contains('webp')
              ? 'webp'
              : content.mimeType.contains('gif')
                  ? 'gif'
                  : 'jpg';
      final file = File('${dir.path}/kbd-${DateTime.now().millisecondsSinceEpoch}.$ext');
      await file.writeAsBytes(bytes, flush: true);
      _stageFile(file.path, label: 'Pasted image');
      Hes.toast('Image pasted from keyboard.');
    } catch (e) {
      Hes.toast('Could not paste image: $e');
    }
  }

  Future<void> _loadSkills() async {
    final s = await hes.allSkills();
    if (!mounted) return;
    _skillCmds = [
      for (final e in HesController.commands.entries) (cmd: e.key, what: e.value),
      for (final k in s.where((k) => !k.name.startsWith('addon:'))) (cmd: '/${k.name}', what: k.when),
    ];
  }

  bool get _nearBottom => !_scroll.hasClients || _scroll.position.maxScrollExtent - _scroll.position.pixels < 140;

  void _onScroll() {
    final away = !_nearBottom;
    if (away != _awayFromBottom.value) _awayFromBottom.value = away;
    if (!away) _unread.value = 0;
  }

  /// New lines: follow them only when already at the bottom (or when the player just sent one); else count them.
  void _onChat() {
    final n = hes.chat.length;
    final grew = n > _seen;
    final mine = grew && hes.chat.last.fromPlayer;
    if (n < _seen || !grew) {
      _seen = n;
      _toBottom(jump: true); // another chat was opened
      return;
    }
    if (_nearBottom || mine) {
      _toBottom();
    } else {
      _unread.value += n - _seen;
    }
    _seen = n;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chatWorker.dispose();
    _wakeWorker.dispose();
    _askWorker.dispose();
    _voice.dispose();
    hes.inTalk = false;
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom({bool jump = false}) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        _unread.value = 0;
        if (jump) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
          // Lines with pictures grow after layout: land on the real end.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
          });
        } else {
          _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        }
      });

  void _chats() => Get.bottomSheet(Theme(data: Hes.theme(), child: const _ChatList()), backgroundColor: AssimilisBrand.panel, isScrollControlled: true);

  /// The message box keeps its words when something spoken is sent: they may be a draft.
  Future<void> _send([String? text, String? image, bool voice = false]) async {
    final staged = _attachedPath.value;
    final attach = image ?? (staged.isNotEmpty ? staged : null);
    var t = (text ?? _input.text).trim();
    if (t.isEmpty && attach == null) return;
    if (t.isEmpty && attach != null) {
      t = DocumentReader.isImage(attach) ? 'Read and analyze this image. If it is food, log the meal with calories and protein.' : 'Read and summarize this document.';
    }
    if (_voice.use.value == VoiceUse.dictate) await _voice.stop();
    _input.text = voice ? _draft : '';
    _clearAttachment();
    await hes.send(t, imagePath: attach, voice: voice, aloud: voice && _voice.talking);
  }

  String _draft = '';

  Future<void> _spokenAll() async {
    final v = HesVoice.instance;
    while (mounted && (v.speaking.value || v.queued.value > 0)) {
      await Future.delayed(const Duration(milliseconds: 150));
    }
  }

  Future<void> _listen(VoiceUse use) async {
    _draft = _input.text;
    hes.inTalk = use == VoiceUse.talk;
    if (hes.wakeWordOn.value) await HesNative.pauseWakeWord(true);
    await _voice.start(use, already: _input.text);
  }

  Future<void> _voiceOff(String why) async {
    hes.inTalk = false;
    if (why.isNotEmpty) Hes.toast(why);
    if (!hes.wakeWordOn.value) return;
    await _spokenAll(); // the wake word must not hear HES itself
    if (_voice.use.value == VoiceUse.off) await HesNative.pauseWakeWord(false);
  }

  /// Back and forth: HES listens, answers out loud, and listens again until you end it.
  Future<void> _toggleTalk() async {
    if (_voice.talking) {
      await _voice.stop();
      return;
    }
    await _listen(VoiceUse.talk);
  }

  Future<void> _toggleWakeWord() async {
    final next = !hes.wakeWordOn.value;
    final err = await hes.setWakeWord(next);
    if (err != null) {
      Hes.toast(err);
    } else {
      Hes.toast(next ? 'Offline "Hey HES" / "Arise" wake-word ON.' : 'Wake-word listener OFF.');
    }
  }

  /// The microphone writes what you say into the box, through pauses, until you tap it again. In a talk it cuts in.
  Future<void> _mic() async {
    switch (_voice.use.value) {
      case VoiceUse.off:
        await _listen(VoiceUse.dictate);
      case VoiceUse.talk:
        if (hes.busy.value && !listening.value) hes.stopAnswer();
        await _voice.nudge();
      default:
        await _voice.stop();
    }
  }

  Future<void> _pasteClipboardImage() async {
    final path = await HesNative.clipboardImage();
    if (path != null && path.isNotEmpty) {
      _stageFile(path, label: 'Clipboard image');
      Hes.toast('Image pasted from clipboard.');
      return;
    }
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final txt = data?.text?.trim() ?? '';
    if (txt.isNotEmpty) {
      _input.text = _input.text.isEmpty ? txt : '${_input.text} $txt';
      Hes.toast('No image on clipboard — pasted text instead.');
    } else {
      Hes.toast('Clipboard has no image or text.');
    }
  }

  Future<void> _scan() async {
    final pick = await Get.bottomSheet<String>(
      Theme(
        data: Hes.theme(),
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: const Icon(Icons.photo_library, color: Hes.sysSoft), title: const Text('Attach Photo / Camera'), subtitle: const Text('Pick from gallery or take a photo (vision + OCR)'), onTap: () => Get.back(result: 'photo_choice')),
            ListTile(leading: const Icon(Icons.content_paste_go, color: Hes.sys), title: const Text('Paste Image from Clipboard'), subtitle: const Text('Screenshots, copied photos, browser images'), onTap: () => Get.back(result: 'clipboard')),
            ListTile(leading: const Icon(Icons.description_outlined, color: Hes.gold), title: const Text('Scan Document / PDF'), subtitle: const Text('PDF, Markdown, TXT, CSV, JSON (offline reader)'), onTap: () => Get.back(result: 'doc')),
            ListTile(leading: const Icon(Icons.document_scanner_outlined, color: Hes.green), title: const Text('Ask About Screen (3s countdown)'), subtitle: const Text('Switch to any app — captures OCR into editable draft'), onTap: () => Get.back(result: 'ocr_screen')),
            ListTile(leading: const Icon(Icons.auto_awesome, color: Hes.purple), title: const Text('Generate Image'), subtitle: const Text('Cloud API → Local Stable Diffusion → Offline Graphic Forge'), onTap: () => Get.back(result: 'gen_image')),
            ListTile(
              leading: Icon(_voice.talking ? Icons.headset_mic : Icons.headset_mic_outlined, color: _voice.talking ? Hes.green : Hes.sysSoft),
              title: Text(_voice.talking ? 'End the talk' : 'Talk with HES'),
              subtitle: const Text('Back and forth out loud, hands-free, until you end it'),
              onTap: () => Get.back(result: 'hands_free'),
            ),
          ]),
        ),
      ),
      backgroundColor: AssimilisBrand.panel,
    );
    if (pick == null) return;
    switch (pick) {
      case 'photo_choice':
        final src = await Get.bottomSheet<String>(
          Theme(
            data: Hes.theme(),
            child: SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(leading: const Icon(Icons.photo_camera, color: Hes.sys), title: const Text('Point the camera at something'), onTap: () => Get.back(result: 'camera')),
                ListTile(leading: const Icon(Icons.photo_library, color: Hes.sysSoft), title: const Text('Choose from gallery'), onTap: () => Get.back(result: 'gallery')),
              ]),
            ),
          ),
          backgroundColor: AssimilisBrand.panel,
        );
        if (src == null) return;
        final x = await ImagePicker().pickImage(source: src == 'camera' ? ImageSource.camera : ImageSource.gallery, maxWidth: 1440, imageQuality: 85);
        if (x == null) return;
        _stageFile(x.path, label: x.name);
        return;
      case 'clipboard':
        await _pasteClipboardImage();
        return;
      case 'doc':
        final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf', 'txt', 'md', 'csv', 'json', 'log', 'yaml', 'yml']);
        final f = r.firstOrNull;
        if (f?.path == null) return;
        _stageFile(f!.path!, label: f.name);
        return;
      case 'ocr_screen':
        Hes.toast('Reading screen in 3 seconds… switch to the app you want scanned.');
        await Future.delayed(const Duration(seconds: 3));
        if (!mounted) return;
        final ocr = await DocumentReader.readScreen();
        if (ocr.text.isEmpty) {
          Hes.toast(ocr.error.isEmpty ? 'No readable text found on screen.' : ocr.error);
          return;
        }
        final snippet = ocr.text.length > 1400 ? '${ocr.text.substring(0, 1400)}…' : ocr.text;
        _input.text = 'Help me with this screen:\n$snippet';
        _input.selection = TextSelection.collapsed(offset: _input.text.length);
        Hes.toast('Screen text placed in draft — edit or tap Send.');
        return;
      case 'gen_image':
        final p = TextEditingController();
        final prompt = await Get.dialog<String>(Theme(
          data: Hes.theme(),
          child: AlertDialog(
            title: const Text('Generate Image'),
            content: TextField(controller: p, autofocus: true, minLines: 2, maxLines: 4, decoration: const InputDecoration(hintText: 'e.g. Cyberpunk glowing cyan Manhwa level-up poster')),
            actions: [
              TextButton(onPressed: () => Get.back(), child: const Text('CANCEL')),
              FilledButton(onPressed: () => Get.back(result: p.text.trim()), child: const Text('GENERATE')),
            ],
          ),
        ));
        p.dispose();
        if (prompt != null && prompt.isNotEmpty) {
          await _send('Generate an image: $prompt');
        }
        return;
      case 'hands_free':
        await _toggleTalk();
        return;
    }
  }

  Future<void> _pickModel() async {
    final brain = HesBrain.instance;
    final cur = await brain.source;
    final curCli = await brain.cli;
    final curAm = await brain.assimilisModel;
    final curLocal = await brain.coreFilename ?? '';
    List<String> assimilisModels = const [];
    if (await HesApi.instance.lends) {
      try {
        assimilisModels = await HesApi.instance.linkModels().timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    List<String> localModels = const [];
    if (Get.isRegistered<DownloadService>()) {
      try {
        localModels = (await Get.find<DownloadService>().getDownloadedModels())
            .where((f) => RegExp(r'\.(gguf|litertlm)$', caseSensitive: false).hasMatch(f))
            .toList();
      } catch (_) {}
    }
    final lendingOn = Get.isRegistered<ServerController>() && Get.find<ServerController>().isRunning.value;
    final lendingUrl = Get.isRegistered<ServerController>() ? (Get.find<ServerController>().localUrl.value ?? '') : '';
    if (!mounted) return;
    await Get.bottomSheet(
      Theme(
        data: Hes.theme(),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('[ UNIFIED CORE MODEL PICKER ]', style: AssimilisBrand.label(11, color: Hes.sys)),
              const SizedBox(height: 6),
              Text('One brain & model selector for Core chat, subagents, builds, local GGUF/LiteRT models, and lending.', style: AssimilisBrand.body(11)),
              const SizedBox(height: 10),
              for (final s in BrainSource.values)
                ListTile(
                  dense: true,
                  leading: Icon(cur == s ? Icons.radio_button_checked : Icons.radio_button_off, color: cur == s ? Hes.sys : AssimilisBrand.faint, size: 18),
                  title: Text(s.label, style: AssimilisBrand.body(13)),
                  subtitle: s == BrainSource.cli ? Text('Active CLI: ${HesBrain.brainClis[curCli] ?? curCli}', style: AssimilisBrand.label(9)) : null,
                  onTap: () async {
                    await brain.setSource(s);
                    Get.back();
                    Hes.toast('Core brain: ${s.label}');
                  },
                ),
              const Divider(),
              Text('AGENT CLIS (BUILT-IN LINUX / TERMUX)', style: AssimilisBrand.label(9, color: Hes.purple)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in HesBrain.brainClis.entries)
                  ChoiceChip(
                    label: Text(e.value, style: AssimilisBrand.label(10)),
                    selected: cur == BrainSource.cli && curCli == e.key,
                    onSelected: (_) async {
                      await brain.setCli(e.key);
                      await brain.setSource(BrainSource.cli);
                      Get.back();
                      Hes.toast('Core brain: ${e.value}');
                    },
                  ),
              ]),
              if (assimilisModels.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('PAIRED ASSIMILIS MODELS', style: AssimilisBrand.label(9, color: Hes.gold)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final m in assimilisModels.take(16))
                    ChoiceChip(
                      label: Text(m, style: AssimilisBrand.label(9)),
                      selected: cur == BrainSource.assimilis && curAm == m,
                      onSelected: (_) async {
                        await brain.setAssimilisModel(m);
                        await brain.setSource(BrainSource.assimilis);
                        Get.back();
                        Hes.toast('Assimilis model: $m');
                      },
                    ),
                ]),
              ],
              const SizedBox(height: 12),
              Text('ON-PHONE LOCAL MODELS & LENDING (3MA ENGINE)', style: AssimilisBrand.label(9, color: Hes.green)),
              const SizedBox(height: 6),
              if (localModels.isNotEmpty)
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final f in localModels.take(12))
                    ChoiceChip(
                      label: Text(f.replaceAll(RegExp(r'\.(gguf|litertlm)$', caseSensitive: false), ''), style: AssimilisBrand.label(9)),
                      selected: cur == BrainSource.local && curLocal == f,
                      onSelected: (_) async {
                        await brain.setCoreFilename(f);
                        await brain.setSource(BrainSource.local);
                        if (Get.isRegistered<InferenceService>() && Get.isRegistered<DownloadService>()) {
                          final p = await Get.find<DownloadService>().modelPath(f);
                          Get.find<InferenceService>().loadModel(p, modelName: f);
                        }
                        Get.back();
                        Hes.toast('Local Core model: $f');
                      },
                    ),
                ])
              else
                Text('No local GGUF/LiteRT models downloaded yet. Download one offline in Brain & Model Hub.', style: AssimilisBrand.label(9)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: Text(
                    lendingOn ? 'Lending ON · $lendingUrl' : 'Lending OFF — share this phone\'s local model over Wi-Fi/Tailscale.',
                    style: AssimilisBrand.label(9, color: lendingOn ? Hes.green : AssimilisBrand.muted),
                  ),
                ),
                OutlinedButton(
                  onPressed: () {
                    Get.back();
                    Get.to(() => const BrainView());
                  },
                  child: Text(lendingOn ? 'MANAGE LENDING' : 'DOWNLOAD / LEND'),
                ),
              ]),
            ]),
          ),
        ),
      ),
      backgroundColor: AssimilisBrand.panel,
      isScrollControlled: true,
    );
  }

  Widget _header() => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 0),
        child: Row(children: [
          IconButton(onPressed: _chats, icon: const Icon(Icons.forum_outlined, color: Hes.sysSoft, size: 20), tooltip: 'Chats'),
          Expanded(
            child: Obx(() {
              hes.chatsRev.value;
              final s = hes.sessions?.current;
              return GestureDetector(
                onTap: _chats,
                child: Text(s == null ? 'CHAT' : s.title.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(10, color: Hes.sysSoft)),
              );
            }),
          ),
          Obx(() {
            final on = hes.wakeWordOn.value;
            return InkWell(
              onTap: _toggleWakeWord,
              borderRadius: BorderRadius.circular(4),
              child: Container(
                margin: const EdgeInsets.only(right: 6),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: (on ? Hes.green : AssimilisBrand.raised).withValues(alpha: on ? 0.16 : 0.6),
                  border: Border.all(color: on ? Hes.green : AssimilisBrand.line),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(on ? '● HEY HES' : 'HEY HES', style: AssimilisBrand.label(7.5, color: on ? Hes.green : AssimilisBrand.muted)),
              ),
            );
          }),
          Obx(() {
            HesBrain.instance.activeSource.value;
            HesBrain.instance.activeCli.value;
            HesBrain.instance.activeAssimilisModel.value;
            return InkWell(
              onTap: _pickModel,
              borderRadius: BorderRadius.circular(4),
              child: Container(
                margin: const EdgeInsets.only(right: 6),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: Hes.sys.withValues(alpha: 0.12),
                  border: Border.all(color: Hes.sys.withValues(alpha: 0.45)),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text('⚡ ${HesBrain.instance.shortModelLabel}', style: AssimilisBrand.label(8, color: Hes.sys)),
              ),
            );
          }),
          Obx(() {
            final tm = TokenMeter.instance;
            return Tooltip(
              message: 'AI tokens (estimated): this chat · today',
              child: Text('◇ ${TokenMeter.short(tm.session.value)}', style: AssimilisBrand.label(9)),
            );
          }),
          Obx(() => hes.building.isEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Tooltip(
                    message: hes.building.entries.map((e) => '${e.key}: ${e.value}').join('\n'),
                    child: Row(children: [
                      const SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5)),
                      const SizedBox(width: 4),
                      Text('BUILDING ${hes.building.length}', style: AssimilisBrand.label(9, color: Hes.gold)),
                    ]),
                  ),
                )),
          IconButton(
            onPressed: () {
              _input.clear();
              _clearAttachment();
              hes.newChat();
            },
            icon: const Icon(Icons.add_comment_outlined, color: Hes.sysSoft, size: 20),
            tooltip: 'New chat',
          ),
        ]),
      );

  Widget _suggestions() => Obx(() {
        final q = _slash.value;
        if (!_input.text.startsWith('/')) return const SizedBox.shrink();
        final hits = _skillCmds.where((c) => c.cmd.substring(1).startsWith(q)).take(6).toList();
        if (hits.isEmpty) return const SizedBox.shrink();
        return Container(
          constraints: const BoxConstraints(maxHeight: 200),
          margin: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: AssimilisBrand.panel, border: Border.all(color: AssimilisBrand.line)),
          child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
            for (final c in hits)
              InkWell(
                onTap: () {
                  _input.text = '${c.cmd} ';
                  _input.selection = TextSelection.collapsed(offset: _input.text.length);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  child: Row(children: [
                    Text(c.cmd, style: AssimilisBrand.label(11, color: Hes.sys)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(c.what, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(11, color: AssimilisBrand.muted))),
                  ]),
                ),
              ),
          ]),
        );
      });

  /// What makes sense to ask now, one tap each. Out of the way while typing.
  Widget _offers(bool kbUp) => Obx(() {
        if (kbUp || hes.chat.isEmpty || hes.busy.value) return const SizedBox.shrink();
        return SizedBox(
          height: 40,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final s in hes.suggestions(DateTime.now()))
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(label: Text(s.label, style: AssimilisBrand.body(12)), onPressed: () => _send(s.say)),
              ),
          ]),
        );
      });

  Widget _miniStrip() => Container(
        height: 44,
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 2),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AssimilisBrand.panel,
          border: Border.all(color: Hes.sys.withValues(alpha: 0.45)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: hes.busy.value ? Hes.gold : Hes.sys,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Obx(() {
              HesBrain.instance.activeSource.value;
              HesBrain.instance.activeCli.value;
              HesBrain.instance.activeAssimilisModel.value;
              return Text(
                '[ HES CORE // ${hes.busy.value ? 'PROCESSING' : 'ONLINE'} · ⚡ ${HesBrain.instance.shortModelLabel} ]',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AssimilisBrand.label(9.5, color: Hes.sysSoft),
              );
            }),
          ),
          Obx(() => _voice.talking ? Text('● TALKING', style: AssimilisBrand.label(8, color: Hes.green)) : const SizedBox.shrink()),
        ]),
      );

  @override
  // The shell's Scaffold takes the keyboard out of the MediaQuery, so it is read from the screen itself. The space
  // shrinks when it opens, and that builds this again.
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, _) {
        final view = View.of(context);
        return _page(context, kbUp: view.viewInsets.bottom / view.devicePixelRatio > 80);
      });

  Widget _page(BuildContext context, {required bool kbUp}) {
    return Column(children: [
      AnimatedSize(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        child: kbUp
            ? _miniStrip()
            : CoreView(height: 220, listening: listening, active: widget.active, caption: 'HES CORE'),
      ),
      _header(),
      Expanded(
        child: Stack(children: [
          Obx(() {
            final lines = hes.chat;
            if (lines.isEmpty) return _hints();
            return ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              itemCount: lines.length + (hes.busy.value ? 1 : 0),
              itemBuilder: (_, i) => i >= lines.length ? _thinking() : _Bubble(lines[i], last: i == lines.length - 1, waiting: hes.waiting.contains(lines[i])),
            );
          }),
          Positioned(
            right: 12,
            bottom: 10,
            child: Obx(() => !_awayFromBottom.value
                ? const SizedBox.shrink()
                : GestureDetector(
                    onTap: () => _toBottom(jump: hes.chat.length > 40),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(color: AssimilisBrand.panel, border: Border.all(color: Hes.sys), boxShadow: [BoxShadow(color: Hes.sys.withValues(alpha: 0.35), blurRadius: 10)]),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.keyboard_double_arrow_down, color: Hes.sys, size: 18),
                        if (_unread.value > 0) Text(' ${_unread.value} NEW', style: AssimilisBrand.label(9, color: Hes.sys)),
                      ]),
                    ),
                  )),
          ),
        ]),
      ),
      _suggestions(),
      _offers(kbUp),
      Obx(() => hes.watching.value.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(children: [
                const Icon(Icons.visibility, size: 14, color: Hes.sysSoft),
                const SizedBox(width: 6),
                Expanded(child: Text('WATCHING ${hes.watching.value.toUpperCase()}', style: AssimilisBrand.label(9), maxLines: 1, overflow: TextOverflow.ellipsis)),
                TextButton(onPressed: () => Hes.toast(hes.unwatch()), child: const Text('STOP')),
              ]),
            )),
      Obx(() => hes.undoPending.value.isEmpty
          ? const SizedBox.shrink()
          : Container(
              key: const ValueKey('undo_strip'),
              margin: const EdgeInsets.fromLTRB(14, 4, 14, 0),
              padding: const EdgeInsets.only(left: 10),
              decoration: BoxDecoration(border: Border.all(color: Hes.red.withValues(alpha: 0.6))),
              child: Row(children: [
                const Icon(Icons.timer_outlined, size: 14, color: Hes.red),
                const SizedBox(width: 6),
                Expanded(child: Text('SENDING SOON · ${hes.undoPending.value}', style: AssimilisBrand.label(9), maxLines: 1, overflow: TextOverflow.ellipsis)),
                TextButton(onPressed: UndoWindow.undoAll, child: const Text('UNDO')),
              ]),
            )),
      _voiceStrip(),
      Obx(() => hes.syncStatus.value.isEmpty || !hes.busy.value
          ? const SizedBox.shrink()
          : Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Text(hes.syncStatus.value, style: AssimilisBrand.label(9), maxLines: 1, overflow: TextOverflow.ellipsis))),
      Obx(() {
        final p = _attachedPath.value;
        if (p.isEmpty) return const SizedBox.shrink();
        final isImg = DocumentReader.isImage(p) && File(p).existsSync();
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: AssimilisBrand.panel,
            border: Border.all(color: Hes.sys.withValues(alpha: 0.6)),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(children: [
            if (isImg)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.file(File(p), width: 42, height: 42, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.image, color: Hes.sys)),
              )
            else
              const Icon(Icons.description_outlined, color: Hes.gold, size: 26),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_attachedLabel.value.isEmpty ? 'ATTACHMENT' : _attachedLabel.value, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(10, color: AssimilisBrand.text)),
                Text(isImg ? 'Image ready (vision + offline OCR)' : 'Document ready (offline reader)', style: AssimilisBrand.label(8, color: Hes.sysSoft)),
              ]),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 16, color: Hes.red),
              tooltip: 'Remove attachment',
              onPressed: _clearAttachment,
            ),
          ]),
        );
      }),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            IconButton(
              onPressed: _scan,
              icon: const Icon(Icons.add_circle_outline, color: Hes.sysSoft, size: 24),
              tooltip: 'Attach photo, paste, PDF, screen vision, image gen, or walk loop',
            ),
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                contentInsertionConfiguration: ContentInsertionConfiguration(
                  allowedMimeTypes: const ['image/png', 'image/jpeg', 'image/webp', 'image/gif'],
                  onContentInserted: _onContentInserted,
                ),
                decoration: const InputDecoration(
                  hintText: 'Message HES Core or /command…',
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                ),
              ),
            ),
            Obx(() => IconButton(
                  onPressed: _mic,
                  tooltip: _voice.talking ? 'Cut in' : 'Speak instead of typing',
                  icon: Icon(listening.value ? Icons.graphic_eq : Icons.mic_none, color: listening.value ? Hes.red : Hes.sysSoft),
                )),
            Obx(() {
              if ((_typed.value && !_voice.talking) || _attachedPath.value.isNotEmpty) {
                return IconButton(onPressed: _send, tooltip: hes.busy.value ? 'Send (answered next)' : 'Send', icon: const Icon(Icons.send_rounded, color: Hes.sys));
              }
              if (hes.busy.value && !_voice.talking) {
                return IconButton(onPressed: hes.stopAnswer, tooltip: 'Stop the answer', icon: const Icon(Icons.stop_circle_outlined, color: Hes.gold));
              }
              return IconButton(
                onPressed: _toggleTalk,
                tooltip: _voice.talking ? 'End the talk' : 'Talk with HES',
                icon: Icon(_voice.talking ? Icons.headset_off : Icons.headset_mic_outlined, color: _voice.talking ? Hes.red : Hes.sysSoft),
              );
            }),
          ]),
        ),
      ),
    ]);
  }

  Widget _thinking() => Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // The answer while it is being written.
          Obx(() => hes.writing.value.isEmpty ? const SizedBox.shrink() : Text(hes.writing.value, style: AssimilisBrand.body(14))),
          Row(children: [
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Obx(() {
              final w = HesBrain.instance.thinkingWith.value, now = hes.syncStatus.value;
              return Expanded(child: Text(now.isNotEmpty ? now : w.isEmpty ? 'PROCESSING…' : 'thinking with $w…', maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.label(10, color: Hes.sysSoft)));
            }),
            TextButton(onPressed: hes.stopAnswer, child: const Text('STOP')),
          ]),
        ]),
      );

  /// What the microphone is doing, and what a tap does now.
  Widget _voiceStrip() => Obx(() {
        final use = _voice.use.value, hears = listening.value;
        if (use == VoiceUse.off) return const SizedBox.shrink();
        final text = switch (use) {
          VoiceUse.dictate => 'WRITING WHAT YOU SAY · TAP THE MIC WHEN DONE',
          VoiceUse.ask => 'LISTENING…',
          _ => hears
              ? 'LISTENING · JUST TALK'
              : hes.busy.value
                  ? 'THINKING · TAP THE MIC TO STOP IT'
                  : 'SPEAKING · TAP THE MIC TO CUT IN',
        };
        return Padding(
          key: const ValueKey('voice_strip'),
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 0),
          child: Row(children: [
            Icon(hears ? Icons.graphic_eq : Icons.more_horiz, size: 14, color: hears ? Hes.green : Hes.gold),
            const SizedBox(width: 6),
            Expanded(child: Text(text, style: AssimilisBrand.label(9), maxLines: 1, overflow: TextOverflow.ellipsis)),
            TextButton(onPressed: _voice.stop, child: Text(use == VoiceUse.talk ? 'END TALK' : 'DONE')),
          ]),
        );
      });

  Widget _hints() {
    const ideas = [
      'Build me a chess game against the computer',
      'Teach me fractions the easy way',
      'Text Mom on WhatsApp that I am on my way',
      'Like the latest MrBeast video',
      'Auto-reply on WhatsApp while I sleep',
      'How many steps today?',
      'Lock Instagram behind my PIN',
      'Wake me at 6:30 on weekdays',
      'Brief me',
      '/help',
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

/// Every chat with the Core: open, rename, pin, delete, search.
class _ChatList extends StatefulWidget {
  const _ChatList();
  @override
  State<_ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<_ChatList> {
  String q = '';
  HesController get hes => HesController.to;

  static String _ago(int ms) {
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (d.inMinutes < 1) return 'now';
    if (d.inHours < 1) return '${d.inMinutes}m';
    if (d.inDays < 1) return '${d.inHours}h';
    if (d.inDays < 7) return '${d.inDays}d';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.day}/${t.month}';
  }

  Future<void> _rename(String id, String now) async {
    final c = TextEditingController(text: now);
    final t = await Get.dialog<String>(AlertDialog(
      title: const Text('Rename chat'),
      content: TextField(controller: c, autofocus: true),
      actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), TextButton(onPressed: () => Get.back(result: c.text), child: const Text('SAVE'))],
    ));
    if (t != null) await hes.renameChat(id, t);
  }

  Future<void> _project(String id, String now) async {
    final c = TextEditingController(text: now);
    final names = hes.sessions?.projects.keys.where((n) => n != now).take(12) ?? const <String>[];
    final t = await Get.dialog<String>(AlertDialog(
      title: const Text('Project'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'Name. Empty takes it out')),
        const SizedBox(height: 8),
        Wrap(spacing: 6, children: [for (final n in names) ActionChip(label: Text(n), onPressed: () => Get.back(result: n))]),
      ]),
      actions: [TextButton(onPressed: Get.back, child: const Text('CANCEL')), TextButton(onPressed: () => Get.back(result: c.text), child: const Text('SAVE'))],
    ));
    if (t != null) await hes.setProject(id, t);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
            child: Row(children: [
              Expanded(child: Text('[ CHATS ]', style: AssimilisBrand.label(12, color: Hes.sysSoft))),
              TextButton.icon(
                onPressed: () {
                  Get.back();
                  SelfPages.open('library');
                },
                icon: const Icon(Icons.grid_view, size: 16),
                label: const Text('LIBRARY'),
              ),
              TextButton.icon(
                onPressed: () async {
                  Get.back();
                  await hes.newChat();
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('NEW CHAT'),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              onChanged: (v) => setState(() => q = v),
              decoration: const InputDecoration(hintText: 'Search chats', isDense: true, prefixIcon: Icon(Icons.search, size: 18)),
            ),
          ),
          Expanded(
            child: Obx(() {
              hes.chatsRev.value;
              final list = hes.sessions?.search(q) ?? const [];
              return ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final s = list[i];
                  final open = s.id == hes.sessions!.currentId;
                  return ListTile(
                    dense: true,
                    selected: open,
                    leading: Icon(s.pinned ? Icons.push_pin : Icons.chat_bubble_outline, size: 18, color: open ? Hes.sys : Hes.sysSoft),
                    title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(13, w: open ? FontWeight.w700 : FontWeight.w500)),
                    subtitle: Text(s.empty ? 'empty' : s.preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: AssimilisBrand.body(11, color: AssimilisBrand.muted)),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(_ago(s.updatedAt), style: AssimilisBrand.label(9)),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, size: 18),
                        onSelected: (v) async {
                          if (v == 'rename') await _rename(s.id, s.title);
                          if (v == 'project') await _project(s.id, s.project);
                          if (v == 'pin') await hes.pinChat(s.id);
                          if (v == 'delete') await hes.deleteChat(s.id);
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'rename', child: Text('Rename')),
                          PopupMenuItem(value: 'project', child: Text(s.project.isEmpty ? 'Project' : 'Project: ${s.project}')),
                          PopupMenuItem(value: 'pin', child: Text(s.pinned ? 'Unpin' : 'Pin to top')),
                          const PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ),
                    ]),
                    onTap: () async {
                      Get.back();
                      await hes.openChat(s.id);
                    },
                  );
                },
              );
            }),
          ),
        ]),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatLine l;
  final bool last;
  final bool waiting;
  const _Bubble(this.l, {this.last = false, this.waiting = false});

  static Widget _tiny(IconData i, String tip, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.fromLTRB(0, 6, 12, 0), child: Tooltip(message: tip, child: Icon(i, size: 14, color: AssimilisBrand.muted))),
      );

  Widget _addonCard(Map<String, dynamic> c) {
    final hes = HesController.to;
    final a = hes.state.addons.where((x) => x['id'] == c['id']).firstOrNull;
    if (a == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: OutlinedButton.icon(
        onPressed: () => Get.to(() => AddonView(id: '${a['id']}')),
        icon: const Icon(Icons.play_arrow, size: 18),
        label: Text('OPEN ${'${a['name']}'.toUpperCase()}'),
      ),
    );
  }

  /// The likely answers to HES's question. Gone as soon as anything was said after it.
  Widget _answers(HesController hes, Map<String, dynamic> c) => Obx(() {
        if (hes.chat.isEmpty || !identical(hes.chat.last, l) || hes.busy.value) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(spacing: 8, runSpacing: 2, children: [
            for (final x in (c['items'] as List? ?? const [])) ActionChip(label: Text('$x', style: AssimilisBrand.body(13)), onPressed: () => hes.send('$x', aloud: hes.inTalk)),
          ]),
        );
      });

  @override
  Widget build(BuildContext context) {
    final me = l.fromPlayer;
    final hes = HesController.to;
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
          SelectableText(l.text, style: AssimilisBrand.body(14, color: l.source == 'error' ? Hes.red : AssimilisBrand.text)),
          if (waiting)
            Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.schedule, size: 12, color: Hes.gold),
              const SizedBox(width: 4),
              Text('ANSWERED NEXT', style: AssimilisBrand.label(8, color: Hes.gold)),
              const SizedBox(width: 10),
              InkWell(onTap: () => hes.takeBack(l), child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('TAKE BACK', style: AssimilisBrand.label(8, color: Hes.red)))),
            ]),
          for (final c in l.cards)
            c['template'] == 'addon'
                ? _addonCard(c)
                : c['template'] == 'object'
                    ? ChatObjectView(c)
                    : c['template'] == 'diagram'
                        ? DiagramCard(c)
                    : c['template'] == 'quiz'
                        ? QuizCard(c, ask: (x) => hes.send(x, aloud: hes.inTalk))
                    : c['template'] == 'answers'
                        ? _answers(hes, c)
                    : HesCard(c),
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
          if (!me && l.text.isNotEmpty)
            Row(mainAxisSize: MainAxisSize.min, children: [
              _tiny(Icons.copy, 'Copy', () {
                Clipboard.setData(ClipboardData(text: l.text));
                Hes.toast('Copied');
              }),
              if (last && (l.source == 'error' || l.source == 'offline')) _tiny(Icons.refresh, 'Retry', hes.retryLast),
              if (last) _tiny(Icons.volume_up_outlined, 'Read aloud', () => HesVoice.instance.say(l.text)),
            ]),
        ]),
      ),
    );
  }
}
