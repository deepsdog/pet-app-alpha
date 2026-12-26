import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Online payments (migration 025, DOKU Checkout). The app never sends a
/// price or a "paid" status: it asks the server for a checkout page and the
/// server marks the order paid after DOKU confirms it. See docs/PAYMENTS.md.
class PaymentOptions {
  final bool enabled;

  /// Test money; the server shows this to administrators only.
  final bool sandbox;
  final int listingPriceIdr, listingDays;
  final Set<String> payableBookings;
  final List<String> pendingOrders;
  const PaymentOptions({
    this.enabled = false,
    this.sandbox = false,
    this.listingPriceIdr = 0,
    this.listingDays = 0,
    this.payableBookings = const {},
    this.pendingOrders = const [],
  });
  factory PaymentOptions.fromJson(Map<String, dynamic> j) => PaymentOptions(
    enabled: j['enabled'] == true,
    sandbox: j['sandbox'] == true,
    listingPriceIdr: (j['listing_price_idr'] as num?)?.toInt() ?? 0,
    listingDays: (j['listing_days'] as num?)?.toInt() ?? 0,
    payableBookings: {for (final id in j['payable_bookings'] ?? []) '$id'},
    pendingOrders: [for (final id in j['pending_orders'] ?? []) '$id'],
  );
}

/// Whether this build may sell featured listings. Web only: a paid placement
/// shown inside the same app needs App Store in-app purchase (guideline
/// 3.1.3(g)), and Google Play restricts pointing users to other payment
/// methods for in-app features. Bookings are real-world services and may be
/// paid through the gateway on every platform (3.1.3(e)).
const canSellListings = kIsWeb;

abstract class PaymentGateway {
  Future<PaymentOptions> options();

  /// [kind] is "booking" or "listing"; [target] the booking or business ID.
  Future<Uri> checkoutUrl(String kind, String target);

  /// Asks the server to check a pending order with the payment provider.
  Future<void> refresh(String orderId);
}

class SupabasePayments implements PaymentGateway {
  final SupabaseClient db;
  SupabasePayments(this.db);

  @override
  Future<PaymentOptions> options() async {
    try {
      return PaymentOptions.fromJson(
        Map<String, dynamic>.from(await db.rpc('payment_options') as Map),
      );
    } on PostgrestException catch (e) {
      // Migration 025 not run yet: payments are simply off.
      if (e.code == 'PGRST202') return const PaymentOptions();
      rethrow;
    }
  }

  @override
  Future<Uri> checkoutUrl(String kind, String target) async {
    try {
      final r = await db.functions.invoke(
        'payment-checkout',
        body: {'action': 'create', 'kind': kind, 'target': target},
      );
      return Uri.parse((r.data as Map)['url'] as String);
    } on FunctionException catch (e) {
      final details = e.details;
      throw PostgrestException(
        message: details is Map && details['error'] is String
            ? details['error'] as String
            : 'Payment page unavailable, try again later / '
                  'Halaman pembayaran tidak tersedia, coba lagi nanti',
        code: 'P0001', // shown to the user in the chosen language
      );
    }
  }

  @override
  Future<void> refresh(String orderId) => db.functions.invoke(
    'payment-checkout',
    body: {'action': 'refresh', 'order': orderId},
  );
}
