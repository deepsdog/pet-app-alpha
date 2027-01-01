import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'l10n/language.dart';
import 'l10n/language_picker.dart';
import 'services/demo_store.dart';
import 'services/profile_links.dart';
import 'screens/home.dart';
import 'screens/connected.dart';
import 'opening_video.dart';
import 'theme.dart';
import 'transitions.dart';
import 'wide_layout.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLanguage.instance.load();
  final opening = await OpeningVideo.due();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_KEY');
  if (url.isEmpty && key.isEmpty) {
    runApp(KumpawApp(store: DemoStore(), opening: opening));
    return;
  }
  try {
    if (!url.startsWith('https://') || key.isEmpty) {
      throw StateError('Incomplete configuration');
    }
    await Supabase.initialize(url: url, publishableKey: key);
    unawaited(PendingProfileLink.instance.start());
    runApp(
      ListenableBuilder(
        listenable: AppLanguage.instance,
        builder: (context, _) => MaterialApp(
          title: 'Kumpaw',
          debugShowCheckedModeBanner: false,
          locale: AppLanguage.instance.locale,
          supportedLocales: const [Locale('id'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: kumpawTheme(),
          builder: (_, child) => OpeningVideo(play: opening, child: child!),
          home: LanguageGate(
            // Signing in or out swaps the whole page.
            child: StreamBuilder<AuthState>(
              stream: Supabase.instance.client.auth.onAuthStateChange,
              builder: (context, _) => PageSwitch(
                page: Supabase.instance.client.auth.currentUser?.id ?? '',
                child: const ConnectedGate(),
              ),
            ),
          ),
        ),
      ),
    );
  } catch (_) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              tr(
                'Gagal menyiapkan server. Periksa konfigurasi lalu buka ulang aplikasi.',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class KumpawApp extends StatelessWidget {
  final DemoStore store;
  final bool opening;
  const KumpawApp({super.key, required this.store, this.opening = false});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([store, AppLanguage.instance]),
    builder: (context, _) => MaterialApp(
      title: 'Kumpaw',
      debugShowCheckedModeBanner: false,
      locale: AppLanguage.instance.locale,
      supportedLocales: const [Locale('id'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: kumpawTheme(),
      builder: (_, child) => OpeningVideo(play: opening, child: child!),
      home: LanguageGate(
        child: WidePage(child: Home(store: store)),
      ),
    ),
  );
}
