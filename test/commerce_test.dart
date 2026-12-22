import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/config/legal.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/payments.dart';

void main() {
  test('rupiah formatting', () {
    expect(rupiah(150000), 'Rp150.000');
    expect(rupiah(1000), 'Rp1.000');
    expect(rupiah(999), 'Rp999');
    expect(rupiah(100000000), 'Rp100.000.000');
  });

  test('payment options are off unless the server enables them', () {
    expect(PaymentOptions.fromJson({'enabled': false}).enabled, isFalse);
    final o = PaymentOptions.fromJson({
      'enabled': true,
      'listing_price_idr': 199000,
      'payable_bookings': ['b1'],
    });
    expect(o.payableBookings, {'b1'});
    expect(o.listingPriceIdr, 199000);
    expect(o.sandbox, isFalse);
  });

  test('policies have bundled files and public web addresses', () {
    expect(legalDocuments.length, 7);
    expect(legalAsset('delete-account'), 'assets/legal/delete-account.md');
    expect(
      legalUrl('privacy').toString(),
      'https://deepsdog.github.io/pet-app-alpha/legal/privacy.html',
    );
    expect(legalAsset('terms'), 'assets/legal/terms.md');
    expect(legalTitle('community'), 'Pedoman Komunitas');
  });
}
