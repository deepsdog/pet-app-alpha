// Report, block and unfriend, reachable from every chat and profile
// (App Store 1.2 / Google Play user content rules).
import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import 'connected.dart' show ReportDialog;

/// Asks before something that cannot simply be undone.
Future<bool> confirmAction(
  BuildContext context,
  String title,
  String body,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ==
    true;

class SafetyMenu extends StatelessWidget {
  final Backend backend;
  final String otherId, otherName;
  final bool isFriend;
  const SafetyMenu({
    super.key,
    required this.backend,
    required this.otherId,
    required this.otherName,
    required this.isFriend,
  });

  Future<void> _select(BuildContext context, String action) async {
    // Both outlive this screen, which closes after a block or unfriend.
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));
    try {
      switch (action) {
        case 'report':
          final reason = await showDialog<String>(
            context: context,
            builder: (_) => ReportDialog(ownerName: otherName),
          );
          if (reason == null || reason.trim().isEmpty) return;
          await backend.report(otherId, reason);
          say(tr('Laporan terkirim. Terima kasih.'));
        case 'block':
          if (!await confirmAction(
            context,
            tr('Blokir {0}?', [otherName]),
            tr('Anda tidak akan saling melihat profil, unggahan dan pesan.'),
            tr('Blokir'),
          )) {
            return;
          }
          await backend.block(otherId);
          say(tr('{0} diblokir', [otherName]));
          navigator.popUntil((r) => r.isFirst);
        case 'unfriend':
          if (!await confirmAction(
            context,
            tr('Hapus {0} dari teman?', [otherName]),
            tr('Chat, Flash, dan lokasi live di antara Anda berhenti.'),
            tr('Hapus teman'),
          )) {
            return;
          }
          await backend.removeConnection(otherId);
          say(tr('{0} dihapus dari teman', [otherName]));
          navigator.popUntil((r) => r.isFirst);
      }
    } catch (e) {
      say(friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    key: const ValueKey('safety-menu'),
    tooltip: tr('Menu lainnya'),
    onSelected: (v) => _select(context, v),
    itemBuilder: (_) => [
      PopupMenuItem(value: 'report', child: Text(tr('Laporkan'))),
      if (isFriend)
        PopupMenuItem(value: 'unfriend', child: Text(tr('Hapus teman'))),
      PopupMenuItem(value: 'block', child: Text(tr('Blokir'))),
    ],
  );
}
