import 'dart:async';

import '../native/hes_native.dart';

/// The undo window: an automatic send, comment or post waits a few seconds (10 by default) behind an
/// "UNDO" notification and an UNDO button in HES. A tap on either, or the kill switch, stops it.
class UndoWindow {
  static const kinds = {'send', 'comment', 'post'};

  // Native hooks, replaceable in tests.
  static Future<void> Function(int id, String title, String text, int seconds) show = HesNative.undoShow;
  static Future<bool> Function(int id) taken = HesNative.undoTaken;
  static Future<void> Function(int id) dismiss = HesNative.undoDismiss;

  /// What is waiting right now (for the UNDO strip in the chat), or null.
  static void Function(String? what)? onChange;

  static final Map<int, Completer<bool>> _open = {};
  static int _next = 1;

  static bool get waiting => _open.isNotEmpty;

  /// Holds [what] for [seconds]. True = go ahead; false = undone (or the kill switch went on).
  static Future<bool> hold(String what, {int seconds = 10, bool Function()? killed}) async {
    if (seconds <= 0) return true;
    final id = _next++;
    final c = Completer<bool>();
    _open[id] = c;
    onChange?.call(what);
    try {
      await show(id, 'Sending in $seconds s', '$what\nTap UNDO to stop it.', seconds);
    } catch (_) {
      // No notification (permission off): the in-app UNDO still works.
    }
    final end = DateTime.now().add(Duration(seconds: seconds));
    try {
      while (!c.isCompleted && DateTime.now().isBefore(end)) {
        await Future.any([c.future, Future.delayed(const Duration(milliseconds: 500))]);
        if (c.isCompleted) break;
        var tapped = false;
        try {
          tapped = await taken(id);
        } catch (_) {}
        if (tapped || (killed?.call() ?? false)) c.complete(false);
      }
      if (!c.isCompleted) c.complete(true);
      return await c.future;
    } finally {
      _open.remove(id);
      try {
        await dismiss(id);
      } catch (_) {}
      onChange?.call(_open.isEmpty ? null : 'another action');
    }
  }

  /// The in-app UNDO button: stops everything that is waiting.
  static void undoAll() {
    for (final c in _open.values) {
      if (!c.isCompleted) c.complete(false);
    }
  }

  /// For tests.
  static void reset() {
    undoAll();
    _open.clear();
    onChange = null;
  }
}

/// Voice notes in the owner's Fish voice go only to contacts the owner put on this list (System → Voice).
/// An empty list means nobody: the owner chooses who hears their cloned voice.
class VoiceAllow {
  final Map<String, dynamic> ext;
  VoiceAllow(this.ext);

  static String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]'), '');

  List<String> get names {
    final v = ext['voiceAllow'];
    if (v is List) return v.map((e) => '$e').where((e) => e.trim().isNotEmpty).toList();
    return const [];
  }

  bool allowed(String to) {
    final t = norm(to);
    if (t.isEmpty) return false;
    return names.any((n) {
      final a = norm(n);
      // A phone number matches on its last 7 digits (with or without country code).
      final digits = RegExp(r'^\+?\d{7,}$');
      if (digits.hasMatch(a) && digits.hasMatch(t)) return a.substring(a.length - 7) == t.substring(t.length - 7);
      return a == t;
    });
  }

  void add(String name) {
    final n = name.trim();
    if (n.isEmpty || names.any((e) => norm(e) == norm(n))) return;
    ext['voiceAllow'] = [...names, n];
  }

  void remove(String name) => ext['voiceAllow'] = names.where((e) => norm(e) != norm(name)).toList();
}
