import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/language.dart';

/// Monthly plan for businesses (migration 034): Dasar (free) and Pro, paid by
/// bank transfer to Kumpaw and confirmed by an administrator.
const proMonthChoices = [1, 3, 6, 12];

class BankAccount {
  final String bankName, accountNumber, holderName;
  const BankAccount(this.bankName, this.accountNumber, this.holderName);
  static BankAccount? fromJson(Object? j) => j is Map
      ? BankAccount(
          '${j['bank_name']}',
          '${j['account_number']}',
          '${j['holder_name']}',
        )
      : null;

  /// Error text, or null when it can be saved. Mirrors the server.
  String? validate() {
    if (bankName.trim().length < 2) return tr('Isi nama bank.');
    if (!RegExp(r'^[0-9]{6,20}$')
        .hasMatch(accountNumber.replaceAll(RegExp(r'[ .-]'), ''))) {
      return tr('Nomor rekening harus 6-20 angka.');
    }
    if (holderName.trim().length < 2) return tr('Isi nama pemilik rekening.');
    return null;
  }
}

/// The open bill of a business.
class ProBill {
  final String id, reference;
  final int months, amountIdr;

  /// The owner says the transfer was made; waiting for the administrator.
  final bool reported;

  /// Why an earlier report was not accepted.
  final String? note;
  const ProBill({
    required this.id,
    required this.reference,
    required this.months,
    required this.amountIdr,
    this.reported = false,
    this.note,
  });
  static ProBill? fromJson(Object? j) => j is Map
      ? ProBill(
          id: '${j['id']}',
          reference: '${j['reference']}',
          months: (j['months'] as num).toInt(),
          amountIdr: (j['amount_idr'] as num).toInt(),
          reported: j['status'] == 'reported',
          note: j['note'] as String?,
        )
      : null;
}

class BusinessPlan {
  final String merchantId, name;

  /// trial, pro or basic.
  final String plan;
  final DateTime? until;
  final ProBill? bill;

  /// Administrators only.
  final String? phone;
  const BusinessPlan({
    required this.merchantId,
    required this.name,
    required this.plan,
    this.until,
    this.bill,
    this.phone,
  });
  bool get isPro => plan != 'basic';
  factory BusinessPlan.fromJson(Map<String, dynamic> j) => BusinessPlan(
    merchantId: '${j['merchant_id']}',
    name: '${j['name']}',
    plan: '${j['plan']}',
    until: j['until'] == null ? null : DateTime.parse('${j['until']}'),
    bill: ProBill.fromJson(j['payment']),
    phone: j['phone'] as String?,
  );
}

class PlanOverview {
  final int priceIdr, trialMonths;

  /// Where to transfer; null until Kumpaw has entered it.
  final BankAccount? account;
  final List<BusinessPlan> businesses;
  const PlanOverview({
    this.priceIdr = 199000,
    this.trialMonths = 3,
    this.account,
    this.businesses = const [],
  });
}

class AdminProPayment {
  final String id, businessName, reference;

  /// awaiting, reported or confirmed.
  final String status;
  final int months, amountIdr;
  final String? senderName;
  final DateTime createdAt;
  final DateTime? periodEnd;
  const AdminProPayment({
    required this.id,
    required this.businessName,
    required this.reference,
    required this.status,
    required this.months,
    required this.amountIdr,
    required this.createdAt,
    this.senderName,
    this.periodEnd,
  });
  factory AdminProPayment.fromJson(Map<String, dynamic> j) => AdminProPayment(
    id: '${j['id']}',
    businessName: '${j['business_name']}',
    reference: '${j['reference']}',
    status: '${j['status']}',
    months: (j['months'] as num).toInt(),
    amountIdr: (j['amount_idr'] as num).toInt(),
    senderName: j['sender_name'] as String?,
    createdAt: DateTime.parse('${j['created_at']}'),
    periodEnd: j['period_end'] == null
        ? null
        : DateTime.parse('${j['period_end']}'),
  );
}

class AdminProOverview {
  final BankAccount? account;
  final List<AdminProPayment> payments;
  final List<BusinessPlan> businesses;
  const AdminProOverview({
    this.account,
    this.payments = const [],
    this.businesses = const [],
  });
}

/// A promo as its business sees it.
class OwnPromo {
  final String id, title;
  final String? body;
  final double radiusKm;
  final DateTime endsAt;
  const OwnPromo({
    required this.id,
    required this.title,
    required this.radiusKm,
    required this.endsAt,
    this.body,
  });
  factory OwnPromo.fromRow(Map<String, dynamic> r) => OwnPromo(
    id: '${r['id']}',
    title: '${r['title']}',
    body: r['body'] as String?,
    radiusKm: (r['radius_km'] as num).toDouble(),
    endsAt: DateTime.parse('${r['ends_at']}'),
  );
}

abstract class SubscriptionBackend {
  Future<PlanOverview> mine();
  Future<void> createBill(String merchantId, int months);
  Future<void> reportTransfer(String billId, String senderName);
  Future<void> cancelBill(String billId);

  /// Promos of my business that are still running.
  Future<List<OwnPromo>> promos(String merchantId);
  Future<void> createPromo(
    String merchantId, {
    required String title,
    required String body,
    required double radiusKm,
    required int days,
  });
  Future<void> endPromo(String promoId);

  /// Null for everyone who is not an administrator.
  Future<AdminProOverview?> adminOverview();
  Future<void> adminSetAccount(BankAccount account);
  Future<void> adminReview(String billId, bool received, {String? note});
}

class SupabaseSubscriptions implements SubscriptionBackend {
  final SupabaseClient db;
  SupabaseSubscriptions(this.db);

  static List<T> _list<T>(Object? rows, T Function(Map<String, dynamic>) f) => [
    for (final r in rows as List) f(Map<String, dynamic>.from(r as Map)),
  ];

  @override
  Future<PlanOverview> mine() async {
    final j = await db.rpc('my_merchant_plans') as Map;
    return PlanOverview(
      priceIdr: (j['price_idr'] as num).toInt(),
      trialMonths: (j['trial_months'] as num).toInt(),
      account: BankAccount.fromJson(j['account']),
      businesses: _list(j['businesses'], BusinessPlan.fromJson),
    );
  }

  @override
  Future<void> createBill(String merchantId, int months) => db.rpc(
    'create_pro_payment',
    params: {'merchant': merchantId, 'months': months},
  );

  @override
  Future<void> reportTransfer(String billId, String senderName) => db.rpc(
    'report_pro_payment',
    params: {'payment': billId, 'sender_name': senderName},
  );

  @override
  Future<void> cancelBill(String billId) =>
      db.rpc('cancel_pro_payment', params: {'payment': billId});

  @override
  Future<List<OwnPromo>> promos(String merchantId) async => _list(
    await db
        .from('merchant_promos')
        .select('id,title,body,radius_km,ends_at')
        .eq('merchant_id', merchantId)
        .eq('active', true)
        .gt('ends_at', DateTime.now().toUtc().toIso8601String())
        .order('ends_at'),
    OwnPromo.fromRow,
  );

  @override
  Future<void> createPromo(
    String merchantId, {
    required String title,
    required String body,
    required double radiusKm,
    required int days,
  }) => db.rpc(
    'create_promo',
    params: {
      'merchant': merchantId,
      'title': title,
      'body': body,
      'radius_km': radiusKm,
      'days': days,
    },
  );

  @override
  Future<void> endPromo(String promoId) =>
      db.rpc('end_promo', params: {'promo': promoId});

  @override
  Future<AdminProOverview?> adminOverview() async {
    if (await db.rpc('am_i_admin') != true) return null;
    final j = await db.rpc('admin_pro_overview') as Map;
    return AdminProOverview(
      account: BankAccount.fromJson(j['account']),
      payments: _list(j['payments'], AdminProPayment.fromJson),
      businesses: _list(j['businesses'], BusinessPlan.fromJson),
    );
  }

  @override
  Future<void> adminSetAccount(BankAccount a) => db.rpc(
    'admin_set_pro_account',
    params: {
      'bank_name': a.bankName,
      'account_number': a.accountNumber,
      'holder_name': a.holderName,
    },
  );

  @override
  Future<void> adminReview(String billId, bool received, {String? note}) =>
      db.rpc(
        'admin_review_pro_payment',
        params: {'payment': billId, 'received': received, 'note': note},
      );
}
