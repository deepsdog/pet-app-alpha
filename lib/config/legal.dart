import '../l10n/language.dart';

/// Kumpaw's policies. Source: legal/*.md, built by tool/build_legal.py into
/// `assets/legal/<slug>.md` (shown in the app, offline) and
/// `branding/web/legal/<slug>.html` (published with the web app).
List<(String slug, String title)> get legalDocuments =>
    <(String slug, String title)>[
      ('privacy', tr('Kebijakan Privasi')),
      ('terms', tr('Syarat & Ketentuan')),
      ('community', tr('Pedoman Komunitas')),
      ('merchant', tr('Ketentuan Merchant')),
      ('promotions', tr('Kebijakan Promo & Sponsor')),
      ('payments', tr('Pembayaran, Pembatalan & Refund')),
      ('delete-account', tr('Hapus Akun')),
      ('child-safety', tr('Standar Keselamatan Anak')),
    ];

/// Web copies live next to the web app. Override with LEGAL_BASE_URL when the
/// site moves (e.g. to a custom domain).
const legalBaseUrl = String.fromEnvironment(
  'LEGAL_BASE_URL',
  defaultValue: 'https://deepsdog.github.io/pet-app-alpha/legal',
);

String legalTitle(String slug) => legalDocuments
    .firstWhere((d) => d.$1 == slug, orElse: () => (slug, slug))
    .$2;

/// English copies (translations; Indonesian prevails) live in `en/`.
String legalAsset(String slug) => AppLanguage.instance.isEnglish
    ? 'assets/legal/en/$slug.md'
    : 'assets/legal/$slug.md';

/// Public web address of a policy.
Uri legalUrl(String slug) => Uri.parse(
  AppLanguage.instance.isEnglish
      ? '$legalBaseUrl/en/$slug.html'
      : '$legalBaseUrl/$slug.html',
);
