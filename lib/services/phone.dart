import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/language.dart';

/// How far the open verification is. [edited], [hidden], [foreign] and
/// [limit] mean the message arrived but could not be used.
enum ClaimState { none, waiting, done, expired, edited, hidden, foreign, limit }

/// The user's own number: whether verification is switched on, the verified
/// number (masked by the server) if there is one, and the open verification.
class PhoneStatus {
  final bool available;
  final String? masked;
  final ClaimState claim;
  const PhoneStatus({
    required this.available,
    this.masked,
    this.claim = ClaimState.none,
  });
}

/// The message the user sends to Kumpaw's WhatsApp number. The server only
/// accepts this exact text.
class PhoneClaim {
  final String receiver, message;
  const PhoneClaim({required this.receiver, required this.message});

  Uri get uri => Uri.https('wa.me', '/$receiver', {'text': message});
}

abstract class PhoneBackend {
  Future<PhoneStatus> status();

  /// A one-time code for this account, or the open one while it is fresh.
  Future<PhoneClaim> start();
  Future<void> remove();
}

class SupabasePhone implements PhoneBackend {
  final SupabaseClient db;
  SupabasePhone(this.db);

  @override
  Future<PhoneStatus> status() async {
    final rows = await db.rpc('my_phone_state') as List;
    if (rows.isEmpty) return const PhoneStatus(available: false);
    final r = Map<String, dynamic>.from(rows.first as Map);
    return PhoneStatus(
      available: r['available'] == true,
      masked: r['masked'] as String?,
      claim: ClaimState.values.asNameMap()[r['claim']] ?? ClaimState.none,
    );
  }

  @override
  Future<PhoneClaim> start() async {
    final rows = await db.rpc(
      'start_phone_claim',
      params: {'p_lang': AppLanguage.instance.isEnglish ? 'en' : 'id'},
    ) as List;
    final r = Map<String, dynamic>.from(rows.first as Map);
    return PhoneClaim(
      receiver: r['receiver'] as String,
      message: r['message'] as String,
    );
  }

  @override
  Future<void> remove() => db.rpc('remove_my_phone');
}

/// What to do when the message arrived but the number was not verified.
String? claimProblem(ClaimState s) => switch (s) {
  ClaimState.expired => tr('Kode sudah kedaluwarsa. Buat kode baru.'),
  ClaimState.edited => tr(
    'Isi pesannya berubah. Kirim lagi tanpa mengubah teksnya.',
  ),
  ClaimState.hidden => tr(
    'WhatsApp menyembunyikan nomor Anda karena Anda memakai username. Hapus username di pengaturan WhatsApp untuk sementara, lalu kirim lagi pesannya.',
  ),
  ClaimState.foreign => tr(
    'Hanya nomor HP Indonesia (+62) yang dapat dipakai.',
  ),
  ClaimState.limit => tr(
    'Nomor ini sudah terlalu sering diverifikasi hari ini. Coba lagi besok.',
  ),
  _ => null,
};
