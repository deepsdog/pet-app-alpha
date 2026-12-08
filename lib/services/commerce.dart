// Data classes for merchants, promos and bookings (0.4.1).

const merchantCategories = {
  'vet': 'Dokter hewan / Vet',
  'grooming': 'Grooming',
  'pet_shop': 'Pet shop',
  'cafe': 'Kafe ramah hewan / Pet-friendly cafe',
  'hotel': 'Pet hotel',
  'trainer': 'Pelatih / Trainer',
  'other': 'Lainnya / Other',
};

class Merchant {
  final String id, name, category;
  final String? description, phone, website, addressText, city;
  final double distanceKm;
  final bool isFeatured;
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
  const Booking({
    required this.id,
    required this.merchantId,
    required this.service,
    required this.status,
    required this.paymentStatus,
    required this.slotAt,
    required this.mine,
    this.priceIdr,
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
  );
}

const bookingStatusLabels = {
  'requested': 'Menunggu konfirmasi / Requested',
  'confirmed': 'Dikonfirmasi / Confirmed',
  'declined': 'Ditolak / Declined',
  'cancelled': 'Dibatalkan / Cancelled',
  'completed': 'Selesai / Completed',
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
