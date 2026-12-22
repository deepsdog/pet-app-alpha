import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/screens/services_screens.dart';
import 'package:kumpaw/services/commerce.dart';
import 'package:kumpaw/services/payments.dart';

import 'connected_test.dart' show FakeBackend, fakeGps;

class FakePayments implements PaymentGateway {
  PaymentOptions current;
  final calls = <String>[];
  Object? failure;
  FakePayments(this.current);
  @override
  Future<PaymentOptions> options() async => current;
  @override
  Future<Uri> checkoutUrl(String kind, String target) async {
    calls.add('$kind:$target');
    if (failure != null) throw failure!;
    return Uri.parse('https://sandbox.doku.com/$target');
  }

  @override
  Future<void> refresh(String orderId) async {
    calls.add('refresh:$orderId');
    current = const PaymentOptions(enabled: true);
  }
}

Booking booking(String id, String paymentStatus) => Booking(
  id: id,
  merchantId: 'm9',
  service: 'Vaksin $id',
  status: 'confirmed',
  paymentStatus: paymentStatus,
  slotAt: DateTime(2026, 12, 30, 10),
  priceIdr: 150000,
  mine: true,
);

Future<List<Uri>> pump(
  WidgetTester tester,
  FakePayments? payments, {
  bool sellListings = false,
}) async {
  tester.view.physicalSize = const Size(1200, 6000);
  addTearDown(tester.view.resetPhysicalSize);
  final opened = <Uri>[];
  final api = FakeBackend()
    ..payments = payments
    ..ownMerchants = const [
      OwnMerchant('m1', 'Klinik Saya', 'verified'),
      OwnMerchant('m2', 'Klinik Baru', 'pending'),
    ]
    ..bookingList = [booking('b1', 'unpaid'), booking('b2', 'paid')];
  await tester.pumpWidget(
    MaterialApp(
      home: ServicesTab(
        backend: api,
        locator: fakeGps,
        merchantsLive: true,
        sellListings: sellListings,
        openCheckout: (u) async {
          opened.add(u);
          return true;
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return opened;
}

const on = PaymentOptions(
  enabled: true,
  listingPriceIdr: 199000,
  listingDays: 30,
  payableBookings: {'b1'},
);

void main() {
  testWidgets('payments off: no pay buttons', (tester) async {
    for (final p in [null, FakePayments(const PaymentOptions())]) {
      await pump(tester, p, sellListings: true);
      expect(find.byKey(const ValueKey('pay-b1')), findsNothing);
      expect(find.byKey(const ValueKey('feature-m1')), findsNothing);
      expect(find.textContaining('Bayar langsung ke bisnis'), findsOneWidget);
      expect(find.textContaining('belum aktif'), findsOneWidget);
    }
  });

  testWidgets('payable booking opens the checkout page', (tester) async {
    final p = FakePayments(on);
    final opened = await pump(tester, p);
    expect(find.byKey(const ValueKey('pay-b2')), findsNothing);
    expect(find.textContaining('Lunas'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pay-b1')));
    await tester.pumpAndSettle();
    expect(p.calls, ['booking:b1']);
    expect(opened.single.host, 'sandbox.doku.com');
  });

  testWidgets('featured listing is sold on the web build only', (tester) async {
    await pump(tester, FakePayments(on));
    expect(find.byKey(const ValueKey('feature-m1')), findsNothing);
    expect(find.textContaining('199.000'), findsNothing);
    final p = FakePayments(on);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, p, sellListings: true);
    expect(find.byKey(const ValueKey('feature-m2')), findsNothing);
    await tester.tap(find.text('Tampil utama 30 hari: Rp199.000'));
    await tester.pumpAndSettle();
    expect(p.calls, ['listing:m1']);
  });

  testWidgets('open payments are re-checked when the tab loads', (
    tester,
  ) async {
    final p = FakePayments(
      const PaymentOptions(enabled: true, pendingOrders: ['o1']),
    );
    await pump(tester, p);
    expect(p.calls, ['refresh:o1']);
  });
}
