import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/plan.dart';
import '../wahgwan/cloud_folder.dart';

enum PlanMove { none, pull, push }

/// Keeps one plan on the phone and the laptop: the note "HES plan" in the shared Drive folder. Whoever changed it last
/// is followed. When both did, the shared one wins and the phone's stays under "Go back to my last plan".
class PlanShare {
  PlanShare._();
  static const title = 'HES plan', _seenCloud = 'plan_seen_cloud', _seenLocal = 'plan_seen_local';

  static String mark(Map? plan) => plan == null ? '' : sha256.convert(utf8.encode(jsonEncode(plan))).toString();

  /// The plan inside the note (a header, then the JSON), or null when it holds none.
  static Map<String, dynamic>? parse(String? note) {
    if (note == null) return null;
    final head = note.startsWith('---') ? note.indexOf('\n---', 3) : -1, body = head < 0 ? note : note.substring(head + 4);
    final a = body.indexOf('{'), b = body.lastIndexOf('}');
    if (a < 0 || b < a) return null;
    try {
      final v = jsonDecode(body.substring(a, b + 1));
      return v is Map<String, dynamic> && v['blocks'] is List ? v : null;
    } catch (_) {
      return null;
    }
  }

  static PlanMove decide({required String cloud, required String local, required String seenCloud, required String seenLocal}) {
    if (cloud == local) return PlanMove.none;
    if (cloud.isNotEmpty && cloud != seenCloud) return PlanMove.pull;
    return local.isNotEmpty && (cloud.isEmpty || local != seenLocal) ? PlanMove.push : PlanMove.none;
  }

  /// One look at the shared copy. True when a changed plan came in. Throws LaptopError when the laptop cannot be asked.
  static Future<bool> sync(Plan p) async {
    final cloudPlan = parse(await CloudFolder.note(title)), prefs = await SharedPreferences.getInstance();
    String here() => p.exists ? mark(p.shared()) : '';
    final cloud = mark(cloudPlan);
    final move = decide(cloud: cloud, local: here(), seenCloud: prefs.getString(_seenCloud) ?? '', seenLocal: prefs.getString(_seenLocal) ?? '');
    var came = false, now = cloud;
    if (move == PlanMove.pull) {
      came = p.importShared(cloudPlan!) == null;
    } else if (move == PlanMove.push) {
      final mine = p.shared();
      if (!await CloudFolder.put(title, jsonEncode(mine))) return false;
      now = mark(mine);
    }
    await prefs.setString(_seenCloud, now);
    await prefs.setString(_seenLocal, here());
    return came;
  }
}
