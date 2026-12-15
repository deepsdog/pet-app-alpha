import 'language.dart';

// The database sends its error messages in both languages ("English /
// Indonesia"), and Supabase Auth sends English only. These helpers show only
// the part for the language the user chose (Pak D 2026-12-14: one language).

/// English-only database messages, with their Indonesian text.
const _dbEnglishOnly = <String, String>{
  'Application not found': 'Pendaftaran tidak ditemukan',
  'Authentication required': 'Perlu masuk akun',
  'Invalid coordinates': 'Koordinat tidak valid',
  'Invalid search': 'Pencarian tidak valid',
  'Invalid status': 'Status tidak valid',
  'Invalid value': 'Nilai tidak valid',
  'Save profile first': 'Simpan profil terlebih dahulu',
};

const _englishWords = {
  'the',
  'a',
  'an',
  'is',
  'not',
  'must',
  'too',
  'only',
  'first',
  'required',
  'invalid',
  'found',
  'already',
  'max',
  'characters',
  'choose',
  'your',
  'you',
  'can',
  'cannot',
  'limit',
  'reached',
  'try',
  'later',
  'available',
  'contains',
  'words',
  'offensive',
  'name',
  'text',
  'between',
  'within',
  'of',
  'to',
  'per',
  'this',
  'one',
  'own',
  'large',
  'long',
  'file',
  'photo',
  'least',
  'at',
  'where',
  'was',
  'last',
  'seen',
  'many',
  'in',
  'up',
  'be',
  'full',
  'delete',
  'old',
  'open',
  'join',
  'save',
  'share',
  'run',
  'do',
  'edit',
  'remove',
  'leave',
  'instead',
  'businesses',
  'account',
};

int _englishScore(String s) =>
    RegExp(r"[A-Za-z]+")
        .allMatches(s.toLowerCase())
        .where((m) => _englishWords.contains(m[0]))
        .length;

/// Picks one language out of a database message such as
/// "Name already used / Nama sudah dipakai".
String serverMessage(String raw, {bool? english}) {
  final en = english ?? AppLanguage.instance.isEnglish;
  final msg = raw.trim();
  final i = msg.indexOf(' / ');
  if (i < 0) {
    if (en) return msg;
    return _dbEnglishOnly[msg] ?? msg;
  }
  final a = msg.substring(0, i).trim();
  final b = msg.substring(i + 3).trim();
  final aIsEnglish = _englishScore(a) >= _englishScore(b);
  final english0 = aIsEnglish ? a : b;
  final indonesian = aIsEnglish ? b : a;
  return en ? english0 : indonesian;
}

/// Supabase Auth messages (English) in the chosen language, by error code.
String authMessage(String? code, String message) {
  final known = switch (code) {
    'invalid_credentials' => tr('Email atau kata sandi salah.'),
    'email_not_confirmed' => tr(
      'Email belum dikonfirmasi. Buka tautan di email Anda dulu.',
    ),
    'user_already_exists' ||
    'email_exists' => tr('Email ini sudah terdaftar. Silakan masuk.'),
    'weak_password' => tr(
      'Kata sandi terlalu lemah. Gunakan minimal 10 karakter.',
    ),
    'same_password' => tr('Kata sandi baru harus berbeda dari yang lama.'),
    'email_address_invalid' ||
    'validation_failed' => tr('Alamat email tidak valid.'),
    'over_email_send_rate_limit' ||
    'over_request_rate_limit' ||
    'over_sms_send_rate_limit' => tr(
      'Terlalu banyak percobaan. Tunggu sebentar lalu coba lagi.',
    ),
    'otp_expired' ||
    'flow_state_expired' ||
    'bad_jwt' => tr('Tautan sudah kedaluwarsa. Silakan minta yang baru.'),
    'signup_disabled' ||
    'email_provider_disabled' => tr('Pendaftaran sedang ditutup.'),
    'user_banned' => tr('Akun ini sedang diblokir.'),
    'session_expired' ||
    'session_not_found' ||
    'refresh_token_not_found' => tr('Sesi berakhir. Silakan masuk lagi.'),
    _ => null,
  };
  if (known != null) return known;
  // Unknown code: English as sent; a general Indonesian text otherwise.
  return AppLanguage.instance.isEnglish
      ? message
      : tr('Akun tidak dapat diproses, coba lagi.');
}
