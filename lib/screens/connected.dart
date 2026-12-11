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
import '../services/discovery_logic.dart';
import '../services/social.dart';
import '../services/social_login.dart';
import 'area_map.dart';
import 'invite.dart';
import 'community_screens.dart';
import 'legal_screens.dart';
import 'lost_pets_screens.dart';
import 'pet_posts_screens.dart';
import 'services_screens.dart';
import 'social_screens.dart';

/// Result of a GPS request: a position, or a user-facing error.
typedef LocateResult = ({double? lat, double? lng, String? error});
typedef Locator = Future<LocateResult> Function();

/// Foreground, low-accuracy location only (audit D9). No background access.
Future<LocateResult> deviceLocator() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    return (
      lat: null,
      lng: null,
      error: 'Aktifkan layanan lokasi / Enable location services',
    );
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
      error: 'Izin lokasi ditolak; periksa pengaturan / Location permission denied',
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
        if (user == null) return const Login();
        // Opened from a "reset password" email: ask for the new password first.
        if (snap.data?.event == AuthChangeEvent.passwordRecovery) {
          return NewPasswordScreen(
            save: (p) => db.auth.updateUser(UserAttributes(password: p)),
          );
        }
        return ConnectedHome(
          key: ValueKey(user.id),
          backend: SupabaseBackend(db, user.id),
          locator: deviceLocator,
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
        redirectTo: kIsWeb ? null : mobileAuthCallback,
      );
      if (mounted) {
        setState(
          () => status =
              'Jika $address terdaftar, tautan untuk membuat kata sandi baru '
              'sudah dikirim. Periksa juga folder spam.',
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
        () => status = 'Centang persetujuan Syarat & Ketentuan dan Kebijakan Privasi untuk mendaftar.',
      );
      return;
    }
    if (signup && password.text.length < 10) {
      setState(
        () => status = 'Kata sandi minimal 10 karakter / Password must be at least 10 characters',
      );
      return;
    }
    setState(() => busy = true);
    final auth = Supabase.instance.client.auth;
    try {
      if (signup) {
        final result = await auth.signUp(
          email: email.text.trim(),
          password: password.text,
          emailRedirectTo: redirect.isEmpty ? null : redirect,
        );
        if (mounted && result.session == null) {
          setState(
            () => status = 'Konfirmasi email lalu masuk. / Check email to confirm, then sign in.',
          );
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
      await Supabase.instance.client.auth.signInWithOAuth(
        provider,
        // Web returns to the current site; mobile returns via deep link.
        redirectTo: kIsWeb ? null : mobileAuthCallback,
        authScreenLaunchMode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
      );
    } catch (e) {
      if (mounted) setState(() => status = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Kumpaw • Alpha')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Image(
          image: AssetImage('assets/branding/kumpaw_logo.png'),
          height: 140,
          semanticLabel: 'Kumpaw',
        ),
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
            labelText: 'Kata sandi (min. 10 karakter)',
            suffixIcon: IconButton(
              key: const ValueKey('toggle-password'),
              tooltip: showPassword
                  ? 'Sembunyikan kata sandi'
                  : 'Tampilkan kata sandi',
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
            child: const Text('Lupa kata sandi?'),
          ),
        ),
        CheckboxListTile(
          key: const ValueKey('agree-terms'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: agreed,
          onChanged: (v) => setState(() => agreed = v ?? false),
          title: Text(
            'Untuk mendaftar, saya menyetujui Syarat & Ketentuan dan '
            'Kebijakan Privasi Kumpaw.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 4),
        FilledButton(
          onPressed: busy ? null : () => submit(false),
          child: const Text('Masuk / Sign in'),
        ),
        OutlinedButton(
          onPressed: busy ? null : () => submit(true),
          child: const Text('Daftar / Register'),
        ),
        if (enabledSocialProviders().isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('atau / or', textAlign: TextAlign.center),
          const SizedBox(height: 8),
          for (final p in enabledSocialProviders())
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton(
                key: ValueKey('oauth-${p.name}'),
                onPressed: busy ? null : () => social(p),
                child: Text('Masuk dengan ${providerLabel(p)}'),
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
          'Dengan masuk, Anda menyetujui:',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: KumpawColors.inkSoft),
        ),
        const PolicyFooter(slugs: ['terms', 'privacy']),
      ],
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
    title: const Text('Lupa kata sandi'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Masukkan email akun Anda. Kami kirim tautan untuk membuat kata sandi baru.',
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
        child: const Text('Batal'),
      ),
      FilledButton(
        key: const ValueKey('send-reset'),
        onPressed: () {
          final v = email.text.trim();
          if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) {
            setState(() => error = 'Email tidak valid');
            return;
          }
          Navigator.pop(context, v);
        },
        child: const Text('Kirim tautan'),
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
      setState(() => status = 'Kata sandi minimal 10 karakter.');
      return;
    }
    if (first.text != second.text) {
      setState(() => status = 'Kedua kata sandi tidak sama.');
      return;
    }
    setState(() => busy = true);
    try {
      await widget.save(first.text);
      if (mounted) {
        setState(() {
          done = true;
          status = 'Kata sandi baru tersimpan.';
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
    appBar: AppBar(title: const Text('Kata sandi baru')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        TextField(
          key: const ValueKey('new-password'),
          controller: first,
          obscureText: !show,
          autofillHints: const [AutofillHints.newPassword],
          decoration: InputDecoration(
            labelText: 'Kata sandi baru (min. 10 karakter)',
            suffixIcon: IconButton(
              tooltip: show ? 'Sembunyikan kata sandi' : 'Tampilkan kata sandi',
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
          decoration: const InputDecoration(labelText: 'Ulangi kata sandi'),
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
            child: const Text('Lanjut'),
          )
        else
          FilledButton(
            key: const ValueKey('save-password'),
            onPressed: busy ? null : submit,
            child: const Text('Simpan kata sandi'),
          ),
        if (status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(status, textAlign: TextAlign.center),
          ),
      ],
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
  });
  @override
  State<ConnectedHome> createState() => _ConnectedHomeState();
}

class _ConnectedHomeState extends State<ConnectedHome> {
  int tab = 0;
  @override
  Widget build(BuildContext context) {
    final posts = widget.backend.posts;
    return Scaffold(
      body: IndexedStack(
        index: tab,
        children: [
          HomeTab(
            backend: widget.backend,
            locator: widget.locator,
            picker: widget.picker,
            mapsEnabled: widget.mapsEnabled,
          ),
          if (posts != null)
            PetPostsTab(
              backend: widget.backend,
              posts: posts,
              photoPicker: widget.picker,
            ),
          FriendsTab(backend: widget.backend, picker: widget.picker),
          CommunitiesTab(backend: widget.backend),
          ServicesTab(
            backend: widget.backend,
            locator: widget.locator,
            merchantsLive: widget.merchantsLive,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (v) => setState(() => tab = v),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.pets_outlined),
            selectedIcon: Icon(Icons.pets),
            label: 'Beranda',
          ),
          if (posts != null)
            const NavigationDestination(
              icon: Icon(Icons.photo_library_outlined),
              selectedIcon: Icon(Icons.photo_library_rounded),
              label: 'Anabul',
            ),
          const NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline_rounded),
            selectedIcon: Icon(Icons.chat_bubble_rounded),
            label: 'Teman',
          ),
          const NavigationDestination(
            icon: Icon(Icons.groups_outlined),
            selectedIcon: Icon(Icons.groups_rounded),
            label: 'Komunitas',
          ),
          const NavigationDestination(
            icon: Icon(Icons.storefront_outlined),
            selectedIcon: Icon(Icons.storefront_rounded),
            label: 'Layanan',
          ),
        ],
      ),
    );
  }
}

class HomeTab extends StatefulWidget {
  final Backend backend;
  final Locator locator;
  final PhotoPicker picker;
  final bool mapsEnabled;
  const HomeTab({
    super.key,
    required this.backend,
    required this.locator,
    required this.picker,
    required this.mapsEnabled,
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
        title: const Text('Tampilkan lokasi saya?'),
        content: const Text(
          'Lokasi Anda dibaca di perangkat ini dan ditampilkan sebagai area '
          'dengan radius 10 m (bukan titik tepat), hanya di peta Anda sendiri. '
          'Lokasi ini tidak dikirim ke server dan tidak terlihat oleh pengguna lain. '
          'Dapat dimatikan kapan saja.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Izinkan'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await run(() async {
      final pos = await widget.locator();
      if (pos.lat == null || pos.lng == null) {
        if (mounted) {
          setState(() => status = pos.error ?? 'Lokasi tidak tersedia');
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
        m = await api.mapMerchants(null, null);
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
    final m = mapFilter == 'all' ? await api.mapMerchants(null, null) : null;
    if (!mounted) return;
    setState(() {
      nearby = rows;
      friends = f;
      if (m != null) merchants = m;
      status = rows.isEmpty
          ? 'Belum ada kelompok di sekitar: demi privasi, orang sekitar baru '
                'tampil bila minimal 3 orang berbagi dalam ±100 m • '
                '${f.length} teman di peta'
          : '${rows.map((p) => p.ownerId).toSet().length} '
                'orang di sekitar Anda (±100 m) • ${f.length} teman di peta';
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
    final rows = await api.mapMerchants(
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
          ? 'Belum ada $label terverifikasi di Kumpaw. Merchant segera hadir.'
          : '${rows.length} $label ditemukan';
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

  /// Merchant details, like a real business listing. Demo businesses
  /// (0.5.8) carry a "Contoh" badge and cannot be called.
  void showMerchant(Merchant m) {
    final t = Theme.of(context).textTheme;
    final category = mapCategoryLabels[m.category] ?? m.category;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          key: const Key('merchant-sheet'),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: KumpawColors.mint,
                    child: Icon(
                      mapMerchantIcons[m.category] ?? Icons.storefront_rounded,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m.name, style: t.titleLarge),
                        Text(category),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: [
                  const Chip(
                    avatar: Icon(Icons.verified_rounded, size: 18),
                    label: Text('Terverifikasi'),
                  ),
                  if (m.isDemo)
                    const Chip(
                      key: Key('merchant-demo-badge'),
                      avatar: Icon(Icons.info_outline_rounded, size: 18),
                      label: Text('Contoh (data demo)'),
                    ),
                ],
              ),
              if ((m.description ?? '').isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(m.description!),
              ],
              const SizedBox(height: 12),
              if (m.addressText != null || m.city != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.place_outlined),
                  title: Text(
                    [m.addressText, m.city].whereType<String>().join(', '),
                  ),
                  subtitle: m.distanceKm > 0
                      ? Text('±${m.distanceKm} km dari Anda')
                      : null,
                ),
              if (m.phone != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.phone_outlined),
                  title: Text(m.phone!),
                  subtitle: m.isDemo
                      ? const Text('Nomor contoh, tidak dapat dihubungi')
                      : null,
                ),
              if (m.website != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.language_rounded),
                  title: Text(m.website!),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (m.latitude != null && m.longitude != null)
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('merchant-directions'),
                        onPressed: () => openExternal(
                          Uri.https('www.google.com', '/maps/dir/', {
                            'api': '1',
                            'destination': '${m.latitude},${m.longitude}',
                          }),
                        ),
                        icon: const Icon(Icons.directions_rounded),
                        label: const Text('Rute'),
                      ),
                    ),
                  if (m.phone != null && !m.isDemo) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('merchant-call'),
                        onPressed: () => openExternal(
                          Uri(
                            scheme: 'tel',
                            path: m.phone!.replaceAll(RegExp(r'[^0-9+]'), ''),
                          ),
                        ),
                        icon: const Icon(Icons.call_rounded),
                        label: const Text('Telepon'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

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
      setState(
        () =>
            status = 'Simpan profil terlebih dahulu / Save your profile first',
      );
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Terlihat oleh orang sekitar & teman?'),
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
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.home_outlined, color: Color(0xFF8C4A2F)),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Jangan berbagi dari rumah. Bagikan saat di taman, '
                        'tempat jalan-jalan hewan, atau acara komunitas.',
                        style: TextStyle(
                          color: Color(0xFF8C4A2F),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Text(
                'Selama 24 jam:\n'
                '• Orang lain dalam radius sekitar 100 m dapat melihat nama dan hewan Anda '
                'sebagai "kelompok di sekitar", tanpa titik lokasi Anda, dan hanya bila '
                'minimal 3 orang berbagi di sekitar situ.\n'
                '• Teman Anda dapat melihat perkiraan lokasi Anda (sekitar 50 m) di mana pun mereka berada.\n'
                'Lokasi GPS presisi tidak dikirim.\n\n'
                'For 24 hours, people within about 100 m see your name and pets as a nearby group '
                '(no point, only when at least 3 people share there); friends see your approximate '
                'location (about 50 m) at any distance. Do not share from home.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Batal / Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Bagikan / Share'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await run(() async {
      final pos = await widget.locator();
      if (pos.error != null || pos.lat == null || pos.lng == null) {
        if (mounted) {
          setState(
            () => status =
                pos.error ?? 'Lokasi tidak tersedia / Location unavailable',
          );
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
      status = 'Lokasi disembunyikan / Location hidden';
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
      if (mounted) setState(() => status = 'Laporan terkirim / Report sent');
    });
  }

  Future<void> deleteAccount() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Hapus akun? / Delete account?'),
        content: const Text(
          'Profil, hewan, area yang dibagikan, dan blokir Anda dihapus permanen. '
          '/ Your profile, pets, shared area and blocks are permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Batal / Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Hapus / Delete'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await run(() async {
      await api.deleteAccount();
      await api.signOut();
    });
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
              'Kelompok di sekitar saya: ${pets.length} peliharaan (radius ±100 m)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final p in pets)
              ListTile(title: Text(p.petName), subtitle: Text(p.species)),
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
          PopupMenuButton<String>(
            key: const ValueKey('home-menu'),
            tooltip: 'Menu',
            enabled: !busy,
            onSelected: (v) => switch (v) {
              'policies' => openPolicies(context),
              'password' => changePassword(context),
              'invite' => showInviteSheet(context),
              _ => run(signOut),
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'invite',
                child: ListTile(
                  leading: Icon(Icons.card_giftcard_rounded),
                  title: Text('Undang teman'),
                ),
              ),
              PopupMenuItem(
                value: 'policies',
                child: ListTile(
                  leading: Icon(Icons.privacy_tip_outlined),
                  title: Text('Kebijakan & privasi'),
                ),
              ),
              PopupMenuItem(
                value: 'password',
                child: ListTile(
                  leading: Icon(Icons.password_rounded),
                  title: Text('Ubah kata sandi'),
                ),
              ),
              PopupMenuItem(
                value: 'signout',
                child: ListTile(
                  leading: Icon(Icons.logout),
                  title: Text('Keluar'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Connected alpha • akun dan basis data sungguhan; live location dan transaksi belum aktif.',
          ),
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
            decoration: const InputDecoration(
              labelText: 'Nama pemilik / Owner name',
            ),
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
                      setState(
                        () => status = 'Profil tersimpan / Profile saved',
                      );
                    }
                  }),
            child: const Text('Simpan profil / Save profile'),
          ),
          Row(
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
                  label: const Text('Foto profil / Profile photo'),
                ),
              ),
            ],
          ),
          TextField(
            controller: bio,
            maxLength: 300,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Tentang saya / About me',
            ),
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
                      setState(() => status = 'Bio tersimpan / Bio saved');
                    }
                  }),
            child: const Text('Simpan bio / Save bio'),
          ),
          const Divider(),
          Text(
            'Peliharaan saya / My pets (maks. 10)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          TextField(
            controller: pet,
            maxLength: 50,
            decoration: const InputDecoration(labelText: 'Nama pet / Pet name'),
          ),
          TextField(
            controller: breed,
            maxLength: 50,
            decoration: const InputDecoration(labelText: 'Ras / Breed'),
          ),
          DropdownButton<String>(
            isExpanded: true,
            value: species,
            items: backendSpecies
                .map((s) => DropdownMenuItem(value: s, child: Text(s)))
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
            child: const Text('Tambah pet / Add pet'),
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
                          ),
                        ),
                      );
                      await run(load);
                    },
              leading: const Icon(Icons.pets),
              title: Text('${p['name']}'),
              subtitle: Text(
                '${p['species']}${p['breed'] == null ? '' : ' • ${p['breed']}'}',
              ),
              trailing: IconButton(
                tooltip: 'Hapus / Delete',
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
          Text('Peta', style: Theme.of(context).textTheme.titleMedium),
          Text(statusLabel(discovery), key: const Key('visibility-status')),
          // 0.5.9: one switch instead of the share/update/hide/refresh
          // buttons. Sharing is a separate consent from showing your own
          // location (that one never leaves the device).
          SwitchListTile(
            key: const Key('share-switch'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.people_alt_rounded),
            title: const Text('Terlihat oleh orang sekitar & teman'),
            subtitle: const Text(
              'Orang dalam ±100 m melihat Anda sebagai kelompok; teman melihat '
              'perkiraan lokasi Anda (±50 m). Otomatis mati setelah 24 jam.',
            ),
            value: visible,
            onChanged: busy ? null : (on) => on ? shareAndSearch() : run(hide),
          ),
          if (visible)
            DropdownButton<String?>(
              isExpanded: true,
              value: speciesFilter,
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Semua hewan di sekitar'),
                ),
                ...backendSpecies.map(
                  (s) => DropdownMenuItem<String?>(value: s, child: Text(s)),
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
              hintText: 'Cari di peta, mis. dokter hewan',
              suffixIcon: IconButton(
                tooltip: 'Cari',
                icon: const Icon(Icons.arrow_forward_rounded),
                onPressed: busy ? null : () => submitMapSearch(mapSearch.text),
              ),
            ),
            onSubmitted: busy ? null : submitMapSearch,
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final f in [
                  ('all', 'Semua'),
                  ('friends', 'Teman saya'),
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
              title: const Text('Tampilkan lokasi saya (area 10 m)'),
              subtitle: const Text(
                'Hanya di peta Anda, berupa area radius 10 m, bukan titik tepat. Tidak dikirim.',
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
            const Text(
              'Peta nonaktif; daftar tetap tersedia. / Map disabled; list remains available.',
            ),
          if (friends.isNotEmpty &&
              mapFilter != 'search' &&
              !mapMerchantCategories.contains(mapFilter))
            ...friends.map(
              (f) => ListTile(
                key: Key('friend-row-${f.ownerId}'),
                onTap: () => openOwner(f.ownerId),
                leading: const Icon(Icons.people_alt_rounded),
                title: Text(f.name),
                subtitle: const Text('Teman • lokasi perkiraan (±50 m)'),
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
                title: Text('${p.petName} • ${p.species}'),
                subtitle: Text(
                  '${p.ownerName}${p.breed == null ? '' : ' • ${p.breed}'} • di sekitar Anda (±100 m)',
                ),
                trailing: Wrap(
                  children: [
                    IconButton(
                      tooltip: 'Laporkan / Report',
                      onPressed: busy ? null : () => report(p),
                      icon: const Icon(Icons.flag_outlined),
                    ),
                    IconButton(
                      tooltip: 'Blokir / Block',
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
            child: const Text(
              'Hapus akun / Delete account',
              style: TextStyle(color: Colors.red),
            ),
          ),
          const SizedBox(height: 8),
          const PolicyFooter(),
        ],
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
    title: Text('Laporkan ${widget.ownerName}? / Report?'),
    content: TextField(
      controller: reason,
      maxLength: 2000,
      maxLines: 4,
      decoration: const InputDecoration(labelText: 'Alasan / Reason'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Batal / Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, reason.text.trim()),
        child: const Text('Kirim / Send'),
      ),
    ],
  );
}
