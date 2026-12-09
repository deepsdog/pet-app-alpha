import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'services/demo_store.dart';
import 'screens/home.dart';
import 'screens/connected.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const key = String.fromEnvironment('SUPABASE_KEY');
  if (url.isEmpty && key.isEmpty) {
    runApp(PetAroundApp(store: DemoStore()));
    return;
  }
  try {
    if (!url.startsWith('https://') || key.isEmpty) {
      throw StateError('Incomplete configuration');
    }
    await Supabase.initialize(url: url, publishableKey: key);
    runApp(
      MaterialApp(
        title: 'Kumpaw',
        debugShowCheckedModeBanner: false,
        locale: const Locale('id'),
        supportedLocales: const [Locale('id'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: kumpawTheme(),
        home: const ConnectedGate(),
      ),
    );
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'Backend initialization failed. Check configuration and restart.',
            ),
          ),
        ),
      ),
    );
  }
}

class PetAroundApp extends StatelessWidget {
  final DemoStore store;
  const PetAroundApp({super.key, required this.store});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => MaterialApp(
      title: 'Kumpaw',
      debugShowCheckedModeBanner: false,
      locale: Locale(store.english ? 'en' : 'id'),
      supportedLocales: const [Locale('id'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: kumpawTheme(),
      home: Home(store: store),
    ),
  );
}

/// Shared look for demo and connected modes.
ThemeData kumpawTheme() => ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff123f35)),
  scaffoldBackgroundColor: const Color(0xfff5f6f0),
);
