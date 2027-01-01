import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/language.dart';
import '../services/backend.dart' show friendlyError;
import '../services/phone.dart';
import 'invite.dart' show UrlOpener, openExternal;

/// Verifies the user's own number: the user sends a prepared WhatsApp message
/// to Kumpaw and this screen waits for the server to see it. Pops true when
/// done.
class PhoneVerifyScreen extends StatefulWidget {
  final PhoneBackend phone;
  final UrlOpener open;
  const PhoneVerifyScreen({
    super.key,
    required this.phone,
    this.open = openExternal,
  });
  @override
  State<PhoneVerifyScreen> createState() => _PhoneVerifyScreenState();
}

class _PhoneVerifyScreenState extends State<PhoneVerifyScreen> {
  static const every = Duration(seconds: 3);
  PhoneClaim? claim;
  ClaimState state = ClaimState.waiting;
  String? error;
  bool busy = false, sent = false, checking = false;
  Timer? timer;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: check);
    // Loaded before the button is pressed: browsers only open WhatsApp
    // directly from a tap.
    load();
  }

  @override
  void dispose() {
    timer?.cancel();
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      claim = null;
      sent = false;
    });
    try {
      final c = await widget.phone.start();
      if (!mounted) return;
      setState(() {
        claim = c;
        state = ClaimState.waiting;
      });
      timer?.cancel();
      timer = Timer.periodic(every, (_) {
        final app = WidgetsBinding.instance.lifecycleState;
        if (app == null || app == AppLifecycleState.resumed) check();
      });
    } catch (e) {
      if (mounted) setState(() => error = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> check() async {
    if (claim == null || checking) return;
    checking = true;
    try {
      final now = (await widget.phone.status()).claim;
      if (!mounted || claim == null) return;
      if (now == ClaimState.done) {
        timer?.cancel();
        Navigator.of(context).pop(true);
        return;
      }
      if (now == ClaimState.expired) timer?.cancel();
      if (now != state) setState(() => state = now);
    } catch (_) {
      // No connection for a moment: the next check tries again.
    } finally {
      checking = false;
    }
  }

  Future<void> openWhatsApp() async {
    var ok = false;
    try {
      ok = await widget.open(claim!.uri);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      sent = ok;
      error = ok
          ? null
          : tr(
              'WhatsApp tidak dapat dibuka. Salin pesannya, lalu kirim ke +{0}.',
              [claim!.receiver],
            );
    });
  }

  Future<void> copy() async {
    await Clipboard.setData(ClipboardData(text: claim!.message));
    if (!mounted) return;
    setState(() => sent = true);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('Pesan disalin'))));
  }

  @override
  Widget build(BuildContext context) {
    final c = claim;
    final theme = Theme.of(context);
    final expired = state == ClaimState.expired;
    final problem = error ?? claimProblem(state);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Verifikasi nomor HP'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              tr(
                'Tekan tombol di bawah. WhatsApp terbuka dengan pesan yang sudah terisi. Tekan Kirim tanpa mengubah isinya, lalu kembali ke Kumpaw.',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              tr(
                'Nomor Anda tidak ditampilkan kepada pengguna lain. Teman yang menyimpan nomor Anda baru bisa menemukan Anda setelah "Teman bisa menemukan saya" dinyalakan.',
              ),
            ),
            const SizedBox(height: 16),
            if (busy) const LinearProgressIndicator(),
            if (c != null && !expired) ...[
              FilledButton.icon(
                key: const ValueKey('phone-whatsapp'),
                onPressed: openWhatsApp,
                icon: const Icon(Icons.chat_rounded),
                label: Text(tr('Verifikasi lewat WhatsApp')),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Pesan untuk +{0}', [c.receiver]),
                        style: theme.textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      SelectableText(c.message),
                      TextButton.icon(
                        key: const ValueKey('phone-copy'),
                        onPressed: copy,
                        icon: const Icon(Icons.copy_rounded),
                        label: Text(tr('Salin pesan')),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (!busy && (c == null || expired))
              FilledButton(
                key: const ValueKey('phone-new-code'),
                onPressed: load,
                child: Text(expired ? tr('Buat kode baru') : tr('Coba lagi')),
              ),
            if (sent && problem == null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  children: [
                    const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(tr('Menunggu pesan Anda...'))),
                  ],
                ),
              ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  problem,
                  key: const ValueKey('phone-problem'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
