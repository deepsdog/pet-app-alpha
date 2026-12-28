import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../config/legal.dart';
import '../theme.dart';
import '../l10n/language.dart';

/// Opens one policy inside the app.
Future<void> openPolicy(BuildContext context, String slug) =>
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => PolicyScreen(slug: slug)));

/// Opens the list of all policies.
Future<void> openPolicies(BuildContext context) =>
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const PoliciesScreen()));

class PoliciesScreen extends StatelessWidget {
  const PoliciesScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Kebijakan & privasi'))),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final d in legalDocuments)
            Card(
              child: ListTile(
                key: ValueKey('policy-${d.$1}'),
                leading: const Icon(Icons.description_outlined),
                title: Text(d.$2),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => openPolicy(context, d.$1),
              ),
            ),
          const SizedBox(height: 12),
          Text(
            tr('Versi web: {0}', [legalBaseUrl]),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: KumpawColors.inkSoft),
          ),
        ],
      ),
    ),
  );
}

class PolicyScreen extends StatelessWidget {
  final String slug;
  final AssetBundle? bundle;
  const PolicyScreen({super.key, required this.slug, this.bundle});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(legalTitle(slug))),
    body: SafeArea(
      top: false,
      child: FutureBuilder<String>(
        future: (bundle ?? rootBundle).loadString(legalAsset(slug)),
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text(tr('Kebijakan tidak dapat dimuat.')));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return SelectionArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: MarkdownLite.render(
                context,
                snap.data!,
                onLink: (target) {
                  if (legalDocuments.any((d) => d.$1 == target)) {
                    openPolicy(context, target);
                  }
                },
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// Small Markdown renderer for the policy files: headings, paragraphs,
/// bullet/numbered lists, pipe tables, **bold** and [links](slug).
class MarkdownLite {
  static List<Widget> render(
    BuildContext context,
    String md, {
    required void Function(String target) onLink,
  }) {
    final t = Theme.of(context).textTheme;
    final out = <Widget>[];
    final para = <String>[];
    final table = <String>[];
    List<String>? items;
    var ordered = false;

    void flush() {
      if (para.isNotEmpty) {
        out.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text.rich(_inline(para.join('\n'), t.bodyLarge, onLink)),
          ),
        );
        para.clear();
      }
      if (items != null) {
        final list = items!;
        for (var i = 0; i < list.length; i++) {
          out.add(
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    child: Text(
                      ordered ? '${i + 1}.' : '•',
                      style: t.bodyLarge,
                    ),
                  ),
                  Expanded(
                    child: Text.rich(_inline(list[i], t.bodyLarge, onLink)),
                  ),
                ],
              ),
            ),
          );
        }
        out.add(const SizedBox(height: 6));
        items = null;
      }
      if (table.isNotEmpty) {
        final rows = table
            .where((r) => !RegExp(r'^\|[\s\-|]+\|$').hasMatch(r))
            .map(
              (r) => r
                  .substring(1, r.length - 1)
                  .split('|')
                  .map((c) => c.trim())
                  .toList(),
            )
            .toList();
        out.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Table(
              border: TableBorder.all(color: KumpawColors.peach),
              children: [
                for (var r = 0; r < rows.length; r++)
                  TableRow(
                    decoration: r == 0
                        ? const BoxDecoration(color: KumpawColors.peach)
                        : const BoxDecoration(color: Colors.white),
                    children: [
                      for (final c in rows[r])
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text.rich(
                            _inline(
                              r == 0 ? '**$c**' : c,
                              t.bodyMedium,
                              onLink,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        );
        table.clear();
      }
    }

    for (final raw in md.split('\n')) {
      final line = raw.trimRight();
      final s = line.trim();
      if (s.isEmpty) {
        flush();
        continue;
      }
      final h = RegExp(r'^(#{1,3}) (.+)$').firstMatch(s);
      if (h != null) {
        flush();
        final level = h.group(1)!.length;
        final style = switch (level) {
          1 => t.headlineSmall,
          2 => t.titleLarge,
          _ => t.titleMedium,
        };
        out.add(
          Padding(
            padding: EdgeInsets.only(top: level == 1 ? 8 : 16, bottom: 8),
            child: Semantics(
              header: true,
              child: Text(h.group(2)!, style: style),
            ),
          ),
        );
        continue;
      }
      if (s.startsWith('|')) {
        if (para.isNotEmpty || items != null) flush();
        table.add(s);
        continue;
      }
      final li = RegExp(r'^(- |\d+\. )(.+)$').firstMatch(s);
      if (li != null) {
        final isOrdered = li.group(1) != '- ';
        if (para.isNotEmpty || table.isNotEmpty) flush();
        if (items != null && ordered != isOrdered) flush();
        items ??= [];
        ordered = isOrdered;
        items!.add(li.group(2)!);
        continue;
      }
      if (items != null && raw.startsWith('    ')) {
        items!.last = '${items!.last} $s';
        continue;
      }
      if (items != null || table.isNotEmpty) flush();
      para.add(s);
    }
    flush();
    return out;
  }

  static TextSpan _inline(
    String s,
    TextStyle? base,
    void Function(String) onLink,
  ) {
    final spans = <InlineSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*|\[([^\]]+)\]\(([^)\s]+)\)');
    var at = 0;
    for (final m in re.allMatches(s)) {
      if (m.start > at) spans.add(TextSpan(text: s.substring(at, m.start)));
      if (m.group(1) != null) {
        spans.add(
          TextSpan(
            text: m.group(1),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        );
      } else {
        final target = m.group(3)!;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: GestureDetector(
              onTap: () => onLink(target),
              child: Text(
                m.group(2)!,
                style: base?.copyWith(
                  color: KumpawColors.tealDark,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
        );
      }
      at = m.end;
    }
    if (at < s.length) spans.add(TextSpan(text: s.substring(at)));
    return TextSpan(style: base, children: spans);
  }
}

/// Small, quiet row of policy links for the bottom of a screen.
class PolicyFooter extends StatelessWidget {
  final List<String> slugs;
  const PolicyFooter({
    super.key,
    this.slugs = const ['privacy', 'terms', 'community'],
  });
  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: KumpawColors.inkSoft,
      decoration: TextDecoration.underline,
      decorationColor: KumpawColors.inkSoft,
    );
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 4,
      children: [
        for (final s in slugs)
          TextButton(
            key: ValueKey('footer-$s'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => openPolicy(context, s),
            child: Text(legalTitle(s), style: style),
          ),
      ],
    );
  }
}
