import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/services/commerce.dart';

MerchantApplicationForm form({
  String name = 'Groom Ceria',
  List<String> cats = const ['grooming'],
  String phone = '+62 812-3456-7890',
  String? email,
}) => MerchantApplicationForm(
  businessName: name,
  categories: cats,
  contactName: 'Budi',
  phone: phone,
  city: 'Jakarta Selatan',
  area: 'Cilandak',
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
}
