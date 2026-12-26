// Merchant application inbox for administrators (0.7.1, migration 020).
// Administrators are listed in private.admins (set in the SQL editor).
import 'package:supabase_flutter/supabase_flutter.dart';

const merchantDocsBucket = 'merchant-docs';

class AdminApplication {
  final String id, businessName, contactName, phone, city, area, status;
  final List<String> categories;
  final String? email, address, social, description, applicantType;
  final String? documentType, documentPath, adminNote;
  final DateTime createdAt;

  /// Location marked by the applicant with consent to publish; null = not yet.
  final double? listingLat, listingLng;

  /// Google Maps link from the form (030).
  final String? mapsUrl;
  final bool isListed;
  bool get canList => listingLat != null && listingLng != null;
  const AdminApplication({
    required this.id,
    required this.businessName,
    required this.contactName,
    required this.phone,
    required this.city,
    required this.area,
    required this.status,
    required this.categories,
    required this.createdAt,
    this.email,
    this.address,
    this.social,
    this.description,
    this.applicantType,
    this.documentType,
    this.documentPath,
    this.adminNote,
    this.listingLat,
    this.listingLng,
    this.isListed = false,
    this.mapsUrl,
  });
  factory AdminApplication.fromRow(Map<String, dynamic> r) => AdminApplication(
    id: '${r['id']}',
    businessName: '${r['business_name']}',
    contactName: '${r['contact_name']}',
    phone: '${r['phone']}',
    city: '${r['city']}',
    area: '${r['area']}',
    status: '${r['status']}',
    categories: [for (final c in (r['categories'] as List? ?? [])) '$c'],
    createdAt: DateTime.parse('${r['created_at']}'),
    email: r['email'] as String?,
    address: r['address'] as String?,
    social: r['social'] as String?,
    description: r['description'] as String?,
    applicantType: r['applicant_type'] as String?,
    documentType: r['document_type'] as String?,
    documentPath: r['document_path'] as String?,
    adminNote: r['admin_note'] as String?,
    listingLat: (r['listing_latitude'] as num?)?.toDouble(),
    listingLng: (r['listing_longitude'] as num?)?.toDouble(),
    isListed: r['is_listed'] == true,
    mapsUrl: r['maps_url'] as String?,
  );
}

/// WhatsApp link for an Indonesian phone number such as 0812-3456-7890.
Uri whatsAppUri(String phone, [String? text]) {
  var digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.startsWith('0')) digits = '62${digits.substring(1)}';
  return text == null
      ? Uri.https('wa.me', '/$digits')
      : Uri.https('wa.me', '/$digits', {'text': text});
}

abstract class MerchantInboxBackend {
  Future<bool> isAdmin();
  Future<int> newCount();
  Future<List<AdminApplication>> applications({String? status});
  Future<void> setStatus(String id, String status, {String? note});
  Future<String> documentUrl(String path);
}

class SupabaseMerchantInbox implements MerchantInboxBackend {
  final SupabaseClient db;
  SupabaseMerchantInbox(this.db);

  @override
  Future<bool> isAdmin() async => await db.rpc('am_i_admin') == true;

  @override
  Future<int> newCount() async =>
      (await db.rpc('admin_new_merchant_applications_count') as num).toInt();

  @override
  Future<List<AdminApplication>> applications({String? status}) async {
    final rows = await db.rpc(
      'admin_merchant_applications',
      params: {'status_filter': status},
    ) as List;
    return rows
        .map(
          (r) => AdminApplication.fromRow(Map<String, dynamic>.from(r as Map)),
        )
        .toList();
  }

  @override
  Future<void> setStatus(String id, String status, {String? note}) => db.rpc(
    'admin_update_merchant_application',
    params: {'application': id, 'new_status': status, 'note': note},
  );

  @override
  Future<String> documentUrl(String path) =>
      db.storage.from(merchantDocsBucket).createSignedUrl(path, 600);
}
