import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/services/commerce.dart';

MerchantApplicationForm form({
  String name = 'Groom Ceria',
  List<String> cats = const ['grooming'],
  String phone = '+62 812-3456-7890',
  String? email,
  String? type = 'individual',
}) => MerchantApplicationForm(
  businessName: name,
  categories: cats,
  contactName: 'Budi',
  phone: phone,
  city: 'Jakarta Selatan',
  area: 'Cilandak',
  applicantType: type,
  email: email,
);

void main() {
  test('valid form passes', () => expect(form().validate(), isNull));
  test('required fields and formats', () {
    expect(form(name: ' ').validate(), 'Isi nama usaha.');
    expect(form(cats: const []).validate(), 'Pilih minimal satu kategori.');
    expect(form(phone: '123').validate(), contains('tidak valid'));
    expect(form(email: 'x@y').validate(), 'Alamat email tidak valid.');
    expect(form(email: '').validate(), isNull);
    expect(form(type: null).validate(), contains('jenis pendaftar'));
    expect(form(type: 'robot').validate(), contains('jenis pendaftar'));
  });
  test('categories match the database list', () {
    expect(merchantApplicationCategories.map((c) => c.key), [
      'vet',
      'grooming',
      'pet_shop',
      'hotel',
      'sitter',
      'trainer',
      'cafe',
      'transport',
      'other',
    ]);
    expect(merchantCategoryTitle('vet'), 'Dokter hewan & klinik');
    expect(merchantCategoryTitle('unknown'), 'unknown');
  });
  test('own application row parsing', () {
    final a = OwnApplication.fromRow({
      'id': 'x',
      'business_name': 'B',
      'categories': ['vet', 'hotel'],
      'city': 'C',
      'area': 'A',
      'status': 'new',
      'created_at': '2026-12-10T01:00:00Z',
    });
    expect(a.categories, ['vet', 'hotel']);
    expect(applicationStatusLabels[a.status], isNotNull);
  });
  test('document checks', () {
    Uint8List pdf(int n) =>
        Uint8List.fromList([0x25, 0x50, 0x44, 0x46, ...List.filled(n, 0)]);
    expect(PickedDocument(pdf(10), 'a.pdf', 'pdf').validate(), isNull);
    expect(
      PickedDocument(pdf(10), 'a.pdf', 'pdf').contentType,
      'application/pdf',
    );
    expect(
      PickedDocument(
        Uint8List.fromList([1, 2, 3, 4, 5]),
        'a.pdf',
        'pdf',
      ).validate(),
      'File PDF tidak valid.',
    );
    expect(
      PickedDocument(pdf(maxDocumentBytes), 'a.pdf', 'pdf').validate(),
      'Ukuran dokumen maksimal 5 MB.',
    );
    expect(
      PickedDocument(Uint8List(3), 'a.gif', 'gif').validate(),
      contains('JPG, PNG, atau PDF'),
    );
    expect(
      PickedDocument(Uint8List(0), 'a.jpg', 'jpg').validate(),
      'File dokumen kosong.',
    );
  });
}
