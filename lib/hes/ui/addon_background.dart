import 'dart:async';
import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';

import '../engine/addon_perms.dart';
import '../engine/addons.dart';
import '../hes_controller.dart';
import 'addon_view.dart';

/// Runs a closed add-on for a few seconds, out of sight: its page loads in the same sealed web view, its `hesOnTick`
/// function is called, and what it saved, logged or asked HES for is kept. Nothing here can put a question on the
/// screen: a permission that was not given yet is refused.
class AddonBackground {
  AddonBackground._();
  static const limit = Duration(seconds: 25);

  static Future<void> run(HesController hes, Map<String, dynamic> addon) async {
    final done = Completer<void>(), html = '${addon['html'] ?? ''}';
    if (!html.contains('hesOnTick(') && !html.contains('hesOnMessage(')) throw Exception('it has no hesOnTick or hesOnMessage');
    final web = WebViewController();
    void reply(int id, Object? v) => unawaited(web.runJavaScript('__hesReply($id,${AddonScreen.safeJson(v)})').catchError((_) {}));
    await web.setJavaScriptMode(JavaScriptMode.unrestricted);
    await web.setNavigationDelegate(NavigationDelegate(
      onNavigationRequest: (r) => r.url == 'about:blank' ? NavigationDecision.navigate : NavigationDecision.prevent,
      onPageFinished: (_) => unawaited(web.runJavaScript(tick).catchError((Object _) {
        if (!done.isCompleted) done.complete();
      })),
    ));
    await web.addJavaScriptChannel('HESAddon', onMessageReceived: (m) {
      try {
        final j = (jsonDecode(m.message) as Map).cast<String, dynamic>();
        if (j['tickDone'] != null) {
          if (!done.isCompleted) done.complete();
        } else {
          message(hes, addon, j, reply);
        }
      } catch (_) {} // a message it got wrong: the add-on carries on
    });
    await web.loadHtmlString(AddonScreen.page(await hes.addonBridge(addon), html));
    try {
      await done.future.timeout(limit, onTimeout: () {});
    } finally {
      unawaited(web.loadHtmlString('<html></html>').catchError((_) {})); // stops its timers
    }
  }

  /// Calls its tick function (it may return a promise) and says when it is over. Answers still under way get 3 s.
  static const tick = 'try{Promise.resolve(window.__hesTick?window.__hesTick(window.HES):0)'
      '.then(function(){setTimeout(function(){__hesPost({tickDone:1})},3000)},function(e){__hesPost({error:"hesOnTick: "+e});__hesPost({tickDone:1})})}'
      'catch(e){__hesPost({error:"hesOnTick: "+e});__hesPost({tickDone:1})}';

  /// The part of the bridge that works without a screen.
  static void message(HesController hes, Map<String, dynamic> addon, Map<String, dynamic> j, void Function(int id, Object? v) reply) {
    final id = (j['id'] as num?)?.toInt();
    if (j['error'] != null) {
      hes.addonError(addon, '${j['error']}');
    } else if (j['log'] is Map) {
      hes.addonLog(addon, (j['log'] as Map).cast<String, dynamic>(), note: '${j['note'] ?? ''}');
    } else if (j.containsKey('save')) {
      Addons(hes.e).save(addon, j['save']);
      hes.changed();
    } else if (j['quest'] != null) {
      Addons(hes.e).screenQuest(addon, '${j['quest']}', hours: (j['hours'] as num?)?.toInt() ?? 12);
      hes.changed();
    } else if (j['notify'] != null) {
      hes.announce([Addons(hes.e).screenNotice(addon, '${j['notify']}', '${j['body'] ?? ''}')], speak: false);
    } else if (j['inboxRead'] != null) {
      hes.addonInboxRead(addon);
    } else if (id != null) {
      if (j['cap'] != null) {
        const eyes = {'camera', 'file', 'files', 'youtube_open', 'peer_host', 'peer_scan', 'peer_join', 'peer_send', 'peer_leave'};
        if (eyes.contains(j['cap'])) return reply(id, {'error': 'only while the add-on is open'});
        unawaited(hes.addonCaps.handle(addon, j, silent: true).then((r) => reply(id, r)));
      } else if (j['tell'] != null) {
        reply(id, hes.addonTell(addon, '${j['tell']}', j['value']));
      } else if (j['perms'] != null) {
        reply(id, AddonPerms.view(addon));
      } else if (j['ask'] != null) {
        unawaited(hes.addonAsk(addon, '${j['ask']}').then((r) => reply(id, r)));
      } else {
        reply(id, null); // sensors and other add-ons' data: open it for those
      }
    }
  }
}
