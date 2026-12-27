import 'package:flutter/material.dart';

import '../transitions.dart';
import 'language.dart';

/// Lets the user choose the app language. The choice is saved on the device.
Future<void> showLanguagePicker(BuildContext context) async {
  final picked = await showDialog<AppLang>(
    context: context,
    builder: (context) => SimpleDialog(
      // Shown in both languages so the user can always find their own.
      title: const Text('Bahasa / Language'),
      children: [
        RadioGroup<AppLang>(
          groupValue: AppLanguage.instance.lang,
          onChanged: (v) => Navigator.pop(context, v),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final l in AppLang.values)
                RadioListTile<AppLang>(
                  key: ValueKey('lang-${l.name}'),
                  value: l,
                  title: Text(l.nativeName),
                ),
            ],
          ),
        ),
      ],
    ),
  );
  if (picked != null) await AppLanguage.instance.set(picked);
}

/// Compact app-bar button ("ID" / "EN") that opens [showLanguagePicker].
class LanguageButton extends StatelessWidget {
  const LanguageButton({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppLanguage.instance,
    // A small outlined pill, so the choice is easy to spot on every tab.
    builder: (context, _) => Padding(
      padding: const EdgeInsets.only(right: 4),
      child: OutlinedButton.icon(
        key: const ValueKey('language-button'),
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 36),
        ),
        onPressed: () => showLanguagePicker(context),
        icon: const Icon(Icons.language_rounded, size: 18),
        label: Text(
          AppLanguage.instance.lang.name.toUpperCase(),
          semanticsLabel: 'Bahasa / Language',
        ),
      ),
    ),
  );
}

/// Shows [FirstLanguageScreen] until the user has picked a language once;
/// afterwards [child] (the normal app).
class LanguageGate extends StatelessWidget {
  final Widget child;
  const LanguageGate({super.key, required this.child});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppLanguage.instance,
    builder: (context, _) => PageSwitch(
      page: AppLanguage.instance.needsChoice,
      child: AppLanguage.instance.needsChoice
          ? const FirstLanguageScreen()
          : child,
    ),
  );
}

/// First start: one screen that only asks for the language. This is the one
/// place that shows both languages, so every user can find their own.
class FirstLanguageScreen extends StatelessWidget {
  const FirstLanguageScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget option(AppLang l, String subtitle) => Card(
      child: ListTile(
        key: ValueKey('first-lang-${l.name}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        leading: CircleAvatar(child: Text(l.name.toUpperCase())),
        title: Text(l.nativeName, style: text.titleMedium),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => AppLanguage.instance.set(l),
      ),
    );
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                const Image(
                  image: AssetImage('assets/branding/kumpaw_mascot.png'),
                  height: 120,
                  excludeFromSemantics: true,
                ),
                const SizedBox(height: 16),
                Text(
                  'Pilih bahasa',
                  textAlign: TextAlign.center,
                  style: text.headlineSmall,
                ),
                Text(
                  'Choose your language',
                  textAlign: TextAlign.center,
                  style: text.titleMedium,
                ),
                const SizedBox(height: 24),
                option(AppLang.id, 'Seluruh aplikasi dalam Bahasa Indonesia'),
                option(AppLang.en, 'The whole app in English'),
                const SizedBox(height: 16),
                Text(
                  'Bisa diubah kapan saja lewat tombol ID/EN di atas.\n'
                  'You can change it any time with the ID/EN button at the top.',
                  textAlign: TextAlign.center,
                  style: text.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
