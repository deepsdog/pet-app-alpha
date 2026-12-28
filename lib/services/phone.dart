import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/language.dart';
import '../l10n/server_messages.dart';
import 'community.dart' show normalizePhone;

/// The user's own number: whether verification is switched on, and the
/// verified number (masked by the server) if there is one.
class PhoneStatus {
  final bool available;
  final String? masked;
  const PhoneStatus({required this.available, this.masked});
}

abstract class PhoneBackend {
  Future<PhoneStatus> status();

  /// Sends a code to [phone] (digits with country code) by WhatsApp.
  Future<void> requestCode(String phone);
  Future<void> verify(String phone, String code);
  Future<void> remove();
}

class SupabasePhone implements PhoneBackend {
  final SupabaseClient db;
  SupabasePhone(this.db);

  @override
  Future<PhoneStatus> status() async {
    final rows = await db.rpc('my_phone_status') as List;
    if (rows.isEmpty) return const PhoneStatus(available: false);
    final r = Map<String, dynamic>.from(rows.first as Map);
    return PhoneStatus(
      available: r['available'] == true,
      masked: r['masked'] as String?,
    );
  }

  @override
  Future<void> requestCode(String phone) =>
      db.auth.updateUser(UserAttributes(phone: '+$phone'));

  @override
  Future<void> verify(String phone, String code) => db.auth.verifyOTP(
    phone: '+$phone',
    token: code,
    type: OtpType.phoneChange,
  );

  @override
  Future<void> remove() => db.rpc('remove_my_phone');
}

/// Indonesian mobile number as digits ("6281234567890"), or null. Mirrors
/// phone_code_permit in the database.
String? indonesianMobile(String raw) {
  final d = normalizePhone(raw);
  return d != null && RegExp(r'^628[0-9]{7,11}$').hasMatch(d) ? d : null;
}

/// Auth errors in the context of a phone code; null = use the general text.
String? phoneError(Object e) {
  if (e is! AuthException) return null;
  // Refusals from our own hook come in both languages.
  if (e.message.contains(' / ')) return serverMessage(e.message);
  return switch (e.code) {
    'otp_expired' => tr('Kode salah atau sudah kedaluwarsa.'),
    'phone_exists' => tr('Nomor ini tidak dapat dipakai di akun ini.'),
    'over_sms_send_rate_limit' => tr(
      'Tunggu 1 menit sebelum meminta kode lagi.',
    ),
    'validation_failed' => tr('Masukkan nomor HP Indonesia yang valid.'),
    _ => null,
  };
}
