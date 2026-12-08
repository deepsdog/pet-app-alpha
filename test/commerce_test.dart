import 'package:flutter_test/flutter_test.dart';
import 'package:petaround/config/legal.dart';
import 'package:petaround/services/commerce.dart';
import 'package:petaround/services/payments.dart';

void main() {
  test('rupiah formatting', () {
    expect(rupiah(150000), 'Rp150.000');
    expect(rupiah(1000), 'Rp1.000');
    expect(rupiah(999), 'Rp999');
    expect(rupiah(100000000), 'Rp100.000.000');
  });

  test('online payment is disabled and refuses checkout', () async {
    const gw = PaymentsNotEnabled();
    expect(gw.enabled, isFalse);
    await expectLater(gw.checkoutUrl('b1'), throwsUnsupportedError);
  });

  test('policy links are unset until LEGAL_BASE_URL is configured', () {
    expect(legalDocuments.length, 6);
    expect(legalUrl('privacy'), isNull);
  });
}
