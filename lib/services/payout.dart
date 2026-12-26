import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/language.dart';

/// Bank account that receives a business's share of online bookings
/// (migration 031). The form stays hidden until the server opens it.

/// Version of the consent text on the form; stored as evidence of consent.
/// Change it when the text changes.
const payoutConsentVersion = 'merchant-payout-2026-12-26';

const payoutBanks = [
  'BCA',
  'Bank Mandiri',
  'BRI',
  'BNI',
  'BSI (Bank Syariah Indonesia)',
  'CIMB Niaga',
  'Permata',
  'Danamon',
  'BTN',
  'OCBC',
  'Panin',
  'Maybank Indonesia',
  'Bank Jago',
  'SeaBank',
];

/// The owner's view: the server returns only the last four digits.
class PayoutBusiness {
  final String merchantId, name;

  /// Null = not filled in yet; otherwise submitted, active or rejected.
  final String? status;
  final String? bankName, last4, holderName, reviewNote;
  const PayoutBusiness({
    required this.merchantId,
    required this.name,
    this.status,
    this.bankName,
    this.last4,
    this.holderName,
    this.reviewNote,
  });
  factory PayoutBusiness.fromJson(Map<String, dynamic> j) => PayoutBusiness(
    merchantId: '${j['merchant_id']}',
    name: '${j['name']}',
    status: j['status'] as String?,
    bankName: j['bank_name'] as String?,
    last4: j['last4'] as String?,
    holderName: j['holder_name'] as String?,
    reviewNote: j['review_note'] as String?,
  );
}

class PayoutOverview {
  final bool open;
  final List<PayoutBusiness> businesses;
  const PayoutOverview({this.open = false, this.businesses = const []});
}

class PayoutForm {
  final String bankName, accountNumber, holderName;
  final String? holderType; // 'individual' or 'company'
  const PayoutForm({
    required this.bankName,
    required this.accountNumber,
    required this.holderName,
    this.holderType,
  });

  /// Error text, or null when the form can be sent. Mirrors the server.
  String? validate() {
    if (bankName.trim().length < 2) return tr('Pilih atau isi nama bank.');
    final digits = accountNumber.replaceAll(RegExp(r'[ .-]'), '');
    if (!RegExp(r'^[0-9]{6,20}$').hasMatch(digits)) {
      return tr('Nomor rekening harus 6-20 angka.');
    }
    if (holderName.trim().length < 2) {
      return tr('Isi nama pemilik rekening sesuai buku tabungan.');
    }
    if (holderType == null) return tr('Pilih jenis pemilik rekening.');
    return null;
  }
}

class AdminPayoutAccount {
  final String merchantId, businessName, bankName, accountNumber, holderName;
  final String holderType, status;
  final String? phone, reviewNote, settlementId;

  /// Sent back unchanged, so a newer version is never approved by mistake.
  final String submittedAt;
  const AdminPayoutAccount({
    required this.merchantId,
    required this.businessName,
    required this.bankName,
    required this.accountNumber,
    required this.holderName,
    required this.holderType,
    required this.status,
    required this.submittedAt,
    this.phone,
    this.reviewNote,
    this.settlementId,
  });
  factory AdminPayoutAccount.fromRow(Map<String, dynamic> r) =>
      AdminPayoutAccount(
        merchantId: '${r['merchant_id']}',
        businessName: '${r['business_name']}',
        bankName: '${r['bank_name']}',
        accountNumber: '${r['account_number']}',
        holderName: '${r['holder_name']}',
        holderType: '${r['holder_type']}',
        status: '${r['status']}',
        submittedAt: '${r['submitted_at']}',
        phone: r['phone'] as String?,
        reviewNote: r['review_note'] as String?,
        settlementId: r['settlement_id'] as String?,
      );
}

abstract class PayoutBackend {
  Future<PayoutOverview> mine();
  Future<void> submit(String merchantId, PayoutForm form);
  Future<void> remove(String merchantId);

  /// Administrators only; empty for everyone else.
  Future<List<AdminPayoutAccount>> adminAccounts();

  /// Activates with [settlementId], or rejects with [note].
  Future<void> review(
    AdminPayoutAccount account, {
    String? settlementId,
    String? note,
  });
}

class SupabasePayouts implements PayoutBackend {
  final SupabaseClient db;
  SupabasePayouts(this.db);

  @override
  Future<PayoutOverview> mine() async {
    final j = Map<String, dynamic>.from(
      await db.rpc('my_payout_accounts') as Map,
    );
    return PayoutOverview(
      open: j['open'] == true,
      businesses: [
        for (final b in j['businesses'] as List)
          PayoutBusiness.fromJson(Map<String, dynamic>.from(b as Map)),
      ],
    );
  }

  @override
  Future<void> submit(String merchantId, PayoutForm form) => db.rpc(
    'submit_payout_account',
    params: {
      'merchant': merchantId,
      'bank_name': form.bankName,
      'account_number': form.accountNumber,
      'holder_name': form.holderName,
      'holder_type': form.holderType,
      'consent_version': payoutConsentVersion,
    },
  );

  @override
  Future<void> remove(String merchantId) =>
      db.rpc('remove_payout_account', params: {'merchant': merchantId});

  @override
  Future<List<AdminPayoutAccount>> adminAccounts() async {
    if (await db.rpc('am_i_admin') != true) return const [];
    final rows = await db.rpc('admin_payout_accounts') as List;
    return [
      for (final r in rows)
        AdminPayoutAccount.fromRow(Map<String, dynamic>.from(r as Map)),
    ];
  }

  @override
  Future<void> review(
    AdminPayoutAccount account, {
    String? settlementId,
    String? note,
  }) => db.rpc(
    'admin_review_payout_account',
    params: {
      'merchant': account.merchantId,
      'seen_submitted_at': account.submittedAt,
      'settlement_id': settlementId,
      'note': note,
    },
  );
}
