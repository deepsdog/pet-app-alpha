import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/language.dart';
import '../services/backend.dart' show friendlyError;
import '../services/phone.dart';

/// Verifies the user's own number with a WhatsApp code. Pops true when done.
class PhoneVerifyScreen extends StatefulWidget {
  final PhoneBackend phone;
  const PhoneVerifyScreen({super.key, required this.phone});
  @override
  State<PhoneVerifyScreen> createState() => _PhoneVerifyScreenState();
}

class _PhoneVerifyScreenState extends State<PhoneVerifyScreen> {
  static const resendAfter = 60;
  final number = TextEditingController();
  final code = TextEditingController();
  String? sentTo;
  String? error;
  bool busy = false;
  int wait = 0;
  Timer? timer;

  @override
  void dispose() {
    timer?.cancel();
    number.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = phoneError(e) ?? friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void send(String? to) {
    if (to == null) {
      setState(() => error = tr('Masukkan nomor HP Indonesia yang valid.'));
      return;
    }
    run(() async {
      await widget.phone.requestCode(to);
      if (!mounted) return;
      code.clear();
      setState(() {
        sentTo = to;
        wait = resendAfter;
      });
      timer?.cancel();
      timer = Timer.periodic(const Duration(seconds: 1), (t) {
        setState(() => wait--);
        if (wait <= 0) t.cancel();
      });
    });
  }

  void verify() {
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code.text)) {
      setState(() => error = tr('Masukkan 6 angka kode.'));
      return;
    }
    run(() async {
      await widget.phone.verify(sentTo!, code.text);
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final to = sentTo;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Verifikasi nomor HP'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: to == null
              ? [
                  Text(
                    tr(
                      'Kami mengirim kode 6 angka lewat WhatsApp untuk memastikan nomor ini milik Anda. Nomor Anda tidak ditampilkan kepada pengguna lain. Teman yang menyimpan nomor Anda baru bisa menemukan Anda setelah "Teman bisa menemukan saya" dinyalakan.',
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey('phone-number'),
                    controller: number,
                    keyboardType: TextInputType.phone,
                    autofillHints: const [AutofillHints.telephoneNumber],
                    decoration: InputDecoration(
                      labelText: tr('Nomor WhatsApp Anda'),
                      hintText: '0812 3456 7890',
                    ),
                    onSubmitted: (_) => send(indonesianMobile(number.text)),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const ValueKey('phone-send'),
                    onPressed: busy
                        ? null
                        : () => send(indonesianMobile(number.text)),
                    child: Text(tr('Kirim kode')),
                  ),
                  ..._feedback(),
                ]
              : [
                  Text(
                    tr('Masukkan kode yang dikirim ke WhatsApp +{0}.', [to]),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey('phone-code'),
                    controller: code,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(labelText: tr('Kode 6 angka')),
                    onSubmitted: (_) => verify(),
                  ),
                  FilledButton(
                    key: const ValueKey('phone-verify'),
                    onPressed: busy ? null : verify,
                    child: Text(tr('Verifikasi')),
                  ),
                  TextButton(
                    key: const ValueKey('phone-resend'),
                    onPressed: busy || wait > 0 ? null : () => send(to),
                    child: Text(
                      wait > 0
                          ? tr('Kirim ulang dalam {0} detik', [wait])
                          : tr('Kirim ulang kode'),
                    ),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            sentTo = null;
                            error = null;
                          }),
                    child: Text(tr('Ganti nomor')),
                  ),
                  ..._feedback(),
                ],
        ),
      ),
    );
  }

  List<Widget> _feedback() => [
    if (busy) const LinearProgressIndicator(),
    if (error != null)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
          error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
  ];
}
