import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../l10n/language.dart';
import 'commerce.dart' show rupiah;

/// Kumpaw Premium, sold by Google Play and the App Store (migration 041,
/// docs/PREMIUM.md). The store takes the payment; the Edge Function
/// premium-verify asks the store and grants Premium. The app only reports
/// purchases, it never grants anything itself.
enum PremiumPlan {
  yearly('kumpaw_premium_yearly'),
  monthly('kumpaw_premium_monthly');

  /// Product id in both stores.
  final String productId;
  const PremiumPlan(this.productId);
}

/// What a plan costs. A period is a month or a year, depending on the plan.
class PlanPrice {
  /// Price of every period after the introductory ones.
  final String normal;

  /// Price of each of the first [introPeriods] periods.
  final String? intro;
  final int introPeriods;
  const PlanPrice(this.normal, {this.intro, this.introPeriods = 0});
}

class PremiumInfo {
  final bool premium;
  final DateTime? until;

  /// app_store or play_store; null when given by an administrator.
  final String? provider, productId;
  final bool autoRenew, salesAndroid, salesIos;
  final int monthIdr, yearIdr;

  /// Introductory prices of a month and of the first year; 0 when there is
  /// none.
  final int introIdr, introMonths, introYearIdr;

  /// The server wants the store asked again.
  final bool refresh;
  const PremiumInfo({
    this.premium = false,
    this.until,
    this.provider,
    this.productId,
    this.autoRenew = false,
    this.salesAndroid = false,
    this.salesIos = false,
    this.monthIdr = 29000,
    this.yearIdr = 290000,
    this.introIdr = 9000,
    this.introMonths = 3,
    this.introYearIdr = 230000,
    this.refresh = false,
  });
  factory PremiumInfo.fromJson(Map<String, dynamic> j) => PremiumInfo(
    premium: j['premium'] == true,
    until: j['until'] == null ? null : DateTime.parse('${j['until']}'),
    provider: j['provider'] as String?,
    productId: j['product_id'] as String?,
    autoRenew: j['auto_renew'] == true,
    salesAndroid: j['sales_android'] == true,
    salesIos: j['sales_ios'] == true,
    monthIdr: (j['price_month_idr'] as num).toInt(),
    yearIdr: (j['price_year_idr'] as num).toInt(),
    introIdr: (j['intro_month_idr'] as num).toInt(),
    introMonths: (j['intro_months'] as num).toInt(),
    introYearIdr: (j['intro_year_idr'] as num).toInt(),
    refresh: j['refresh'] == true,
  );

  /// Shown while the store has not answered.
  PlanPrice price(PremiumPlan plan) {
    final (normal, intro, periods) = plan == PremiumPlan.yearly
        ? (yearIdr, introYearIdr, 1)
        : (monthIdr, introIdr, introMonths);
    return intro > 0 && periods > 0
        ? PlanPrice(rupiah(normal), intro: rupiah(intro), introPeriods: periods)
        : PlanPrice(rupiah(normal));
  }
}

/// Error codes of premium-verify that the user can do something about.
class PremiumVerifyError implements Exception {
  final String code;
  const PremiumVerifyError(this.code);
}

abstract class PremiumBackend {
  Future<PremiumInfo> mine();

  /// Lets the server check a purchase; throws [PremiumVerifyError].
  Future<void> verify(String provider, String reference);
  Future<void> refresh();
}

class SupabasePremium implements PremiumBackend {
  final SupabaseClient db;
  SupabasePremium(this.db);

  @override
  Future<PremiumInfo> mine() async => PremiumInfo.fromJson(
    Map<String, dynamic>.from(await db.rpc('my_premium') as Map),
  );

  Future<void> _call(Map<String, dynamic> body) async {
    try {
      await db.functions.invoke('premium-verify', body: body);
    } on FunctionException catch (e) {
      final d = e.details;
      throw PremiumVerifyError(d is Map ? '${d['error']}' : 'unavailable');
    }
  }

  @override
  Future<void> verify(String provider, String reference) =>
      _call({'provider': provider, 'reference': reference});
  @override
  Future<void> refresh() => _call({'refresh': true});
}

/// A purchase as the store on the phone reports it.
enum StoreEvent { paid, pending, canceled, failed }

class StorePurchase {
  final StoreEvent event;

  /// What the server needs to look it up.
  final String reference;

  /// Tells the store that the purchase was delivered.
  final Future<void> Function() finish;
  const StorePurchase(this.event, this.reference, this.finish);
}

abstract class PremiumStore {
  /// app_store or play_store.
  String get provider;
  Stream<List<StorePurchase>> get purchases;

  /// Prices as the store shows them; empty when it cannot sell now.
  Future<Map<PremiumPlan, PlanPrice>> prices();
  Future<void> buy(PremiumPlan plan, String userId);
  Future<void> restore();
}

/// Google Play lists the plan and each offer this user may still get. Picks
/// the introductory offer that the page can describe, otherwise the plain plan.
/// Any other offer (such as a free trial) is left out: the page has no words
/// for it.
(GooglePlayProductDetails, PlanPrice)? playPrice(
  PremiumPlan plan,
  Iterable<GooglePlayProductDetails> listed,
) {
  (GooglePlayProductDetails, PlanPrice)? plain;
  for (final d in listed) {
    if (d.id != plan.productId || d.subscriptionIndex == null) continue;
    final phases = d
        .productDetails
        .subscriptionOfferDetails![d.subscriptionIndex!]
        .pricingPhases;
    if (phases.length == 1) {
      plain ??= (d, PlanPrice(phases.single.formattedPrice));
    } else if (phases.length == 2 &&
        phases.first.priceAmountMicros > 0 &&
        phases.first.recurrenceMode == RecurrenceMode.finiteRecurring &&
        (plan == PremiumPlan.yearly
            ? phases.first.billingPeriod == 'P1Y' &&
                  phases.first.billingCycleCount == 1
            : phases.first.billingPeriod == 'P1M')) {
      return (
        d,
        PlanPrice(
          phases.last.formattedPrice,
          intro: phases.first.formattedPrice,
          introPeriods: phases.first.billingCycleCount,
        ),
      );
    }
  }
  return plain;
}

/// The App Store applies the introductory offer by itself to users who are
/// still [eligible]. Null when it has an offer the page cannot describe.
PlanPrice? appStorePrice(PremiumPlan plan, ProductDetails d, bool eligible) {
  final intro = d is AppStoreProduct2Details && eligible
      ? d.sk2Product.subscription?.promotionalOffers
            .where((o) => o.type == SK2SubscriptionOfferType.introductory)
            .firstOrNull
      : null;
  if (intro == null) return PlanPrice(d.price);
  // One year is the same whether it is "pay as you go" or "pay up front".
  final fits =
      intro.period.value == 1 &&
      (plan == PremiumPlan.yearly
          ? intro.paymentMode != SK2SubscriptionOfferPaymentMode.freeTrial &&
                intro.period.unit == SK2SubscriptionPeriodUnit.year &&
                intro.periodCount == 1
          : intro.paymentMode == SK2SubscriptionOfferPaymentMode.payAsYouGo &&
                intro.period.unit == SK2SubscriptionPeriodUnit.month);
  if (!fits) return null;
  return PlanPrice(
    d.price,
    intro: d.currencyCode == 'IDR'
        ? rupiah(intro.price.round())
        : '${d.currencySymbol}${intro.price.toStringAsFixed(2)}',
    introPeriods: intro.periodCount,
  );
}

class DevicePremiumStore implements PremiumStore {
  final InAppPurchase _iap = InAppPurchase.instance;
  final Map<PremiumPlan, ProductDetails> _products = {};

  @override
  final String provider;
  DevicePremiumStore(this.provider);

  /// Null where there is no app store: web, desktop, tests.
  static PremiumStore? forDevice() => kIsWeb
      ? null
      : switch (defaultTargetPlatform) {
          TargetPlatform.android => DevicePremiumStore('play_store'),
          TargetPlatform.iOS => DevicePremiumStore('app_store'),
          _ => null,
        };

  @override
  Stream<List<StorePurchase>> get purchases =>
      _iap.purchaseStream.map((list) => [for (final p in list) _convert(p)]);

  StorePurchase _convert(PurchaseDetails p) => StorePurchase(
    switch (p.status) {
      PurchaseStatus.purchased || PurchaseStatus.restored => StoreEvent.paid,
      PurchaseStatus.pending => StoreEvent.pending,
      PurchaseStatus.canceled => StoreEvent.canceled,
      PurchaseStatus.error => StoreEvent.failed,
    },
    // Apple is asked by transaction id, Google by purchase token.
    (provider == 'app_store'
            ? p.purchaseID
            : p.verificationData.serverVerificationData) ??
        '',
    () async {
      if (p.pendingCompletePurchase) await _iap.completePurchase(p);
    },
  );

  @override
  Future<Map<PremiumPlan, PlanPrice>> prices() async {
    if (!await _iap.isAvailable()) return {};
    final r = await _iap.queryProductDetails({
      for (final p in PremiumPlan.values) p.productId,
    });
    final out = <PremiumPlan, PlanPrice>{};
    for (final plan in PremiumPlan.values) {
      if (provider == 'play_store') {
        final found = playPrice(
          plan,
          r.productDetails.whereType<GooglePlayProductDetails>(),
        );
        if (found == null) continue;
        _products[plan] = found.$1;
        out[plan] = found.$2;
      } else {
        final d = r.productDetails
            .where((d) => d.id == plan.productId)
            .firstOrNull;
        if (d == null) continue;
        final price = appStorePrice(plan, d, await _introEligible(plan));
        if (price == null) continue;
        _products[plan] = d;
        out[plan] = price;
      }
    }
    return out;
  }

  Future<bool> _introEligible(PremiumPlan plan) async {
    try {
      return await SK2Product.isIntroductoryOfferEligible(plan.productId);
    } on PlatformException {
      // Then the page shows the normal price; the store sheet has the last word.
      return false;
    }
  }

  @override
  Future<void> buy(PremiumPlan plan, String userId) => _iap.buyNonConsumable(
    purchaseParam: PurchaseParam(
      productDetails: _products[plan]!,
      applicationUserName: userId,
    ),
  );

  @override
  Future<void> restore() => _iap.restorePurchases();
}

/// State of Premium for the signed-in user. Listens to the store from the
/// start of the session, so a purchase that was interrupted is still granted.
class PremiumService extends ChangeNotifier {
  final PremiumBackend backend;
  final PremiumStore? store;
  final String userId;
  PremiumService(this.backend, this.store, this.userId);

  PremiumInfo info = const PremiumInfo();
  Map<PremiumPlan, PlanPrice> storePrices = {};
  bool loaded = false, busy = false;

  /// Result of the last thing the user did.
  String message = '';
  StreamSubscription<List<StorePurchase>>? _listening;
  Future<void>? _starting;

  /// The user is waiting for an answer, so errors are shown.
  bool _asked = false;
  bool _disposed = false;

  /// Sales are switched on for the store of this phone.
  bool get salesOpen => switch (store?.provider) {
    'play_store' => info.salesAndroid,
    'app_store' => info.salesIos,
    _ => false,
  };

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() => _starting ??= _start();

  Future<void> _start() async {
    try {
      await reload();
      if (info.refresh) {
        await backend.refresh();
        await reload();
      }
    } catch (_) {
      // Offline or an older server; the page offers to try again.
    }
    if (loaded) {
      await _openStore();
    } else {
      _starting = null;
    }
  }

  Future<void> _openStore() async {
    final s = store;
    if (s == null || !salesOpen || _listening != null || _disposed) return;
    _listening = s.purchases.listen(_onPurchases, onError: (Object _) {});
    try {
      storePrices = await s.prices();
      _changed();
      // Google Play only reports an interrupted purchase when asked. On the
      // iPhone this would show a sign-in, and unfinished ones arrive anyway.
      if (s.provider == 'play_store' && !info.premium) await s.restore();
    } catch (_) {
      // No prices: buying stays closed until the page is opened again.
    }
  }

  Future<void> reload() async {
    info = await backend.mine();
    loaded = true;
    _changed();
  }

  /// Opening the page: get what is missing.
  Future<void> retry() async {
    await start();
    if (salesOpen && storePrices.isEmpty) {
      try {
        storePrices = await store!.prices();
        _changed();
      } catch (_) {}
    }
  }

  Future<void> _onPurchases(List<StorePurchase> list) async {
    if (list.isEmpty && _asked) {
      _done(tr('Tidak ada langganan Premium di akun toko ini.'));
      return;
    }
    for (final p in list) {
      switch (p.event) {
        case StoreEvent.pending:
          _done(tr('Pembayaran sedang diproses. Premium aktif setelah lunas.'));
        case StoreEvent.canceled:
          _done('');
        case StoreEvent.failed:
          _done(tr('Pembayaran tidak berhasil. Anda tidak mendapat Premium.'));
          await _finish(p);
        case StoreEvent.paid:
          await _deliver(p);
      }
    }
  }

  Future<void> _finish(StorePurchase p) async {
    try {
      await p.finish();
    } catch (_) {
      // The store reports it again at the next start.
    }
  }

  Future<void> _deliver(StorePurchase p) async {
    try {
      await backend.verify(store!.provider, p.reference);
      await _finish(p);
      await reload();
      _done(
        info.premium
            ? tr('Premium aktif. Terima kasih sudah mendukung Kumpaw!')
            : tr('Langganan ini sudah berakhir.'),
      );
    } on PremiumVerifyError catch (e) {
      // Not finished: the store reports it again at the next start.
      _done(switch (e.code) {
        'linked_elsewhere' => tr(
          'Langganan ini terhubung ke akun Kumpaw lain.',
        ),
        'pending' => tr(
          'Pembayaran sedang diproses. Premium aktif setelah lunas.',
        ),
        _ => _later(),
      });
    } catch (_) {
      _done(_later());
    }
  }

  String _later() => tr(
    'Pembelian belum dapat diperiksa. Buka lagi halaman ini nanti; Anda tidak perlu membayar dua kali.',
  );

  void _done(String text) {
    if (_asked) message = text;
    _asked = false;
    busy = false;
    _changed();
  }

  Future<void> _ask(Future<void> Function() action) async {
    if (busy || _listening == null) return;
    busy = true;
    _asked = true;
    message = '';
    _changed();
    try {
      await action();
    } catch (_) {
      _done(tr('Toko aplikasi tidak menjawab. Coba lagi.'));
    }
  }

  /// The answer arrives through the purchase stream.
  Future<void> buy(PremiumPlan plan) => _ask(() => store!.buy(plan, userId));

  Future<void> restore() => _ask(() async {
    await store!.restore();
    // The App Store reports nothing when there is nothing to restore.
    if (store!.provider == 'app_store') {
      await Future<void>.delayed(const Duration(seconds: 5));
      if (_asked) _done(tr('Tidak ada langganan Premium di akun toko ini.'));
    }
  });

  @override
  void dispose() {
    _disposed = true;
    _listening?.cancel();
    super.dispose();
  }
}
