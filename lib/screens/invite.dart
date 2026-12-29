import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';
import '../l10n/language.dart';

/// Public link shared in invitations. Override with INVITE_URL when the app
/// gets a store listing.
const inviteUrl = String.fromEnvironment(
  'INVITE_URL',
  defaultValue: 'https://kumpaw.id',
);

/// Invitation text. Contains no personal data: the sender chooses the
/// recipient in WhatsApp or their email app; Kumpaw never sees who.
String inviteMessage([String url = inviteUrl]) => tr(
  'Halo! Yuk gabung di Kumpaw, aplikasi komunitas pemilik hewan peliharaan. Cari teman sesama pecinta hewan, ikut komunitas, dan pamerkan anabulmu. Daftar gratis di sini: {0}',
  [url],
);

String get inviteSubject => tr('Ayo gabung di Kumpaw');

/// Invitation to a specific community: the community is found by name in
/// the Komunitas tab after signing in.
String communityInviteMessage(String name, [String url = inviteUrl]) => tr(
  'Ayo gabung di komunitas "{0}" di Kumpaw, aplikasi komunitas pemilik hewan peliharaan! Buka {1}, daftar atau masuk, lalu cari "{2}" di tab Komunitas.',
  [name, url, name],
);

Uri whatsappInviteUri([String? message]) =>
    Uri.https('wa.me', '/', {'text': message ?? inviteMessage()});

Uri emailInviteUri([String? message, String? subject]) => Uri(
  scheme: 'mailto',
  // Uri.encodeComponent keeps spaces as %20 (mail apps show "+" otherwise).
  query:
      'subject=${Uri.encodeComponent(subject ?? inviteSubject)}'
      '&body=${Uri.encodeComponent(message ?? inviteMessage())}',
);

typedef UrlOpener = Future<bool> Function(Uri uri);

Future<bool> openExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// Bottom sheet: share an invitation via WhatsApp, email, or copy the link.
Future<void> showInviteSheet(
  BuildContext context, {
  UrlOpener open = openExternal,
  String? message,
  String? subject,
  String? title,

  /// Copied by itself instead of the whole message (profile link).
  String? link,
  String? note,

  /// Extra rows at the end; [context] is the one of the sheet.
  List<Widget> Function(BuildContext sheet)? more,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) {
    final text = message ?? inviteMessage();
    Future<void> go(Uri uri, String failed) async {
      Navigator.pop(sheet);
      var ok = false;
      try {
        ok = await open(uri);
      } catch (_) {}
      if (!ok && context.mounted) {
        try {
          await Clipboard.setData(ClipboardData(text: text));
        } catch (_) {}
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('{0} Pesan undangan sudah disalin.', [failed])),
          ),
        );
      }
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title ?? tr('Undang teman ke Kumpaw'),
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                note ??
                    tr(
                      'Pilih cara berbagi. Anda sendiri yang memilih penerimanya; Kumpaw tidak membaca kontak Anda.',
                    ),
              ),
              const SizedBox(height: 8),
              ListTile(
                key: const Key('invite-whatsapp'),
                leading: const CircleAvatar(
                  backgroundColor: Color(0xff25D366),
                  foregroundColor: Colors.white,
                  child: Icon(Icons.chat_rounded),
                ),
                title: const Text('WhatsApp'),
                onTap: () => go(
                  whatsappInviteUri(text),
                  tr('WhatsApp tidak bisa dibuka.'),
                ),
              ),
              ListTile(
                key: const Key('invite-email'),
                leading: const CircleAvatar(
                  backgroundColor: KumpawColors.peach,
                  foregroundColor: KumpawColors.coralDeep,
                  child: Icon(Icons.email_rounded),
                ),
                title: const Text('Email'),
                onTap: () => go(
                  emailInviteUri(text, subject),
                  tr('Aplikasi email tidak bisa dibuka.'),
                ),
              ),
              ListTile(
                key: const Key('invite-copy'),
                leading: const CircleAvatar(
                  backgroundColor: KumpawColors.mint,
                  foregroundColor: KumpawColors.tealDark,
                  child: Icon(Icons.link_rounded),
                ),
                title: Text(
                  link == null
                      ? tr('Salin pesan undangan')
                      : tr('Salin link profil'),
                ),
                subtitle: Text(link ?? inviteUrl),
                onTap: () async {
                  Navigator.pop(sheet);
                  await Clipboard.setData(ClipboardData(text: link ?? text));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        link == null
                            ? tr('Link undangan disalin.')
                            : tr('Link profil disalin.'),
                      ),
                    ),
                  );
                },
              ),
              ...?more?.call(sheet),
            ],
          ),
        ),
      ),
    );
  },
);

/// Friendly card with the "Undang teman" button (Teman tab).
class InviteCard extends StatelessWidget {
  final UrlOpener open;
  const InviteCard({super.key, this.open = openExternal});
  @override
  // 0.5.8: the button sits under the text. As a ListTile trailing widget the
  // theme's full-width buttons squeezed the title into a vertical column.
  Widget build(BuildContext context) => Card(
    color: KumpawColors.butter,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.card_giftcard_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Ajak teman ke Kumpaw'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(tr('Bagikan lewat WhatsApp atau email.')),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SmallFilledButton(
            key: const Key('invite-friends'),
            onPressed: () => showInviteSheet(context, open: open),
            icon: const Icon(Icons.share_rounded),
            label: Text(tr('Undang teman')),
          ),
        ],
      ),
    ),
  );
}
