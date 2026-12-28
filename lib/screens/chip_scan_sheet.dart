import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/microchip.dart';

/// Waits for a chip reader (Bluetooth/USB, keyboard mode) or manual typing.
/// Returns the accepted reading, or null when closed.
Future<ChipReading?> scanChip(BuildContext context, String petName) =>
    showModalBottomSheet<ChipReading>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ChipScanSheet(petName: petName),
    );

class ChipScanSheet extends StatefulWidget {
  final String petName;
  const ChipScanSheet({super.key, required this.petName});
  @override
  State<ChipScanSheet> createState() => _ChipScanSheetState();
}

class _ChipScanSheetState extends State<ChipScanSheet> {
  /// A reader types all digits within this time; people are slower and have to
  /// press the button, so a half-checked number is never saved by itself.
  static const _burst = Duration(seconds: 2);
  static const _pause = Duration(milliseconds: 500);

  final input = TextEditingController();
  final focus = FocusNode();
  Timer? _burstTimer, _pauseTimer;
  String? error;
  bool _done = false;

  void changed(String value) {
    _pauseTimer?.cancel();
    if (error != null) setState(() => error = null);
    if (value.isEmpty) {
      _burstTimer?.cancel();
      _burstTimer = null;
      return;
    }
    _burstTimer ??= Timer(_burst, () {});
    // Not every reader sends Enter after the number.
    if (_burstTimer!.isActive && stripChipSeparators(value).length >= 15) {
      _pauseTimer = Timer(_pause, submit);
    }
  }

  void submit() {
    _pauseTimer?.cancel();
    if (_done || !mounted) return;
    final reading = parseChip(input.text);
    if (reading.error == null) {
      _done = true;
      Navigator.of(context).pop(reading);
      return;
    }
    _burstTimer?.cancel();
    _burstTimer = null;
    setState(() => error = reading.error);
    // Select everything so the next scan replaces the bad one.
    focus.requestFocus();
    input.selection = TextSelection(
      baseOffset: 0,
      extentOffset: input.text.length,
    );
  }

  @override
  void dispose() {
    _burstTimer?.cancel();
    _pauseTimer?.cancel();
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('Pindai mikrocip {0}', [widget.petName]),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Text(
            tr(
              '1. Sambungkan alat baca mikrocip ke perangkat ini lewat Bluetooth atau USB (mode keyboard/HID).',
            ),
          ),
          const SizedBox(height: 4),
          Text(
            tr(
              '2. Dekatkan alat ke tengkuk atau bahu hewan, lalu tekan tombol pindai pada alat.',
            ),
          ),
          const SizedBox(height: 4),
          Text(tr('3. Nomor langsung tersimpan di profil hewan.')),
          const SizedBox(height: 16),
          TextField(
            key: const Key('chip-input'),
            controller: input,
            focusNode: focus,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onChanged: changed,
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              labelText: tr('Nomor mikrocip'),
              hintText: tr('Pindai atau ketik nomor'),
              prefixIcon: const Icon(Icons.sensors),
              errorText: error,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: submit, child: Text(tr('Simpan ke profil'))),
          const SizedBox(height: 12),
          Text(
            tr(
              'Ponsel tidak bisa membaca mikrocip tanpa alat, karena frekuensinya berbeda dengan NFC. Belum punya alat? Minta nomornya dari dokter hewan, lalu ketik di sini.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}
