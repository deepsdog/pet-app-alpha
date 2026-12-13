import 'package:flutter/material.dart';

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
    builder: (context, _) => TextButton.icon(
      key: const ValueKey('language-button'),
      onPressed: () => showLanguagePicker(context),
      icon: const Icon(Icons.translate_rounded, size: 18),
      label: Text(AppLanguage.instance.lang.name.toUpperCase()),
    ),
  );
}
