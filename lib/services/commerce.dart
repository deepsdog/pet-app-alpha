import 'dart:typed_data';

import '../l10n/language.dart';
import 'maps_link.dart';

// Data classes for merchants, promos and bookings (0.4.1).

Map<String, String> get merchantCategories => {
  'vet': tr('Dokter hewan'),
  'grooming': 'Grooming',
  'pet_shop': 'Pet shop',
  'cafe': tr('Kafe ramah hewan'),
  'hotel': 'Pet hotel',
  'trainer': tr('Pelatih'),
  'other': tr('Lainnya'),
};

class Merchant {
  final String id, name, category;
  final String? description, phone, website, addressText, city;
  final double distanceKm;
  final bool isFeatured;

  /// Map position (map_merchants only); null in list-only results.
  final double? latitude, longitude;

  /// Example business (migration 012), shown with a "Contoh" badge.
  final bool isDemo;
  const Merchant({
    required this.id,
    required this.name,
    required this.category,
    this.description,
    this.phone,
    this.website,
    this.addressText,
    this.city,
    this.distanceKm = 0,
    this.isFeatured = false,
    this.latitude,
    this.longitude,
    this.isDemo = false,
  });
  factory Merchant.fromRow(Map<String, dynamic> r) => Merchant(
    id: '${r['id']}',
    name: '${r['name']}',
    category: '${r['category']}',
    description: r['description'] as String?,
    phone: r['phone'] as String?,
    website: r['website'] as String?,
    addressText: r['address_text'] as String?,
    city: r['city'] as String?,
    distanceKm: (r['distance_km'] as num?)?.toDouble() ?? 0,
    isFeatured: r['is_featured'] == true,
    latitude: (r['latitude'] as num?)?.toDouble(),
    longitude: (r['longitude'] as num?)?.toDouble(),
    isDemo: r['is_demo'] == true,
  );
}

class OwnMerchant {
  final String id, name, verificationStatus;
  const OwnMerchant(this.id, this.name, this.verificationStatus);
  factory OwnMerchant.fromRow(Map<String, dynamic> r) =>
      OwnMerchant('${r['id']}', '${r['name']}', '${r['verification_status']}');
}

class Promo {
  final String id, merchantName, title;
  final String? body;
  final double distanceKm;
  const Promo({
    required this.id,
    required this.merchantName,
    required this.title,
    this.body,
    this.distanceKm = 0,
  });
  factory Promo.fromRow(Map<String, dynamic> r) => Promo(
    id: '${r['promo_id']}',
    merchantName: '${r['merchant_name']}',
    title: '${r['title']}',
    body: r['body'] as String?,
    distanceKm: (r['distance_km'] as num?)?.toDouble() ?? 0,
  );
}

class Booking {
  final String id, merchantId, service, status, paymentStatus;
  final DateTime slotAt;
  final int? priceIdr;
  final bool mine; // true = I am the customer; false = booking for my business
  final String? merchantName, customerName, note;
  const Booking({
    required this.id,
    required this.merchantId,
    required this.service,
    required this.status,
    required this.paymentStatus,
    required this.slotAt,
    required this.mine,
    this.priceIdr,
    this.merchantName,
    this.customerName,
    this.note,
  });
  factory Booking.fromRow(Map<String, dynamic> r, String me) => Booking(
    id: '${r['id']}',
    merchantId: '${r['merchant_id']}',
    service: '${r['service']}',
    status: '${r['status']}',
    paymentStatus: '${r['payment_status']}',
    slotAt: DateTime.parse('${r['slot_at']}'),
    priceIdr: (r['price_idr'] as num?)?.toInt(),
    mine: r['user_id'] == me,
    merchantName: r['merchant_name'] as String?,
    customerName: r['customer_name'] as String?,
    note: r['note'] as String?,
  );
}

Map<String, String> get bookingStatusLabels => {
  'requested': tr('Menunggu konfirmasi'),
  'confirmed': tr('Dikonfirmasi'),
  'declined': tr('Ditolak'),
  'cancelled': tr('Dibatalkan'),
  'completed': tr('Selesai'),
};

/// Formats rupiah with dot thousands separators, e.g. Rp150.000.
String rupiah(int value) {
  final s = value.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return 'Rp$b';
}

// ---------------------------------------------------------------------------
// 0.5.2: merchant directory "coming soon" + pre-registration form.
// ---------------------------------------------------------------------------

/// Whether the full directory (radius search, booking, promos) is open. Until
/// then the Layanan tab lists verified merchants by category (call, route)
/// and offers the registration form for businesses. Build with
/// --dart-define=MERCHANTS_LIVE=true to open it.
const merchantsLiveDefault = bool.fromEnvironment('MERCHANTS_LIVE');

/// Business categories shown as "coming soon" and offered on the form.
/// Keys must match the check constraint in 009_merchant_applications.sql.
class MerchantCategoryInfo {
  final String key, title, subtitle;
  const MerchantCategoryInfo(this.key, this.title, this.subtitle);
}

List<MerchantCategoryInfo> get merchantApplicationCategories => [
  MerchantCategoryInfo(
    'vet',
    tr('Dokter hewan & klinik'),
    tr('Periksa, vaksin, dan perawatan medis'),
  ),
  MerchantCategoryInfo(
    'grooming',
    'Grooming',
    tr('Mandi, potong bulu, dan perawatan'),
  ),
  MerchantCategoryInfo(
    'pet_shop',
    'Pet shop',
    tr('Makanan, aksesori, dan perlengkapan'),
  ),
  MerchantCategoryInfo(
    'hotel',
    tr('Pet hotel & penitipan'),
    tr('Titip hewan saat Anda bepergian'),
  ),
  MerchantCategoryInfo(
    'sitter',
    'Pet sitter & dog walker',
    tr('Jaga dan ajak jalan hewan di rumah'),
  ),
  MerchantCategoryInfo(
    'trainer',
    tr('Pelatihan'),
    tr('Kelas kepatuhan dan perilaku'),
  ),
  MerchantCategoryInfo(
    'cafe',
    tr('Kafe ramah hewan'),
    tr('Tempat nongkrong bersama hewan'),
  ),
  MerchantCategoryInfo(
    'transport',
    tr('Pet taxi & transportasi'),
    tr('Antar jemput hewan'),
  ),
  MerchantCategoryInfo(
    'other',
    tr('Layanan lainnya'),
    tr('Foto hewan, asuransi, dan lainnya'),
  ),
];

String merchantCategoryTitle(String key) => merchantApplicationCategories
    .firstWhere(
      (c) => c.key == key,
      orElse: () => MerchantCategoryInfo(key, key, ''),
    )
    .title;

/// Version of the consent text on the form; stored with each application
/// (evidence of consent, UU PDP Pasal 22-24). Change it when the text changes.
const merchantFormConsentVersion = 'merchant-form-2026-12-26';

/// Version of the consent to show the business publicly
/// (MerchantListingScreen). Change it when that text changes.
const merchantListingConsentVersion = 'merchant-listing-2026-12-22';

/// Applicant types and the identity document each must upload.
Map<String, ({String label, String document})> get applicantTypes => {
  'individual': (label: tr('Perorangan'), document: tr('KTP pemilik usaha')),
  'company': (label: tr('Badan usaha (PT/CV)'), document: tr('Akta pendirian')),
};

/// Maximum identity document size (matches the merchant-docs bucket).
const maxDocumentBytes = 5 * 1024 * 1024;

/// A KTP photo or akta file chosen on the device, ready to upload.
class PickedDocument {
  final Uint8List bytes;
  final String name;
  final String extension; // jpg, png or pdf
  const PickedDocument(this.bytes, this.name, this.extension);

  String get contentType => switch (extension) {
    'pdf' => 'application/pdf',
    'png' => 'image/png',
    _ => 'image/jpeg',
  };

  /// Indonesian error, or null when the file can be uploaded.
  String? validate() {
    if (!const ['jpg', 'png', 'pdf'].contains(extension)) {
      return tr('Format dokumen harus JPG, PNG, atau PDF.');
    }
    if (bytes.isEmpty) return tr('File dokumen kosong.');
    if (bytes.length > maxDocumentBytes) {
      return tr('Ukuran dokumen maksimal 5 MB.');
    }
    if (extension == 'pdf' &&
        !(bytes.length > 4 &&
            bytes[0] == 0x25 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x44 &&
            bytes[3] == 0x46)) {
      return tr('File PDF tidak valid.');
    }
    return null;
  }
}

/// Data entered on the merchant pre-registration form.
class MerchantApplicationForm {
  final String businessName, contactName, phone, city, area;
  final String? applicantType; // 'individual' or 'company'
  final List<String> categories;
  final String? email, address, social, description;

  /// Text pasted in "Link Google Maps" (optional).
  final String? maps;
  MapsLink? get mapsLink => MapsLink.tryParse(maps ?? '');
  const MerchantApplicationForm({
    required this.businessName,
    required this.categories,
    required this.contactName,
    required this.phone,
    required this.city,
    required this.area,
    this.applicantType,
    this.email,
    this.address,
    this.social,
    this.description,
    this.maps,
  });

  /// Returns an Indonesian error message, or null when the form is valid.
  /// Mirrors the database checks so users see mistakes before sending.
  String? validate() {
    if (businessName.trim().length < 2) return tr('Isi nama usaha.');
    if (categories.isEmpty) return tr('Pilih minimal satu kategori.');
    if (contactName.trim().length < 2) return tr('Isi nama penanggung jawab.');
    if (!RegExp(r'^\+?[0-9 ()-]{8,20}$').hasMatch(phone.trim())) {
      return tr('Nomor WhatsApp/telepon tidak valid (contoh: 0812 3456 7890).');
    }
    final e = email?.trim() ?? '';
    if (e.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) {
      return tr('Alamat email tidak valid.');
    }
    if (city.trim().length < 2) return tr('Isi kota/kabupaten.');
    if (area.trim().length < 2) return tr('Isi kecamatan/area layanan.');
    if ((maps?.trim() ?? '').isNotEmpty && mapsLink == null) {
      return tr(
        'Link Google Maps tidak dikenali. Di Google Maps, buka lokasi usaha, tekan Bagikan, lalu Salin link.',
      );
    }
    if (!applicantTypes.containsKey(applicantType)) {
      return tr('Pilih jenis pendaftar: perorangan atau badan usaha.');
    }
    return null;
  }
}

/// An application as the applicant sees it (no contact data, no admin notes).
class OwnApplication {
  final String id, businessName, city, area, status;
  final List<String> categories;
  final DateTime createdAt;

  /// Location marked and consent given to show the business (024).
  final bool listingConsented;

  /// Google Maps link from the form (030).
  final String? mapsUrl;
  const OwnApplication({
    required this.id,
    required this.businessName,
    required this.categories,
    required this.city,
    required this.area,
    required this.status,
    required this.createdAt,
    this.listingConsented = false,
    this.mapsUrl,
  });

  /// Status line the applicant sees.
  String get statusLabel => switch ((status, listingConsented)) {
    ('approved', true) => tr('Disetujui dan tampil di peta Kumpaw'),
    ('approved', false) => tr(
      'Disetujui. Tekan "Tampilkan di peta" agar usaha Anda muncul.',
    ),
    _ => applicationStatusLabels[status] ?? status,
  };
  factory OwnApplication.fromRow(Map<String, dynamic> r) => OwnApplication(
    id: '${r['id']}',
    businessName: '${r['business_name']}',
    categories: [for (final c in (r['categories'] as List? ?? [])) '$c'],
    city: '${r['city']}',
    area: '${r['area']}',
    status: '${r['status']}',
    createdAt: DateTime.parse('${r['created_at']}'),
    listingConsented: r['listing_consented_at'] != null,
    mapsUrl: r['maps_url'] as String?,
  );
}

Map<String, String> get applicationStatusLabels => {
  'new': tr('Terkirim, menunggu dihubungi tim Kumpaw'),
  'contacted': tr('Sudah dihubungi tim Kumpaw'),
  'approved': tr('Disetujui'),
  'rejected': tr('Belum dapat diterima'),
};

/// Merchant categories that can appear on the map (public.merchants).
const mapMerchantCategories = [
  'vet',
  'grooming',
  'pet_shop',
  'hotel',
  'trainer',
  'cafe',
  'other',
];

/// Short chip labels for the map filter.
Map<String, String> get mapCategoryLabels => {
  'vet': tr('Dokter hewan'),
  'grooming': 'Grooming',
  'pet_shop': 'Pet shop',
  'hotel': 'Pet hotel',
  'trainer': tr('Pelatihan'),
  'cafe': tr('Kafe'),
  'other': tr('Lainnya'),
};

const _categoryKeywords = {
  'vet': ['dokter', 'vet', 'klinik', 'drh', 'rumah sakit hewan', 'vaksin'],
  'grooming': ['groom', 'salon', 'mandi', 'potong bulu', 'cukur'],
  'pet_shop': ['pet shop', 'petshop', 'toko', 'makanan', 'pakan', 'aksesori'],
  'hotel': ['hotel', 'penitipan', 'titip', 'boarding'],
  'trainer': ['latih', 'trainer', 'training', 'kelas'],
  'cafe': ['kafe', 'cafe', 'kopi', 'coffee', 'resto'],
};

/// Maps a free-text map search such as "dokter hewan" to a merchant
/// category, or null when the text is a name to search for instead.
String? mapCategoryForQuery(String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return null;
  for (final e in _categoryKeywords.entries) {
    if (e.value.any(q.contains)) return e.key;
  }
  return null;
}
