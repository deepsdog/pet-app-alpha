// Polls in community chats (migration 040).
import 'package:flutter/material.dart';

import '../l10n/language.dart';
import '../services/backend.dart';
import '../services/community.dart';
import '../theme.dart';
import 'social_screens.dart' show BusyMixin;

/// Tap a choice to vote, tap it again to take the vote back.
class PollCard extends StatelessWidget {
  final CommunityPoll poll;
  final void Function(List<String> choices)? onVote;
  const PollCard({super.key, required this.poll, this.onVote});

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: KumpawColors.inkSoft);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.poll_outlined, color: KumpawColors.coralDeep),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                poll.question,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final o in poll.options) _option(o),
        const SizedBox(height: 4),
        Text(
          [
            tr('{0} orang memilih', [poll.voters]),
            if (poll.closed)
              tr('Sudah ditutup')
            else if (poll.multiple)
              tr('Boleh pilih lebih dari satu'),
            tr('tanpa nama'),
          ].join(' • '),
          style: small,
        ),
      ],
    );
  }

  Widget _option(PollOption o) {
    final share = poll.voters == 0 ? 0.0 : o.votes / poll.voters;
    final vote = poll.closed || onVote == null
        ? null
        : () => onVote!(poll.choicesAfter(o.id));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Semantics(
        button: vote != null,
        selected: o.mine,
        child: InkWell(
          key: ValueKey('poll-option-${o.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: vote,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              children: [
                Positioned.fill(
                  child: ColoredBox(
                    color: KumpawColors.cream,
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: share.clamp(0, 1),
                      child: const ColoredBox(color: KumpawColors.mint),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          o.mine
                              ? Icons.check_circle_rounded
                              : poll.multiple
                              ? Icons.check_box_outline_blank_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 20,
                          color: o.mine
                              ? KumpawColors.coralDeep
                              : KumpawColors.inkSoft,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(o.label)),
                        const SizedBox(width: 8),
                        Text(
                          '${o.votes}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Question and 2-10 choices. Pops true once sent.
class PollFormScreen extends StatefulWidget {
  final Backend backend;
  final Community community;
  const PollFormScreen({
    super.key,
    required this.backend,
    required this.community,
  });
  @override
  State<PollFormScreen> createState() => _PollFormScreenState();
}

class _PollFormScreenState extends State<PollFormScreen> with BusyMixin {
  final question = TextEditingController();
  final options = [TextEditingController(), TextEditingController()];
  bool multiple = false;

  @override
  void dispose() {
    question.dispose();
    for (final o in options) {
      o.dispose();
    }
    super.dispose();
  }

  Future<void> send() => run(() async {
    final choices = [
      for (final o in options)
        if (o.text.trim().isNotEmpty) o.text.trim(),
    ];
    final String? problem;
    if (question.text.trim().length < 3) {
      problem = tr('Tulis pertanyaannya, minimal 3 karakter.');
    } else if (choices.length < 2 ||
        choices.map((c) => c.toLowerCase()).toSet().length != choices.length) {
      problem = tr('Isi minimal dua pilihan yang berbeda.');
    } else {
      problem = null;
    }
    setState(() => status = problem ?? '');
    if (problem != null) return;
    await widget.backend.createCommunityPoll(
      widget.community.id,
      question.text,
      choices,
      multiple: multiple,
    );
    if (mounted) Navigator.pop(context, true);
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Buat polling'))),
    body: SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('poll-question'),
              controller: question,
              maxLength: 200,
              maxLines: 2,
              minLines: 1,
              decoration: InputDecoration(
                labelText: tr('Pertanyaan'),
                hintText: tr('mis. Kumpul hari apa?'),
              ),
            ),
            for (final (i, o) in options.indexed)
              TextField(
                key: ValueKey('poll-choice-$i'),
                controller: o,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: tr('Pilihan {0}', [i + 1]),
                  counterText: '',
                ),
              ),
            if (options.length < 10)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('poll-add'),
                  onPressed: () =>
                      setState(() => options.add(TextEditingController())),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(tr('Tambah pilihan')),
                ),
              ),
            SwitchListTile(
              key: const ValueKey('poll-multiple'),
              contentPadding: EdgeInsets.zero,
              value: multiple,
              onChanged: (v) => setState(() => multiple = v),
              title: Text(tr('Boleh pilih lebih dari satu')),
            ),
            Text(
              tr(
                'Anggota hanya melihat jumlah suara, bukan siapa memilih apa.',
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(status, key: const ValueKey('poll-status')),
              ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('poll-send'),
              onPressed: busy ? null : send,
              child: Text(tr('Kirim polling')),
            ),
          ],
        ),
      ),
    ),
  );
}
