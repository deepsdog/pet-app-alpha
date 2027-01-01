import 'package:flutter/material.dart';

import '../wide_layout.dart';
import '../l10n/language.dart';
import '../l10n/language_picker.dart';
import '../services/backend.dart' show friendlyError;
import '../services/policy_consent.dart';
import 'legal_screens.dart';

/// Shows [child] only once the user has agreed to the Terms & Conditions and
/// Privacy Policy. Covers accounts made through Google, Facebook or Apple,
/// which never pass the sign-up form.
class PolicyConsentGate extends StatefulWidget {
  final PolicyConsent consent;
  final Widget child;
  const PolicyConsentGate({
    super.key,
    required this.consent,
    required this.child,
  });
  @override
  State<PolicyConsentGate> createState() => _PolicyConsentGateState();
}

class _PolicyConsentGateState extends State<PolicyConsentGate> {
  /// Null while checking.
  bool? needed;
  bool agreed = false, busy = false;
  String status = '';

  @override
  void initState() {
    super.initState();
    check();
  }

  Future<void> check() => run(() async {
    final n = await widget.consent.needed();
    if (mounted) setState(() => needed = n);
  });

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      status = '';
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> accept() => run(() async {
    await widget.consent.accept();
    if (mounted) setState(() => needed = false);
  });

  Future<void> refuse() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Tidak setuju dan hapus akun?')),
        content: Text(
          tr(
            'Akun Kumpaw yang baru dibuat ini dihapus permanen. Anda bisa mendaftar lagi kapan saja.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            key: const ValueKey('confirm-refuse'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Hapus')),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await run(widget.consent.refuse);
  }

  @override
  Widget build(BuildContext context) {
    if (needed == false) return widget.child;
    final t = Theme.of(context).textTheme;
    return WidePage(
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Kumpaw'),
          actions: const [LanguageButton()],
        ),
        body: SafeArea(
          top: false,
          child: needed == null && busy
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    if (needed == true) ...[
                      Text(
                        tr('Satu langkah lagi'),
                        style: t.headlineSmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr(
                          'Sebelum memakai Kumpaw, baca dan setujui Syarat & Ketentuan dan Kebijakan Privasi kami.',
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const PolicyFooter(slugs: ['privacy', 'terms']),
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        key: const ValueKey('consent-box'),
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: agreed,
                        onChanged: busy
                            ? null
                            : (v) => setState(() => agreed = v ?? false),
                        title: Text(
                          tr(
                            'Saya berusia 13 tahun ke atas (jika di bawah 18 tahun, dengan izin orang tua/wali) dan menyetujui Syarat & Ketentuan dan Kebijakan Privasi Kumpaw.',
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      FilledButton(
                        key: const ValueKey('consent-continue'),
                        onPressed: busy || !agreed ? null : accept,
                        child: Text(tr('Lanjut')),
                      ),
                      TextButton(
                        key: const ValueKey('consent-refuse'),
                        onPressed: busy ? null : refuse,
                        child: Text(tr('Tidak setuju dan hapus akun')),
                      ),
                    ] else
                      FilledButton(
                        key: const ValueKey('consent-retry'),
                        onPressed: busy ? null : check,
                        child: Text(tr('Coba lagi')),
                      ),
                    TextButton(
                      key: const ValueKey('consent-signout'),
                      onPressed: busy
                          ? null
                          : () => run(widget.consent.signOut),
                      child: Text(tr('Keluar')),
                    ),
                    if (status.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(status, textAlign: TextAlign.center),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}
