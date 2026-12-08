/// Payment gateway boundary. Online payment is NOT enabled in this version:
/// no Midtrans/Xendit integration and no keys. A future implementation will
/// create the payment on the server (Edge Function) and return a checkout
/// URL; the booking's payment status is only ever changed by the verified
/// server webhook (supabase/functions/payment-webhook).
abstract class PaymentGateway {
  bool get enabled;
  Future<Uri> checkoutUrl(String bookingId);
}

class PaymentsNotEnabled implements PaymentGateway {
  const PaymentsNotEnabled();
  @override
  bool get enabled => false;
  @override
  Future<Uri> checkoutUrl(String bookingId) => Future.error(
    UnsupportedError(
      'Pembayaran online belum aktif / Online payment not yet available',
    ),
  );
}
