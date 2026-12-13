import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../engine/addon_live.dart';
import '../hes_controller.dart';
import '../native/hes_native.dart';
import '../tools/browser_driver.dart';
import 'addon_view.dart';
import 'hes_ui.dart';

/// The browser add-on (forged from the "browser" seed): a real web view with a URL bar that HES reads and drives
/// through the live bridge (`addon_act` → [BrowserDriver]). Pages get no HES bridge at all, the Website Shield applies
/// to every page, and only http/https load inside it.
class AddonBrowserState extends State<AddonScreen> implements BrowserOps {
  WebViewController? _web;
  final _bar = TextEditingController();
  final _focus = FocusNode();
  late final BrowserDriver _driver = BrowserDriver(this);
  String _url = '';
  String _title = '';
  int _progress = 100;
  String _blocked = '';
  Completer<void>? _loading;

  HesController get hes => HesController.to;
  String get _id => '${widget.addon['id'] ?? widget.addon['name']}';
  String get _name => '${widget.addon['name'] ?? 'Browser'}';
  String get _start {
    final st = widget.addon['store'];
    final last = st is Map ? '${st['url'] ?? ''}' : '';
    return BrowserDriver.webScheme(last) && last.isNotEmpty ? last : BrowserDriver.home;
  }

  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      _web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.white)
        ..setNavigationDelegate(NavigationDelegate(
          onNavigationRequest: _allow,
          onProgress: (p) => mounted ? setState(() => _progress = p) : null,
          onPageStarted: (u) => _seen(u),
          onPageFinished: (u) async {
            _seen(u);
            _title = (await _web?.getTitle()) ?? '';
            if (mounted) setState(() {});
            _report();
            final c = _loading;
            if (c != null && !c.isCompleted) c.complete();
          },
          onUrlChange: (c) => c.url == null ? null : _seen(c.url!),
        ));
      AddonLive.instance.opened(_id, _name, _driver.act);
      AddonLive.instance.handle(_id, _name, {'acceptsActions': true});
      unawaited(_go(_start));
    } catch (_) {
      _web = null;
    }
  }

  void _seen(String u) {
    if (u == _url) return;
    _url = u;
    if (!_focus.hasFocus) _bar.text = u;
    if (mounted) setState(() {});
  }

  /// Every page (links, redirects, typed addresses) passes the scheme rule and the Website Shield first.
  Future<NavigationDecision> _allow(NavigationRequest r) async {
    if (!BrowserDriver.webScheme(r.url)) {
      _show('Only web pages open in the HES browser.');
      return NavigationDecision.prevent;
    }
    final why = await shield(r.url);
    if (why != null) {
      _show('Blocked by the Website Shield ($why).');
      hes.e.event('guard', 'Browser add-on blocked a page ($why)');
      return NavigationDecision.prevent;
    }
    if (_blocked.isNotEmpty && mounted) setState(() => _blocked = '');
    return NavigationDecision.navigate;
  }

  void _show(String m) {
    if (mounted) setState(() => _blocked = m);
    final c = _loading;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// What HES and the owner see of it: the page, and what HES can do here.
  void _report() {
    AddonLive.instance.handle(_id, _name, {
      'state': {'url': _url, 'title': _title, 'actions': BrowserDriver.actionsHelp},
    });
    final st = widget.addon['store'];
    if (st is! Map || st['url'] != _url) {
      widget.addon['store'] = {'url': _url};
      hes.changed();
    }
  }

  Future<void> _go(String typed) async {
    final url = BrowserDriver.urlFor(typed);
    if (!BrowserDriver.webScheme(url)) return _show('Only web pages open in the HES browser.');
    final why = await shield(url);
    if (why != null) return _show('Blocked by the Website Shield ($why).');
    await load(url);
  }

  // ── BrowserOps (what the driver uses) ──

  @override
  Future<String?> shield(String url) async {
    final s = hes.state.settings;
    final v = await HesNative.webCheck(url, adult: s.blockAdultSites, sites: s.blockedSites);
    return v == null ? null : (v['reason'] == 'adult' ? 'adult site' : '${v['match']} is on your blocked list');
  }

  @override
  Future<void> load(String url) async {
    final w = _web;
    if (w == null) return;
    _loading = Completer<void>();
    if (mounted) setState(() => _blocked = '');
    await w.loadRequest(Uri.parse(url));
    await _loading!.future.timeout(const Duration(seconds: 7), onTimeout: () {});
  }

  @override
  Future<Object?> js(String code) async => _web == null ? null : _web!.runJavaScriptReturningResult(code);

  @override
  Future<bool> back() async {
    if (_web == null || !await _web!.canGoBack()) return false;
    _loading = Completer<void>();
    await _web!.goBack();
    return true;
  }

  @override
  Future<bool> forward() async {
    if (_web == null || !await _web!.canGoForward()) return false;
    _loading = Completer<void>();
    await _web!.goForward();
    return true;
  }

  @override
  Future<void> settle() async {
    // A tap may or may not navigate: wait briefly for a page start, then for it to finish.
    final before = _url;
    _loading ??= Completer<void>();
    for (var i = 0; i < 6 && _url == before && _progress == 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    if (_url == before && _progress == 100) return;
    final c = _loading;
    if (c != null && !c.isCompleted) await c.future.timeout(const Duration(seconds: 6), onTimeout: () {});
  }

  @override
  Future<bool> confirm(String question) async {
    final r = await Get.dialog<bool>(AlertDialog(
      title: const Text('Allow this tap?'),
      content: Text(question),
      actions: [
        TextButton(onPressed: () => Get.back(result: false), child: const Text('NO')),
        FilledButton(onPressed: () => Get.back(result: true), child: const Text('ALLOW ONCE')),
      ],
    ));
    hes.e.event('guard', 'Browser add-on asked: ${r == true ? 'allowed' : 'refused'}');
    return r == true;
  }

  @override
  void dispose() {
    AddonLive.instance.closed(_id);
    _bar.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = _web;
    if (w == null) {
      return const Padding(padding: EdgeInsets.all(16), child: Text('The browser runs on the phone.'));
    }
    final view = Column(mainAxisSize: widget.fill ? MainAxisSize.max : MainAxisSize.min, children: [
      Row(children: [
        IconButton(tooltip: 'Back', visualDensity: VisualDensity.compact, icon: const Icon(Icons.arrow_back, size: 20), onPressed: () => back()),
        IconButton(tooltip: 'Forward', visualDensity: VisualDensity.compact, icon: const Icon(Icons.arrow_forward, size: 20), onPressed: () => forward()),
        Expanded(
          child: TextField(
            controller: _bar,
            focusNode: _focus,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            style: AssimilisBrand.body(13),
            decoration: const InputDecoration(isDense: true, hintText: 'Search or type an address', border: OutlineInputBorder()),
            onSubmitted: (t) {
              _focus.unfocus();
              unawaited(_go(t));
            },
          ),
        ),
        IconButton(tooltip: 'Reload', visualDensity: VisualDensity.compact, icon: const Icon(Icons.refresh, size: 20), onPressed: () => w.reload()),
      ]),
      if (_progress < 100) LinearProgressIndicator(value: _progress / 100, minHeight: 2),
      if (_blocked.isNotEmpty)
        Container(
          width: double.infinity,
          color: Hes.red.withValues(alpha: 0.15),
          padding: const EdgeInsets.all(8),
          child: Text(_blocked, style: AssimilisBrand.body(12, color: Hes.red)),
        ),
      if (widget.fill) Expanded(child: WebViewWidget(controller: w)) else SizedBox(height: 520, child: WebViewWidget(controller: w)),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('HES can read and tap here when you ask. It never types passwords, and asks you before anything that pays or deletes.',
            style: AssimilisBrand.label(9)),
      ),
    ]);
    return view;
  }
}
