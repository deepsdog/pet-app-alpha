import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_map/flutter_map.dart' show MapController;
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/backend.dart';
import '../services/commerce.dart'
    show
        Merchant,
        mapCategoryForQuery,
        mapCategoryLabels,
        mapMerchantCategories,
        merchantsLiveDefault;
import '../theme.dart';
import '../transitions.dart';
import '../wide_layout.dart';
import '../services/discovery_logic.dart';
import '../services/social.dart';
import '../services/policy_consent.dart';
import '../services/social_login.dart';
import 'area_map.dart';
import 'invite.dart';
import 'community_screens.dart';
import 'legal_screens.dart';
import 'live_location_screens.dart';
import 'announcements_tab.dart';
import 'lost_pets_screens.dart';
import 'merchant_listing_screens.dart';
import 'pet_posts_screens.dart';
import 'policy_consent_screen.dart';
import 'profile_link_host.dart';
import 'notification_screens.dart';
import 'push_screens.dart';
import 'services_screens.dart';
import 'social_button.dart';
import 'social_screens.dart';
import '../l10n/language.dart';
import '../l10n/language_picker.dart';

/// Result of a GPS request: a position, or a user-facing error.
typedef LocateResult = ({double? lat, double? lng, String? error});
typedef Locator = Future<LocateResult> Function();

/// Foreground, low-accuracy location only (audit D9). No background access.
Future<LocateResult> deviceLocator() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    return (lat: null, lng: null, error: tr('Aktifkan layanan lokasi'));
  }
  var perm = await Geolocator.checkPermission();
  if (perm == LocationPermission.denied) {
    perm = await Geolocator.requestPermission();
  }
  if (perm == LocationPermission.denied ||
      perm == LocationPermission.deniedForever) {
    return (
      lat: null,
      lng: null,
      error: tr('Izin lokasi ditolak; periksa pengaturan'),
    );
  }
  final p = await Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.low,
      timeLimit: Duration(seconds: 20),
    ),
  );
  return (lat: p.latitude, lng: p.longitude, error: null);
}

class ConnectedGate extends StatelessWidget {
  const ConnectedGate({super.key});
  @override
  Widget build(BuildContext context) {
    final db = Supabase.instance.client;
    return StreamBuilder<AuthState>(
      stream: db.auth.onAuthStateChange,
      builder: (context, snap) {
        final user = db.auth.currentUser;
        if (user == null) return const WidePage(child: Login());
        // Opened from a "reset password" email: ask for the new password first.
        if (snap.data?.event == AuthChangeEvent.passwordRecovery) {
          return WidePage(
            child: NewPasswordScreen(
              save: (p) => db.auth.updateUser(UserAttributes(password: p)),
            ),
          );
        }
        final backend = SupabaseBackend(db, user.id);
        return PolicyConsentGate(
          key: ValueKey(user.id),
          consent: SupabasePolicyConsent(
            db,
            user.id,
            deleteAccount: () async {
              // Best effort, as in the menu: Apple never blocks a deletion.
              if (backend.hasAppleLogin) await backend.revokeAppleAccess();
              await backend.deleteAccount();
            },
          ),
          child: ConnectedHome(backend: backend, locator: deviceLocator),
        );
      },
    );
  }
}

class Login extends StatefulWidget {
  const Login({super.key});
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  static const redirect = String.fromEnvironment('AUTH_REDIRECT_URL');
  final email = TextEditingController(), password = TextEditingController();
  bool busy = false, showPassword = false, agreed = false;
  String status = '';

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> forgotPassword() async {
    final address = await showDialog<String>(
      context: context,
      builder: (_) => ForgotPasswordDialog(initialEmail: email.text.trim()),
    );
    if (address == null || address.isEmpty) return;
    setState(() => busy = true);
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(
        address,
        redirectTo: kIsWeb ? webAuthReturn() : mobileAuthCallback,
      );
      if (mounted) {
        setState(
          () => status = tr(
            'Jika {0} terdaftar, tautan untuk membuat kata sandi baru sudah dikirim. Periksa juga folder spam.',
            [address],
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> submit(bool signup) async {
    if (signup && !agreed) {
      setState(
        () => status = tr(
          'Centang persetujuan Syarat & Ketentuan dan Kebijakan Privasi untuk mendaftar.',
        ),
      );
      return;
    }
    if (signup && password.text.length < 10) {
      setState(() => status = tr('Kata sandi minimal 10 karakter'));
      return;
    }
    setState(() => busy = true);
    final auth = Supabase.instance.client.auth;
    try {
      if (signup) {
        final result = await auth.signUp(
          email: email.text.trim(),
          password: password.text,
          data: signupConsentData,
          emailRedirectTo: redirect.isEmpty ? null : redirect,
        );
        if (mounted && result.session == null) {
          setState(() => status = tr('Konfirmasi email lalu masuk.'));
        }
      } else {
        await auth.signInWithPassword(
          email: email.text.trim(),
          password: password.text,
        );
      }
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> social(OAuthProvider provider) async {
    setState(() {
      busy = true;
      status = '';
    });
    try {
      if (provider == OAuthProvider.apple && isIosApp) {
        await signInWithAppleNative(Supabase.instance.client);
        return;
      }
      await Supabase.instance.client.auth.signInWithOAuth(
        provider,
        // Web returns to the current site; mobile returns via deep link.
        redirectTo: kIsWeb ? webAuthReturn() : mobileAuthCallback,
        authScreenLaunchMode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
      );
    } catch (e) {
      if (isAppleCancel(e)) return;
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Kumpaw'),
      actions: const [LanguageButton()],
    ),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const PendingProfileCard(),
          const Image(
            image: AssetImage('assets/branding/kumpaw_mascot.png'),
            height: 150,
            excludeFromSemantics: true,
          ),
          const SizedBox(height: 12),
          const Image(
            image: AssetImage('assets/branding/kumpaw_wordmark.png'),
            height: 48,
            semanticLabel: 'Kumpaw',
          ),
          const SizedBox(height: 24),
          TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('password'),
            controller: password,
            obscureText: !showPassword,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: tr('Kata sandi (min. 10 karakter)'),
              suffixIcon: IconButton(
                key: const ValueKey('toggle-password'),
                tooltip: showPassword
                    ? tr('Sembunyikan kata sandi')
                    : tr('Tampilkan kata sandi'),
                onPressed: () => setState(() => showPassword = !showPassword),
                icon: Icon(
                  showPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const ValueKey('forgot-password'),
              onPressed: busy ? null : forgotPassword,
              child: Text(tr('Lupa kata sandi?')),
            ),
          ),
          CheckboxListTile(
            key: const ValueKey('agree-terms'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: agreed,
            onChanged: (v) => setState(() => agreed = v ?? false),
            title: Text(
              tr(
                'Untuk mendaftar, saya menyatakan berusia 13 tahun ke atas (jika di bawah 18 tahun, dengan izin orang tua/wali) dan menyetujui Syarat & Ketentuan dan Kebijakan Privasi Kumpaw.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 4),
          FilledButton(
            onPressed: busy ? null : () => submit(false),
            child: Text(tr('Masuk')),
          ),
          OutlinedButton(
            onPressed: busy ? null : () => submit(true),
            child: Text(tr('Daftar')),
          ),
          if (enabledSocialProviders().isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(tr('atau'), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            for (final p in enabledSocialProviders())
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SocialButton(
                  key: ValueKey('oauth-${p.name}'),
                  provider: p,
                  onPressed: busy ? null : () => social(p),
                ),
              ),
          ],
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(status, textAlign: TextAlign.center),
            ),
          const SizedBox(height: 16),
          Text(
            tr('Baca sebelum mendaftar:'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: KumpawColors.inkSoft),
          ),
          const PolicyFooter(slugs: ['terms', 'privacy']),
        ],
      ),
    ),
  );
}

/// Asks for the email address to send a password reset link to.
class ForgotPasswordDialog extends StatefulWidget {
  final String initialEmail;
  const ForgotPasswordDialog({super.key, this.initialEmail = ''});
  @override
  State<ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<ForgotPasswordDialog> {
  late final email = TextEditingController(text: widget.initialEmail);
  String? error;
  @override
  void dispose() {
    email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Lupa kata sandi')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr(
            'Masukkan email akun Anda. Kami kirim tautan untuk membuat kata sandi baru.',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('reset-email'),
          controller: email,
          keyboardType: TextInputType.emailAddress,
          autofocus: true,
          decoration: InputDecoration(labelText: 'Email', errorText: error),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Batal')),
      ),
      FilledButton(
        key: const ValueKey('send-reset'),
        onPressed: () {
          final v = email.text.trim();
          if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
            setState(() => error = tr('Email tidak valid'));
            return;
          }
          Navigator.pop(context, v);
        },
        child: Text(tr('Kirim tautan')),
      ),
    ],
  );
}

/// Sets a new password, after a reset link or from the menu.
class NewPasswordScreen extends StatefulWidget {
  final Future<void> Function(String password) save;
  final VoidCallback? onDone;
  const NewPasswordScreen({super.key, required this.save, this.onDone});
  @override
  State<NewPasswordScreen> createState() => _NewPasswordScreenState();
}

class _NewPasswordScreenState extends State<NewPasswordScreen> {
  final first = TextEditingController(), second = TextEditingController();
  bool busy = false, show = false, done = false;
  String status = '';

  @override
  void dispose() {
    first.dispose();
    second.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (first.text.length < 10) {
      setState(() => status = tr('Kata sandi minimal 10 karakter.'));
      return;
    }
    if (first.text != second.text) {
      setState(() => status = tr('Kedua kata sandi tidak sama.'));
      return;
    }
    setState(() => busy = true);
    try {
      await widget.save(first.text);
      if (mounted) {
        setState(() {
          done = true;
          status = tr('Kata sandi baru tersimpan.');
        });
      }
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Kata sandi baru'))),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          TextField(
            key: const ValueKey('new-password'),
            controller: first,
            obscureText: !show,
            autofillHints: const [AutofillHints.newPassword],
            decoration: InputDecoration(
              labelText: tr('Kata sandi baru (min. 10 karakter)'),
              suffixIcon: IconButton(
                tooltip: show
                    ? tr('Sembunyikan kata sandi')
                    : tr('Tampilkan kata sandi'),
                onPressed: () => setState(() => show = !show),
                icon: Icon(
                  show
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('repeat-password'),
            controller: second,
            obscureText: !show,
            decoration: InputDecoration(labelText: tr('Ulangi kata sandi')),
          ),
          const SizedBox(height: 16),
          if (done)
            FilledButton(
              key: const ValueKey('password-done'),
              onPressed:
                  widget.onDone ??
                  () => Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const ConnectedGate()),
                    (_) => false,
                  ),
              child: Text(tr('Lanjut')),
            )
          else
            FilledButton(
              key: const ValueKey('save-password'),
              onPressed: busy ? null : submit,
              child: Text(tr('Simpan kata sandi')),
            ),
          if (status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(status, textAlign: TextAlign.center),
            ),
        ],
      ),
    ),
  );
}

/// Opens [NewPasswordScreen] for the signed-in user (menu "Ubah kata sandi").
Future<void> changePassword(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute(
    builder: (c) => NewPasswordScreen(
      save: (p) =>
          Supabase.instance.client.auth.updateUser(UserAttributes(password: p)),
      onDone: () => Navigator.of(c).pop(),
    ),
  ),
);

/// Signed-in shell: Home (profile, pets, discovery) and Friends (requests, chat).
class ConnectedHome extends StatefulWidget {
  final Backend backend;
  final Locator locator;
  final PhotoPicker picker;
  final bool mapsEnabled;
  final bool merchantsLive;

  /// App Store build variant: hides demo merchants, "segera hadir" and
  /// Premium (unfinished features). Defaults to the iOS app.
  final bool? iosVariantOverride;
  final PreciseLocator? preciseLocator;
  bool get iosVariant => iosVariantOverride ?? isIosApp;
  const ConnectedHome({
    super.key,
    required this.backend,
    required this.locator,
    this.picker = pickPhoto,
    this.mapsEnabled = const bool.fromEnvironment(
      'MAPS_ENABLED',
      defaultValue: true,
    ),
    this.merchantsLive = merchantsLiveDefault,
    this.iosVariantOverride,
    this.preciseLocator,
  });
  @override
  State<ConnectedHome> createState() => _ConnectedHomeState();
}

class _ConnectedHomeState extends State<ConnectedHome> {
  /// Selected bottom tab. Null until the user picks one: the app then opens
  /// on Anabul (leftmost), or on Beranda when the posts feature is not
  /// available (migration 014 not run).
  int? tab;

  @override
  void initState() {
    super.initState();
    // From the start: a purchase interrupted last time is delivered now.
    widget.backend.premium?.start();
  }

  @override
  Widget build(BuildContext context) {
    final posts = widget.backend.posts;
    // Order (Pak D 2026-12-13): Anabul far left and the start tab,
    // Beranda far right. Pengumuman (2026-12-28) next to Komunitas.
    final pages = <Widget>[
      if (posts != null)
        PetPostsTab(
          backend: widget.backend,
          posts: posts,
          photoPicker: widget.picker,
        ),
      FriendsTab(
        backend: widget.backend,
        picker: widget.picker,
        active: tab == (posts != null ? 1 : 0),
      ),
      CommunitiesTab(backend: widget.backend),
      AnnouncementsTab(
        backend: widget.backend,
        locator: widget.locator,
        picker: widget.picker,
        mapsEnabled: widget.mapsEnabled,
        active: tab == (posts != null ? 3 : 2),
      ),
      ServicesTab(
        backend: widget.backend,
        locator: widget.locator,
        merchantsLive: widget.merchantsLive,
        iosVariant: widget.iosVariant,
      ),
      HomeTab(
        backend: widget.backend,
        locator: widget.locator,
        picker: widget.picker,
        mapsEnabled: widget.mapsEnabled,
        hideDemo: widget.iosVariant,
        preciseLocator: widget.preciseLocator,
      ),
    ];
    final selected = (tab ?? (posts != null ? 0 : pages.length - 1)).clamp(
      0,
      pages.length - 1,
    );
    final menu = <_MenuItem>[
      if (posts != null)
        (
          icon: Icons.pets_outlined,
          selected: Icons.pets_rounded,
          label: tr('Anabul'),
          tooltip: null,
        ),
      (
        icon: Icons.chat_bubble_outline_rounded,
        selected: Icons.chat_bubble_rounded,
        label: tr('Teman'),
        tooltip: null,
      ),
      (
        icon: Icons.groups_outlined,
        selected: Icons.groups_rounded,
        label: tr('Komunitas'),
        tooltip: null,
      ),
      (
        icon: Icons.campaign_outlined,
        selected: Icons.campaign_rounded,
        label: tr('Info'),
        tooltip: tr('Pengumuman'),
      ),
      (
        icon: Icons.storefront_outlined,
        selected: Icons.storefront_rounded,
        label: tr('Layanan'),
        tooltip: null,
      ),
      (
        icon: Icons.home_outlined,
        selected: Icons.home_rounded,
        label: tr('Beranda'),
        tooltip: null,
      ),
    ];
    final screen = MediaQuery.sizeOf(context);
    final side = useSideMenu(screen), extended = screen.width >= 1100;
    void select(int v) => setState(() => tab = v);
    return PushHost(
      backend: widget.backend,
      picker: widget.picker,
      locator: widget.locator,
      child: ProfileLinkHost(
        backend: widget.backend,
        picker: widget.picker,
        child: Scaffold(
          body: Row(
            children: [
              if (side)
                // Its own scroll view: a low window never hides a tab.
                NavigationRail(
                  scrollable: true,
                  extended: extended,
                  minExtendedWidth: 200,
                  labelType: extended
                      ? NavigationRailLabelType.none
                      : NavigationRailLabelType.all,
                  selectedIndex: selected,
                  onDestinationSelected: select,
                  destinations: [
                    for (final m in menu)
                      NavigationRailDestination(
                        icon: Icon(m.icon),
                        selectedIcon: Icon(m.selected),
                        label: Text(m.label),
                      ),
                  ],
                ),
              // The key keeps the tabs alive when the menu moves.
              Expanded(
                key: const ValueKey('tabs'),
                // Without the menu below, the system bar is under the tabs.
                child: SafeArea(
                  top: false,
                  left: false,
                  child: PageSwitch(
                    page: selected,
                    child: WidePage(
                      child: IndexedStack(index: selected, children: pages),
                    ),
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: side
              ? null
              : NavigationBar(
                  selectedIndex: selected,
                  onDestinationSelected: select,
                  destinations: [
                    for (final m in menu)
                      NavigationDestination(
                        icon: Icon(m.icon),
                        selectedIcon: Icon(m.selected),
                        label: m.label,
                        tooltip: m.tooltip,
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

typedef _MenuItem = ({
  IconData icon,
  IconData selected,
  String label,
  String? tooltip,
});

class HomeTab extends StatefulWidget {
  final Backend backend;
  final Locator locator;
  final PhotoPicker picker;
  final bool mapsEnabled;

  /// iOS build (App Store 2.1/2.2): demo merchants and "segera hadir"
  /// texts are left out. Android and web keep them.
  final bool hideDemo;

  /// Precise locator for live location (null = device GPS).
  final PreciseLocator? preciseLocator;
  const HomeTab({
    super.key,
    required this.backend,
    required this.locator,
    required this.picker,
    required this.mapsEnabled,
    this.hideDemo = false,
    this.preciseLocator,
  });
  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final bio = TextEditingController();
  String? avatarUrl;
  final name = TextEditingController(),
      pet = TextEditingController(),
      breed = TextEditingController();
  String species = 'Dog', status = '';
  String? speciesFilter;
  bool busy = false;
  DiscoveryStatus discovery = DiscoveryStatus.hidden;
  List<NearbyPet> nearby = [];
  List<FriendSpot> friends = [];
  List<Merchant> merchants = [];

  /// Map filter: 'all', 'friends', 'search' (merchant name) or a merchant
  /// category such as 'vet' (then only that category is shown).
  String mapFilter = 'all';
  final mapSearch = TextEditingController();

  /// Result line shown right under the map search (the general status line
  /// is at the top of the page, out of sight).
  String mapNote = '';
  List<Map<String, dynamic>> own = [];
  final map = MapController();

  /// Own approximate position for the map (opt-in, device only).
  LatLng? me;

  Future<void> toggleMyLocation(bool on) async {
    if (!on) {
      setState(() => me = null);
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Tampilkan lokasi saya?')),
        content: Text(
          tr(
            'Lokasi Anda dibaca di perangkat ini dan ditampilkan sebagai area dengan radius 10 m (bukan titik tepat), hanya di peta Anda sendiri. Lokasi ini tidak dikirim ke server dan tidak terlihat oleh pengguna lain. Dapat dimatikan kapan saja.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Izinkan')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await run(() async {
      final pos = await widget.locator();
      if (pos.lat == null || pos.lng == null) {
        if (mounted) {
          setState(() => status = pos.error ?? tr('Lokasi tidak tersedia'));
        }
        return;
      }
      final p = approximateOwnPosition(pos.lat!, pos.lng!);
      if (!mounted) return;
      setState(() => me = p);
      try {
        map.move(p, 18);
      } catch (_) {
        // Map not built yet; it will show the circle once on screen.
      }
    });
  }

  Backend get api => widget.backend;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => run(() async {
        await load();
        // Already sharing (e.g. reopened the app): refresh the map at once.
        if (discovery.visible) await search();
      }),
    );
  }

  @override
  void dispose() {
    name.dispose();
    bio.dispose();
    pet.dispose();
    breed.dispose();
    map.dispose();
    mapSearch.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() async {
    OwnerProfile? me;
    try {
      me = await api.ownerProfile(api.myId);
    } catch (_) {
      me = null; // profile not saved yet
    }
    final url = await api.photoUrl(me?.avatarPath);
    final n = await api.displayName();
    final pets = await api.myPets();
    final s = await api.status();
    List<Merchant>? m;
    if (mapFilter == 'all') {
      try {
        m = await mapMerchants(null, null);
      } catch (_) {
        m = null; // merchants are optional on the home screen
      }
    }
    if (!mounted) return;
    setState(() {
      if (m != null) merchants = m;
      name.text = n ?? '';
      bio.text = me?.bio ?? '';
      avatarUrl = url;
      own = pets;
      discovery = s;
      if (!s.visible) {
        nearby = [];
        friends = [];
      }
    });
  }

  /// "Ke lokasi saya" button on the map: centre on the own 10 m area,
  /// asking for the location first when it is not shown yet.
  Future<void> goToMyLocation() async {
    if (me == null) {
      await toggleMyLocation(true);
      return; // toggleMyLocation moves the map once the position is known
    }
    try {
      map.move(me!, 18);
    } catch (_) {}
  }

  /// Strangers within ~100 m (one group) + friends at any distance.
  Future<void> search() async {
    final rows = await api.nearbyGroup(speciesFilter);
    final f = await api.friendsOnMap();
    final m = mapFilter == 'all' ? await mapMerchants(null, null) : null;
    if (!mounted) return;
    setState(() {
      nearby = rows;
      friends = f;
      if (m != null) merchants = m;
      status = rows.isEmpty
          ? tr(
              'Belum ada kelompok di sekitar: demi privasi, orang sekitar baru tampil bila minimal 3 orang berbagi dalam ±100 m • {0} teman di peta',
              [f.length],
            )
          : tr('{0} orang di sekitar Anda (±100 m) • {1} teman di peta', [
              rows.map((p) => p.ownerId).toSet().length,
              f.length,
            ]);
    });
    final first = rows.isEmpty ? null : rows.first;
    if (first != null) {
      try {
        map.move(LatLng(first.latitude, first.longitude), 17);
      } catch (_) {
        // Map not on screen (e.g. maps disabled); the list still shows results.
      }
    }
  }

  /// Map merchants; demo listings are left out of the iOS build.
  Future<List<Merchant>> mapMerchants(String? category, String? query) async {
    final rows = await api.mapMerchants(category, query);
    return widget.hideDemo
        ? [
            for (final m in rows)
              if (!m.isDemo) m,
          ]
        : rows;
  }

  /// Applies a map filter chip or a typed search such as "dokter hewan".
  Future<void> applyMapFilter(String filter, {String? query}) async {
    setState(() {
      mapFilter = filter;
      mapNote = '';
    });
    if (filter == 'all' || filter == 'friends') {
      if (filter == 'all') mapSearch.clear();
      if (filter == 'friends') {
        setState(() => merchants = []);
        return;
      }
    }
    final category = mapMerchantCategories.contains(filter) ? filter : null;
    final rows = await mapMerchants(
      category,
      filter == 'search' ? query : null,
    );
    if (!mounted) return;
    final label = category == null
        ? 'merchant'
        : (mapCategoryLabels[category] ?? category).toLowerCase();
    setState(() {
      merchants = rows;
      mapNote = rows.isEmpty
          ? tr('Belum ada {0} terverifikasi di Kumpaw.', [label])
          : tr('{0} {1} ditemukan', [rows.length, label]);
    });
    final first = rows.where((m) => m.latitude != null).firstOrNull;
    if (first != null && filter != 'all') {
      try {
        map.move(LatLng(first.latitude!, first.longitude!), 13);
      } catch (_) {}
    }
  }

  Future<void> submitMapSearch(String text) async {
    final q = text.trim();
    if (q.isEmpty) return run(() => applyMapFilter('all'));
    final category = mapCategoryForQuery(q);
    await run(
      () => category != null
          ? applyMapFilter(category)
          : applyMapFilter('search', query: q),
    );
  }

  void showMerchant(Merchant m) =>
      showMerchantSheet(context, m, backend: widget.backend);

  Future<void> openOwner(String ownerId) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => OwnerProfileScreen(
        backend: api,
        ownerId: ownerId,
        picker: widget.picker,
      ),
    ),
  );

  Future<void> shareAndSearch() async {
    if (validateName(name.text) != null) {
      setState(() => status = tr('Simpan profil terlebih dahulu'));
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Terlihat oleh orang sekitar & teman?')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                key: const ValueKey('share-home-warning'),
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1E6),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.home_outlined, color: Color(0xFF8C4A2F)),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tr(
                          'Jangan berbagi dari rumah. Bagikan saat di taman, tempat jalan-jalan hewan, atau acara komunitas.',
                        ),
                        style: TextStyle(
                          color: Color(0xFF8C4A2F),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                tr(
                  'Selama 24 jam:\n• Orang lain dalam radius sekitar 100 m dapat melihat nama dan hewan Anda sebagai "kelompok di sekitar", tanpa titik lokasi Anda, dan hanya bila minimal 3 orang berbagi di sekitar situ.\n• Teman Anda dapat melihat perkiraan lokasi Anda (sekitar 50 m) di mana pun mereka berada.\nLokasi GPS presisi tidak dikirim.',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Bagikan')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await run(() async {
      final pos = await widget.locator();
      if (pos.error != null || pos.lat == null || pos.lng == null) {
        if (mounted) {
          setState(() => status = pos.error ?? tr('Lokasi tidak tersedia'));
        }
        return;
      }
      await api.publish(pos.lat!, pos.lng!);
      final s = await api.status();
      if (mounted) setState(() => discovery = s);
      await search();
    });
  }

  Future<void> hide() async {
    await api.hide();
    if (!mounted) return;
    setState(() {
      discovery = DiscoveryStatus.hidden;
      nearby = [];
      friends = [];
      status = tr('Lokasi disembunyikan');
    });
  }

  /// Hides the shared area before signing out (audit D5).
  Future<void> signOut() async {
    try {
      await api.hide();
    } catch (_) {
      // Sign-out must still succeed offline; the area then expires server-side.
    }
    await api.signOut();
  }

  Future<void> report(NearbyPet p) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => ReportDialog(ownerName: p.ownerName),
    );
    if (text == null || text.trim().isEmpty) return;
    await run(() async {
      await api.report(p.ownerId, text);
      if (mounted) setState(() => status = tr('Laporan terkirim'));
    });
  }

  Future<void> deleteAccount() async {
    final apple = api.hasAppleLogin;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Hapus akun?')),
        content: Text(
          [
            tr(
              'Profil, hewan, area yang dibagikan, dan blokir Anda dihapus permanen.',
            ),
            if (apple && isIosApp)
              tr(
                'Apple akan meminta konfirmasi sekali lagi untuk mengakhiri akses Kumpaw ke Akun Apple Anda.',
              ),
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Hapus')),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await run(() async {
      if (apple && !await api.revokeAppleAccess()) {
        if (!mounted || !await confirmDeleteWithoutApple()) return;
      }
      await api.deleteAccount();
      await api.signOut();
    });
  }

  /// Deletion is never blocked by Apple: explains how to end the access by
  /// hand and lets the user continue or stop.
  Future<bool> confirmDeleteWithoutApple() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Akses Apple belum dicabut')),
        content: Text(
          tr(
            'Akun Kumpaw tetap bisa dihapus. Setelah itu, cabut sendiri akses Kumpaw di iPhone: Pengaturan > nama Anda > Masuk dengan Apple, atau di account.apple.com.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Batal')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Tetap hapus')),
          ),
        ],
      ),
    );
    return yes == true;
  }

  void showArea(List<NearbyPet> pets) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              tr('Kelompok di sekitar saya: {0} peliharaan (radius ±100 m)', [
                pets.length,
              ]),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final p in pets)
              ListTile(
                title: Text(p.petName),
                subtitle: Text(speciesLabel(p.species)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = discovery.visible;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kumpaw'),
        actions: [
          // Always visible, so the language can be found without the menu.
          const LanguageButton(),
          PopupMenuButton<String>(
            key: const ValueKey('home-menu'),
            tooltip: 'Menu',
            enabled: !busy,
            onSelected: (v) => switch (v) {
              'policies' => openPolicies(context),
              'password' => changePassword(context),
              'language' => showLanguagePicker(context),
              'invite' => showInviteSheet(context),
              'push' => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      NotificationSettingsScreen(notices: api.notices!),
                ),
              ),
              _ => run(signOut),
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'invite',
                child: ListTile(
                  leading: Icon(Icons.card_giftcard_rounded),
                  title: Text(tr('Undang teman')),
                ),
              ),
              if (api.notices != null)
                PopupMenuItem(
                  value: 'push',
                  child: ListTile(
                    leading: const Icon(Icons.notifications_outlined),
                    title: Text(tr('Notifikasi')),
                  ),
                ),
              PopupMenuItem(
                value: 'policies',
                child: ListTile(
                  leading: Icon(Icons.privacy_tip_outlined),
                  title: Text(tr('Kebijakan & privasi')),
                ),
              ),
              PopupMenuItem(
                value: 'language',
                child: ListTile(
                  leading: const Icon(Icons.translate_rounded),
                  title: const Text('Bahasa / Language'),
                ),
              ),
              PopupMenuItem(
                value: 'password',
                child: ListTile(
                  leading: Icon(Icons.password_rounded),
                  title: Text(tr('Ubah kata sandi')),
                ),
              ),
              PopupMenuItem(
                value: 'signout',
                child: ListTile(
                  leading: Icon(Icons.logout),
                  title: Text(tr('Keluar')),
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(tr('Pembayaran online belum tersedia.')),
            if (busy) const LinearProgressIndicator(),
            Text(status),
            if (api.lostPets != null)
              LostPetsBanner(
                backend: api,
                lost: api.lostPets!,
                locator: widget.locator,
                picker: widget.picker,
                mapsEnabled: widget.mapsEnabled,
              ),
            TextField(
              controller: name,
              maxLength: 50,
              decoration: InputDecoration(labelText: tr('Nama pemilik')),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      final err = validateName(name.text);
                      if (err != null) {
                        setState(() => status = err);
                        return;
                      }
                      await api.saveProfile(name.text);
                      await load();
                      if (mounted) {
                        setState(() => status = tr('Profil tersimpan'));
                      }
                    }),
              child: Text(tr('Simpan profil')),
            ),
            // Space above and below so the avatar never touches the button
            // above or the floating "Tentang saya" label below.
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 20),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundImage: avatarUrl == null
                        ? null
                        : NetworkImage(avatarUrl!),
                    child: avatarUrl == null ? const Icon(Icons.person) : null,
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () => run(() async {
                              final path = await uploadPickedPhoto(
                                api,
                                widget.picker,
                                'avatar',
                              );
                              if (path == null) return;
                              await api.setAvatar(path);
                              await load();
                            }),
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(tr('Foto profil')),
                    ),
                  ),
                ],
              ),
            ),
            TextField(
              controller: bio,
              maxLength: 300,
              maxLines: 3,
              decoration: InputDecoration(labelText: tr('Tentang saya')),
            ),
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      final err = validateText(bio.text, 300);
                      if (err != null) {
                        setState(() => status = err);
                        return;
                      }
                      await api.saveBio(bio.text);
                      if (mounted) {
                        setState(() => status = tr('Bio tersimpan'));
                      }
                    }),
              child: Text(tr('Simpan bio')),
            ),
            const Divider(),
            Text(
              tr('Peliharaan saya (maks. 10)'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            TextField(
              controller: pet,
              maxLength: 50,
              decoration: InputDecoration(labelText: tr('Nama pet')),
            ),
            TextField(
              controller: breed,
              maxLength: 50,
              decoration: InputDecoration(labelText: tr('Ras')),
            ),
            DropdownButton<String>(
              isExpanded: true,
              value: species,
              items: backendSpecies
                  .map(
                    (s) => DropdownMenuItem(
                      value: s,
                      child: Text(speciesLabel(s)),
                    ),
                  )
                  .toList(),
              onChanged: busy ? null : (s) => setState(() => species = s!),
            ),
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      final err = validateName(pet.text);
                      if (err != null) {
                        setState(() => status = err);
                        return;
                      }
                      await api.addPet(pet.text, species, breed.text);
                      pet.clear();
                      breed.clear();
                      await load();
                    }),
              child: Text(tr('Tambah pet')),
            ),
            ...own.map(
              (p) => ListTile(
                onTap: busy
                    ? null
                    : () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => PetEditorScreen(
                              backend: api,
                              picker: widget.picker,
                              petId: '${p['id']}',
                              name: '${p['name']}',
                              bio: p['bio'] as String?,
                              species: p['species'] as String?,
                            ),
                          ),
                        );
                        await run(load);
                      },
                leading: const Icon(Icons.pets),
                title: Text('${p['name']}'),
                subtitle: Text(
                  '${speciesLabel('${p['species']}')}${p['breed'] == null ? '' : ' • ${p['breed']}'}',
                ),
                trailing: IconButton(
                  tooltip: tr('Hapus'),
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          await api.deletePet('${p['id']}');
                          await load();
                        }),
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            ),
            const Divider(),
            if (api.live != null)
              LiveLocationCard(
                live: api.live!,
                locator: widget.preciseLocator ?? preciseDeviceLocator,
              ),
            Text(tr('Peta'), style: Theme.of(context).textTheme.titleMedium),
            Text(statusLabel(discovery), key: const Key('visibility-status')),
            // 0.5.9: one switch instead of the share/update/hide/refresh
            // buttons. Sharing is a separate consent from showing your own
            // location (that one never leaves the device).
            SwitchListTile(
              key: const Key('share-switch'),
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.people_alt_rounded),
              title: Text(tr('Terlihat oleh orang sekitar & teman')),
              subtitle: Text(
                tr(
                  'Orang dalam ±100 m melihat Anda sebagai kelompok; teman melihat perkiraan lokasi Anda (±50 m). Otomatis mati setelah 24 jam.',
                ),
              ),
              value: visible,
              onChanged: busy
                  ? null
                  : (on) => on ? shareAndSearch() : run(hide),
            ),
            if (visible)
              DropdownButton<String?>(
                isExpanded: true,
                value: speciesFilter,
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(tr('Semua hewan di sekitar')),
                  ),
                  ...backendSpecies.map(
                    (s) => DropdownMenuItem<String?>(
                      value: s,
                      child: Text(speciesLabel(s)),
                    ),
                  ),
                ],
                onChanged: busy
                    ? null
                    : (s) {
                        setState(() => speciesFilter = s);
                        run(search);
                      },
              ),
            TextField(
              key: const Key('map-search'),
              controller: mapSearch,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: tr('Cari di peta, mis. dokter hewan'),
                suffixIcon: IconButton(
                  tooltip: tr('Cari'),
                  icon: const Icon(Icons.arrow_forward_rounded),
                  onPressed: busy
                      ? null
                      : () => submitMapSearch(mapSearch.text),
                ),
              ),
              onSubmitted: busy ? null : submitMapSearch,
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final f in [
                    ('all', tr('Semua')),
                    ('friends', tr('Teman saya')),
                    for (final c in mapMerchantCategories)
                      (c, mapCategoryLabels[c] ?? c),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        key: Key('map-filter-${f.$1}'),
                        label: Text(f.$2),
                        selected: mapFilter == f.$1,
                        onSelected: busy
                            ? null
                            : (_) => run(() => applyMapFilter(f.$1)),
                      ),
                    ),
                ],
              ),
            ),
            if (mapNote.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  mapNote,
                  key: const Key('map-note'),
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            if (widget.mapsEnabled) ...[
              SwitchListTile(
                key: const Key('show-my-location'),
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.my_location_rounded),
                title: Text(tr('Tampilkan lokasi saya (area 10 m)')),
                subtitle: Text(
                  tr(
                    'Hanya di peta Anda, berupa area radius 10 m, bukan titik tepat. Tidak dikirim.',
                  ),
                ),
                value: me != null,
                onChanged: busy ? null : toggleMyLocation,
              ),
              SizedBox(
                height: 320,
                child: AreaMap(
                  nearby: mapFilter == 'all' ? nearby : const [],
                  friends: mapFilter == 'all' || mapFilter == 'friends'
                      ? friends
                      : const [],
                  merchants: mapFilter == 'friends' ? const [] : merchants,
                  controller: map,
                  onArea: showArea,
                  onFriend: (f) => openOwner(f.ownerId),
                  onMerchant: showMerchant,
                  onLocate: busy ? null : goToMyLocation,
                  me: me,
                ),
              ),
            ] else
              Text(tr('Peta nonaktif; daftar tetap tersedia.')),
            if (friends.isNotEmpty &&
                mapFilter != 'search' &&
                !mapMerchantCategories.contains(mapFilter))
              ...friends.map(
                (f) => ListTile(
                  key: Key('friend-row-${f.ownerId}'),
                  onTap: () => openOwner(f.ownerId),
                  leading: const Icon(Icons.people_alt_rounded),
                  title: Text(f.name),
                  subtitle: Text(tr('Teman • lokasi perkiraan (±50 m)')),
                ),
              ),
            if (mapFilter != 'all' && mapFilter != 'friends')
              ...merchants.map(
                (m) => ListTile(
                  key: Key('merchant-row-${m.id}'),
                  onTap: () => showMerchant(m),
                  leading: Icon(
                    mapMerchantIcons[m.category] ?? Icons.storefront_rounded,
                  ),
                  title: Text(m.name),
                  subtitle: Text(
                    [
                      mapCategoryLabels[m.category] ?? m.category,
                      if (m.city != null) m.city!,
                      if (m.distanceKm > 0) '±${m.distanceKm} km',
                    ].join(' • '),
                  ),
                ),
              ),
            if (mapFilter == 'all')
              ...nearby.map(
                (p) => ListTile(
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => OwnerProfileScreen(
                          backend: api,
                          ownerId: p.ownerId,
                          picker: widget.picker,
                        ),
                      ),
                    );
                  },
                  leading: const Icon(Icons.pets),
                  title: Text('${p.petName} • ${speciesLabel(p.species)}'),
                  subtitle: Text(
                    tr('{0}{1} • di sekitar Anda (±100 m)', [
                      p.ownerName,
                      p.breed == null ? '' : ' • ${p.breed}',
                    ]),
                  ),
                  trailing: Wrap(
                    children: [
                      IconButton(
                        tooltip: tr('Laporkan'),
                        onPressed: busy ? null : () => report(p),
                        icon: const Icon(Icons.flag_outlined),
                      ),
                      IconButton(
                        tooltip: tr('Blokir'),
                        onPressed: busy
                            ? null
                            : () => run(() async {
                                await api.block(p.ownerId);
                                await search();
                              }),
                        icon: const Icon(Icons.block),
                      ),
                    ],
                  ),
                ),
              ),
            const Divider(),
            TextButton(
              onPressed: busy ? null : deleteAccount,
              child: Text(
                tr('Hapus akun'),
                style: TextStyle(color: Colors.red),
              ),
            ),
            const SizedBox(height: 8),
            const PolicyFooter(),
          ],
        ),
      ),
    );
  }
}

/// Owns its text controller so it is disposed only after the dialog closes.
class ReportDialog extends StatefulWidget {
  final String ownerName;
  const ReportDialog({super.key, required this.ownerName});
  @override
  State<ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<ReportDialog> {
  final reason = TextEditingController();

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Laporkan {0}?', [widget.ownerName])),
    content: TextField(
      controller: reason,
      autofocus: true,
      maxLength: 2000,
      maxLines: 4,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(labelText: tr('Alasan')),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Batal')),
      ),
      FilledButton(
        // An empty report would be dropped silently.
        onPressed: reason.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, reason.text.trim()),
        child: Text(tr('Kirim')),
      ),
    ],
  );
}
