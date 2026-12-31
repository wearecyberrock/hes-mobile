import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../hub/hub_view.dart';
import 'addon_view.dart';
import 'auto_view.dart';
import 'boss_raid_view.dart';
import 'brain_view.dart';
import 'connectors_view.dart';
import 'growth_view.dart';
import 'money_view.dart';
import 'desk_view.dart';
import 'devices_view.dart';
import 'listen_view.dart';
import 'nearby_view.dart';
import 'places_view.dart';
import 'guard_view.dart';
import 'launcher_view.dart';
import 'linux_view.dart';
import 'memory_vault_view.dart';
import 'overlay_studio_view.dart';
import 'phone_views.dart';
import 'plan_view.dart';
import 'script_studio_view.dart';
import 'system_health_view.dart';
import 'popups_view.dart';
import 'system_tab.dart';
import 'life_view.dart';
import 'team_view.dart';
import 'upgrades_view.dart';

/// HES's own screens by name, so the Core (and agent CLIs) can open them: the `hes_open` action.
class SelfPages {
  static final Map<String, (String, Widget Function())> pages = {
    'library': ('Library', () => const PlanView(initialTab: PlanView.library)),
    'calendar': ('Calendar', () => const PlanView(initialTab: PlanView.calendar)),
    'shield': ('Focus Shield', () => const GuardView()),
    'plan': ('Plan', () => const PlanView()),
    'growth': ('Growth', () => const GrowthView()),
    'places': ('Places', () => const PlacesView()),
    'life': ('Life', () => const LifeView()),
    'operations': ('Operations', () => const TeamView()),
    'money': ('Money', () => const MoneyView()),
    'vault': ('Vault', () => const VaultView()),
    'gym': ('Gym', () => const PlanView(initialTab: PlanView.gym)),
    'alarms': ('Alarms', () => const AlarmsView()),
    'brain': ('Brain & Voice', () => const BrainView()),
    'memory': ('Memory & Soul Vault', () => const MemoryVaultView()),
    'soul_body': ('Soul & Body Profile', () => const MemoryVaultView(initialTab: 2)),
    'overlays': ('Popups & Code Forge', () => const OverlayStudioView()),
    'scripts': ('Automation Scripts', () => const ScriptStudioView()),
    'raids': ('Boss Raids & Watch', () => const BossRaidView()),
    'health': ('System Health HUD', () => const SystemHealthView()),
    'sync': ('Sync to Assimilis', () => const SyncView()),
    'home': ('Home screen', () => const LauncherSettingsView()),
    'shop': ('System Shop', () => const ShopView()),
    'skills': ('Skills', () => const SkillsView()),
    'addons': ('Addons', () => const AddonsView()),
    'upgrades': ('Upgrades', () => const UpgradesView()),
    'log': ('Log', () => const LogView()),
    'shadow_army': ('Shadow Army', () => const HubView()),
    'senses': ('Senses', () => const SensesView()),
    'auto_mode': ('Auto mode', () => const AutoModeView()),
    'connected_apps': ('Connected apps', () => const ConnectorsView()),
    'messages': ('Messages & auto-reply', () => const AutoReplyView()),
    'security': ('Security', () => const SecurityView()),
    'permissions': ('Permissions', () => const PermissionsView()),
    'updates': ('Updates & backup', () => const UpdatesView()),
    'settings': ('Settings', () => const SettingsView()),
    'linux': ('Built-in Linux', () => const LinuxView()),
    'desk': ('Desk', () => const DeskView()),
    'class_notes': ('Class notes', () => const ListenView()),
    'translate': ('Translate', () => const TranslateView()),
    'calls': ('Unwanted calls', () => const CallsView()),
    'devices': ('Devices', () => const HesDevicesView()),
    'share': ('Share', () => const NearbyView()),
    'popups': ('Reminders & popups', () => const PopupsView()),
  };

  static const aliases = {
    'work': 'library', 'projects': 'library', 'scheduled': 'plan', 'jobs': 'plan', 'explore': 'library', 'work panel': 'library', 'agenda': 'calendar', 'month': 'calendar', 'timetable': 'plan', 'schedule': 'plan', 'my plan': 'plan', 'four mode': 'plan', 'workout': 'gym', 'focus shield': 'shield', 'guard': 'shield', 'voice': 'brain', 'brain and voice': 'brain', 'brain & voice': 'brain',
    'people': 'life', 'decisions': 'life', 'letters': 'life', 'past_me': 'life', 'cloud_memory': 'life', 'drive': 'life', 'team': 'operations', 'evolution': 'operations', 'exam': 'operations', 'minds': 'operations', 'budget': 'money', 'spending': 'money', 'subscriptions': 'money', 'passwords': 'vault', 'cards': 'vault', 'password manager': 'vault', 'location': 'places', 'map': 'places', 'where am i': 'places', 'trips': 'places', 'rooms': 'places', 'stats': 'growth', 'stat tests': 'growth', 'progress': 'growth', 'slipping': 'growth', 'patterns': 'growth', 'memory vault': 'memory', 'facts': 'memory', 'icm': 'memory', 'soul': 'soul_body', 'body': 'soul_body', 'soul and body': 'soul_body',
    'code forge': 'overlays', 'paste code': 'overlays', 'notifications code': 'overlays',
    'script': 'scripts', 'macros': 'scripts', 'follow me': 'scripts', 'recorder': 'scripts',
    'boss raid': 'raids', 'boss raids': 'raids', 'watch': 'raids', 'galaxy watch': 'raids', 'biometric': 'raids', 'step gate': 'raids',
    'health hud': 'health', 'system health': 'health', 'organs': 'health', 'orb': 'health', 'core orb': 'health',
    'launcher': 'home', 'home screen': 'home', 'add-ons': 'addons', 'apps': 'addons', 'shadow army': 'shadow_army',
    'agents': 'shadow_army', 'auto mode': 'auto_mode', 'connectors': 'connected_apps', 'connected apps': 'connected_apps',
    'auto-reply': 'messages', 'auto reply': 'messages', 'update': 'updates', 'backup': 'updates', 'built-in linux': 'linux',
    'alerts': 'popups', 'reminders': 'popups', 'popup': 'popups', 'alert': 'popups', 'reminder': 'popups',
    'clients': 'desk', 'ideas': 'desk', 'content': 'desk', 'notes': 'class_notes', 'meeting': 'class_notes', 'interpreter': 'translate', 'spam': 'calls', 'spam calls': 'calls', 'tv': 'devices', 'remote': 'devices', 'earbuds': 'devices', 'laptop': 'devices', 'bluetooth': 'share', 'nearby': 'share', 'agent clis': 'linux', 'claude code': 'linux', 'antigravity': 'linux', 'terminal': 'linux', 'system shop': 'shop',
  };

  static String? keyFor(String name) {
    final n = name.trim().toLowerCase().replaceAll(RegExp(r'^(?:the |my )'), '').replaceAll(RegExp(r'\s+(?:page|screen|tab)$'), '');
    if (pages.containsKey(n)) return n;
    if (pages.containsKey(n.replaceAll(' ', '_'))) return n.replaceAll(' ', '_');
    return aliases[n] ?? pages.entries.where((e) => e.value.$1.toLowerCase() == n).map((e) => e.key).firstOrNull;
  }

  /// Opens a HES screen. Returns a line for the chat.
  static String open(String name) {
    final k = keyFor(name);
    if (k == null) return 'HES has no screen called "$name". Screens: ${pages.values.map((p) => p.$1).join(', ')}.';
    SelfView.open(pages[k]!.$2());
    return 'Opened ${pages[k]!.$1}.';
  }
}

/// Whether HES's navigator may see and work HES's own screens ("In HES, open System → … and …").
/// On by default; off while a protected page is open, so no agent can flip what only the owner's taps may change.
class SelfView {
  static const _ch = MethodChannel('com.assimilis.hes/system');
  static const _k = 'hes_see_self';
  static const protectedPages = {AutoModeView, SecurityView, UpgradesView, LinuxView, LinuxTerminalView, VaultView};
  static bool wanted = true;
  static int _protectedOpen = 0;

  static Future<void> load() async {
    try {
      wanted = (await SharedPreferences.getInstance()).getBool(_k) ?? true;
    } catch (_) {}
    await _push();
  }

  static Future<void> setWanted(bool on) async {
    wanted = on;
    await (await SharedPreferences.getInstance()).setBool(_k, on);
    await _push();
  }

  static Future<void> _push() async {
    try {
      await _ch.invokeMethod('setSeeSelf', {'on': wanted && _protectedOpen == 0});
    } catch (_) {}
  }

  /// [page] as pushed from System: protected pages hide HES from the navigator while they are open.
  static Widget wrap(Widget page) => protectedPages.contains(page.runtimeType) ? _Protected(page) : page;

  /// Hides HES from the navigator while [child] is on screen (a card only the player may tap).
  static Widget hide(Widget child) => _Protected(child);

  /// Opens [page] (wrapped). Its route is named after the page itself: GetX would otherwise name every wrapped page
  /// "/Widget" and refuse to open one from another as a "duplicate" (the bug that made TERMINAL and SIGN IN do nothing).
  static Future<T?>? open<T>(Widget page) => Get.to<T>(() => wrap(page), routeName: '/${page.runtimeType}');
}

class _Protected extends StatefulWidget {
  final Widget child;
  const _Protected(this.child);
  @override
  State<_Protected> createState() => _ProtectedState();
}

class _ProtectedState extends State<_Protected> {
  @override
  void initState() {
    super.initState();
    SelfView._protectedOpen++;
    SelfView._push();
  }

  @override
  void dispose() {
    SelfView._protectedOpen = (SelfView._protectedOpen - 1).clamp(0, 1 << 20);
    SelfView._push();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
