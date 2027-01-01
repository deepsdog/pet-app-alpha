// Opens the profile of a tapped profile link (kumpaw.id/u/...).
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/profile_links.dart';
import '../theme.dart';
import 'social_screens.dart';

/// Wraps the signed-in app.
class ProfileLinkHost extends StatefulWidget {
  final Backend backend;
  final PhotoPicker picker;
  final Widget child;
  const ProfileLinkHost({
    super.key,
    required this.backend,
    required this.picker,
    required this.child,
  });
  @override
  State<ProfileLinkHost> createState() => _ProfileLinkHostState();
}

class _ProfileLinkHostState extends State<ProfileLinkHost> {
  final pending = PendingProfileLink.instance;

  @override
  void initState() {
    super.initState();
    pending.addListener(open);
    WidgetsBinding.instance.addPostFrameCallback((_) => open());
  }

  @override
  void dispose() {
    pending.removeListener(open);
    super.dispose();
  }

  Future<void> open() async {
    final links = widget.backend.profileLinks;
    if (!mounted || links == null) return;
    final code = pending.take();
    if (code != null) await openCode(links, code);
  }

  Future<void> openCode(ProfileLinkBackend links, String code) async {
    try {
      final owner = await links.open(code);
      if (!mounted) return;
      if (owner == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'Link profil ini tidak berlaku lagi. Minta link yang baru kepada pemiliknya.',
              ),
            ),
          ),
        );
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => OwnerProfileScreen(
            backend: widget.backend,
            ownerId: owner,
            picker: widget.picker,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e)),
          action: SnackBarAction(
            label: tr('Coba lagi'),
            onPressed: () => mounted ? openCode(links, code) : null,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Sign-in page: tells that the tapped profile opens after signing in. In a
/// phone browser it also offers the installed app.
class PendingProfileCard extends StatelessWidget {
  final bool? offerApp;
  final Future<bool> Function(Uri uri)? open;
  const PendingProfileCard({super.key, this.offerApp, this.open});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: PendingProfileLink.instance,
    builder: (context, _) {
      final code = PendingProfileLink.instance.code;
      if (code == null) return const SizedBox.shrink();
      final platform = Theme.of(context).platform;
      final app =
          offerApp ??
          (kIsWeb &&
              (platform == TargetPlatform.android ||
                  platform == TargetPlatform.iOS));
      return Card(
        key: const ValueKey('pending-profile'),
        color: KumpawColors.butter,
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.person_add_alt_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      tr(
                        'Anda membuka link profil teman. Masuk atau daftar dahulu, lalu profilnya langsung terbuka.',
                      ),
                    ),
                  ),
                ],
              ),
              if (app) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  key: const ValueKey('open-in-app'),
                  onPressed: () async {
                    try {
                      await (open ??
                          (u) => launchUrl(u, webOnlyWindowName: '_self'))(
                        profileAppUri(code),
                      );
                    } catch (_) {} // app not installed: stay here
                  },
                  child: Text(tr('Buka di aplikasi Kumpaw')),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}
