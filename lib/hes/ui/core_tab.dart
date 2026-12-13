import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:url_launcher/url_launcher.dart';

import '../brain/brain_router.dart';
import '../brain/token_meter.dart';
import '../hes_controller.dart';
import '../phone/undo_window.dart';
import '../voice/hes_voice.dart';
import 'addon_view.dart';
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
  final _awayFromBottom = false.obs; // shows the jump-to-latest button
  final _unread = 0.obs; // replies that arrived while scrolled up
  final _slash = ''.obs; // what follows "/" in the box, for command suggestions
  List<({String cmd, String what})> _skillCmds = const [];
  int _seen = 0;

  HesController get hes => HesController.to;

  @override
  void initState() {
    super.initState();
    _seen = hes.chat.length;
    _chatWorker = ever(hes.chat, (_) => _onChat());
    _scroll.addListener(_onScroll);
    _input.addListener(() {
      final t = _input.text;
      _slash.value = t.startsWith('/') && !t.contains(' ') ? t.substring(1).toLowerCase() : '';
    });
    _loadSkills();
    WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom(jump: true));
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
    _chatWorker.dispose();
    _speech.cancel();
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

  Future<void> _send([String? text, String? image, bool voice = false]) async {
    final t = (text ?? _input.text).trim();
    if (t.isEmpty && image == null) return;
    _input.clear();
    await hes.send(t, imagePath: image, voice: voice);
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
          _send(r.recognizedWords, null, true); // spoken: answer from the faster sources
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
            final tm = TokenMeter.instance;
            return Tooltip(
              message: 'AI tokens (estimated): this chat · today',
              child: Text('◇ ${TokenMeter.short(tm.session.value)} · ${TokenMeter.short(tm.today.value)}', style: AssimilisBrand.label(9)),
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
          IconButton(onPressed: hes.newChat, icon: const Icon(Icons.add_comment_outlined, color: Hes.sysSoft, size: 20), tooltip: 'New chat'),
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

  @override
  Widget build(BuildContext context) {
    final small = MediaQuery.of(context).viewInsets.bottom > 0; // keyboard up: shrink the Core
    return Column(children: [
      CoreView(height: small ? 120 : 230, listening: listening, caption: 'HES CORE'),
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
              itemBuilder: (_, i) => i >= lines.length ? _thinking() : _Bubble(lines[i], last: i == lines.length - 1),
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
                decoration: const InputDecoration(hintText: 'Speak to the System… ( / for commands )', isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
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
          Obx(() {
            final w = HesBrain.instance.thinkingWith.value;
            return Text(w.isEmpty ? 'PROCESSING…' : 'thinking with $w…', style: AssimilisBrand.label(10, color: Hes.sysSoft));
          }),
        ]),
      );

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
                          if (v == 'pin') await hes.pinChat(s.id);
                          if (v == 'delete') await hes.deleteChat(s.id);
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'rename', child: Text('Rename')),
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
  const _Bubble(this.l, {this.last = false});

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
          for (final c in l.cards)
            c['template'] == 'addon'
                ? _addonCard(c)
                : c['template'] == 'object'
                    ? ChatObjectView(c)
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
