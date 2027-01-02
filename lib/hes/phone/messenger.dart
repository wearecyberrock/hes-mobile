import 'dart:async';

import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_contacts/flutter_contacts.dart';

import '../../phone_agent/services/screen_automation_service.dart';
import '../native/hes_native.dart';

/// Texting without the screen-reading agent: HES finds the contact, opens the chat with the message already typed
/// (WhatsApp's own "send to number" link), then taps Send through Phone Control. SMS goes out directly.
/// The old way (an AI reading the screen step by step) broke on every WhatsApp layout change and needed an API key.
class HesMessenger {
  HesMessenger._();
  static final HesMessenger instance = HesMessenger._();

  static const whatsapp = 'com.whatsapp';
  static const whatsappBusiness = 'com.whatsapp.w4b';

  /// Which app a word means.
  static String appFor(String raw) {
    final a = raw.toLowerCase().trim();
    if (a.contains('business')) return 'whatsapp_business';
    if (a.contains('whats') || a == 'wa') return 'whatsapp';
    if (a.contains('telegram')) return 'telegram';
    if (a.contains('insta') || a == 'ig') return 'instagram';
    if (a.contains('messenger') || a.contains('facebook')) return 'messenger';
    if (a.contains('snap')) return 'snapchat';
    if (a.contains('sms') || a.contains('text') || a.contains('message') || a.isEmpty) return 'sms';
    return a;
  }

  /// A phone number as WhatsApp wants it: digits only, with the country code. Numbers saved without one are taken
  /// as North American (+1, which includes Jamaica's 876): 7 digits get 1876, 10 digits get 1.
  static String? normalize(String raw, {String localArea = '876'}) {
    final plus = raw.trim().startsWith('+') || raw.trim().startsWith('00');
    var d = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (raw.trim().startsWith('00')) d = d.substring(2);
    if (d.length < 7) return null;
    if (plus) return d;
    if (d.length == 7) return '1$localArea$d';
    if (d.length == 10) return '1$d';
    return d;
  }

  /// Best contact for [name]: exact name first, then names that start with it, then any that contain it.
  /// Pure, for tests: takes (name, numbers) pairs.
  static ({String name, String number})? pickContact(String name, List<({String name, List<String> numbers})> all) {
    final n = name.toLowerCase().trim();
    if (n.isEmpty) return null;
    final withNumber = all.where((c) => c.numbers.isNotEmpty).toList();
    for (final test in <bool Function(String)>[(x) => x == n, (x) => x.startsWith(n), (x) => x.split(RegExp(r'\s+')).contains(n), (x) => x.contains(n)]) {
      final hits = withNumber.where((c) => test(c.name.toLowerCase().trim())).toList();
      if (hits.isNotEmpty) return (name: hits.first.name, number: hits.first.numbers.first);
    }
    return null;
  }

  /// Several people match: the names, so HES can ask which one.
  static List<String> matches(String name, List<({String name, List<String> numbers})> all) {
    final n = name.toLowerCase().trim();
    return all.where((c) => c.numbers.isNotEmpty && c.name.toLowerCase().contains(n)).map((c) => c.name).toSet().take(6).toList();
  }

  Future<List<({String name, List<String> numbers})>> _contacts() async {
    if (!await FlutterContacts.requestPermission(readonly: true)) throw Exception('Allow Contacts for HES so I can find people.');
    final list = await FlutterContacts.getContacts(withProperties: true);
    return [for (final c in list) (name: c.displayName, numbers: c.phones.map((p) => p.number).toList())];
  }

  /// Resolves "mom", "Sam Brown" or "876 555 1234" to a name and a number.
  Future<({String name, String number})> resolve(String to) async {
    final digits = to.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 7 && digits.length >= to.replaceAll(RegExp(r'[\s+()\-]'), '').length - 1) return (name: to.trim(), number: to.trim());
    final all = await _contacts();
    final exact = all.where((c) => c.name.toLowerCase().trim() == to.toLowerCase().trim() && c.numbers.isNotEmpty).toList();
    if (exact.isEmpty) {
      final m = matches(to, all);
      if (m.length > 1) throw Exception('Which ${to.trim()}? ${m.join(', ')}.');
    }
    final hit = pickContact(to, all);
    if (hit == null) throw Exception('I could not find "${to.trim()}" in your contacts.');
    return hit;
  }

  /// Sends [text] to [to] on [app]. [send] false only opens the chat with the text typed in, for the player to check.
  /// Returns a line for the chat. Apps without a direct link (Instagram, Messenger, Snapchat...) return null:
  /// the caller hands those to the phone agent with [playbook].
  Future<String?> send({required String app, required String to, required String text, bool send = true}) async {
    final which = appFor(app);
    if (text.trim().isEmpty) return 'What should the message say?';
    switch (which) {
      case 'whatsapp' || 'whatsapp_business':
        final c = await resolve(to);
        final number = normalize(c.number);
        if (number == null) return '${c.name}\'s number (${c.number}) does not look like a phone number.';
        final pkg = which == 'whatsapp' ? whatsapp : whatsappBusiness;
        try {
          await AndroidIntent(
            action: 'action_view',
            data: Uri.https('api.whatsapp.com', '/send', {'phone': number, 'text': text}).toString(),
            package: pkg,
          ).launch();
        } catch (err) {
          return 'WhatsApp did not open ($err). Is it installed?';
        }
        if (!send) return 'WhatsApp is open on ${c.name} with your message typed. Tap send when it looks right.';
        if (!await HesNative.accessibilityOn()) {
          return 'WhatsApp is open on ${c.name} with the message typed. Turn on HES Phone Control (System → Permissions) and I will press Send myself next time.';
        }
        final sent = await tapSend(pkg, const ['Send']);
        return sent ? 'Sent to ${c.name} on WhatsApp: "$text"' : 'WhatsApp is open on ${c.name} with the message typed, but I could not press Send (did you deny it?). Tap it to finish.';
      case 'sms':
        final c = await resolve(to);
        if (!send) {
          try {
            await AndroidIntent(action: 'action_sendto', data: 'smsto:${c.number}', arguments: {'sms_body': text}).launch();
          } catch (_) {}
          return 'Your messages app is open on ${c.name} with the text typed. Tap send when it looks right.';
        }
        final err = await HesNative.sendSms(c.number, text);
        if (err == null) return 'Texted ${c.name}: "$text"';
        // No SMS permission: open the messages app with it typed and press Send there.
        try {
          await AndroidIntent(action: 'action_sendto', data: 'smsto:${c.number}', arguments: {'sms_body': text}).launch();
        } catch (_) {
          return 'I could not text ${c.name}: $err';
        }
        if (await HesNative.accessibilityOn() && await tapSend(null, const ['Send', 'Send message', 'SMS', 'MMS'])) return 'Texted ${c.name}: "$text"';
        return 'Your messages app is open on ${c.name} with the text typed ($err). Tap send.';
      case 'telegram':
        try {
          await AndroidIntent(action: 'action_view', data: Uri.https('t.me', '/share/url', {'url': ' ', 'text': text}).toString(), package: 'org.telegram.messenger').launch();
        } catch (_) {
          return null;
        }
        return 'Telegram is open with your message: pick ${to.trim()} and send.';
    }
    return null;
  }

  /// The file's type, from its name.
  static String mimeOf(String path) {
    final p = path.toLowerCase();
    if (p.endsWith('.opus') || p.endsWith('.ogg')) return 'audio/ogg';
    if (p.endsWith('.mp3')) return 'audio/mpeg';
    if (p.endsWith('.m4a')) return 'audio/mp4';
    if (p.endsWith('.png')) return 'image/png';
    if (p.endsWith('.webp')) return 'image/webp';
    if (p.endsWith('.gif')) return 'image/gif';
    if (RegExp(r'\.(jpe?g)$').hasMatch(p)) return 'image/jpeg';
    if (p.endsWith('.mp4') || p.endsWith('.mov')) return 'video/mp4';
    if (p.endsWith('.pdf')) return 'application/pdf';
    return '*/*';
  }

  /// WhatsApp's id for a number: digits with the country code, then @s.whatsapp.net.
  static String? jidFor(String number) {
    final n = normalize(number);
    return n == null ? null : '$n@s.whatsapp.net';
  }

  /// Sends a file (a voice note, a photo, a video) to [to] on [app]. WhatsApp: the chat opens straight on the
  /// person with the file attached, then HES presses Send and any follow-up OK/Yes confirmation dialog automatically.
  /// Other apps get the file through their own share screen (null = the caller hands the rest to the screen agent).
  Future<String?> sendFile({required String app, required String to, required String path, String caption = '', bool send = true, String what = 'file'}) async {
    final which = appFor(app);
    final mime = mimeOf(path);
    switch (which) {
      case 'whatsapp' || 'whatsapp_business':
        final c = await resolve(to);
        final jid = jidFor(c.number);
        if (jid == null) return '${c.name}\'s number (${c.number}) does not look like a phone number.';
        final pkg = which == 'whatsapp' ? whatsapp : whatsappBusiness;
        final err = await HesNative.shareFile(path, mime, package: pkg, jid: jid, text: caption.isEmpty ? null : caption);
        if (err != null) return 'WhatsApp did not open the $what: $err';
        if (!send) return 'WhatsApp is open on ${c.name} with the $what attached. Tap send when it looks right.';
        if (!await HesNative.accessibilityOn()) return 'WhatsApp is open on ${c.name} with the $what. Turn on HES Phone Control and I will press Send myself.';
        final sent = await tapSendSequence(pkg, primary: const ['Send', 'OK', 'Yes'], followUp: const ['OK', 'Send', 'Yes']);
        return sent ? 'Sent the $what to ${c.name} on WhatsApp.' : 'WhatsApp is open on ${c.name} with the $what, but I could not press Send/OK (did you deny it?). Tap it to finish.';
      case 'telegram':
        final err = await HesNative.shareFile(path, mime, package: 'org.telegram.messenger', text: caption.isEmpty ? null : caption);
        if (err != null) return err;
        if (send && await HesNative.accessibilityOn()) {
          final sent = await tapSendSequence('org.telegram.messenger', primary: const ['Send', 'OK'], followUp: const ['OK', 'Send']);
          if (sent) return 'Sent the $what on Telegram.';
        }
        return 'Telegram is open with the $what: pick ${to.trim()} and send.';
    }
    return null;
  }

  /// Waits for [pkg] to come to the front, then presses the first of [labels] (a button's text or its icon label).
  /// Tries for about 8 seconds: chats take a moment to open on slow phones.
  Future<bool> tapSend(String? pkg, List<String> labels) async {
    final screen = ScreenAutomationService();
    for (var i = 0; i < 16; i++) {
      await Future.delayed(const Duration(milliseconds: 500));
      try {
        if (pkg != null && await screen.getCurrentPackage() != pkg) continue;
        for (final l in labels) {
          if (await screen.clickByText(l)) return true;
        }
      } catch (err) {
        debugPrint('[HES messenger] $err');
      }
    }
    return false;
  }

  /// Presses the primary send/confirm button (e.g. "Send" or "OK" on WhatsApp's "Send audio to X?" dialog),
  /// then watches briefly for a second confirmation button ("OK" / "Yes" / "Send") and taps it automatically too.
  Future<bool> tapSendSequence(
    String? pkg, {
    List<String> primary = const ['Send', 'OK', 'Yes'],
    List<String> followUp = const ['OK', 'Send', 'Yes'],
  }) async {
    final firstOk = await tapSend(pkg, primary);
    if (!firstOk) return false;
    final screen = ScreenAutomationService();
    // Poll briefly (~2.4s) for a secondary confirmation dialog (e.g. "Send voice note to X? [Cancel] [OK]").
    for (var i = 0; i < 6; i++) {
      await Future.delayed(const Duration(milliseconds: 400));
      try {
        if (pkg != null && await screen.getCurrentPackage() != pkg) break;
        for (final l in followUp) {
          if (await screen.clickByText(l)) return true;
        }
      } catch (err) {
        debugPrint('[HES messenger followUp] $err');
      }
    }
    return true;
  }
}

/// What the screen agent should know about the apps people most often ask HES to drive: where the buttons are and
/// what they are called. Added to the agent's task so it does not guess.
class AppPlaybooks {
  static const _guides = <String, String>{
    'youtube': '''YOUTUBE (com.google.android.youtube):
- Search: tap the magnifier ("Search"), type, press_enter, then tap the video title.
- Like: under the video, the thumbs-up button; its label starts with "like this video" (click_text "like this video"). It is pressed when the label says "remove like".
- Subscribe: the "Subscribe" button under the video, beside the channel name. "Subscribed" means it is already done: do not tap it again (that unsubscribes).
- Comment: tap "Comments" under the video (scroll down once if not visible), tap "Add a comment...", type_text the comment, then click_text "Send" (or "Comment").
- Share: "Share" under the video. Save: "Save".
- Post (a file HES shared in opens YouTube's upload screen): for a short, tap "Next"; write the caption/title in "Caption your Short" or "Create a title"; tap "Upload" (or "Upload Short"). Visibility defaults to Public; leave it unless asked.''',
    'instagram': '''INSTAGRAM (com.instagram.android):
- Like a post: click_text "Like" (the heart under the post). It is liked when the label says "Unlike".
- Comment: click_text "Comment", type_text, then click_text "Post".
- Follow: the "Follow" button on the profile or post header; "Following" means done.
- Direct message: the paper plane ("Messenger" / "Direct"), search the name, open the chat, type_text, click_text "Send".
- Post (a file HES shared in): Instagram asks "Feed", "Story" or "Reels" (pick "Feed" for a photo, "Reels" for a video unless told), then "Next" (maybe twice), tap "Write a caption...", type_text, then "Share".''',
    'tiktok': '''TIKTOK (com.zhiliaoapp.musically):
- Like: the heart on the right side (click_text "Like"); double-tapping the video also likes it.
- Comment: the speech bubble on the right ("Comment"), tap "Add comment...", type_text, then click_text "Post" or "Send".
- Follow: the "+" under the creator's picture or "Follow" on the profile.
- Post (a file HES shared in opens TikTok's editor): tap "Next", tap the description box ("Add description..." / "Describe your post"), type_text, then "Post". Ignore "Drafts".''',
    'whatsapp': '''WHATSAPP (com.whatsapp):
- Tabs: Chats, Updates (status and channels), Communities, Calls. If a chat is open, press_back first to see the tabs.
- Open a chat: in Chats tap the search field or magnifier ("Search"), type the name, tap the person under "Chats" or "Contacts". Two people with the same name: ask.
- Read: the newest message is at the bottom. Older ones: scroll up. Bubbles on the right are the player's own, on the left the other person's. "Read more" opens a long one.
- Send: tap the message box ("Message"), type_text, then click_text "Send". The send button only shows when there is text. It went out when the text stands in a bubble and the box is empty.
- Photo or file: "Attach" (paper clip) → Gallery or Document → pick → "Send". Camera: "Camera".
- Call: inside the chat, "Voice call" or "Video call" at the top, then "Call" if it asks.
- Status: Updates tab → "My status" or the camera or pencil button. Someone's status: Updates → their name.
- Mute, block, clear, view contact: inside the chat, "More options" (three dots).
- Voice messages cannot be read, only played: say there is one.''',
    'gmail': '''GMAIL (com.google.android.gm):
- Find: tap "Search in mail", type (from:name, or words), press_enter, tap the mail. Inboxes and labels: the menu at the top left ("Open navigation drawer").
- Write: "Compose" → "To" (type the address, tap the suggestion) → "Subject" → "Compose email" → "Send" (paper plane at the top). Answer: open the mail, scroll down, "Reply". Archive, delete: the icons at the top.''',
    'messages': '''MESSAGES / SMS (com.google.android.apps.messaging or com.samsung.android.messaging):
- Open the conversation from the list, or "Search" (magnifier). New: "Start chat" (or the pencil), type the name or number, tap it. Write in "Text message", then "Send SMS" or "Send".''',
    'phone': '''PHONE (dialer): tabs Favorites/Keypad, Recents, Contacts. Missed calls are in Recents. Search a name at the top; tap the phone icon beside the name to call.''',
    'maps': '''GOOGLE MAPS (com.google.android.apps.maps): "Search here", type, press_enter, tap the place → "Directions" → pick driving, walking or transit → "Start". Share a place: "Share". Close a popup or sheet with press_back.''',
    'chrome': '''CHROME (com.android.chrome): tap the address bar at the top, type, press_enter. Cookie or sign-in popups: "Reject all", "No thanks" or "Close" first. Tabs: the square with a number. Page menu: "More options".''',
    'settings': '''SETTINGS: use "Search settings" at the top, type what you want ("battery", "notifications"), tap the result. Samsung groups things under Connections, Display, Apps, Battery.''',
    'snapchat': '''SNAPCHAT (com.snapchat.android): opens on the camera. Chats: bottom left ("Chat"). Search at the top. In a chat: "Send a chat", type, press_enter. Snaps vanish after opening: open one only when asked.''',
    'play store': '''PLAY STORE (com.android.vending): "Search apps & games" → type → press_enter → the app → "Install" (or "Update"/"Open"). "Install" turns into "Open" when it is ready. Never tap ads or a price.''',
    'telegram': '''TELEGRAM (org.telegram.messenger): "Search" (magnifier) → name → chat → "Message" → type → "Send".''',
    'spotify': '''SPOTIFY (com.spotify.music): "Search" tab at the bottom → "What do you want to listen to?" → type → tap the song, or the round play button on an artist or playlist.''',
    'facebook': '''FACEBOOK (com.facebook.katana):
- Like: click_text "Like" under the post. Comment: click_text "Comment", type_text, click_text "Post" or "Send".''',
    'x': '''X / TWITTER (com.twitter.android):
- Like: click_text "Like" under the post. Reply: click_text "Reply", type_text, click_text "Reply" or "Post". Follow: "Follow".''',
  };

  /// How anybody finds their way in an app they do not know.
  static const general = '''HOW PEOPLE USE A PHONE:
- Main parts of an app are tabs along the bottom or behind the menu at the top left; "More options" (three dots) holds the rest. A magnifier finds anything faster than scrolling.
- Lists are longer than the screen: what you look for may be below (scroll down) or, in a chat, above (scroll up). Two screens without news means it is not there.
- A dialog, sheet, ad or keyboard can cover what you need: deal with it first (close, "Not now", "Skip", press_back). Allow a permission only when the job needs it.
- After a tap, look at what changed. Nothing changed: the tap did not work. Do not tap the same thing again: try its label, the row around it, another road (search, menu, a shared link) or go back one screen.
- Before you send, post, buy or delete: check the name at the top and the exact words. Two people or things with that name, or no words given: use "ask".''';

  static final _when = <String, RegExp>{
    'youtube': RegExp(r'youtube|subscribe|\bvideos?\b(?! call)'),
    'instagram': RegExp(r'insta|\big\b|\breels?\b'),
    'tiktok': RegExp(r'tik ?tok'),
    'whatsapp': RegExp(r'whats ?app|\bwa\b'),
    'gmail': RegExp(r'g?mail|inbox'),
    'messages': RegExp(r'\bsms\b|text message|messages app'),
    'phone': RegExp(r'missed calls?|call log|\bdialer\b|phone app|recent calls'),
    'maps': RegExp(r'\bmaps?\b|directions|navigate to'),
    'chrome': RegExp(r'chrome|browser|web ?site|\.com\b'),
    'settings': RegExp(r'\bsettings?\b'),
    'snapchat': RegExp(r'snap ?chat|\bsnaps?\b'),
    'play store': RegExp(r'play store|\b(?:un)?install\b|download (?:the )?\w+ app'),
    'telegram': RegExp(r'telegram'),
    'spotify': RegExp(r'spotify'),
    'facebook': RegExp(r'facebook|\bfb\b'),
    'x': RegExp(r'twitter|\bx\b|tweet'),
  };

  /// The guides that fit a goal ("like the latest MrBeast video and comment fire" → YouTube's).
  static String forGoal(String goal) {
    final g = goal.toLowerCase();
    final hits = [for (final x in _when.entries) if (x.value.hasMatch(g)) _guides[x.key]!];
    return hits.isEmpty ? '' : 'APP GUIDE (how these apps are laid out; follow it):\n${hits.take(3).join('\n')}';
  }

  /// A deep link that skips the menus: a YouTube search or video, an Instagram or TikTok profile.
  static ({String url, String package})? shortcut(String app, String target) {
    final t = target.trim();
    final a = app.toLowerCase();
    if (t.startsWith('http')) {
      final pkg = t.contains('youtu') ? 'com.google.android.youtube' : t.contains('instagram') ? 'com.instagram.android' : t.contains('tiktok') ? 'com.zhiliaoapp.musically' : '';
      return (url: t, package: pkg);
    }
    if (t.isEmpty) return null;
    if (a.contains('youtube')) return (url: Uri.https('www.youtube.com', '/results', {'search_query': t}).toString(), package: 'com.google.android.youtube');
    if (a.contains('insta') && !t.contains(' ')) return (url: 'https://www.instagram.com/${t.replaceAll('@', '')}/', package: 'com.instagram.android');
    if (a.contains('tiktok') && !t.contains(' ')) return (url: 'https://www.tiktok.com/@${t.replaceAll('@', '')}', package: 'com.zhiliaoapp.musically');
    return null;
  }
}
