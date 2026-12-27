import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../transitions.dart';

import '../data/demo_data.dart';
import '../models/pet.dart';
import '../services/demo_store.dart';
import '../l10n/language.dart';
import '../l10n/language_picker.dart';

class Home extends StatefulWidget {
  final DemoStore store;
  const Home({super.key, required this.store});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  String filter = 'All';
  double radius = 5;
  String? selected;
  final name = TextEditingController();
  final post = TextEditingController();
  Timer? timer;
  DemoStore get s => widget.store;
  String t(String id, String en) => s.tr(id, en);
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && s.liveUntil != null && !s.live) s.stopLive();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    name.dispose();
    post.dispose();
    super.dispose();
  }

  String speciesLabel(String v) => s.english
      ? v
      : const {
              'All': 'Semua',
              'Dog': 'Anjing',
              'Cat': 'Kucing',
              'Rabbit': 'Kelinci',
              'Bird': 'Burung',
              'Reptile': 'Reptil',
              'Fish': 'Ikan',
              'Other': 'Lainnya',
            }[v] ??
            v;
  IconData petIcon(Pet p) => p.species == 'Bird'
      ? Icons.flutter_dash
      : p.species == 'Fish'
      ? Icons.water
      : Icons.pets;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Row(
        children: [
          Image(
            image: AssetImage('assets/branding/kumpaw_logo.png'),
            width: 36,
            height: 36,
          ),
          SizedBox(width: 10),
          Text('Kumpaw.'),
        ],
      ),
      actions: [const LanguageButton()],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Container(
            width: double.infinity,
            color: KumpawColors.butter,
            padding: const EdgeInsets.all(8),
            child: Text(
              t(
                'MODE DEMO • tanpa GPS, akun atau server',
                'DEMO MODE • no GPS, account or server',
              ),
              textAlign: TextAlign.center,
            ),
          ),
          Expanded(
            child: !s.onboarded
                ? onboarding()
                : PageSwitch(
                    page: tab,
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: switch (tab) {
                        0 => explore(),
                        1 => social(),
                        2 => services(),
                        3 => chatList(),
                        _ => profile(),
                      },
                    ),
                  ),
          ),
        ],
      ),
    ),
    bottomNavigationBar: !s.onboarded
        ? null
        : NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (v) => setState(() => tab = v),
            destinations: [
              NavigationDestination(
                icon: const Icon(Icons.map_outlined),
                label: t('Peta', 'Explore'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.groups_outlined),
                label: t('Sosial', 'Social'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.storefront_outlined),
                label: t('Layanan', 'Services'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.chat_bubble_outline),
                label: 'Chat',
              ),
              NavigationDestination(
                icon: const Icon(Icons.person_outline),
                label: t('Profil', 'Profile'),
              ),
            ],
          ),
  );
  Widget onboarding() => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      const SizedBox(height: 32),
      const Image(
        image: AssetImage('assets/branding/kumpaw_mascot.png'),
        height: 170,
        excludeFromSemantics: true,
      ),
      const SizedBox(height: 12),
      const Image(
        image: AssetImage('assets/branding/kumpaw_wordmark.png'),
        height: 52,
        semanticLabel: 'Kumpaw',
      ),
      const SizedBox(height: 16),
      Text(
        t('Dunia peliharaan, terhubung.', 'Your pet’s world, connected.'),
        style: Theme.of(context).textTheme.headlineMedium,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 24),
      TextField(
        controller: name,
        decoration: InputDecoration(
          labelText: t('Nama demo', 'Demo name'),
          border: const OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: () {
          if (name.text.trim().isNotEmpty) s.onboard(name.text);
        },
        child: Text(t('Mulai demo', 'Start demo')),
      ),
      Text(
        t('Tidak membuat akun sungguhan.', 'Does not create a real account.'),
      ),
    ],
  );
  List<Widget> explore() {
    final pets = s.nearby(filter, radius);
    final p = pets.isEmpty
        ? null
        : pets.firstWhere((p) => p.id == selected, orElse: () => pets.first);
    return [
      Text(
        t('Jelajahi sekitarmu', 'Explore nearby'),
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const Text('Jakarta • Demo'),
      const SizedBox(height: 12),
      Wrap(
        spacing: 6,
        children: ['All', ...species]
            .map(
              (v) => ChoiceChip(
                label: Text(speciesLabel(v)),
                selected: filter == v,
                onSelected: (_) => setState(() => filter = v),
              ),
            )
            .toList(),
      ),
      const SizedBox(height: 12),
      AspectRatio(
        aspectRatio: 1.1,
        child: LayoutBuilder(
          builder: (context, c) => ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Stack(
              children: [
                Positioned.fill(child: CustomPaint(painter: DemoMapPainter())),
                ...pets.map(
                  (pet) => Positioned(
                    left: (c.maxWidth - 48) * pet.x,
                    top: (c.maxHeight - 48) * pet.y,
                    child: Tooltip(
                      message: pet.name,
                      child: FloatingActionButton.small(
                        heroTag: 'pin-${pet.id}',
                        backgroundColor: pet.id == p?.id
                            ? KumpawColors.myBubble
                            : Colors.white,
                        onPressed: () => setState(() => selected = pet.id),
                        child: Icon(petIcon(pet)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      Text(
        t(
          'Peta ilustrasi • bukan lokasi aktual',
          'Illustrative map • not actual locations',
        ),
      ),
      Text('${t('Radius', 'Radius')}: ${radius.round()} km'),
      Slider(
        min: 1,
        max: 50,
        divisions: 49,
        value: radius,
        label: '${radius.round()} km',
        onChanged: (v) => setState(() => radius = v),
      ),
      Text('${pets.length} ${t('peliharaan ditemukan', 'pets found')}'),
      if (p != null)
        Card(
          child: ListTile(
            leading: CircleAvatar(child: Icon(petIcon(p))),
            title: Text(p.name),
            subtitle: Text('${p.breed} • ${p.owner} • ${p.distance} km'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openPet(p),
          ),
        ),
      ...pets
          .where((v) => v.id != p?.id)
          .map(
            (v) => ListTile(
              title: Text(v.name),
              subtitle: Text('${v.breed} • ${v.distance} km'),
              onTap: () => openPet(v),
            ),
          ),
    ];
  }

  void openPet(Pet p) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => ListenableBuilder(
      listenable: s,
      builder: (ctx, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(petIcon(p), size: 60),
              Text(p.name, style: Theme.of(ctx).textTheme.headlineMedium),
              Text('${p.breed} • ${p.age} ${t('tahun', 'years')}'),
              Text('${t('Pemilik', 'Owner')}: ${p.owner}'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: s.requests.contains(p.id)
                    ? null
                    : () => s.connect(p.id),
                child: Text(
                  s.requests.contains(p.id)
                      ? t('Permintaan demo tersimpan', 'Demo request saved')
                      : t('Tambah teman', 'Connect'),
                ),
              ),
              OutlinedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  openChat(p);
                },
                child: Text(t('Chat demo', 'Demo chat')),
              ),
              TextButton(
                onPressed: () {
                  s.block(p.id);
                  Navigator.pop(ctx);
                },
                child: Text(t('Blokir akun demo', 'Block demo account')),
              ),
              TextButton(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        t(
                          'Pelaporan server belum tersedia',
                          'Server reporting not available',
                        ),
                      ),
                    ),
                  );
                },
                child: Text(t('Laporkan (belum aktif)', 'Report (not active)')),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  List<Widget> social() => [
    Text(
      t('Komunitas', 'Community'),
      style: Theme.of(context).textTheme.headlineSmall,
    ),
    TextField(
      controller: post,
      maxLines: 3,
      decoration: InputDecoration(
        hintText: t('Bagikan cerita...', 'Share a story...'),
      ),
    ),
    FilledButton(
      onPressed: () {
        s.addPost(post.text);
        post.clear();
      },
      child: Text(t('Kirim (demo)', 'Post (demo)')),
    ),
    ...s.posts.map(
      (p) => Card(
        child: ListTile(title: Text(s.owner), subtitle: Text(p)),
      ),
    ),
    Card(
      child: ListTile(
        title: Text(
          t('Hilang & Ditemukan / Adopsi', 'Lost & Found / Adoption'),
        ),
        subtitle: Text(
          t('Segera hadir • belum tersedia', 'Coming later • not available'),
        ),
      ),
    ),
  ];
  List<Widget> services() => [
    Text(
      t('Layanan & toko', 'Services & shop'),
      style: Theme.of(context).textTheme.headlineSmall,
    ),
    ...[
      t('Dokter hewan', 'Vet'),
      'Grooming',
      'Pet Hotel',
      'Pet Walker',
      'Marketplace',
      t('Rekam kesehatan', 'Health Records'),
    ].map(
      (v) => Card(
        child: ListTile(
          leading: const Icon(Icons.storefront),
          title: Text(v),
          subtitle: Text(
            t('Rencana fitur • belum aktif', 'Planned • not available'),
          ),
          enabled: false,
        ),
      ),
    ),
  ];
  List<Widget> chatList() => [
    Text(
      t('Pesan demo', 'Demo messages'),
      style: Theme.of(context).textTheme.headlineSmall,
    ),
    ...demoPets
        .where((p) => !s.blocked.contains(p.id))
        .map(
          (p) => ListTile(
            leading: const CircleAvatar(child: Icon(Icons.person)),
            title: Text(p.owner),
            subtitle: Text(p.name),
            onTap: () => openChat(p),
          ),
        ),
  ];
  void openChat(Pet p) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DemoChat(store: s, pet: p),
    ),
  );
  List<Widget> profile() => [
    const Icon(Icons.account_circle, size: 72),
    Center(
      child: Text(s.owner, style: Theme.of(context).textTheme.headlineSmall),
    ),
    Text(
      t('Peliharaan saya', 'My pets'),
      style: Theme.of(context).textTheme.titleLarge,
    ),
    ...s.myPets.map(
      (p) => ListTile(
        leading: Icon(petIcon(p)),
        title: Text(p.name),
        subtitle: Text('${speciesLabel(p.species)} • ${p.breed} • ${p.age}'),
      ),
    ),
    OutlinedButton.icon(
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => AddPetDialog(store: s),
      ),
      icon: const Icon(Icons.add),
      label: Text(t('Tambah peliharaan', 'Add pet')),
    ),
    const Divider(),
    Text(
      t('Privasi lokasi (simulasi)', 'Location privacy (simulation)'),
      style: Theme.of(context).textTheme.titleLarge,
    ),
    RadioGroup<VisibilityMode>(
      groupValue: s.visibility,
      onChanged: (v) {
        if (v != null) s.setVisibility(v);
      },
      child: Column(
        children: VisibilityMode.values
            .map(
              (v) => RadioListTile<VisibilityMode>(
                value: v,
                title: Text(switch (v) {
                  VisibilityMode.approximate => t(
                    'Area perkiraan',
                    'Approximate area',
                  ),
                  VisibilityMode.friends => t(
                    'Hanya teman disetujui',
                    'Approved friends only',
                  ),
                  VisibilityMode.invisible => t('Tidak terlihat', 'Invisible'),
                }),
              ),
            )
            .toList(),
      ),
    ),
    if (s.live)
      OutlinedButton(
        onPressed: s.stopLive,
        child: Text(t('Hentikan live demo', 'Stop demo live')),
      ),
    if (!s.live)
      Wrap(
        spacing: 8,
        children: [15, 30, 60]
            .map(
              (m) => OutlinedButton(
                onPressed: s.visibility == VisibilityMode.friends
                    ? () => s.startLive(m)
                    : null,
                child: Text(t('Live $m menit', 'Live $m min')),
              ),
            )
            .toList(),
      ),
    Text(
      t(
        'Live hanya simulasi dan memerlukan mode teman. Tidak ada GPS yang dibagikan.',
        'Live is simulated and requires friends mode. No GPS is shared.',
      ),
    ),
    if (s.live) Text('${t('Berakhir', 'Ends')}: ${s.liveUntil!.toLocal()}'),
    const Divider(),
    Text('${t('Permintaan teman', 'Friend requests')}: ${s.requests.length}'),
    ...demoPets
        .where((p) => s.requests.contains(p.id))
        .map(
          (p) => ListTile(
            title: Text(p.owner),
            subtitle: Text(t('Menunggu • demo', 'Pending • demo')),
          ),
        ),
  ];
}

class DemoMapPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = KumpawColors.mint);
    final park = Paint()..color = const Color(0xffc6ead9);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width * .3, size.height * .24),
        const Radius.circular(12),
      ),
      park,
    );
    final roads = Paint()
      ..color = Colors.white
      ..strokeWidth = 9;
    for (var i = 1; i < 5; i++) {
      canvas.drawLine(
        Offset(size.width * i / 5, 0),
        Offset(size.width * i / 5, size.height),
        roads,
      );
      canvas.drawLine(
        Offset(0, size.height * i / 5),
        Offset(size.width, size.height * i / 5),
        roads,
      );
    }
    canvas.drawLine(
      Offset(0, size.height * .9),
      Offset(size.width, size.height * .15),
      roads..strokeWidth = 15,
    );
    final center = Offset(size.width * .5, size.height * .5);
    canvas.drawCircle(center, 34, Paint()..color = const Color(0x33f28c38));
    canvas.drawCircle(center, 9, Paint()..color = KumpawColors.coral);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class DemoChat extends StatefulWidget {
  final DemoStore store;
  final Pet pet;
  const DemoChat({super.key, required this.store, required this.pet});
  @override
  State<DemoChat> createState() => _DemoChatState();
}

class _DemoChatState extends State<DemoChat> {
  final controller = TextEditingController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: Text('${widget.pet.owner} • Demo')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    widget.store.tr(
                      'Pesan tidak dikirim ke pengguna lain.',
                      'Messages are not sent to other users.',
                    ),
                  ),
                  ...(widget.store.messages[widget.pet.id] ?? []).map(
                    (m) => Align(
                      alignment: Alignment.centerRight,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(m),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller,
                      decoration: InputDecoration(
                        hintText: widget.store.tr('Pesan', 'Message'),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      widget.store.send(widget.pet.id, controller.text);
                      controller.clear();
                    },
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class AddPetDialog extends StatefulWidget {
  final DemoStore store;
  const AddPetDialog({super.key, required this.store});
  @override
  State<AddPetDialog> createState() => _AddPetDialogState();
}

class _AddPetDialogState extends State<AddPetDialog> {
  final name = TextEditingController(),
      breed = TextEditingController(),
      age = TextEditingController();
  String type = 'Dog';
  String? error;
  @override
  void dispose() {
    name.dispose();
    breed.dispose();
    age.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.store.tr('Tambah peliharaan', 'Add pet')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: name,
            decoration: InputDecoration(
              labelText: widget.store.tr('Nama', 'Name'),
            ),
          ),
          DropdownButton<String>(
            value: type,
            items: species
                .map(
                  (v) =>
                      DropdownMenuItem(value: v, child: Text(speciesLabel(v))),
                )
                .toList(),
            onChanged: (v) => setState(() => type = v ?? 'Other'),
          ),
          TextField(
            controller: breed,
            decoration: InputDecoration(
              labelText: widget.store.tr('Ras', 'Breed'),
            ),
          ),
          TextField(
            controller: age,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: widget.store.tr('Umur', 'Age'),
            ),
          ),
          if (error != null) Text(error!),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.store.tr('Batal', 'Cancel')),
      ),
      FilledButton(
        onPressed: () {
          final a = int.tryParse(age.text);
          if (name.text.trim().isEmpty || a == null || a < 0 || a > 200) {
            setState(
              () => error = widget.store.tr(
                'Nama wajib diisi; umur 0–200',
                'Name required; age 0–200',
              ),
            );
            return;
          }
          widget.store.addPet(name.text, type, breed.text, a);
          Navigator.pop(context);
        },
        child: Text(widget.store.tr('Simpan', 'Save')),
      ),
    ],
  );
}
