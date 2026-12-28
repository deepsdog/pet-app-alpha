import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/language.dart';
import 'commerce.dart' show rupiah;
import 'kata_kasar.dart';

/// Discounts that verified businesses give to Premium users (migration 037).
/// The business bears the discount and is paid directly by its customer.

/// Version of the member discount terms in legal/merchant.md that an owner
/// accepts with each offer; stored as evidence. Change it when they change.
const memberDiscountTermsVersion = 'member-discount-2026-12-27';

const memberOfferMonthChoices = [1, 3, 6, 12];

/// How often one member may use an offer. Keys match the database check.
Map<String, String> get memberOfferUsageLabels => {
  'once': tr('Satu kali per anggota'),
  'monthly': tr('Satu kali per bulan'),
  'unlimited': tr('Setiap kunjungan'),
};

class MemberOffer {
  final String id;

  /// percent or amount.
  final String kind;
  final int value;
  final String appliesTo, usage;
  final String? terms;
  final int? minSpendIdr;
  final DateTime endsAt;

  /// Lists for members and administrators.
  final String? merchantName, category, city, address, phone;
  final double? distanceKm;

  /// This member has used it up (for now, when it is monthly).
  final bool used;

  /// Business and administrator only.
  final int usedCount;

  /// Why Kumpaw stopped it.
  final String? stopNote;
  const MemberOffer({
    required this.id,
    required this.kind,
    required this.value,
    required this.appliesTo,
    required this.usage,
    required this.endsAt,
    this.terms,
    this.minSpendIdr,
    this.merchantName,
    this.category,
    this.city,
    this.address,
    this.phone,
    this.distanceKm,
    this.used = false,
    this.usedCount = 0,
    this.stopNote,
  });

  String get title => kind == 'percent'
      ? tr('Diskon {0}%', [value])
      : tr('Potongan {0}', [rupiah(value)]);

  factory MemberOffer.fromJson(Map<String, dynamic> j) => MemberOffer(
    id: '${j['id']}',
    kind: '${j['kind']}',
    value: (j['value'] as num).toInt(),
    appliesTo: '${j['applies_to']}',
    usage: '${j['usage']}',
    endsAt: DateTime.parse('${j['ends_at']}'),
    terms: j['terms'] as String?,
    minSpendIdr: (j['min_spend_idr'] as num?)?.toInt(),
    merchantName: j['merchant_name'] as String?,
    category: j['category'] as String?,
    city: j['city'] as String?,
    address: j['address'] as String?,
    phone: j['phone'] as String?,
    distanceKm: (j['distance_km'] as num?)?.toDouble(),
    used: j['used'] == true,
    usedCount: (j['used_count'] as num?)?.toInt() ?? 0,
    stopNote: j['stop_note'] as String?,
  );
}

class MemberOffers {
  final bool premium;

  /// Running offers; the offers themselves are for Premium users only.
  final int count;
  final List<MemberOffer> offers;
  const MemberOffers({
    this.premium = false,
    this.count = 0,
    this.offers = const [],
  });
}

class MemberCode {
  final String code;
  final DateTime expiresAt;
  const MemberCode(this.code, this.expiresAt);
}

class BusinessOffers {
  final String merchantId, name;
  final List<MemberOffer> offers;
  const BusinessOffers(this.merchantId, this.name, [this.offers = const []]);
}

/// Answer to a code check: ok, used, expired or unknown.
class CodeCheck {
  final String result;
  final DateTime? usedAt;
  final MemberOffer? offer;
  const CodeCheck(this.result, {this.usedAt, this.offer});
}

class NewMemberOffer {
  final String kind, appliesTo, terms, usage;
  final int? value, minSpendIdr;
  final int months;
  const NewMemberOffer({
    required this.kind,
    required this.value,
    required this.appliesTo,
    required this.usage,
    required this.months,
    this.terms = '',
    this.minSpendIdr,
  });

  /// Error text, or null when it can be sent. Mirrors the server.
  String? validate() {
    final v = value ?? 0;
    if (kind == 'percent' && (v < 5 || v > 100)) {
      return tr('Diskon harus antara 5 dan 100 persen.');
    }
    if (kind == 'amount' && (v < 1000 || v > 100000000)) {
      return tr('Potongan minimal Rp1.000.');
    }
    if (appliesTo.trim().length < 3) {
      return tr('Isi diskon ini berlaku untuk apa.');
    }
    final m = minSpendIdr;
    if (m != null && (m < 1000 || m > 100000000)) {
      return tr('Minimal belanja harus Rp1.000 atau lebih.');
    }
    if (m != null && kind == 'amount' && m < v) {
      return tr('Minimal belanja tidak boleh lebih kecil dari potongannya.');
    }
    return null;
  }
}

abstract class MemberDiscountBackend {
  Future<MemberOffers> forMe();
  Future<MemberCode> code(String offerId);

  /// My verified businesses with their running offers.
  Future<List<BusinessOffers>> mine();
  Future<void> create(String merchantId, NewMemberOffer offer);
  Future<void> stop(String offerId);

  /// Checks the code a member shows and uses it up.
  Future<CodeCheck> redeem(String merchantId, String code);

  /// Null for everyone who is not an administrator.
  Future<List<MemberOffer>?> adminOffers();
  Future<void> adminStop(String offerId, String note);
}

class SupabaseMemberDiscounts implements MemberDiscountBackend {
  final SupabaseClient db;
  SupabaseMemberDiscounts(this.db);

  static List<MemberOffer> _offers(Object? rows) => [
    for (final r in rows as List)
      MemberOffer.fromJson(Map<String, dynamic>.from(r as Map)),
  ];

  @override
  Future<MemberOffers> forMe() async {
    final j = await db.rpc('member_offers') as Map;
    return MemberOffers(
      premium: j['premium'] == true,
      count: (j['count'] as num).toInt(),
      offers: _offers(j['offers']),
    );
  }

  @override
  Future<MemberCode> code(String offerId) async {
    final j =
        await db.rpc('member_offer_code', params: {'offer': offerId}) as Map;
    return MemberCode('${j['code']}', DateTime.parse('${j['expires_at']}'));
  }

  @override
  Future<List<BusinessOffers>> mine() async => [
    for (final r in await db.rpc('my_member_offers') as List)
      BusinessOffers(
        '${(r as Map)['merchant_id']}',
        '${r['name']}',
        _offers(r['offers']),
      ),
  ];

  @override
  Future<void> create(String merchantId, NewMemberOffer o) {
    tolakKataKasar(nama: [o.appliesTo], teks: [o.terms]);
    return db.rpc(
      'create_member_offer',
      params: {
        'merchant': merchantId,
        'kind': o.kind,
        'value': o.value,
        'applies_to': o.appliesTo,
        'terms': o.terms,
        'min_spend_idr': o.minSpendIdr,
        'usage': o.usage,
        'months': o.months,
        'terms_version': memberDiscountTermsVersion,
      },
    );
  }

  @override
  Future<void> stop(String offerId) =>
      db.rpc('stop_member_offer', params: {'offer': offerId});

  @override
  Future<CodeCheck> redeem(String merchantId, String code) async {
    final j = await db.rpc(
      'redeem_member_code',
      params: {'merchant': merchantId, 'code': code},
    ) as Map;
    return CodeCheck(
      '${j['result']}',
      usedAt: j['used_at'] == null ? null : DateTime.parse('${j['used_at']}'),
      offer: j['offer'] == null
          ? null
          : MemberOffer.fromJson(Map<String, dynamic>.from(j['offer'] as Map)),
    );
  }

  @override
  Future<List<MemberOffer>?> adminOffers() async {
    if (await db.rpc('am_i_admin') != true) return null;
    return _offers(await db.rpc('admin_member_offers'));
  }

  @override
  Future<void> adminStop(String offerId, String note) => db.rpc(
    'admin_stop_member_offer',
    params: {'offer': offerId, 'note': note},
  );
}
