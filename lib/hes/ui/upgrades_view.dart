import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../engine/upgrades.dart';
import '../hes_controller.dart';
import 'hes_ui.dart';

/// System → Upgrades: what the shadow agents (Claude Code / Codex in Termux) propose. Each shows exactly what would
/// change; nothing is applied until the owner taps APPROVE, and an applied upgrade can be undone with one tap.
class UpgradesView extends StatelessWidget {
  const UpgradesView({super.key});

  static String when(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.day}/${d.month} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  static Color colorOf(String status) => switch (status) {
        'pending' => Hes.gold,
        'applied' => Hes.green,
        'rejected' || 'stale' || 'failed' => Hes.red,
        _ => Hes.sysSoft,
      };

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return HesPage(
      title: 'UPGRADES',
      subtitle: 'PROPOSED BY YOUR SHADOW AGENTS',
      body: Obx(() {
        hes.rev.value;
        hes.building.length;
        final all = Upgrades(hes.state.ext).all.reversed.toList();
        final jobs = hes.building.entries.where((e) => e.value.contains('Claude Code') || e.value.contains('Codex')).toList();
        return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 100), children: [
          SysPanel(
            child: Text(
              'Say "have Claude Code upgrade my Calculator" (or Codex, or one of your /skills). It proposes a better version; '
              'you see every changed line and decide. HES\'s own code goes to your laptop\'s Coder as a pull request.',
              style: AssimilisBrand.body(12),
            ),
          ),
          const SizedBox(height: 10),
          for (final j in jobs)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Expanded(child: Text('${j.key}: ${j.value}', style: AssimilisBrand.label(10, color: Hes.gold))),
              ]),
            ),
          if (all.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text('No proposals yet.', style: AssimilisBrand.label(11), textAlign: TextAlign.center)),
          for (final u in all)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SysPanel(
                accent: colorOf('${u['status']}'),
                onTap: () => Get.to(() => UpgradeView(id: '${u['id']}')),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(child: Text('${u['kind'] == 'skill' ? '/' : ''}${u['name']}', style: AssimilisBrand.display(12))),
                    Text('${u['status']}'.toUpperCase(), style: AssimilisBrand.label(9, color: colorOf('${u['status']}'))),
                  ]),
                  const SizedBox(height: 4),
                  Text('${u['by']} · ${u['kind']} · +${u['added']} −${u['removed']} lines · ${when((u['at'] as num?)?.toInt() ?? 0)}', style: AssimilisBrand.label(9)),
                  if ('${u['why'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${u['why']}', style: AssimilisBrand.body(12))),
                ]),
              ),
            ),
        ]);
      }),
    );
  }
}

/// One proposal: why, who, what it would newly ask for, and the diff. APPROVE / NO / UNDO.
class UpgradeView extends StatelessWidget {
  final String id;
  const UpgradeView({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    final hes = HesController.to;
    return Obx(() {
      hes.rev.value;
        hes.building.length;
      final u = Upgrades(hes.state.ext).byId(id);
      if (u == null) return const HesPage(title: 'UPGRADE', body: Center(child: Text('This proposal is gone.')));
      final status = '${u['status']}';
      final before = u['before'] as String?, after = u['after'] as String?;
      final diff = before == null || after == null ? const <DiffLine>[] : Upgrades.diff(before, after);
      final perms = (u['newPerms'] as List?)?.cast<Object>() ?? const [];
      final warnings = (u['warnings'] as List?)?.cast<Object>() ?? const [];
      return HesPage(
        title: '${u['kind'] == 'skill' ? '/' : ''}${u['name']}',
        subtitle: 'UPGRADE BY ${'${u['by']}'.toUpperCase()} · ${status.toUpperCase()}',
        body: ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 100), children: [
          SysPanel(
            accent: UpgradesView.colorOf(status),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if ('${u['why'] ?? ''}'.isNotEmpty) Text('${u['why']}', style: AssimilisBrand.body(13)),
              if ('${u['goal'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('You asked: ${u['goal']}', style: AssimilisBrand.label(10))),
              Padding(padding: const EdgeInsets.only(top: 6), child: Text('+${u['added']} −${u['removed']} lines · ${UpgradesView.when((u['at'] as num?)?.toInt() ?? 0)}${'${u['note'] ?? ''}'.isEmpty ? '' : ' · ${u['note']}'}', style: AssimilisBrand.label(9))),
              if (perms.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('It would also use: ${perms.join(', ')}. You would still approve each one the first time it asks.', style: AssimilisBrand.body(12, color: Hes.gold)),
                ),
              if (warnings.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Notes: ${warnings.join('; ')}', style: AssimilisBrand.label(9, color: Hes.gold))),
              const SizedBox(height: 10),
              if (status == 'pending')
                Row(children: [
                  Expanded(child: OutlinedButton(onPressed: () => Hes.toast(hes.rejectUpgrade(id)), child: const Text('NO, KEEP IT'))),
                  const SizedBox(width: 8),
                  Expanded(child: FilledButton(onPressed: () => Hes.toast(hes.approveUpgrade(id)), child: const Text('APPROVE'))),
                ]),
              if (status == 'applied') OutlinedButton.icon(onPressed: () => Hes.toast(hes.undoUpgrade(id)), icon: const Icon(Icons.undo, size: 16), label: const Text('UNDO')),
            ]),
          ),
          const SizedBox(height: 10),
          if (diff.isEmpty) Text(before == null ? 'The changes are no longer kept for this old proposal.' : 'No changes.', style: AssimilisBrand.label(10)),
          if (diff.isNotEmpty)
            Container(
              decoration: BoxDecoration(color: const Color(0xFF0B0D12), border: Border.all(color: Colors.white12), borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.all(8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final l in diff.take(1500))
                    Container(
                      color: l.op == '+' ? Hes.green.withValues(alpha: 0.12) : (l.op == '-' ? Hes.red.withValues(alpha: 0.12) : null),
                      child: Text(
                        l.op == '…' ? '   ⋯ ${l.text}' : '${l.op} ${l.text.length > 220 ? '${l.text.substring(0, 220)}…' : l.text}',
                        style: TextStyle(
                          fontFamily: 'JetBrainsMono',
                          fontSize: 11,
                          height: 1.35,
                          color: l.op == '+' ? Hes.green : (l.op == '-' ? Hes.red : (l.op == '…' ? Hes.sysSoft : Colors.white70)),
                        ),
                      ),
                    ),
                  if (diff.length > 1500) Text('… ${diff.length - 1500} more lines', style: AssimilisBrand.label(9)),
                ]),
              ),
            ),
        ]),
      );
    });
  }
}
