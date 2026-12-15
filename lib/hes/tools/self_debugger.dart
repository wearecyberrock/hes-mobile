import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../native/hes_native.dart';
import 'builtin_linux.dart';
import 'phone_toolkit.dart';

/// On-phone Self-Debugging & Error Vault:
/// Captures Flutter errors, platform errors, WebView JS errors, CLI/API failures, and redacted native logcat
/// while strictly scrubbing OAuth/API secrets (`sk-ant-*`, `sk-*`, `Bearer *`, `hes_*`, `AIza*`, `ak_*`).
class SelfDebugger {
  SelfDebugger._();
  static final SelfDebugger instance = SelfDebugger._();

  static const maxEntries = 100;

  final List<Map<String, dynamic>> _entries = [];
  Map<String, dynamic>? _ext;
  VoidCallback? _onChanged;
  bool _hooksInstalled = false;

  List<Map<String, dynamic>> get entries => List.unmodifiable(_entries);

  /// Binds persistent storage (`state.ext['errorVault']`) and hydrates prior entries.
  void attach(Map<String, dynamic> ext, {VoidCallback? onChanged}) {
    _ext = ext;
    _onChanged = onChanged;
    final raw = ext['errorVault'];
    if (raw is List) {
      final loaded = raw.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
      if (_entries.isEmpty && loaded.isNotEmpty) {
        _entries.addAll(loaded.take(maxEntries));
      } else if (_entries.isNotEmpty) {
        _persist();
      }
    }
  }

  /// Installs non-destructive global Flutter & platform error hooks.
  void installGlobalHooks() {
    if (_hooksInstalled) return;
    _hooksInstalled = true;
    final prevFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      record('flutter', details.exceptionAsString(), details.stack);
      prevFlutter?.call(details);
    };
    final prevPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (err, stack) {
      record('platform', err, stack);
      return prevPlatform?.call(err, stack) ?? false;
    };
  }

  /// Strictly scrubs API keys, OAuth tokens, bearer headers, and env secrets from any diagnostic string.
  static String redact(String raw) {
    if (raw.isEmpty) return raw;
    return raw
        .replaceAll(RegExp(r'sk-ant-[A-Za-z0-9_-]{8,}'), 'sk-ant-***REDACTED***')
        .replaceAll(RegExp(r'sk-[A-Za-z0-9_-]{12,}'), 'sk-***REDACTED***')
        .replaceAll(RegExp(r'Bearer\s+[A-Za-z0-9._\-]{8,}', caseSensitive: false), 'Bearer ***REDACTED***')
        .replaceAll(RegExp(r'hes_[A-Za-z0-9_-]{8,}'), 'hes_***REDACTED***')
        .replaceAll(RegExp(r'AIza[A-Za-z0-9_-]{16,}'), 'AIza***REDACTED***')
        .replaceAll(RegExp(r'ak_[A-Za-z0-9_-]{10,}'), 'ak_***REDACTED***')
        .replaceAllMapped(
          RegExp(r'(CLAUDE_CODE_OAUTH_TOKEN|GEMINI_API_KEY|OPENAI_API_KEY|API_KEY|ANTHROPIC_API_KEY)=([^\s\x27"&]+)'),
          (m) => '${m.group(1)}=***REDACTED***',
        );
  }

  /// Records a redacted error entry into memory + persistent Error Vault.
  void record(String source, Object error, [StackTrace? stack]) {
    final msg = redact('$error').trim();
    if (msg.isEmpty) return;
    final st = stack == null ? '' : redact(stack.toString()).split('\n').take(6).join('\n');
    final entry = <String, dynamic>{
      'at': DateTime.now().millisecondsSinceEpoch,
      'source': source,
      'message': msg.length > 600 ? '${msg.substring(0, 600)}…' : msg,
      if (st.isNotEmpty) 'stack': st,
    };
    _entries.insert(0, entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
    _persist();
  }

  void clear() {
    _entries.clear();
    _persist();
  }

  Timer? _persistTimer;

  void _persist() {
    final ext = _ext;
    if (ext == null) return;
    ext['errorVault'] = _entries.map((e) => Map<String, dynamic>.from(e)).toList();
    final cb = _onChanged;
    if (cb == null) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 500), () {
      try {
        cb();
      } catch (_) {}
    });
  }

  /// Produces a redacted diagnostic bundle suitable for Core chat, clipboard copy, or `hes_diagnose` MCP tool.
  Future<String> diagnose({bool includeLogcat = true, int maxErrors = 12}) async {
    final shells = await BuiltinLinux.activeShellCount();
    final toolkitUp = PhoneToolkit.instance.running;
    final b = StringBuffer()
      ..writeln('[ HES SELF-DIAGNOSTICS ]')
      ..writeln('Error Vault: ${_entries.length} captured event(s)')
      ..writeln('Active Built-in Linux shells: $shells')
      ..writeln('Phone Toolkit MCP (8765): ${toolkitUp ? 'RUNNING' : 'STOPPED'}');

    if (_entries.isNotEmpty) {
      b.writeln('\nRECENT ERRORS (scrubbed):');
      for (final e in _entries.take(maxErrors)) {
        final t = DateTime.fromMillisecondsSinceEpoch((e['at'] as num?)?.toInt() ?? 0);
        final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
        b.writeln('- [$hm] (${e['source']}) ${e['message']}');
      }
    } else {
      b.writeln('\nRECENT ERRORS: none captured in this session.');
    }

    if (includeLogcat) {
      final log = redact(await HesNative.readLogcat(lines: 80)).trim();
      if (log.isNotEmpty) {
        final tail = log.length > 2400 ? log.substring(log.length - 2400) : log;
        b.writeln('\nRECENT LOGCAT (scrubbed):\n$tail');
      }
    }
    return redact(b.toString());
  }
}
